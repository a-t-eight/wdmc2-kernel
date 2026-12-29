#!/bin/bash
# Read the actual assembled partitions, independent of the filesystem staging tree.
set -euo pipefail
source /scripts/layout.sh
sfdisk --verify disk.img
sfdisk --json disk.img | python3 -c '
import json,sys
table=json.load(sys.stdin)["partitiontable"]
a,b=table["partitions"]
assert table["label"]=="dos" and table["sectorsize"]==512
assert (a["start"],a["size"],a["type"],a["bootable"])==(2048,409600,"c",True)
assert (b["start"],b["size"],b["type"])==(411648,3258368,"83")
'
dd if=disk.img of=check.fat bs=1M skip="$boot_start" count="$boot_size" conv=sparse status=none
read_root disk.img check.ext4
fsck.fat -n check.fat
e2fsck -fn check.ext4
cmp check.ext4 root.ext4
cmp check.fat boot.fat
mkdir boot-check unpack
for file in uImage uRamdisk; do
    mcopy -i check.fat "::/boot/$file" "boot-check/$file"
    debugfs -R "dump /boot/$file root-$file" check.ext4 2>/dev/null
    cmp "root-$file" "boot-check/$file"
    cmp "root/boot/$file" "boot-check/$file"
done
(cd boot-check; awk '$2=="uImage"' /kernel/payloads.sha256 | sha256sum -c -)
debugfs -R 'dump /etc/fstab checked.fstab' check.ext4 2>/dev/null
cmp root/etc/fstab checked.fstab
mkdir checked
debugfs -R 'rdump /usr/lib/modules checked' check.ext4 2>/dev/null
(cd checked/modules; test "$(ls)" = "$1"; sha256sum --quiet -c /kernel/modules.sha256)
# Resolve dependencies against the WD module tree extracted from the image.
mkdir -p checked/lib
mv checked/modules checked/lib/
for driver in zram nft_ct; do
    modprobe -d "$PWD/checked" -S "$1" --show-depends "$driver" > checked/dependencies
    grep -Eq "/${driver}[.]ko([[:space:]]|$)" checked/dependencies
    while read -r action module _; do
        if [ "$action" = insmod ]; then test -s "$module"; fi
    done < checked/dependencies
done
debugfs -R 'dump /etc/machine-id checked/id' check.ext4 2>/dev/null
test -f checked/id
test ! -s checked/id
debugfs -R 'stat /var/lib/dbus/machine-id' check.ext4 > checked/dbus 2>/dev/null
grep -q '"/etc/machine-id"' checked/dbus
debugfs -R 'ls -p /etc/ssh' check.ext4 > checked/ssh 2>/dev/null
grep -q '/sshd_config/' checked/ssh
if grep -q '/ssh_host_' checked/ssh; then exit 1; fi
debugfs -R 'cat /etc/shadow' check.ext4 2>/dev/null | grep -E '^root:[!*]+:' >/dev/null
debugfs -R 'stat /etc/ssh/sshd_config.d/10-wdmc2-root-password.conf' check.ext4 > checked/fallback 2>/dev/null
if [[ ${SSH_PASSWORD_AUTH-false} == true ]]; then
    debugfs -R 'cat /etc/ssh/sshd_config.d/10-wdmc2-root-password.conf' check.ext4 2>/dev/null | cmp - /scripts/root-password.conf
else
    test ! -s checked/fallback
fi
# Inspect the installed hook in the actual ext4 partition in both reset modes.
hook=/usr/lib/systemd/system-shutdown/wdmc2-shutdown-led
debugfs -R "stat $hook" check.ext4 > checked/shutdown-stat 2>/dev/null
grep -Eq 'Type: regular +Mode: +0755' checked/shutdown-stat
grep -Eq 'User: +0 +Group: +0( |$)' checked/shutdown-stat
debugfs -R "dump $hook checked/wdmc2-shutdown-led" check.ext4 2>/dev/null
cmp checked/wdmc2-shutdown-led /scripts/wdmc2-shutdown-led
sha256sum checked/wdmc2-shutdown-led
# Inspect the actual USB root, including the absence of all three paths by default.
standby=/usr/lib/systemd/system-shutdown/wdmc2-standby
service=/etc/systemd/system/wdmc2-standby.service
enabled=/etc/systemd/system/multi-user.target.wants/wdmc2-standby.service
case ${HDD_STANDBY-false} in
    false)
        for path in "$standby" "$service" "$enabled"; do
            debugfs -R "stat $path" check.ext4 > checked/standby-stat 2>/dev/null
            test ! -s checked/standby-stat
        done
        ;;
    true)
        for path in "$standby" "$service"; do
            file=${path##*/}
            perm=0755
            if [[ $path == "$service" ]]; then perm=0644; fi
            debugfs -R "stat $path" check.ext4 > checked/standby-stat 2>/dev/null
            grep -Eq "Type: regular +Mode: +$perm" checked/standby-stat
            grep -Eq 'User: +0 +Group: +0( |$)' checked/standby-stat
            debugfs -R "dump $path checked/$file" check.ext4 2>/dev/null
            cmp "checked/$file" "/scripts/$file"
        done
        debugfs -R "stat $enabled" check.ext4 > checked/standby-link 2>/dev/null
        grep -Fq '"../wdmc2-standby.service"' checked/standby-link
        sha256sum checked/wdmc2-standby checked/wdmc2-standby.service
        ;;
    *) exit 2 ;;
esac
echo "Verified USB layout for HDD spin-down on shutdown (enabled=${HDD_STANDBY-false})"
# Both modes start disarmed. Only operational images install the boot check.
debugfs -R 'cat /etc/systemd/logind.conf.d/90-wdmc2-reset.conf' check.ext4 2>/dev/null |
    grep -vE '^(#|$)' > checked/reset
printf '%s\n' '[Login]' 'HandleRebootKey=ignore' 'HandleRebootKeyLongPress=ignore' | cmp - checked/reset
helper=/usr/local/libexec/wdmc2-reset-arm
unit=/etc/systemd/system/wdmc2-reset-arm.service
link=/etc/systemd/system/multi-user.target.wants/wdmc2-reset-arm.service
case ${RESET_MODE-diagnostic} in
    diagnostic)
        for absent in "$helper" "$unit" "$link"; do
            debugfs -R "stat $absent" check.ext4 > checked/unwanted 2>/dev/null
            test ! -s checked/unwanted
        done
        ;;
    operational)
        for path in "$helper" "$unit"; do
            file=${path##*/}
            debugfs -R "dump $path checked/$file" check.ext4 2>/dev/null
            cmp "checked/$file" "/scripts/$file"
        done
        debugfs -R "stat $helper" check.ext4 > checked/helper-stat 2>/dev/null
        grep -Eq 'Type: regular +Mode: +0755' checked/helper-stat
        debugfs -R "stat $link" check.ext4 > checked/link-stat 2>/dev/null
        grep -Fq '"../wdmc2-reset-arm.service"' checked/link-stat
        sha256sum checked/wdmc2-reset-arm checked/wdmc2-reset-arm.service
        ;;
    *) exit 2 ;;
esac
echo "USB reset layout verified: ${RESET_MODE-diagnostic}"
for absent in /root/.ssh/authorized_keys /var/lib/systemd/random-seed; do
    debugfs -R "stat $absent" check.ext4 > checked/unwanted 2>/dev/null
    test ! -s checked/unwanted
done
uuid=$(blkid -p -s UUID -o value check.ext4)
grep -q "^UUID=$uuid / ext4 " checked.fstab
test "$(wc -l < checked.fstab)" -eq 2
dumpimage -T ramdisk -p 0 -o checked.gz boot-check/uRamdisk >/dev/null
cmp checked.gz init.cpio.gz
(cd unpack; gzip -dc ../checked.gz | cpio -id --quiet)
cmp unpack/init /scripts/init
test "$(cat unpack/root.uuid)" = "$uuid"
test -x unpack/init && test -c unpack/dev/console
cmp unpack/bin/busybox root/usr/bin/busybox
timeout 120 python3 -IBS /scripts/check-handoff.py "$1"
sha256sum packages.txt root/boot/uImage root/boot/uRamdisk /kernel/modules.sha256
echo "USB $1 filesystem, legacy headers, ramdisk and kernel checks passed"
