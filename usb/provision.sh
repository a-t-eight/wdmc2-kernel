#!/bin/bash
# Read a public key on stdin, or use --root-password PUBLIC_KEY_FILE and
# read the password privately from the terminal (one line on stdin in tests).
set +x
set -euo pipefail
umask 077
source /scripts/layout.sh
src=${1:?supply the generic .img.gz}
dest=${2:?supply a new .img path}
test -f "$src"
[[ "$dest" == *.img && ! -e "$dest" && ! -L "$dest" ]]
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
case $# in
    2) key_input=/dev/stdin ;;
    4) [[ $3 == --root-password && -f $4 ]] || exit 2
       key_input=$4 ;;
    *) exit 2 ;;
esac
# Disallow options, multiline input, empty files and private key material.
awk 'NR != 1 || $1 !~ /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$/ || NF < 2 {exit 1}
     {print $1, $2} END {if (NR != 1) exit 1}' < "$key_input" > "$tmp/key"
ssh-keygen -l -f "$tmp/key" >/dev/null
gzip -dc "$src" > "$tmp/usb.img"
test "$(stat -c %s "$tmp/usb.img")" = "$((image_size*1048576))"
read_root "$tmp/usb.img" "$tmp/root"
policy=/etc/ssh/sshd_config.d/10-wdmc2-root-password.conf
debugfs -R "stat $policy" "$tmp/root" > "$tmp/policy" 2>/dev/null
if [[ $# == 4 ]]; then
    if ! debugfs -R "cat $policy" "$tmp/root" 2>/dev/null | cmp -s - /scripts/root-password.conf; then
        echo "This image does not allow root password fallback" >&2
        exit 1
    fi
    if [[ -t 0 ]]; then
        IFS= read -rs -p 'New root password: ' pass
        printf '\n' >&2
        IFS= read -rs -p 'Confirm root password: ' confirm
        printf '\n' >&2
        [[ $pass == "$confirm" ]] || { echo "Passwords differ" >&2; exit 1; }
        unset confirm
    else
        IFS= read -r pass
        if IFS= read -r extra || [[ -n $extra ]]; then exit 1; fi
    fi
    [[ -n $pass && $pass != *$'\r'* ]] || { echo "Invalid password" >&2; exit 1; }
    # Use the builder's shadow tools on a private copy of just these two files.
    mkdir "$tmp/etc"
    for file in passwd shadow; do
        debugfs -R "dump /etc/$file $tmp/etc/$file" "$tmp/root" >/dev/null 2>&1
    done
    grep -Eq '^root:[!*]+:' "$tmp/etc/shadow"
    printf 'root:%s\n' "$pass" | chpasswd -P "$tmp" -c YESCRYPT 2>/dev/null || {
        echo "Cannot set the local root password" >&2
        exit 1
    }
    unset pass
    grep -q '^root:[$]y[$]' "$tmp/etc/shadow"
    # Restore Debian's root:shadow ownership and permissions after replacement.
    chmod 0640 "$tmp/etc/shadow"
    debugfs -R 'stat /etc/shadow' "$tmp/root" > "$tmp/meta" 2>/dev/null
    shadow_gid=$(awk '/^User:/ {print $4}' "$tmp/meta")
    [[ $shadow_gid =~ ^[0-9]+$ ]]
    debugfs -w -R 'rm /etc/shadow' "$tmp/root" >/dev/null 2>&1
    debugfs -w -R "write $tmp/etc/shadow /etc/shadow" "$tmp/root" >/dev/null 2>&1
    debugfs -w -R "set_inode_field /etc/shadow gid $shadow_gid" "$tmp/root" >/dev/null 2>&1
    debugfs -R 'stat /etc/shadow' "$tmp/root" > "$tmp/meta" 2>/dev/null
    grep -Eq "User: +0 +Group: +$shadow_gid " "$tmp/meta"
    grep -Eq 'Mode: +0640' "$tmp/meta"
    debugfs -R 'cat /etc/shadow' "$tmp/root" 2>/dev/null | cmp -s - "$tmp/etc/shadow"
elif [[ -s $tmp/policy ]]; then
    echo "This image requires --root-password PUBLIC_KEY_FILE" >&2
    exit 1
fi
debugfs -R 'stat /root/.ssh/authorized_keys' "$tmp/root" > "$tmp/stat" 2>/dev/null
test ! -s "$tmp/stat"
debugfs -w -R "write $tmp/key /root/.ssh/authorized_keys" "$tmp/root" >/dev/null 2>&1
# Set the owner explicitly for OpenSSH StrictModes.
for field in uid gid; do
    debugfs -w -R "set_inode_field /root/.ssh/authorized_keys $field 0" "$tmp/root" >/dev/null 2>&1
done
debugfs -R 'stat /root/.ssh/authorized_keys' "$tmp/root" > "$tmp/meta" 2>/dev/null
grep -Eq 'User: +0 +Group: +0' "$tmp/meta"
grep -Eq 'Mode: +0600' "$tmp/meta"
debugfs -R "dump /root/.ssh/authorized_keys $tmp/actual" "$tmp/root" 2>/dev/null
cmp "$tmp/key" "$tmp/actual"
e2fsck -fn "$tmp/root" >/dev/null
write_root "$tmp/root" "$tmp/usb.img"
# Exclusive creation also protects existing files and device nodes.
dd if="$tmp/usb.img" of="$dest" bs=1M conv=excl,sparse status=none
cmp "$tmp/usb.img" "$dest"
if [ -n "${OWNER:-}" ]; then chown "$OWNER" "$dest"; fi
echo "Provisioned one login key in a separate USB image"
