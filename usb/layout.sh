#!/bin/bash
# Layout in MiB. Keep clear of the end of nominal 2 GB media.
boot_start=1
boot_size=200
root_start=$((boot_start + boot_size))
image_size=1792
root_size=$((image_size - root_start))

read_root() {
    dd if="$1" of="$2" bs=1M skip="$root_start" count="$root_size" conv=sparse status=none
    test "$(stat -c %s "$2")" = "$((root_size * 1048576))"
}

write_root() {
    dd if="$1" of="$2" bs=1M seek="$root_start" conv=notrunc status=none
}
