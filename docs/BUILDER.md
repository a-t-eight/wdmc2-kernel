# WD builder and Linux 6.12 comparison

Run **Actions → WD builder smoke test → Run workflow** on `debian-13`.
Leave **kernel** off for just the toolchain checks. Enable it to compile Linux
in both jobs. Each GitHub-hosted Ubuntu x64 VM loads its builder into Docker
and uses a separate Actions cache. Only logs and BuildKit caches leave the VM.
There is no registry push, release, kernel artifact upload or device access.

| Image tag | Recipe | Cross compiler |
| --- | --- | --- |
| `wdmc2-builder:baseline` | `docker/Dockerfile` | Ubuntu Jammy, `arm-none-eabi-gcc` |
| `wdmc2-builder:trixie` | `docker/Dockerfile.trixie` | Debian 13, `arm-linux-gnueabihf-gcc` |

The baseline preserves [Heisath's recipe](https://github.com/Heisath/wdmc2-kernel/blob/5f257a3413a46ca029641e7b60a101a7fcd584cf/docker/Dockerfile)
apart from `AS` capitalization. The other job tests the ideas in josephok's
[compiler change](https://github.com/josephok/wdmc2-kernel/commit/9e765b00c9c8d88739584ccadb6f7b64c35f1230)
and [Dockerfile](https://github.com/josephok/wdmc2-kernel/commit/d88350403fbf865cf85c6d87ab1454ea33b9480b)
using the official Debian image. The default compiler in `build.sh` is unchanged.
Both recipes use live package repositories. Compare the package inventory
hash in the logs before assuming that two builds used the same tools.

## Local Linux amd64

Use Docker with Buildx, Bash, curl, xz, GNU tar and Python 3. Run from the
repository root. Check storage on both the checkout and Docker data volumes.
Allow 12 GiB for a cold builder build and export, 8 GiB per kernel workspace
and a further 5 GiB of free space. Create the dedicated builder only once.

```sh
docker buildx create --name wdmc2-builder --driver docker-container \
  --driver-opt default-load=true \
  --driver-opt image=docker.io/moby/buildkit@sha256:806a47f64ca083ba5729962932a9a5221cce2caf09948e20e671161835091f0c
docker buildx inspect --bootstrap wdmc2-builder
```

Use a fresh work parent for each comparison. The two builds share one
checksum-verified source archive. The toolchain test and kernel compilation
run without network access. Only the disposable kernel workspace is mounted.

```bash
set -e
du -sk .
docker exec buildx_buildkit_wdmc2-builder0 du -sk /var/lib/buildkit
df -Pk . /var/lib/docker
mkdir -p cache
work=$(mktemp -d "$PWD/cache/compare.XXXXXXXX")
for lane in baseline trixie; do
  recipe=docker/Dockerfile
  if [ "$lane" = trixie ]; then recipe=docker/Dockerfile.trixie; fi
  docker buildx build --builder wdmc2-builder --platform linux/amd64 \
    --file "$recipe" --tag "wdmc2-builder:$lane" --load ./docker
  docker run --rm -i --pull never --network none --read-only --cap-drop ALL \
    --security-opt no-new-privileges --user 65534:65534 \
    --tmpfs /build:rw,nosuid,nodev,size=16m,mode=1777 \
    --tmpfs /tmp:rw,nosuid,nodev,size=16m,mode=1777 \
    "wdmc2-builder:$lane" sh -s -- "$lane" < tests/builder-smoke.sh
  bash tests/build-kernel.sh "$lane" "$work"
done
```

The separate online Trixie test uses `debootstrap --print-debs` to verify
signed armhf repository metadata and resolve a minimal package list.

```sh
docker run --rm -i --pull never --read-only --cap-drop ALL \
  --security-opt no-new-privileges --user 65534:65534 \
  --tmpfs /build:rw,nosuid,nodev,size=256m,mode=1777 \
  --tmpfs /tmp:rw,nosuid,nodev,size=64m,mode=1777 \
  wdmc2-builder:trixie sh -s < tests/trixie-metadata.sh
```

The inherited Trixie rootfs path now requires a recent debootstrap with
`--force-check-sig` and the Debian archive keyring. Its new cache name
excludes previous unverified bootstraps. Only reuse trusted local caches.
These checks do not run a chroot, register QEMU or assemble a Debian system.

## Interpreting the comparison

The test pins [Linux 6.12.123](https://git.kernel.org/stable/h/v6.12.123)
(`013075f5de70b3c9e3d12bd3fd15e18faad91552`) by kernel.org tarball SHA-256.
[Verify the signed source](https://www.kernel.org/signature.html) before updating
the digest and build timestamp. Each job uses a clean tree, the same WD board
and config seed, `olddefconfig` for new options, fixed Kbuild identity and time,
and `./build.sh --ghrunner --kernel --kernelbranch linux-6.12.y`. The Trixie
job changes the compiler prefix only in its scratch copy. The harness creates
an empty `.git` directory for upstream's owner lookup and avoids `--clean`
so the inherited script cannot refresh the pinned source.

Compare `$work/<lane>/output/payloads.sha256` to the same job's hosted log.
It covers the resolved config, zImage, DTB, legacy uImage, prebuilt uRamdisk
and the sorted module tree manifest. The test checks the compiled board,
U-Boot header and CRCs, appended DTB, boot archive and ARM module versions.
Raw archive hashes can vary with timestamps, owner and ordering. Compiler
changes may change both configuration and binary output. Keep each kernel
paired with its own modules even when the version strings match.

The workspace also contains the build log and kernel objects. Retain needed
archives and manifests before disposing of that specific workspace. Neither
build establishes that the inherited ramdisk is suitable for installation or
that the board boots.
