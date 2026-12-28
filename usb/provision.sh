#!/bin/bash
# In a disposable container. Read one public key on stdin and create a NEW raw image.
set -euo pipefail
umask 077
source /scripts/layout.sh
src=${1:?supply the generic .img.gz}
dest=${2:?supply a new .img path}
test -f "$src"
[[ "$dest" == *.img && ! -e "$dest" && ! -L "$dest" ]]
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
# Disallow options, multiline input, empty files and private key material.
awk 'NR != 1 || $1 !~ /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))$/ || NF < 2 {exit 1}
     {print $1, $2} END {if (NR != 1) exit 1}' > "$tmp/key"
ssh-keygen -l -f "$tmp/key" >/dev/null
gzip -dc "$src" > "$tmp/usb.img"
test "$(stat -c %s "$tmp/usb.img")" = "$((image_size*1048576))"
read_root "$tmp/usb.img" "$tmp/root"
debugfs -R 'stat /root/.ssh/authorized_keys' "$tmp/root" > "$tmp/stat" 2>/dev/null
test ! -s "$tmp/stat"
debugfs -w -R "write $tmp/key /root/.ssh/authorized_keys" "$tmp/root" >/dev/null 2>&1
# debugfs imports the input file owner's numeric UID. StrictModes requires root.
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
