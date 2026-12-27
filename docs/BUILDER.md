# Building and checking the WD kernel

The default builder uses official Debian 13 and `arm-linux-gnueabihf-gcc`
14.2.0. The smoke test checks the target and compiler version. The base
image is pinned by digest. Apt package revisions may change, so compare
the logged package inventory hashes. See the [baseline assessment](BASELINE.md).

## GitHub Actions

Run **Actions → WD builder smoke test → Run workflow** on `debian-13`.
The default runs the Trixie compiler probe and signed Debian metadata check.
Select **kernel** for the full Linux build. Select **compare** to repeat the
requested checks on Jammy as well, excluding the Trixie repository check.

| Toolchain | Image tag | Dockerfile | Cross compiler |
| --- | --- | --- | --- |
| Default | `wdmc2-builder:trixie` | `docker/Dockerfile` | `arm-linux-gnueabihf-gcc` |
| Optional baseline | `wdmc2-builder:baseline` | `docker/Dockerfile.jammy` | `arm-none-eabi-gcc` |

Each hosted Ubuntu x64 VM loads the toolchain into Docker and has its own
BuildKit cache scope. The workflow uses a read-only repository token. It
retains logs and build caches. Registry pushes and artifact uploads are off.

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

For an existing stopped builder, run `docker buildx inspect --bootstrap wdmc2-builder`.
The helper targets that builder explicitly and leaves your selected builder unchanged.
It uses a local Docker Engine with the standard `/var/lib/docker` data directory.

```bash
# Test the default toolchain without compiling Linux.
./docker/builder.sh

# Build the pinned Linux kernel with Trixie.
mkdir -p cache
work=$(mktemp -d "$PWD/cache/compare.XXXXXXXX")
./docker/builder.sh trixie "$work"

# Optional Jammy comparison using the same verified source archive.
./docker/builder.sh baseline "$work"
```

The helper builds and loads the toolchain, then runs the scripts in containers.
The tiny ARMv7 probe and kernel compilation run offline without privileges.
Only the new kernel work directory is mounted into the compiler container.
Use a fresh work parent per comparison. The helper refuses to reuse an existing
toolchain subdirectory. It does not open a privileged interactive shell.

The online metadata test resolves `armhf` packages using `debootstrap --print-debs`.
The Debian keyring authenticates the signed release metadata, which contains
the package index hashes. Each index contains the checksums of its packages.
[`--force-check-sig`](https://manpages.debian.org/trixie/debootstrap/debootstrap.8.en.html)
requires the signature even if the keyring is missing. Only reuse trusted local
rootfs caches. The runner does not install a Debian system or register QEMU.

## Build and verification

The test pins [Linux 6.12.123](https://git.kernel.org/stable/h/v6.12.123)
(`013075f5de70b3c9e3d12bd3fd15e18faad91552`) by kernel.org tarball SHA-256.
[Verify the signed source](https://www.kernel.org/signature.html) before updating
the digest and build timestamp. Each job uses a clean tree, the same WD board
and config seed, `olddefconfig` for new options, fixed Kbuild identity and time,
and `./build.sh --ghrunner --kernel`. The default is `linux-6.12.y`.
The test harness stages the verified source before invoking the script.
Running the raw script directly without a prepared kernel directory can
still fetch the moving stable branch. Use the helper for pinned results.

The Trixie build uses the default compiler in `build.sh`. The baseline supplies
an explicit `CROSS_COMPILE` prefix and omits the unsupported `-z norelro` flag
only in the disposable Jammy tree. Both run the same repository scripts.
A missing config, a failed kernel stage or either known warning fails the job.

Compare `$work/<lane>/output/payloads.sha256` and the two printed archive
hashes against the matching hosted job. The manifest covers the resolved config,
zImage, DTB, legacy uImage, prebuilt uRamdisk and the sorted module tree
manifest. The checks validate the compiled board, U-Boot header and CRCs,
appended DTB, boot archive and ARM module versions. A fixed `SOURCE_DATE_EPOCH`
also normalizes archive timestamps, ownership and sort order.
Keep each kernel paired with its modules even when release strings match.

The workspace contains the build log and kernel objects. Retain needed
archives and manifests before disposing of that specific workspace. Neither
build establishes that the inherited ramdisk is suitable for installation or
that the board boots.
