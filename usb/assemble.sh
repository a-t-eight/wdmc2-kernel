#!/bin/bash
# Build regular files only. /kernel is the verified result of tests/build-kernel.sh.
set -euo pipefail
source /scripts/layout.sh
export LC_ALL=C TZ=UTC
version=${1:?missing kernel release}
case "$version" in 6.12.123|7.3.11) ;; *) exit 2 ;; esac
boot=/kernel/boot-$version.tar.gz
modules=/kernel/modules-$version.tar.gz
mkdir root
tar -C root --xattrs --xattrs-include='*' -xzf /stage/base.tar.gz
# The generic image always keeps root locked. Provision credentials on a private copy.
case ${SSH_PASSWORD_AUTH-false} in
    false) ;;
    true) install -m644 /scripts/root-password.conf root/etc/ssh/sshd_config.d/10-wdmc2-root-password.conf ;;
    *) exit 2 ;;
esac
install -Dm755 /scripts/wdmc2-shutdown-led root/usr/lib/systemd/system-shutdown/wdmc2-shutdown-led
case ${HDD_STANDBY-false} in
    false) ;;
    true)
        install -Dm755 /scripts/wdmc2-standby root/usr/lib/systemd/system-shutdown/wdmc2-standby
        install -m644 /scripts/wdmc2-standby.service root/etc/systemd/system/
        ln -s ../wdmc2-standby.service root/etc/systemd/system/multi-user.target.wants/wdmc2-standby.service
        ;;
    *) echo "Invalid HDD_STANDBY" >&2; exit 2 ;;
esac
mode=${RESET_MODE-diagnostic}
case "$mode" in
    diagnostic) ;;
    operational)
        install -Dm755 /scripts/wdmc2-reset-arm root/usr/local/libexec/wdmc2-reset-arm
        install -m644 /scripts/wdmc2-reset-arm.service root/etc/systemd/system/
        ln -s ../wdmc2-reset-arm.service root/etc/systemd/system/multi-user.target.wants/wdmc2-reset-arm.service
        ;;
    *) echo "Invalid RESET_MODE" >&2; exit 2 ;;
esac
mkdir -p root/usr/lib/modules root/boot
tar -C root/usr/lib/modules -xzf "$modules"
tar -C root -xzf "$boot" boot/uImage
(cd root/usr/lib/modules && sha256sum -c --quiet /kernel/modules.sha256)
test -s "root/usr/lib/modules/$version/modules.dep"
test "$(ls root/usr/lib/modules)" = "$version"
sha256sum root/boot/uImage | cut -d' ' -f1 > kernel.hash
uuid=$(python3 -c 'import uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "wdmc2-usb:"+open("kernel.hash").read().strip()))')
diskid=$(cut -c1-8 kernel.hash)
printf 'UUID=%s / ext4 defaults,noatime,errors=remount-ro 0 1\nPARTUUID=%s-01 /boot vfat ro,nofail,umask=0077,x-systemd.device-timeout=60s 0 0\n' "$uuid" "$diskid" > root/etc/fstab
# Fixed file metadata makes the generated ramdisk comparable between builders.
mkdir -p ram/{bin,dev,sys,proc,newroot}
mknod -m 600 ram/dev/console c 5 1
install -m755 root/usr/bin/busybox ram/bin/
install -m755 /scripts/init ram/init
printf '%s\n' "$uuid" > ram/root.uuid
export SOURCE_DATE_EPOCH=1798019153
(
    cd ram
    find . -exec touch -d "@$SOURCE_DATE_EPOCH" {} +
    find . -print0 | sort -z | cpio --null --quiet --reproducible -o -H newc | gzip -n -9
) > init.cpio.gz
mkimage -A arm -O linux -T ramdisk -C gzip -a 0x00e00000 -e 0 \
    -n 'WDMC2 USB' -d init.cpio.gz root/boot/uRamdisk >/dev/null
test ! -e root/root/.ssh/authorized_keys
test -f root/etc/machine-id
test ! -s root/etc/machine-id
test "$(readlink root/var/lib/dbus/machine-id)" = /etc/machine-id
test ! -e root/var/lib/systemd/random-seed
test -z "$(find root \( -name 'ssh_host_*' -o -name authorized_keys \) -print -quit)"
dpkg-query --admindir="$PWD/root/var/lib/dpkg" -W -f='${Package} ${Version}\n' > packages.txt
grep '^openssh-server ' packages.txt
grep '^systemd ' packages.txt
truncate -s "${root_size}M" root.ext4
mkfs.ext4 -q -F -m 1 -L WDROOT -U "$uuid" -d root root.ext4
truncate -s "${boot_size}M" boot.fat
mkfs.fat -F 32 -h "$((boot_start * 2048))" -n WDBOOT -i "$diskid" boot.fat >/dev/null
mmd -i boot.fat ::/boot
mcopy -i boot.fat root/boot/uImage root/boot/uRamdisk ::/boot/
truncate -s "${image_size}M" disk.img
sfdisk --no-reread --no-tell-kernel disk.img >/dev/null <<EOF
label: dos
label-id: 0x$diskid
unit: sectors

start=$((boot_start*2048)),size=$((boot_size*2048)),type=c,bootable
start=$((root_start*2048)),size=$((root_size*2048)),type=83
EOF
dd if=boot.fat of=disk.img bs=1M seek="$boot_start" conv=notrunc,sparse status=none
dd if=root.ext4 of=disk.img bs=1M seek="$root_start" conv=notrunc,sparse status=none
bash /scripts/check-image.sh "$version"
gzip -n -1 -c disk.img > "/out/wdmc2-$version-usb.img.gz"
cp packages.txt /out/
printf '%s\n' "$mode" > /out/reset-mode.txt
printf '%s\n' "${HDD_STANDBY-false}" > /out/hdd-standby.txt
chown "$OWNER" /out/hdd-standby.txt "/out/wdmc2-$version-usb.img.gz" /out/packages.txt /out/reset-mode.txt
(cd /out; sha256sum "wdmc2-$version-usb.img.gz")
