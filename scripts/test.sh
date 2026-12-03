#!/usr/bin/env bash
set -euo pipefail

OPTION="$*"
IMAGE="${1:-}"
FLAVOR="${FLAVOR:-default}"
CONTAINER=static-test
# https://hub.docker.com/_/golang/tags?name=1.27.4-alpine3.24
GO_IMAGE=golang:1.27.4-alpine3.24@sha256:70bd7ddea8b6cbe5d6943cde279d6b67feb10cc924fb9100d1d8757c1575b280
WORK_DIR="$(mktemp -d)"

BOLD=$'\033[1m' GREEN=$'\033[32m' RED=$'\033[31m' RESET=$'\033[0m'

heading() { printf '\n  %s%s%s\n' "$BOLD" "$*" "$RESET"; }
ok() { printf '  %s✔%s %s\n' "$GREEN" "$RESET" "$*"; }
die() {
	printf '  %s✖%s %s\n' "$RED" "$RESET" "$*" >&2
	exit 1
}

cd "$(dirname "$0")/.."
trap cleanup EXIT

main() {
	[[ "$OPTION" =~ ^[^-][^[:space:]]*$ ]] || die "'$OPTION' is not an option, expected an image"
	[[ "$FLAVOR" =~ ^(default|slim)$ ]] || die "FLAVOR is '$FLAVOR', expected default or slim"
	heading "Testing $IMAGE"
	read_platform
	read_files
	check_version
	check_files
	check_certificates
	check_users
	check_modes
	heading "Container"
	build_probe
	check_runtime
	heading "All tests passed for $IMAGE"
}

read_platform() {
	platform="$(docker image inspect -f '{{.Os}}/{{.Architecture}}{{with .Variant}}/{{.}}{{end}}' "$IMAGE" 2> /dev/null)" || die "$IMAGE is not a local image, build it first"
	platform="${platform%/v8}"
	ok "$IMAGE is built for $platform"
}

read_files() {
	docker create --platform "$platform" --name "$CONTAINER" "$IMAGE" /none > /dev/null
	docker export "$CONTAINER" > "$WORK_DIR/rootfs.tar"
	tar -tvf "$WORK_DIR/rootfs.tar" --numeric-owner | awk '{
		owner = ($2 ~ /\//) ? $2 : $3 "/" $4
		sub(/ -> .*/, "")
		sub(/ link to .*/, "")
		path = $NF; sub(/\/$/, "", path)
		print $1, owner, "/" path
	}' | grep -vE ' /(\.dockerenv|dev|proc|sys|etc/(hostname|hosts|resolv\.conf|mtab))(/|$)' > "$WORK_DIR/files.txt"
}

check_version() {
	local pinned version
	pinned="$(sed -nE 's|^ARG BASE_IMAGE=peakimages/alpine:([0-9.]+)-.*|\1|p' src/Dockerfile)"
	version="$(read_file /etc/os-release | sed -n 's/^VERSION_ID=//p')"
	[ "$version" = "$pinned" ] || die "/etc/os-release names Alpine $version, src/Dockerfile builds on Alpine $pinned"
	ok "/etc/os-release names Alpine $version, the version of the peakimages/alpine image src/Dockerfile builds on"
}

check_files() {
	local expected found
	expected="/etc/group /etc/os-release /etc/passwd /etc/protocols /etc/services /etc/ssl/certs/ca-certificates.crt /lib/apk/db/installed"
	[ "$FLAVOR" = slim ] || expected="$expected /etc/mime.types /usr/share/zoneinfo"
	found="$(awk '$1 ~ /^[-h]/ { print $3 }' "$WORK_DIR/files.txt" | sed -E 's|^/usr/share/zoneinfo/.*|/usr/share/zoneinfo|' | sort -u | paste -sd ' ' -)"
	[ "$found" = "$(tr ' ' '\n' <<< "$expected" | sort | paste -sd ' ' -)" ] || die "the $FLAVOR flavor holds $found, expected $expected"
	found="$(awk '$1 ~ /^[lcbp]/ || ($1 ~ /^[-h]/ && $1 ~ /x/)' "$WORK_DIR/files.txt")"
	[ -z "$found" ] || die "the $FLAVOR flavor holds symbolic links, devices or executables: $(head -n 3 <<< "$found" | paste -sd ';' -)"
	ok "the $FLAVOR flavor holds ${expected// /, }, no symbolic link and no executable"
}

check_certificates() {
	local count
	count="$(read_file /etc/ssl/certs/ca-certificates.crt | grep -c 'BEGIN CERTIFICATE')"
	[ "$count" -gt 100 ] || die "the CA bundle holds $count certificates, expected more than 100"
	ok "the CA bundle holds $count certificates"
}

check_users() {
	local home
	grep -qE '^nonroot:x:65532:65532:[^:]*:/home/nonroot:' <(read_file /etc/passwd) || die "/etc/passwd has no nonroot user 65532 with the home /home/nonroot"
	grep -qxF 'nonroot:x:65532:' <(read_file /etc/group) || die "/etc/group has no nonroot group 65532"
	home="$(awk '$3 == "/home/nonroot" { print $1, $2 }' "$WORK_DIR/files.txt")"
	[ "$home" = "drwxr-xr-x 65532/65532" ] || die "/home/nonroot is '$home', expected drwxr-xr-x 65532/65532"
	ok "nonroot 65532:65532 owns its home /home/nonroot with mode 755"
}

check_modes() {
	local found
	found="$(awk '$1 !~ /^l/ && (substr($1, 6, 1) == "w" || substr($1, 9, 1) == "w" || $2 !~ /^0\//) && !($3 == "/tmp" && $1 == "drwxrwxrwt") && !($3 == "/home/nonroot")' "$WORK_DIR/files.txt")"
	[ -z "$found" ] || die "files a user other than root owns or can write: $(head -n 3 <<< "$found" | paste -sd ';' -)"
	found="$(awk '$1 ~ /[sS]/' "$WORK_DIR/files.txt")"
	[ -z "$found" ] || die "files with setuid or setgid: $(head -n 3 <<< "$found" | paste -sd ';' -)"
	ok "only /tmp (1777) and /home/nonroot (65532) are writable for users other than root, nothing is setuid or setgid"
}

build_probe() {
	local goarch goarm=""
	case "$platform" in
		linux/arm/v7) goarch=arm goarm=7 ;;
		linux/arm/v6) goarch=arm goarm=6 ;;
		linux/*) goarch="${platform#linux/}" ;;
	esac
	write_probe
	docker image inspect "$GO_IMAGE" > /dev/null 2>&1 || docker pull --quiet "$GO_IMAGE" > /dev/null || die "could not pull $GO_IMAGE"
	docker run --rm -v "$WORK_DIR/probe:/src" -w /src -e CGO_ENABLED=0 -e GOOS=linux -e GOARCH="$goarch" -e GOARM="$goarm" "$GO_IMAGE" \
		sh -c 'go mod init probe > /dev/null 2>&1 && go build -trimpath -ldflags "-s -w" -o probe .' || die "could not build the probe for $platform"
	printf 'FROM %s\nCOPY --chmod=0555 probe /probe\nENTRYPOINT ["/probe"]\n' "$IMAGE" > "$WORK_DIR/probe/Dockerfile"
	docker buildx build --quiet --load --platform "$platform" --tag "$CONTAINER-probe" "$WORK_DIR/probe" > /dev/null || die "could not build the probe image on $IMAGE"
	ok "a static Go program built for $platform runs on the $FLAVOR flavor as the probe"
}

check_runtime() {
	local expected found
	expected=$'user nonroot /home/nonroot\nwrite /tmp ok\nwrite /home/nonroot ok\nwrite /etc denied\nhosts 192.0.2.1\nport 5432\nhttps ok'
	if [ "$FLAVOR" = slim ]; then
		expected+=$'\ntime unknown\nmime none'
	else
		expected+=$'\ntime 13:00 CET\nmime application/vnd.oasis.opendocument.text'
	fi
	found="$(docker run --rm --platform "$platform" --add-host example.com:192.0.2.1 "$CONTAINER-probe")"
	[ "$found" = "$expected" ] || die "the probe reports ${found//$'\n'/;}, expected ${expected//$'\n'/;}"
	ok "the probe runs as nonroot, writes /tmp and its home but not /etc and reaches dl-cdn.alpinelinux.org over HTTPS"
	ok "example.com resolves from /etc/hosts before DNS without /etc/nsswitch.conf, postgresql is port 5432 from /etc/services"
	if [ "$FLAVOR" = slim ]; then
		ok "Europe/Zurich is unknown and .odt has no MIME type, the slim flavor holds no time zone data and no mime.types"
	else
		ok "noon UTC in Europe/Zurich is 13:00 CET and .odt is application/vnd.oasis.opendocument.text"
	fi
}

write_probe() {
	mkdir -p "$WORK_DIR/probe"
	cat > "$WORK_DIR/probe/main.go" <<- 'EOF'
		package main

		import (
			"fmt"
			"mime"
			"net"
			"net/http"
			"os"
			"os/user"
			"time"
		)

		func main() {
			if u, err := user.Current(); err == nil {
				fmt.Println("user", u.Username, u.HomeDir)
			} else {
				fmt.Println("user unknown")
			}
			for _, dir := range []string{"/tmp", "/home/nonroot", "/etc"} {
				if os.WriteFile(dir+"/probe", nil, 0o600) == nil {
					fmt.Println("write", dir, "ok")
				} else {
					fmt.Println("write", dir, "denied")
				}
			}
			if addresses, err := net.LookupHost("example.com"); err == nil {
				fmt.Println("hosts", addresses[0])
			} else {
				fmt.Println("hosts failed")
			}
			if port, err := net.LookupPort("tcp", "postgresql"); err == nil {
				fmt.Println("port", port)
			} else {
				fmt.Println("port unknown")
			}
			if response, err := http.Get("https://dl-cdn.alpinelinux.org/alpine/"); err == nil {
				response.Body.Close()
				fmt.Println("https ok")
			} else {
				fmt.Println("https failed")
			}
			if location, err := time.LoadLocation("Europe/Zurich"); err == nil {
				fmt.Println("time", time.Date(2026, 11, 8, 12, 0, 0, 0, time.UTC).In(location).Format("15:04 MST"))
			} else {
				fmt.Println("time unknown")
			}
			if kind := mime.TypeByExtension(".odt"); kind != "" {
				fmt.Println("mime", kind)
			} else {
				fmt.Println("mime none")
			}
		}
	EOF
}

read_file() {
	tar -xOf "$WORK_DIR/rootfs.tar" "${1#/}"
}

cleanup() {
	docker rm -f "$CONTAINER" > /dev/null 2>&1 || true
	docker image rm -f "$CONTAINER-probe" > /dev/null 2>&1 || true
	rm -rf "$WORK_DIR"
}

main
