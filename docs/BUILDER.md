# Building and checking the WD kernel

The default builder uses official Debian 13 and `arm-linux-gnueabihf-gcc`
14.2.0. The smoke test checks the target and compiler version. The base
image is pinned by digest. Apt package revisions may change, so compare
the logged package inventory hashes. See the [baseline assessment](BASELINE.md).

## GitHub Actions

Run **Actions → WD builder smoke test → Run workflow** on `debian-13`.
The default runs the Trixie compiler probe and signed Debian metadata check.
Select **usb** for both [USB builds and ARM guest checks](USB.md).
This includes the kernel stage. The USB **reset_mode** input defaults to
`diagnostic`. Choose [operational](USB.md#rear-reset-button) only after
checking the rear switch on hardware. Select **kernel** alone to compile both Linux series on separate Trixie workers.
Select **compare** to add the Jammy smoke test and, when **kernel** or **usb** is
selected, the Jammy 6.12 build. Only Trixie checks Debian metadata.

| Toolchain | Image tag | Dockerfile | Cross compiler |
| --- | --- | --- | --- |
| Default | `wdmc2-builder:trixie` | `docker/Dockerfile` | `arm-linux-gnueabihf-gcc` |
| Optional baseline | `wdmc2-builder:baseline` | `docker/Dockerfile.jammy` | `arm-none-eabi-gcc` |

Each hosted Ubuntu x64 VM loads the toolchain into Docker. The two Trixie
jobs share a BuildKit cache. Only the primary job updates it. The workflow uses a read-only repository token. It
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
./docker/builder.sh trixie "$work" 6.12
./docker/builder.sh trixie "$work" 7.3

# Optional Jammy comparison using the same verified source archive.
./docker/builder.sh baseline "$work"
```

The helper builds and loads the toolchain, then runs the scripts in containers.
The tiny ARMv7 probe and kernel compilation run offline without privileges.
Only the new kernel work directory is mounted into the compiler container.
Use a fresh work parent per comparison. The helper refuses to reuse an existing
toolchain and series subdirectory. Omitting the series selects 6.12. It does not open a privileged interactive shell.

The online metadata test resolves `armhf` packages using `debootstrap --print-debs`.
The Debian keyring authenticates the signed release metadata, which contains
the package index hashes. Each index contains the checksums of its packages.
[`--force-check-sig`](https://manpages.debian.org/trixie/debootstrap/debootstrap.8.en.html)
requires the signature even if the keyring is missing. Only reuse trusted local
rootfs caches. The runner does not install a Debian system or register QEMU.

## Build and verification

The harness pins kernel.org source archives by SHA-256.

| Series | Release | Stable commit |
| --- | --- | --- |
| Primary | [6.12.123](https://git.kernel.org/stable/h/v6.12.123) | `013075f5de70b3c9e3d12bd3fd15e18faad91552` |
| Candidate | [7.3.11](https://git.kernel.org/stable/h/v7.3.11) | `5e357b17c0c27529e0b1b9f1cf9abac3050b4d6f` |

[Verify the signed source](https://www.kernel.org/signature.html) before updating
the digest and build timestamp. For a new release use ARM Linux GCC in the
Trixie builder, review `make listnewconfig`, run `make olddefconfig` and
compare the result to the seed with `scripts/diffconfig`. Commit the resolved
configuration. Trixie checks byte equality after rebuilding. Each job uses
a clean tree, the shared WD board, the kernel's own Armada 375 include,
fixed Kbuild identity and time and an explicit branch passed to
`./build.sh --ghrunner --kernel --kernelbranch linux-6.12.y` or its
`linux-7.3.y` equivalent.
The test harness stages the verified source before invoking the script.
Running the raw script directly without a prepared kernel directory can
still fetch the moving stable branch. Use the helper for pinned results.

The Trixie build uses the default compiler in `build.sh`. The baseline supplies
an explicit `CROSS_COMPILE` prefix and omits the unsupported `-z norelro` flag
only in the disposable Jammy tree. Both run the same repository scripts.
A missing config, a failed kernel stage or either known warning fails the job.

Compare `$work/<lane>-<series>/output/payloads.sha256` and the two printed archive
hashes against the matching hosted job. The manifest covers the resolved config,
zImage, DTB, legacy uImage, prebuilt uRamdisk and the sorted module tree
manifest. The checks validate the compiled board, U-Boot header and CRCs,
appended DTB, boot archive and ARM module versions. A fixed `SOURCE_DATE_EPOCH`
also normalizes archive timestamps, ownership and sort order.
Keep each kernel paired with its modules even when release strings match.

## Board and configuration choices

The starting points are josephok's [6.12.92 and 7.1.3 configs](https://github.com/josephok/wdmc2-kernel/commit/a1a52ec673e6ed90ac73ff60b8d129fdf16d5ce9).
Only the latter was used to migrate to 7.3. Both Trixie configs use stack
zeroing, used-register clearing and page pool statistics. They retain
`CONFIG_SECURITY=n`. GPIO keys and evdev are built in for the rear button.
Only the GPIO keyboard driver is enabled.

The board adapts [josephok's board changes](https://github.com/josephok/wdmc2-kernel/commit/c7f64da1ac1f7f6fe0374bd7f6f22988942a3ee1),
[flash layout](https://github.com/josephok/wdmc2-kernel/commit/e795895deda49b01c524e0669256988b8242fe67)
and [LED paths](https://github.com/josephok/wdmc2-kernel/commit/79f4953b1728c41a296bc172f5b831dc7afa1e3f).
It preserves the 108 MHz SPI ceiling, 1 MiB map, RTC, factory flash MAC reader
and existing boot LED defaults. The compiled checks cover these board settings,
USB, SATA, Ethernet, CESA and the GPIO assignments. A ceiling does not measure
the actual flash clock. Check the fitted part and read stability on hardware.

The kernel job still copies the original prebuilt ramdisk. It uses old LED
paths and can try internal disks. The updated initramfs source and Debian
overlay only apply when building a new system. Before USB testing, verify
the generated ramdisk, root selection, factory MAC, LED paths and effective
logind configuration. The diagnostic overlay ignores short and long presses.
Confirm GPIO 44 is idle on release and emits one key 408 press and release.
Keep reboot actions off until those tests pass.

The workspace contains the build log and kernel objects. Retain needed
archives and manifests before disposing of that specific workspace. Neither
build establishes that the inherited ramdisk is suitable for installation or
that the board boots.
