#!/bin/bash
# Host-side harness. Build each toolchain in a fresh, isolated directory.
set -euo pipefail
case ${1:-} in
    baseline) compiler=(-e CROSS_COMPILE=/usr/bin/arm-none-eabi-) ;;
    trixie) compiler=() ;;
    *) echo "Usage: $0 baseline|trixie WORK_PARENT [6.12|7.3]" >&2; exit 2 ;;
esac
lane=$1
series=${3:-6.12}
case "$lane/$series" in
    trixie/6.12|baseline/6.12)
        version=6.12.123
        digest=392e4f76ff9c70efabf4dc6d35ed340934b8b8c58e1c02fe8e19c53d842d37d5
        epoch=1797684376
        ;;
    trixie/7.3)
        version=7.3.11
        digest=8113b22d40f3b971283e134e5c666b3ad7f3874d9c1e9bbc0356ca3ff6cfc65e
        epoch=1798019153
        ;;
    *) echo "Unsupported kernel selection: $lane/$series" >&2; exit 2 ;;
esac
branch=linux-$series.y
stamp=$(LC_ALL=C date -u -d "@$epoch")
archive=linux-$version.tar.xz
mkdir -p "${2:?Missing work parent}"
parent=$(realpath "$2")
work=$parent/$lane-$series
du -sk . "$parent"
df -Pk "$parent"
# 8 GiB for sources, objects and packaging plus a 5 GiB reserve.
test "$(df -Pk "$parent" | awk 'NR == 2 {print $4}')" -ge "$((13 * 1024 * 1024))"
mkdir -m 700 "$work"
if [[ ! -e $parent/$archive ]]; then
    curl --fail --location --retry 3 --max-time 600 \
        "https://cdn.kernel.org/pub/linux/kernel/v${version%%.*}.x/$archive" -o "$parent/$archive.part"
    (cd "$parent" && echo "$digest  $archive.part" | sha256sum -c -)
    mv "$parent/$archive.part" "$parent/$archive"
fi
(cd "$parent" && echo "$digest  $archive" | sha256sum -c -)
tree=$work/cache/$branch
mkdir -p "$work/config" "$tree"
cp -R build.sh inc dts prebuilt tests/check-board.sh "$work/"
cp "config/$branch.config" "$work/config/"
tar -xJf "$parent/$archive" --strip-components=1 -C "$tree"
test -s "$tree/arch/arm/boot/dts/marvell/armada-375.dtsi"
if [[ $lane == baseline ]]; then
    # Linux 6.12.123 unconditionally passes this flag. Jammy's bare-metal ld
    # ignores it. Only adjust the pinned, disposable Jammy tree.
    arm_makefile=$tree/arch/arm/Makefile
    grep -qx 'LDFLAGS_vmlinux[[:space:]]*:= --no-undefined -X --pic-veneer -z norelro' "$arm_makefile"
    sed -i '/^LDFLAGS_vmlinux[[:space:]]*:= /s/ -z norelro$//' "$arm_makefile"
fi
(
    cd "$work"
    sha256sum build.sh inc/kernel.sh check-board.sh "cache/$branch/arch/arm/Makefile" \
        "cache/$branch/arch/arm/boot/dts/marvell/armada-375.dtsi" \
        "config/$branch.config" dts/*.dts prebuilt/uRamdisk
)
docker run --pull never --rm --network none --read-only --cap-drop ALL \
    --user "$(id -u):$(id -g)" --security-opt no-new-privileges \
    --tmpfs /tmp:rw,nosuid,nodev,size=256m,mode=1777 \
    --mount "type=bind,src=$work,dst=/build" \
    -e LC_ALL=C -e TERM=xterm -e TZ=UTC -e SOURCE_DATE_EPOCH="$epoch" \
    -e KBUILD_BUILD_TIMESTAMP="$stamp" -e BRANCH="$branch" \
    -e KBUILD_BUILD_USER=wdmc2 -e KBUILD_BUILD_HOST=builder -e KBUILD_BUILD_VERSION=1 \
    "${compiler[@]}" "wdmc2-builder:$lane" bash -ec '
        umask 022
        ./build.sh --ghrunner --kernel --kernelbranch "$BRANCH"
        sh check-board.sh "cache/$BRANCH/arch/arm/boot/dts/marvell/armada-375-wdmc-gen2.dtb"
    ' > "$work/build.log" 2>&1 || { tail -60 "$work/build.log"; exit 1; }
# Treat known warning regressions as failures, even after a successful build.
if grep -E '(^make(\[[0-9]+\])?: \*\*\*|fatal error:|: error:|Error in reading or end of file|norelro ignored|cannot remove .*/(source|build))' "$work/build.log"; then
    exit 1
fi
if [[ $lane == trixie ]]; then
    cmp "$work/config/$branch.config" "$tree/.config"
fi
tail -15 "$work/build.log"
df -Pk "$work"
test "$(df -Pk "$work" | awk 'NR == 2 {print $4}')" -ge "$((5 * 1024 * 1024))"
python3 -B tests/check-kernel.py "$work" "$version"
