#!/bin/sh
# Build and test the toolchain. A work parent also requests a kernel build.
set -eu
cd "$(dirname "$0")/.."
lane=${1:-trixie}
case "$lane" in
    trixie) recipe=docker/Dockerfile ;;
    baseline) recipe=docker/Dockerfile.jammy ;;
    *) echo "Usage: $0 [trixie|baseline] [WORK_PARENT [6.12|7.3]]" >&2; exit 2 ;;
esac
test "$#" -le 3 || exit 2
case "$lane/${3:-6.12}" in
    trixie/6.12|trixie/7.3|baseline/6.12) ;;
    *) echo "Unsupported kernel selection" >&2; exit 2 ;;
esac
builder=wdmc2-builder
docker buildx inspect "$builder" >/dev/null
du -sk .
docker exec "buildx_buildkit_${builder}0" du -sk /var/lib/buildkit
df -Pk . /var/lib/docker
# Allow 12 GiB for a cold toolchain build plus 5 GiB free.
test "$(df -Pk /var/lib/docker | awk 'NR == 2 {print $4}')" -ge "$((17 * 1024 * 1024))"
sha256sum "$recipe"
docker buildx build --builder "$builder" --platform linux/amd64 \
    --file "$recipe" --tag "wdmc2-builder:$lane" --load ./docker

docker run --rm -i --pull never --network none --read-only --cap-drop ALL \
    --security-opt no-new-privileges --user 65534:65534 \
    --tmpfs /build:rw,nosuid,nodev,size=16m,mode=1777 \
    --tmpfs /tmp:rw,nosuid,nodev,size=16m,mode=1777 \
    "wdmc2-builder:$lane" sh -s -- "$lane" < tests/builder-smoke.sh

if [ "$lane" = trixie ]; then
    docker run --rm -i --pull never --read-only --cap-drop ALL \
        --security-opt no-new-privileges --user 65534:65534 \
        --tmpfs /build:rw,nosuid,nodev,size=256m,mode=1777 \
        --tmpfs /tmp:rw,nosuid,nodev,size=64m,mode=1777 \
        wdmc2-builder:trixie sh -s < tests/trixie-metadata.sh
fi
if [ "$#" -ge 2 ]; then
    exec bash tests/build-kernel.sh "$lane" "$2" "${3:-6.12}"
fi
