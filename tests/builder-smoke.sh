#!/bin/sh
# Run inside the builder with a disposable, writable /build.
set -eu
export LC_ALL=C
export SOURCE_DATE_EPOCH=1700000000

test "$PWD" = /build
cd "$(mktemp -d /build/probe.XXXXXXXX)"
test "$(dpkg --print-architecture)" = amd64
case ${1:-trixie} in
    baseline) target=arm-none-eabi ;;
    trixie)
        target=arm-linux-gnueabihf
        test "$("$target-gcc" -dumpfullversion)" = 14.2.0
        ;;
    *) exit 2 ;;
esac
test "$("$target-gcc" -dumpmachine)" = "$target"
"$target-gcc" --version
mkimage -V
debootstrap --version
qemu-arm-static --version
dpkg-query -W "gcc-$target" "binutils-$target" u-boot-tools \
    debootstrap debian-archive-keyring qemu-user-static make
dpkg-query -W -f='${binary:Package} ${Version}\n' > packages.txt
sha256sum packages.txt

# Compile and link a small freestanding ARMv7-A probe. Never execute it.
cat > probe.c <<'EOF'
unsigned probe(unsigned value) {
    return value + 1;
}
EOF
"$target-gcc" -static -mcpu=cortex-a9 -marm -O2 -ffreestanding -nostdlib \
    -Wl,--build-id=none,-Ttext=0x8000,-e,probe -o probe.elf probe.c
"$target-readelf" -h -A probe.elf > probe.info
grep -E 'Machine:[[:space:]]+ARM$' probe.info
grep -E 'Tag_CPU_arch: v7$' probe.info
"$target-objcopy" -O binary probe.elf probe.bin
test -s probe.bin

# Exercise legacy U-Boot packaging with synthetic data only.
mkimage -A arm -O linux -T kernel -C none -a 0x8000 -e 0x8000 \
    -n 'WD toolchain probe' -d probe.bin probe.uImage
dumpimage -T kernel -p 0 -o extracted.bin probe.uImage
cmp probe.bin extracted.bin
sha256sum probe.bin probe.uImage
echo 'ARMv7 compilation and legacy U-Boot round trip passed'
