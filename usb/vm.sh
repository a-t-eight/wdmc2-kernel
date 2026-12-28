#!/bin/bash
# Source this file in the disposable, offline image builder. No KVM or host devices.
set -euo pipefail
export LC_ALL=C
vm_version=$(ls /vm/lib/modules)
# shellcheck disable=SC2034 # consumed by both VM callers
vm=(qemu-system-arm -machine 'virt,highmem=off' -cpu cortex-a15 -m 512 -smp 2
    -nodefaults -display none -serial stdio -no-reboot -kernel /vm/vmlinuz
    -device virtio-rng-device -append 'console=ttyAMA0 quiet panic=1 rdinit=/vm-init root=/dev/ram net.ifnames=0')

vm_initrd() {
    local tree=$1
    shift
    mkdir -p "$tree"/{bin,dev,sys,proc,drivers}
    cp /scripts/vm-init "$tree/vm-init"
    chmod 755 "$tree/vm-init"
    for driver in virtio_mmio virtio_rng virtio_blk crc32c_generic ext4 "$@"; do
        modprobe -d /vm -S "$vm_version" --show-depends "$driver"
    done | awk '$1 == "insmod" && !seen[$2]++ {print $2}' > modules.list
    while read -r module; do
        name=$(basename "$module" .xz)
        # Optional ARMv8 CRC instructions are absent on the emulated Cortex-A15.
        if [[ $name == crc32-arm-ce.ko ]]; then continue; fi
        xz -dc "$module" > "$tree/drivers/$name"
        echo "/drivers/$name" >> "$tree/load"
    done < modules.list
    (cd "$tree"; find . -print0 | cpio --null -o -H newc --quiet | gzip -1) > vm.cpio.gz
}
