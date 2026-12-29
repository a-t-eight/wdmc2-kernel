#!/bin/bash
# Exercise a private copy. No host device, credentials or network are exposed.
source /scripts/vm.sh
source /scripts/layout.sh
set -E
umask 077
image=/out/wdmc2-$1-usb.img.gz
mode=${RESET_MODE-diagnostic}
case "$mode" in diagnostic|operational) ;; *) exit 2 ;; esac
test "$(cat /out/reset-mode.txt)" = "$mode"
standby=${HDD_STANDBY-false}
case "$standby" in true|false) ;; *) exit 2 ;; esac
test "$(cat /out/hdd-standby.txt)" = "$standby"
before=$(sha256sum "$image")
ssh-keygen -q -t ed25519 -N '' -f testkey
fallback=${SSH_PASSWORD_AUTH-false}
case "$fallback" in
    true)
        # Disposable VM credentials only. Keep the password out of argv and logs.
        openssl rand -hex 24 > test-pass
        printf '#!/bin/sh\nexec cat test-pass\n' > askpass
        chmod 700 askpass
        ;;
    false) ;;
    *) exit 2 ;;
esac
provision() {
    if [[ $fallback == true ]]; then
        bash /scripts/provision.sh "$image" "$1" --root-password testkey.pub < test-pass
    else
        bash /scripts/provision.sh "$image" "$1" < testkey.pub
    fi
}
provision usb.img
# Use the exact ramdisk from the FAT partition with a second, VM-only initramfs.
mcopy -i "usb.img@@$((boot_start*1048576))" ::/boot/uRamdisk ramdisk
dumpimage -T ramdisk -p 0 -o usb.gz ramdisk >/dev/null
vm_initrd overlay xhci_pci sd_mod usb_storage virtio_net
# Only test copies receive the Debian VM kernel's module tree for autoloading
# after switch_root. The packaged WD modules stay in their own directory.
(
    cd /vm || exit 1
    find "usr/lib/modules/$vm_version" -type d -printf 'mkdir /%p\n'
    find "usr/lib/modules/$vm_version" -type f -printf 'write /vm/%p /%p\n'
) > vm-files
vm_drivers() {
    debugfs -w -f vm-files "$1" > driver.log 2>&1
    debugfs -R "stat /usr/lib/modules/$vm_version/modules.dep.bin" "$1" 2>/dev/null | grep '^Inode:' >/dev/null
    e2fsck -fn "$1" >/dev/null
}
read_root usb.img modify.ext4
vm_drivers modify.ext4
write_root modify.ext4 usb.img
cat usb.gz vm.cpio.gz > test.gz
ssh_args=(-p 2222 -o UserKnownHostsFile=known -o GlobalKnownHostsFile=/dev/null
    -o BatchMode=yes -o ConnectTimeout=4 -o IdentitiesOnly=yes -o LogLevel=ERROR
    -i testkey root@127.0.0.1)
start() {
    timeout 480 "${vm[@]}" -initrd test.gz \
        -netdev user,id=lan,restrict=on,hostfwd=tcp:127.0.0.1:2222-:22 -device virtio-net-device,netdev=lan \
        -device qemu-xhci -drive if=none,file=usb.img,format=raw,id=disk -device usb-storage,drive=disk \
        > console.log 2>&1 &
    pid=$!
}
stop_vm() {
    if [[ -n ${pid:-} ]]; then kill "$pid" 2>/dev/null || :; fi
}
trap stop_vm EXIT
trap 'test ! -f console.log || grep -Ei "WDMC2|failed|panic|not found|no such|insmod:|invalid|qemu-system-arm:|busybox" console.log | tail -20 || :' ERR
login() {
    for _ in $(seq 1 140); do
        kill -0 "$pid" || return 1
        if ssh -n -o "StrictHostKeyChecking=$1" "${ssh_args[@]}" true 2>/dev/null; then
            grep -Eq 'WDMC2 USB root /dev/sd[a-z]+2' console.log
            return 0
        fi
        sleep 2
    done
    return 1
}
check_boot() {
    if [[ $fallback == true ]]; then
        SSH_ASKPASS_REQUIRE=force SSH_ASKPASS="$PWD/askpass" ssh -n \
            -o StrictHostKeyChecking=yes -o BatchMode=no -o PubkeyAuthentication=no \
            -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 "${ssh_args[@]}" true
        echo "Independent SSH root password login passed"
    fi
    ssh -o StrictHostKeyChecking=yes "${ssh_args[@]}" "sh -se -- $fallback $standby" <<'GUEST'
timeout 90 systemctl is-system-running --wait >/dev/null || { systemctl --failed --no-pager; exit 1; }
test "$(dpkg --print-architecture)" = armhf
test -z "$(dpkg --audit)"
test -s /etc/machine-id
cmp /etc/machine-id /var/lib/dbus/machine-id
test "$(cat /sys/class/net/eth0/address)" = 02:00:00:00:00:51
test "$(findmnt -n -o FSTYPE /)" = ext4
test "$(findmnt -n -o FSTYPE /boot)" = vfat
findmnt -n -o OPTIONS /boot | grep -Eq '(^|,)ro(,|$)'
test -s /boot/boot/uRamdisk
hook=/usr/lib/systemd/system-shutdown/wdmc2-shutdown-led
test -x "$hook"
test -x /bin/sleep
sh -n "$hook"
"$hook" reboot
"$hook" kexec
echo 'Shutdown LED hook installed and reboot and kexec skipped'
standby=/usr/lib/systemd/system-shutdown/wdmc2-standby
unit=wdmc2-standby.service
if [ "$2" = true ]; then
    test -x "$standby"
    sh -n "$standby"
    systemctl is-enabled --quiet "$unit"
    # The ARM VM has no WD SATA controller. It must never arm.
    test "$(systemctl show "$unit" -p ConditionResult --value)" = no
    if "$standby" --check; then exit 1; fi
    "$standby" reboot
    "$standby" kexec
    "$standby" poweroff
    "$standby" halt
else
    test ! -e "$standby"
    test "$(systemctl show "$unit" -p LoadState --value)" = not-found
fi
test ! -e /run/wdmc2-standby
echo "No HDD spin-down request without WD hardware (enabled=$2)"
ip -4 addr show dev eth0 scope global | grep -q 'inet '
for unit in ssh sshd-keygen networking systemd-timesyncd nftables wdmc2-zram; do
    systemctl is-active --quiet "$unit.service" || { echo "$unit failed" >&2; exit 1; }
done
test "$(systemctl show sshd-keygen.service -p TimeoutStartUSec --value)" = "2min"
test "$(systemctl show sshd-keygen.service -p Result --value)" = success
if systemctl is-active --quiet ssh.socket; then exit 1; fi
/usr/sbin/sshd -t
for user in root nobody; do
    policy=$(/usr/sbin/sshd -T -C "user=$user,host=localhost,addr=127.0.0.1")
    if [ "$user" = root ] && [ "$1" = true ]; then
        echo "$policy" | grep -qx 'permitrootlogin yes'
        echo "$policy" | grep -qx 'passwordauthentication yes'
        echo "$policy" | grep -qx 'authenticationmethods publickey password'
        echo "$policy" | grep -qx 'permitemptypasswords no'
    else
        echo "$policy" | grep -qx 'authenticationmethods publickey'
        echo "$policy" | grep -qx 'passwordauthentication no'
    fi
    echo "$policy" | grep -qx 'kbdinteractiveauthentication no'
done
nft list table inet wdmc2 | grep -q 'policy drop'
test "$(awk 'NR>1 {print $1}' /proc/swaps)" = /dev/zram0
for t in rsa ecdsa ed25519; do test -s "/etc/ssh/ssh_host_${t}_key"; done
GUEST
    ssh -o StrictHostKeyChecking=yes "${ssh_args[@]}" "sh -se -- $mode $1" < /scripts/test-reset.sh
    ssh -o StrictHostKeyChecking=yes "${ssh_args[@]}" 'sha256sum /etc/machine-id /etc/ssh/ssh_host_*_key.pub' > "$1"
    ssh -o StrictHostKeyChecking=yes "${ssh_args[@]}" 'systemctl --no-block poweroff'
    wait "$pid"
    pid=
}
start
login accept-new
check_boot first
echo 'First boot, DHCP, SSH, firewall, zram and reset policy passed'
start
login yes
check_boot second
cmp first second
echo "Reboot with strict SSH host checking passed"
# Simulate a failed generator on a second fresh, provisioned copy. A test-only
# unit records that userspace came up and powers off before the retry.
provision retry.img
mv retry.img usb.img
read_root usb.img modify.ext4
vm_drivers modify.ext4
cat > fault.conf <<'EOF'
[Service]
# Record the forced failure here. Debian can already be retrying ssh.service
# by the time another unit queries the last result.
ExecStartPre=/bin/sh -ec 'touch /keygen-injected; exit 1'
EOF
cat > fault.service <<'EOF'
[Unit]
After=ssh.service sshd-keygen.service
[Service]
Type=oneshot
ExecStart=/usr/bin/touch /retry-checked
ExecStart=/usr/bin/systemctl --no-block poweroff
EOF
fault=/etc/systemd/system/sshd-keygen.service.d/test-failure.conf
check=/etc/systemd/system/multi-user.target.wants/test-failure.service
debugfs -w -R "write fault.conf $fault" modify.ext4 >/dev/null 2>&1
debugfs -w -R "write fault.service /etc/systemd/system/test-failure.service" modify.ext4 >/dev/null 2>&1
debugfs -w -R "symlink $check ../test-failure.service" modify.ext4 >/dev/null 2>&1
write_root modify.ext4 usb.img
start
wait "$pid"
pid=
read_root usb.img modify.ext4
# Check durable evidence after shutdown instead of sampling a transient unit state.
for marker in /keygen-injected /retry-checked; do
    debugfs -R "stat $marker" modify.ext4 > retry-state 2>/dev/null
    grep -q '^Inode:' retry-state || { echo "Missing $marker" >&2; exit 1; }
done
debugfs -R 'ls -p /etc/ssh' modify.ext4 > ssh-files 2>/dev/null
grep -q '/sshd_config/' ssh-files
if grep -q '/ssh_host_' ssh-files; then exit 1; fi
debugfs -R 'cat /etc/machine-id' modify.ext4 > retry-id 2>/dev/null
grep -Eq '^[a-f0-9]{32}$' retry-id
sha256sum retry-id | cut -d' ' -f1 > previous
echo "Forced key generation failure reached userspace without host keys"
for file in "$fault" "$check" /etc/systemd/system/test-failure.service /keygen-injected /retry-checked; do
    debugfs -w -R "rm $file" modify.ext4 >/dev/null 2>&1
done
write_root modify.ext4 usb.img
mv known first-known
start
login accept-new
check_boot recovered
test "$(head -1 recovered | cut -d' ' -f1)" = "$(cat previous)"
if awk 'NR==FNR {old[$2]=$1;next} old[$2]==$1 {same=1} END {exit !same}' first recovered; then
    echo "Fresh images shared a machine ID or SSH identity" >&2
    exit 1
fi
echo "Independent fresh identities and recovery after failed key generation passed"
# No USB present, even though the matching root and a misleading command line exist.
# The emulated internal disk is read-only.
timeout 140 "${vm[@]}" -initrd test.gz -nic none \
    -drive if=none,file=usb.img,format=raw,id=internal,readonly=on \
    -device virtio-blk-device,drive=internal > console.log 2>&1 &
pid=$!
for _ in $(seq 1 130); do
    if grep -q 'WDMC2 recovery: USB root missing' console.log; then break; fi
    sleep 1
done
stop_vm
wait "$pid" || :
pid=
grep -q 'WDMC2 recovery: USB root missing' console.log
if grep -q 'WDMC2 USB root' console.log; then exit 1; fi
echo "Matching non-USB root refused"
test "$before" = "$(sha256sum "$image")"
echo "ARM guest USB boot, DHCP, SSH key login and persistent identities passed"
