#!/bin/sh
# Resolve package metadata only. No chroot, binfmt registration or rootfs.
set -eu
export LC_ALL=C
test "$(id -u)" != 0
cd "$(mktemp -d /build/check.XXXXXXXX)"
keyring=/usr/share/keyrings/debian-archive-keyring.gpg
test -s "$keyring"
debootstrap --force-check-sig --keyring="$keyring" --arch=armhf \
    --variant=minbase --print-debs trixie "$PWD/target" https://deb.debian.org/debian/ \
    > resolution.log 2>&1 || { cat resolution.log; exit 1; }
grep 'Valid Release signature' resolution.log
grep -w 'base-files' resolution.log
grep -w 'debian-archive-keyring' resolution.log
