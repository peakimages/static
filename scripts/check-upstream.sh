#!/usr/bin/env bash
set -euo pipefail

OPTION="$*"
VERSION_FILE=release.json
CHANGE_DIRECTORY=.changes
WORK_DIR="$(mktemp -d)"

BOLD=$'\033[1m' BLUE=$'\033[34m' GREEN=$'\033[32m' RED=$'\033[31m' RESET=$'\033[0m'

info() { printf '  %sℹ%s %s\n' "$BLUE" "$RESET" "$*"; }
ok() { printf '  %s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
die() {
	printf '  %s✖%s %s\n' "$RED" "$RESET" "$*" >&2
	exit 1
}

cd "$(dirname "$0")/.."
trap 'rm -rf "$WORK_DIR"' EXIT

main() {
	[[ "$OPTION" =~ ^(--pull-request)?$ ]] || die "'$OPTION' is not an option, expected --pull-request or none"
	check_dependencies
	check_unreleased
	update_version
	update_changelog
	open_pull_request
}

check_dependencies() {
	UPDATES_FILE="$WORK_DIR/updates.tsv" scripts/check-dependencies.sh
	[ -s "$WORK_DIR/updates.tsv" ] || exit 0
	update="$(awk -F '\t' '!seen[$2]++ { names[++count] = $2 }
		END { if (count > 3) print count " dependencies"; else for (i = 1; i <= count; i++) printf "%s%s", names[i], (i == count ? "\n" : (i == count - 1 ? " and " : ", ")) }' "$WORK_DIR/updates.tsv")"
	bump="patch"
	! grep -q '^minor' "$WORK_DIR/updates.tsv" || bump="minor"
	{
		printf '### Changed\n\n'
		cut -f 3 "$WORK_DIR/updates.tsv" | sed 's/^/- /'
	} > "$WORK_DIR/notes.md"
}

check_unreleased() {
	local current count
	current="$(git branch --show-current)"
	image_version="$(jq -r .stable.image "$VERSION_FILE")"
	new_image_version=
	if [[ "$current" =~ ^(next|release/v[0-9]+\.[0-9]+)$ ]]; then
		info "$current publishes prereleases only, the next one ships $update"
	elif [ "$image_version" = 0.0.0 ]; then
		info "$VERSION_FILE sets 0.0.0, the first release ships $update"
	else
		count="$(git ls-files "$CHANGE_DIRECTORY" | grep -c '\.md$' || true)"
		[ "$count" = 0 ] || die "$count change file(s) in $CHANGE_DIRECTORY/ would ship with $update, release them first with scripts/release.sh"
		new_image_version="$(next_version "$image_version" "$bump")"
	fi
}

update_version() {
	[ -n "$new_image_version" ] || return 0
	jq --tab --arg version "$new_image_version" '.stable.image = $version' "$VERSION_FILE" > "$WORK_DIR/release.json"
	cp "$WORK_DIR/release.json" "$VERSION_FILE"
	ok "$VERSION_FILE sets the stable version $image_version → $BOLD$new_image_version$RESET"
}

update_changelog() {
	[ -n "$new_image_version" ] || return 0
	awk -v heading="## [v$new_image_version] - $(date +%Y-%m-%d)" -v notes="$WORK_DIR/notes.md" '
		/^## \[v/ && !added {
			print heading "\n"
			while ((getline line < notes) > 0) print line
			print ""
			added = 1
		}
		1
	' CHANGELOG.md > "$WORK_DIR/CHANGELOG.md"
	cp "$WORK_DIR/CHANGELOG.md" CHANGELOG.md
	ok "CHANGELOG.md lists $update under $BOLD## [v$new_image_version]$RESET"
}

open_pull_request() {
	local title branch base
	title="build(image): bump $update" branch="build/update-image-dependencies"
	{
		cat "$WORK_DIR/notes.md"
		[ -z "$new_image_version" ] || printf '\nThe merge publishes v%s.\n' "$new_image_version"
		printf '\n> [!IMPORTANT]\n> Squash merge this PR to keep the commit history clean.\n'
	} > "$WORK_DIR/body.md"
	base="$(git branch --show-current)"
	[ "$base" = main ] || branch="$branch-${base//\//-}"
	if [ "$OPTION" != --pull-request ]; then
		info "--pull-request opens $title from $branch, or updates its pull request"
		return
	fi
	gh auth setup-git
	git switch --quiet --create "$branch"
	git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" commit --all --quiet --message "$title"
	push_pull_request
}

# Every update has one branch, the bot force pushes it onto the newest state of its base and of the dependencies until its
# pull request is merged. A pull request with a commit of someone else is left as it is, a closed one stays closed until
# the update changes
push_pull_request() {
	local tip pr=""
	if git fetch --quiet --no-tags --depth=1 origin "+refs/heads/$branch:refs/remotes/origin/$branch" 2> /dev/null; then
		tip="$(git rev-parse "origin/$branch")"
		pr="$(gh pr list --head "$branch" --base "$base" --state open --json url --jq '.[0].url // empty')"
		if same_update "$tip"; then
			ok "$branch has $title on the newest $base already${pr:+, $pr is open}"
			return
		fi
		if [ -n "$pr" ] && [ "$(gh pr view "$pr" --json commits --jq '.commits | length')" != 1 ]; then
			info "$pr has a commit of someone else, it is left as it is"
			return
		fi
		git push --quiet --force-with-lease="refs/heads/$branch:$tip" origin "$branch"
	else
		git push --quiet --set-upstream origin "$branch"
	fi
	if [ -n "$pr" ]; then
		gh pr edit "$pr" --title "$title" --body-file "$WORK_DIR/body.md" > /dev/null
		ok "$BOLD$pr$RESET has $title on the newest $base now"
	else
		pr="$(gh pr create --base "$base" --head "$branch" --title "$title" --label bot/upstream --body-file "$WORK_DIR/body.md")"
		ok "$BOLD$pr$RESET opens $title"
	fi
	close_superseded "$pr"
}

# The update includes the changes of every other open pull request of the bot, a closed pull request can restore its branch
close_superseded() {
	local open_pr
	for open_pr in $(gh pr list --label bot/upstream --base "$base" --json url --jq '.[].url'); do
		[ "$open_pr" = "$1" ] || gh pr close "$open_pr" --delete-branch --comment "Superseded by $1"
	done
}

# The date of the CHANGELOG.md heading changes every day, the update does not
same_update() {
	git diff --quiet "$1" HEAD -- . ':(exclude)CHANGELOG.md' \
		&& [ "$(git show "$1:CHANGELOG.md" | undated)" = "$(undated < CHANGELOG.md)" ]
}

undated() { sed -E 's/^(## \[v[^]]+\]) - [0-9]{4}-[0-9]{2}-[0-9]{2}$/\1/'; }

next_version() {
	local major minor patch
	IFS=. read -r major minor patch <<< "$1"
	case "$2" in
		patch) echo "$major.$minor.$((patch + 1))" ;;
		minor) echo "$major.$((minor + 1)).0" ;;
	esac
}

main
