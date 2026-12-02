#!/bin/sh
set -eu

SOURCE_DIR=/minirootfs
SLIM_FILES="/etc/protocols,/etc/services,/etc/ssl/certs/ca-certificates.crt"
DEFAULT_FILES="$SLIM_FILES,/etc/mime.types,/usr/share/zoneinfo"

die() {
	echo "rootfs: $*" >&2
	exit 1
}

main() {
	select_files
	install_files
	create_users
	create_directories
	echo "rootfs: the ${FLAVOR:-default} flavor of static from Alpine $ALPINE_VERSION is assembled"
}

select_files() {
	case "${FLAVOR:-}" in
		"") files="$DEFAULT_FILES" ;;
		slim) files="$SLIM_FILES" ;;
		*) die "FLAVOR is '$FLAVOR', expected slim or none" ;;
	esac
}

install_files() {
	for path in $(echo "$files" | tr ',' ' '); do
		[ -e "$SOURCE_DIR$path" ] || die "$path is missing from $SOURCE_DIR"
		install -d "/rootfs${path%/*}"
		cp -a "$SOURCE_DIR$path" "/rootfs$path"
	done
	[ -s /rootfs/etc/ssl/certs/ca-certificates.crt ] || die "the CA bundle is empty"
	chmod -R go-w /rootfs
}

create_users() {
	printf '%s:/sbin/nologin\n' root:x:0:0:root:/root nobody:x:65534:65534:nobody:/ nonroot:x:65532:65532:nonroot:/home/nonroot > /rootfs/etc/passwd
	printf '%s:\n' root:x:0 nobody:x:65534 nonroot:x:65532 > /rootfs/etc/group
}

create_directories() {
	install -d -m 0755 -o 65532 -g 65532 /rootfs/home/nonroot
	install -d -m 1777 /rootfs/tmp
}

main
