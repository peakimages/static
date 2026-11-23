#!/usr/bin/env bash
set -euo pipefail

OPTION="$*"
MIRROR=https://dl-cdn.alpinelinux.org/alpine
PLATFORMS="linux/amd64=x86_64,linux/arm64=aarch64"
SIGNING_KEY=0482D84022F52DF1C4E7CD43293ACD0907D9495A
BODY_FILE="${BODY_FILE:-/dev/null}"
PULL_REQUEST_FILE="${PULL_REQUEST_FILE:-/dev/null}"
VERSION_FILE=release.json
CHANGE_DIRECTORY=.changes
WORK_DIR="$(mktemp -d)"

BOLD=$'\033[1m' BLUE=$'\033[34m' GREEN=$'\033[32m' YELLOW=$'\033[33m' RED=$'\033[31m' RESET=$'\033[0m'

info() { printf '  %sℹ%s %s\n' "$BLUE" "$RESET" "$*"; }
ok() { printf '  %s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
warn() { printf '  %s⚠%s %s\n' "$YELLOW" "$RESET" "$*"; }
die() {
	printf '  %s✖%s %s\n' "$RED" "$RESET" "$*" >&2
	exit 1
}

cd "$(dirname "$0")/.."
trap 'rm -rf "$WORK_DIR"' EXIT

main() {
	[ -z "$OPTION" ] || die "'$OPTION' is not an option, expected none"
	command -v docker > /dev/null || die "docker is not installed, src/verify.sh checks the signatures in the alpine image BASE_IMAGE pins"
	read_newest_release
	compare_with_pinned
	# TODO: move the package bumps out of the upstream check into a check of their own
	read_package_index
	compare_packages
	check_unreleased
	download_minirootfs
	write_upstream_json
	verify_minirootfs
	update_dockerfile
	link_release_notes
	write_notes
	write_pull_request
	update_version
	update_changelog
}

read_newest_release() {
	local eol
	fetch "$WORK_DIR/releases.json" https://alpinelinux.org/releases.json
	read -r branch new_version eol < <(jq -r '
		[.release_branches[] | select(.rel_branch | test("^v[0-9]+\\.[0-9]+$"))]
		| sort_by(.rel_branch | ltrimstr("v") | split(".") | map(tonumber)) | last // empty
		| [.rel_branch, ([.releases[].version | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))] | sort_by(split(".") | map(tonumber)) | last), .eol_date] | join(" ")' \
		"$WORK_DIR/releases.json")
	[ -n "${new_version:-}" ] || die "alpinelinux.org/releases.json lists no Alpine release"
	releases="$(jq -r '.release_branches[].releases[]?.version | select(test("^[0-9]+\\.[0-9]+\\.[0-9]+$"))' "$WORK_DIR/releases.json")"
	[[ "$eol" > "$(date -u +%F)" ]] || warn "Alpine $branch reached its end of life on $eol, it gets no more security updates"
}

compare_with_pinned() {
	current_version="$(jq -r '.alpine.latest.version' src/upstream.json)"
	bump="patch"
	[ "${new_version%.*}" = "${current_version%.*}" ] || bump="minor"
	if [ "$new_version" = "$current_version" ]; then
		alpine_changed=false update="the new packages of Alpine $new_version"
		ok "Alpine $BOLD$current_version$RESET is pinned and the newest release on alpinelinux.org"
	else
		alpine_changed=true update="Alpine $new_version"
		info "alpinelinux.org lists Alpine $BOLD$new_version$RESET, $current_version is pinned"
	fi
}

read_package_index() {
	local entry arch
	for entry in ${PLATFORMS//,/ }; do
		arch="${entry#*=}"
		fetch "$WORK_DIR/$arch-APKINDEX.tar.gz" "$MIRROR/$branch/main/$arch/APKINDEX.tar.gz"
		tar -xzOf "$WORK_DIR/$arch-APKINDEX.tar.gz" APKINDEX | awk -F : '/^P:/ { name = substr($0, 3) } /^V:/ { print name, substr($0, 3) }' > "$WORK_DIR/$arch-index.txt"
	done
}

compare_packages() {
	local name package old amd64 arm64
	: > "$WORK_DIR/packages.txt"
	while read -r name package old; do
		amd64="$(awk -v name="$package" '$1 == name { print $2 }' "$WORK_DIR/x86_64-index.txt")"
		arm64="$(awk -v name="$package" '$1 == name { print $2 }' "$WORK_DIR/aarch64-index.txt")"
		[ -n "$amd64" ] || die "$package is not in $branch/main, src/Dockerfile installs it in the build stage"
		if [ "$amd64" != "$arm64" ]; then
			warn "$package is $amd64 for x86_64 and ${arm64:-missing} for aarch64 in $branch/main, $name stays $old"
		elif [ "$amd64" != "$old" ]; then
			info "$branch/main has $package $BOLD$amd64$RESET, $old is pinned"
			echo "$name $package $old $amd64" >> "$WORK_DIR/packages.txt"
		fi
	done < <(awk -F / '/^# https:\/\/pkgs\.alpinelinux\.org\/package\// { package = $8; next } package && /^ARG / { split(substr($0, 5), arg, "="); print arg[1], package, arg[2]; package = "" }' src/Dockerfile)
	[ -s "$WORK_DIR/packages.txt" ] || ok "src/Dockerfile installs the newest packages of $branch/main"
	if [ "$alpine_changed" = false ] && [ ! -s "$WORK_DIR/packages.txt" ]; then
		exit 0
	fi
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

download_minirootfs() {
	local entry platform arch file suffix
	[ "$alpine_changed" = true ] || return 0
	: > "$WORK_DIR/platforms.jsonl"
	for entry in ${PLATFORMS//,/ }; do
		platform="${entry%=*}" arch="${entry#*=}" file="alpine-minirootfs-$new_version-$arch.tar.gz"
		for suffix in "" .sha256 .asc; do
			fetch "$WORK_DIR/$file$suffix" "$MIRROR/$branch/releases/$arch/$file$suffix"
		done
		(cd "$WORK_DIR" && sha256sum -c "$file.sha256" > /dev/null) || die "$file has another SHA-256 than $file.sha256 lists"
		jq -nc --arg platform "$platform" --arg arch "$arch" --arg url "$MIRROR/$branch/releases/$arch/$file" \
			--argjson size "$(wc -c < "$WORK_DIR/$file" | tr -d ' ')" --arg sha256 "$(cut -d ' ' -f 1 "$WORK_DIR/$file.sha256")" \
			'{$platform, $arch, $url, $size, $sha256}' >> "$WORK_DIR/platforms.jsonl"
	done
	ok "downloaded the minirootfs of Alpine $new_version for the build platforms, the SHA-256 matches the .sha256 file of Alpine"
}

write_upstream_json() {
	[ "$alpine_changed" = true ] || return 0
	jq --tab --slurpfile platforms "$WORK_DIR/platforms.jsonl" --arg version "$new_version" --arg signing_key "$SIGNING_KEY" \
		'.alpine.latest = {$version, $signing_key, platforms: ($platforms | map({(.platform): del(.platform)}) | add)}' src/upstream.json > "$WORK_DIR/upstream.json"
	cp "$WORK_DIR/upstream.json" src/upstream.json
	ok "src/upstream.json pins $BOLD$new_version$RESET with the URL, size and SHA-256 of the minirootfs of the build platforms"
}

verify_minirootfs() {
	local platforms
	[ "$alpine_changed" = true ] || return 0
	cp src/verify.sh src/alpine.asc "$WORK_DIR"
	jq '.alpine.latest' src/upstream.json > "$WORK_DIR/alpine.json"
	read -ra platforms <<< "$(jq -r '.platforms | keys | join(" ")' "$WORK_DIR/alpine.json")"
	docker run --rm -v "$WORK_DIR:/src" "$(sed -n 's/^ARG BASE_IMAGE=//p' src/Dockerfile)" \
		sh -c 'apk add --no-cache gpgv jq > /dev/null && for platform; do sh /src/verify.sh alpine.json "$platform" && rm -rf /minirootfs || exit 1; done' sh "${platforms[@]}" > /dev/null \
		|| die "src/verify.sh rejects the minirootfs of Alpine $new_version"
	ok "src/verify.sh accepts the downloads against the new pin and the signature of $SIGNING_KEY"
}

update_dockerfile() {
	local name new
	sed -E -e "s|^ARG ALPINE_VERSION=.*|ARG ALPINE_VERSION=$new_version|" \
		-e "s|pkgs\.alpinelinux\.org/package/v[0-9.]+/|pkgs.alpinelinux.org/package/$branch/|" src/Dockerfile > "$WORK_DIR/Dockerfile"
	while read -r name _ _ new; do
		sed -E "s|^ARG $name=.*|ARG $name=$new|" "$WORK_DIR/Dockerfile" > "$WORK_DIR/Dockerfile.new"
		mv "$WORK_DIR/Dockerfile.new" "$WORK_DIR/Dockerfile"
	done < "$WORK_DIR/packages.txt"
	cp "$WORK_DIR/Dockerfile" src/Dockerfile
	ok "src/Dockerfile sets ALPINE_VERSION $BOLD$new_version$RESET and the newest packages of $branch/main"
}

link_release_notes() {
	local skipped release
	[ "$alpine_changed" = true ] || return 0
	skipped="$(printf '%s\n' "$releases" "$current_version" "$new_version" | sort -Vu | awk -v from="$current_version" -v to="$new_version" '$0 == to { done = 1 } on && !done; $0 == from { on = 1 }')"
	if [ -z "$skipped" ]; then
		notes="its [release notes]($(notes_url "$new_version"))"
		return
	fi
	notes="the release notes of "
	for release in $skipped; do
		notes+="[v$release]($(notes_url "$release")), "
	done
	notes="${notes%, } and [v$new_version]($(notes_url "$new_version"))"
}

write_notes() {
	local package old new url
	printf '### Changed\n\n' > "$WORK_DIR/notes.md"
	printf '## Changes\n\n' > "$BODY_FILE"
	if [ "$alpine_changed" = true ]; then
		printf -- '- Alpine from v%s to v%s, see %s\n' "$current_version" "$new_version" "$notes" >> "$WORK_DIR/notes.md"
		printf -- '- Bump Alpine version from v%s to v%s, see %s\n' "$current_version" "$new_version" "$notes" >> "$BODY_FILE"
	fi
	while read -r _ package old new; do
		url="https://pkgs.alpinelinux.org/package/$branch/main/x86_64/$package"
		printf -- '- %s from %s to %s, see its [package](%s)\n' "$package" "$old" "$new" "$url" >> "$WORK_DIR/notes.md"
		printf -- '- Bump %s version from %s to %s, see its [package](%s)\n' "$package" "$old" "$new" "$url" >> "$BODY_FILE"
	done < "$WORK_DIR/packages.txt"
}

write_pull_request() {
	if [ "$alpine_changed" = true ]; then
		printf 'feat(release): bump Alpine version to v%s\nfeat/alpine-v%s\n' "$new_version" "$new_version" > "$PULL_REQUEST_FILE"
	else
		printf 'feat(release): bump the packages of Alpine v%s\nfeat/alpine-v%s-packages-%s\n' "$new_version" "$new_version" "$(sha256sum src/Dockerfile | cut -c 1-8)" > "$PULL_REQUEST_FILE"
	fi
}

update_version() {
	[ -n "$new_image_version" ] || return 0
	[ "$new_image_version" != "$image_version" ] || return 0
	jq --tab --arg version "$new_image_version" '.stable.image = $version' "$VERSION_FILE" > "$WORK_DIR/release.json"
	cp "$WORK_DIR/release.json" "$VERSION_FILE"
	printf -- '- Bump image version from v%s to v%s, the merge publishes it\n' "$image_version" "$new_image_version" >> "$BODY_FILE"
	ok "$VERSION_FILE sets the stable version $image_version → $BOLD$new_image_version$RESET"
}

update_changelog() {
	local tag tags=""
	[ -n "$new_image_version" ] || return 0
	: > "$WORK_DIR/sections.md"
	for tag in $(release_tags); do
		{
			printf '## [%s] - %s\n\n' "$tag" "$(date +%Y-%m-%d)"
			cat "$WORK_DIR/notes.md"
			echo
		} >> "$WORK_DIR/sections.md"
		tags+="${tags:+, }## [$tag]"
	done
	awk -v sections="$WORK_DIR/sections.md" '
		/^## \[v/ && !added {
			while ((getline line < sections) > 0) print line
			added = 1
		}
		1
	' CHANGELOG.md > "$WORK_DIR/CHANGELOG.md"
	cp "$WORK_DIR/CHANGELOG.md" CHANGELOG.md
	ok "CHANGELOG.md lists $update under $BOLD$tags$RESET"
}

next_version() {
	local major minor patch
	IFS=. read -r major minor patch <<< "$1"
	case "$2" in
		none) echo "$1" ;;
		patch) echo "$major.$minor.$((patch + 1))" ;;
		minor) echo "$major.$((minor + 1)).0" ;;
	esac
}

release_tags() {
	echo "v$new_image_version"
}

notes_url() {
	jq -r --arg version "$1" '[.release_branches[].releases[]? | select(.version == $version) | .notes // empty] | first // ""
		| "https://alpinelinux.org/" + if . == "" then "releases/" else (rtrimstr(".md") | ascii_downcase) + "/" end' "$WORK_DIR/releases.json"
}

fetch() {
	curl --proto '=https' --tlsv1.2 -sSf --retry 3 -o "$1" "$2" || die "could not download $2"
}

main
