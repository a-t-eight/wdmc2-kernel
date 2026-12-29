#!/bin/bash
# Usage: bash tests/build-usb.sh NEW_WORK_DIR RELEASE KERNEL_OUTPUT [RELEASE KERNEL_OUTPUT]
set -euo pipefail
test "$#" -eq 3 || test "$#" -eq 5
SSH_PASSWORD_AUTH=${SSH_PASSWORD_AUTH-false}
case "$SSH_PASSWORD_AUTH" in
    true|false) ;;
    *) echo "SSH_PASSWORD_AUTH must be true or false" >&2; exit 2 ;;
esac
RESET_MODE=${RESET_MODE-diagnostic}
case "$RESET_MODE" in
    diagnostic|operational) ;;
    *) echo "RESET_MODE must be diagnostic or operational" >&2; exit 2 ;;
esac
HDD_STANDBY=${HDD_STANDBY-false}
case "$HDD_STANDBY" in
    true|false) ;;
    *) echo "HDD_STANDBY must be true or false" >&2; exit 2 ;;
esac
echo "Request HDD spin-down on shutdown = $HDD_STANDBY"
echo "USB reset mode: $RESET_MODE"
echo "USB root SSH password fallback: $SSH_PASSWORD_AUTH"
parent=$1
shift
mkdir -m 700 "$parent"
work=$(realpath "$parent")
mkdir "$work/stage"
du -sk . "$work"
df -Pk "$work" /var/lib/docker
# Allow 9 GiB for the VM, staged root, filesystem checks, compressed export
# and disposable boot test, plus 5 GiB reserve. Build series sequentially.
space() {
    for path in "$work" /var/lib/docker; do
        test "$(df -Pk "$path" | awk 'NR==2 {print $4}')" -ge "$(($1 * 1024 * 1024))"
    done
}
space 14
run=(docker run --pull never --rm --security-opt no-new-privileges
    --mount "type=bind,src=$PWD/usb,dst=/scripts,readonly"
    -e "OWNER=$(id -u):$(id -g)")
image=wdmc2-builder:usb
# Only the verified package download needs external connectivity.
"${run[@]}" --tmpfs /work:rw,dev,exec,size=1250m \
    --mount "type=bind,src=$work/stage,dst=/out" "$image" bash /scripts/bootstrap.sh
run+=(--network none)
"${run[@]}" --mount "type=bind,src=$work/stage,dst=/stage" \
    --mount "type=bind,src=$PWD/tweaks/etc,dst=/tweaks,readonly" "$image" bash /scripts/build-base.sh
run+=(-e "SSH_PASSWORD_AUTH=$SSH_PASSWORD_AUTH" -e "RESET_MODE=$RESET_MODE" -e "HDD_STANDBY=$HDD_STANDBY")
while (( $# )); do
    version=$1
    kernel=$(realpath "$2")
    shift 2
    case "$version" in 6.12.123|7.3.11) ;; *) exit 2 ;; esac
    space 14
    mkdir "$work/$version"
    "${run[@]}" --mount "type=bind,src=$work/stage,dst=/stage,readonly" \
        --mount "type=bind,src=$kernel,dst=/kernel,readonly" \
        --mount "type=bind,src=$work/$version,dst=/out" "$image" bash /scripts/assemble.sh "$version"
    "${run[@]}" --mount "type=bind,src=$work/$version,dst=/out,readonly" \
        "$image" bash /scripts/test.sh "$version"
    (cd "$work/$version"; sha256sum packages.txt reset-mode.txt hdd-standby.txt wdmc2-*.img.gz > SHA256SUMS; sha256sum -c SHA256SUMS)
    df -Pk "$work" /var/lib/docker
    space 5
done
