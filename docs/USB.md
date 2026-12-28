# Debian 13 USB diagnostics for WD My Cloud Gen 2

The USB workflow targets the single-bay Armada 375 and factory U-Boot.
Use 6.12 first. Keep 7.3 on separate media. The images contain no login
key or password. **Provision an operator public key before writing media.**
Keep the internal disk and firmware untouched during testing.

## What the image does

- The 1,792 MiB MBR image needs at least 1,879,048,192 writable bytes.
  It starts with a 1 MiB gap, an active 200 MiB FAT32 partition and a
  1,591 MiB ext4 root. A nominal 2 GB USB 2.0 stick should fit. Verify
  its actual size first.
- The firmware loads `/boot/uImage` and `/boot/uRamdisk` from FAT.
  Both are also present in the underlying ext4 `/boot` directory. FAT
  mounts read-only there after boot. The kernel has its board DTB appended.
  Its original prebuilt ramdisk is excluded from both filesystems.
- Early userspace requires a USB path, partition number 2 and the ext4
  UUID for this kernel build. It ignores bootloader root overrides and
  never mounts an internal fallback. The UUID and MBR ID are common to
  copies of one build. Attach only one copy. Do not transplant this root
  or ramdisk onto an HDD.
- The initramfs reads the Ethernet MAC at offset 0xff800 of `/dev/mtd0ro`.
  It requires a valid unicast address. A missing device, invalid address
  or missing root leaves a local console for diagnosis. There is no shared
  fallback MAC or network rescue listener. USB discovery waits up to 45
  seconds. If USB startup fails on a headless unit, power down and remove
  the diagnostic USB before restoring the prior boot path.
- Debian uses ifupdown with DHCP on eth0, systemd-timesyncd, volatile
  journaling and 256 MiB zram swap. The nftables input policy allows
  loopback, established and related traffic, DHCP responses, ICMP and SSH.
  Test on a trusted LAN. SSH accepts the provisioned root key only.
  No QNetd service, static site address or HDD swap is configured.
- Both reset gestures remain ignored in the diagnostic logind overlay.
  Verify GPIO polarity and key events before changing that policy.
- An empty `/etc/machine-id` avoids interactive systemd first-boot setup.
  D-Bus uses a symlink to it. Debian's sshd-keygen unit generates only missing
  host keys on each writable boot, with a 120 second timeout and its original
  path checks. Do not clear these identities on an installed disk.

## Local build on Linux amd64

Use the [dedicated Buildx builder](BUILDER.md). Keep 5 GiB free in addition
to 12 GiB for a cold toolchain export, 8 GiB for each new kernel tree
and 9 GiB for the sequential USB workspace. Check `du -sk .`, BuildKit
cache usage and `df -Pk . /var/lib/docker` first. These commands run from
the repository root, with a local Docker Engine.

```bash
mkdir -p cache
work=$(mktemp -d "$PWD/cache/usb.XXXXXXXX")
./docker/builder.sh trixie "$work" 6.12
./docker/builder.sh trixie "$work" 7.3
docker buildx build --builder wdmc2-builder --platform linux/amd64 \
    --load -t wdmc2-builder:usb -f docker/Dockerfile.usb ./docker
bash tests/build-usb.sh "$work/images" \
    6.12.123 "$work/trixie-6.12/output" \
    7.3.11 "$work/trixie-7.3/output"
```

Already verified kernel output directories can replace those two input paths.
Use a new directory for every USB build. Pass one version and directory to
build a single image. Each version directory contains `packages.txt`,
`wdmc2-<version>-usb.img.gz` and `SHA256SUMS`. Verify the checksums before
retaining these files. The shared stage contains only temporary bootstrap
materials. Treat the entire work directory as private.

The manual **WD builder smoke test** workflow on `debian-13` accepts
`usb=true`. It automatically builds both kernels, runs one USB job per
Trixie runner and leaves Jammy kernel-only if selected. Neither GHCR nor
artifact uploads are enabled. Keep public keys, local settings and
provisioned images out of Git and CI.

## Provision a copy offline

On a trusted Linux Docker host, set `dir` to the absolute version directory
and `public_key` to the path of one existing OpenSSH **public** key.
Use an Ed25519, RSA or ECDSA key without options. Do not supply a private
key. This example creates a new uncompressed, private image for Linux 6.12.
It does not write a physical device. Allow space for two raw copies and
a temporary root partition. The command fails if the output exists.

```bash
(cd "$dir" && sha256sum -c SHA256SUMS) &&
docker run --rm -i --pull never --network none --security-opt no-new-privileges \
    -e "OWNER=$(id -u):$(id -g)" \
    --mount "type=bind,src=$PWD/usb,dst=/scripts,readonly" \
    --mount "type=bind,src=$dir,dst=/images" \
    wdmc2-builder:usb bash /scripts/provision.sh \
    /images/wdmc2-6.12.123-usb.img.gz /images/diagnostic.img < "$public_key"
```

Use the provisioned copy only. Check the DHCP lease against the device label.
Verify the SSH fingerprint via a trusted path before accepting it. A new
installation has a different host identity. Keep strict host key checks
on subsequent connections.

## How to interpret the checks

The first stage uses Debian's archive keyring and mandatory Release signature
verification. Package indexes and downloaded packages are checked by
debootstrap. The second stage runs with no external network. The image
contains the signed Trixie base suite at build time. Check for security
updates before normal use. Package revisions can change with the mirror.

ARM testing uses QEMU's virtual board and a Debian armmp test kernel. The
VM boot drivers and synthetic factory MAC live in a test-only ramdisk
overlay. Only boot-test copies get the extra Debian VM kernel modules. The test boots a copy of the USB root and the generated init script
through emulated USB, with private DHCP and SSH inside an isolated container.
The WD kernels have no virtual-board support. Their legacy images, DTBs
and modules are verified separately. Differences in filesystem metadata
and installation timestamps can change whole-image hashes across runs.
Compare package manifests, kernels, generated ramdisks and module manifests
across hosts. Verify the local image itself against its own checksum.

Factory U-Boot, boot addresses, physical USB enumeration, the actual
Ethernet label and clock, the WD kernel and drivers, and a real cold boot
still require the appliance. Check the root mount, swap, SSH, firewall,
reset policy and absence of HDD mounts before attempting any migration.
