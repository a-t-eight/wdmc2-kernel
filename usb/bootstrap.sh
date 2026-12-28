#!/bin/bash
# Stage signed packages into a foreign ARM tree. No ARM code runs on the host.
set -euo pipefail
export LC_ALL=C
packages=bash-completion,busybox-static,ca-certificates,dbus,e2fsprogs,htop,ifupdown,iproute2,iputils-ping,isc-dhcp-client,kmod,nftables,openssh-server,procps,systemd-sysv,systemd-timesyncd,udev
debootstrap --arch=armhf --foreign --variant=minbase --components=main \
    --force-check-sig --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
    --include="$packages" trixie /work/root https://deb.debian.org/debian/
test -s root/debootstrap/debootstrap
tar -C root -cf /out/foreign.tar .
chown "$OWNER" /out/foreign.tar
