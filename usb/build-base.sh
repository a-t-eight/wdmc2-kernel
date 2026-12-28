#!/bin/bash
# Run the ARM package scripts in an isolated ARM machine, then export a clean tar.
source /scripts/vm.sh
trap 'tail -35 console.log 2>/dev/null | grep -Ei "failed|error|not found|panic|mount|insmod|: [0-9]+:|^I: |^E: |^W: |WDMC2" | tail -12 || true' ERR
mkdir root
tar -C root -xf /stage/foreign.tar
dpkg-deb -x root/var/cache/apt/archives/busybox-static_*.deb busybox
mkdir -p vm/bin
cp busybox/usr/bin/busybox vm/bin/
vm_initrd vm
grep -qx 'No-Support-for-Architecture-all: Packages' root/var/lib/apt/lists/*InRelease
cp /scripts/configure root/configure
cp /tweaks/rc.local root/etc/rc.local
mkdir -p root/etc/systemd/logind.conf.d
cp /tweaks/systemd/logind.conf.d/90-wdmc2-reset.conf root/etc/systemd/logind.conf.d/
printf '#!/bin/sh\nexit 101\n' > root/usr/sbin/policy-rc.d
chmod 755 root/usr/sbin/policy-rc.d
truncate -s 1500M build.ext4
mkfs.ext4 -q -F -d root build.ext4
truncate -s 1G export.tar
timeout 1800 "${vm[@]}" -initrd vm.cpio.gz -nic none \
    -drive if=none,file=build.ext4,format=raw,id=build -device virtio-blk-device,drive=build \
    -drive if=none,file=export.tar,format=raw,id=out -device virtio-blk-device,drive=out \
    > console.log 2>&1
grep -q 'WDMC2 export complete' console.log
tar -tf export.tar > inventory
grep -qx './etc/ssh/sshd_config' inventory
if grep -E '/(ssh_host_[^/]*|authorized_keys|random-seed|policy-rc.d)$|^\./configure$' inventory; then
    echo "Unexpected identity or build file in export" >&2
    exit 1
fi
gzip -1 -c export.tar > /stage/base.tar.gz
chown "$OWNER" /stage/base.tar.gz
echo "Clean armhf base exported with $vm_version"
