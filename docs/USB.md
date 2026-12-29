# Debian 13 USB images for WD My Cloud Gen 2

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
  Test on a trusted LAN. By default SSH accepts the provisioned root key only.
  No QNetd service, static site address or HDD swap is configured.
- Both reset gestures remain ignored in the diagnostic logind overlay.
  The active-low rear switch on GPIO 44 should report `KEY_RESTART` (408)
  as 0 at rest, 1 while pressed and 0 on release. Verify this before
  enabling either gesture. Never hold reset during startup.
- Both kernels include tmpfs POSIX ACLs for the journal permissions under
  `/run`. Check the boot journal for tmpfiles errors on the physical WD.
- An empty `/etc/machine-id` avoids interactive systemd first-boot setup.
  D-Bus uses a symlink to it. Debian's sshd-keygen unit generates only missing
  host keys on each writable boot, with a 120 second timeout and its original
  path checks. Do not clear these identities on an installed disk.

## Shutdown LED

Both reset modes install `/usr/lib/systemd/system-shutdown/wdmc2-shutdown-led`.
On power-off or halt, the hook detaches the red disk-activity trigger, turns
red and green off, and shows blue for three seconds. The kernel GPIO driver
then clears the LEDs. Reboot and kexec skip the hook's LED changes and delay.

Blue followed by darkness indicates shutdown progress. The spindle can still
turn while DC is connected. The hook sends no disk commands. Do not rely on
the LED alone to decide when to remove power. A normal boot restores the
running LED triggers. The ARM test VM has no physical WD LEDs.

<a id="optional-standby-for-an-unused-internal-hdd"></a>

## HDD spin-down on shutdown

**Off by default.** Enable this only when Debian runs from USB and the
single internal SATA hard drive is unused. On power-off or halt, the helper
asks Linux to stop the disk motor. The drive can remain powered after the
Debian session ends. This option leaves idle timers and system sleep unchanged.

The helper identifies the internal disk at each boot. A replacement drive
can become the target even if it has never been used by Debian. Keep this
option off for a data disk or HDD root. Disable it before replacing the disk
or putting it into service.

To opt in, select **usb** and **Request HDD spin-down on shutdown**
(`hdd_standby`) in the manual workflow, or set `HDD_STANDBY=true` for
`tests/build-usb.sh`. The option is independent of reset and SSH settings.
The build records the choice in `hdd-standby.txt`, covered by `SHA256SUMS`.
The existing names refer to the disk's ATA standby state.

1. After the local mounts, `wdmc2-standby.service` records a digest of the board's
   disk and USB identities in private RAM. It checks the USB root, read-only
   FAT boot mount, controller, cached NAA identifier and partition layout.
2. While systemd is stopping, the unit checks the identity again before
   unmount. Mounts in other namespaces, holders, disk swap, open storage
   handles, recorded writes, discards, flushes or outstanding I/O prevent
   preparation. A successful check permits one attempt for 180 seconds.
3. At late power-off or halt, the hook requires the matching PID 1 action,
   read-only USB root, unmounted boot partition and no swap. It rechecks
   identity, counters and consumers. It sets only the volatile SCSI
   `manage_system_start_stop` flag, leaving cache sync and spin-down to Linux.
   It skips reboot and kexec. The helper issues no raw disk commands.

The checks are snapshots. Missing metadata or a failed check may leave the
disk spinning. The independent LED hook cannot confirm that the motor stopped.
The helper never controls the power supply.

On one Gen 2 running Linux 7.3.11 from USB, the drive audibly slowed to
silence during automatic shutdown while DC remained connected. The next
cold boot succeeded. This observation does not verify a cache flush or
power removal. Physical testing of this option on 6.12.123 remains pending.

Inspect the unit with `journalctl -b -u wdmc2-standby`. Its active state alone
does not prove the guard passed. Run the installed helper with `--check`
for a read-only inspection. To opt out on an existing USB installation,
run `systemctl disable --now wdmc2-standby.service` during normal operation.
A manual service stop cannot issue a permit. A build with the default
settings omits both files entirely.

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

Verified kernel output directories can replace those two input paths if
they include `arm-image.txt` from the same build. This records the raw
ARM Image SHA-256 and byte length used by the emulator.
Use a new directory for every USB build. Pass one version and directory to
build a single image. Each version directory contains `packages.txt`,
`reset-mode.txt`, `hdd-standby.txt`, `wdmc2-<version>-usb.img.gz` and `SHA256SUMS`. Verify the checksums before
retaining these files. The shared stage contains only temporary bootstrap
materials. Treat the entire work directory as private.

The manual **WD builder smoke test** workflow on `debian-13` accepts
`usb=true`. It automatically builds both kernels, runs one USB job per
Trixie runner and leaves Jammy kernel-only if selected. Neither GHCR nor
artifact uploads are enabled. Keep public keys, local settings and
provisioned images out of Git and CI.

## Rear reset button

Select **reset_mode** in the manual USB workflow or set `RESET_MODE` for
`tests/build-usb.sh`. The setting applies to both requested USB images and
is independent of SSH authentication. Use separate output directories.
The mode is recorded in `reset-mode.txt` and covered by `SHA256SUMS`.

| Mode | Tap | Hold for five seconds while Debian is running |
| --- | --- | --- |
| `diagnostic` (default) | Ignore | Ignore |
| `operational` | Ignore | Request a normal reboot after the startup check passes |

After checking the switch on a diagnostic boot, build the operational images
using the same kernel outputs.

```bash
RESET_MODE=operational bash tests/build-usb.sh "$work/operational" \
    6.12.123 "$work/trixie-6.12/output" \
    7.3.11 "$work/trixie-7.3/output"
```

Both images start with both actions ignored. Operational images alone
enable `wdmc2-reset-arm.service`. The one-shot helper checks that logind
is watching the expected active-low switch and that the key is released
and quiet for one second. It then installs a temporary policy in
`/run/systemd/logind.conf.d`, reloads logind and checks the effective
settings. The timer is [built into systemd](https://github.com/systemd/systemd/blob/v257.13/src/login/logind-button.c#L228-L247).
Release the button promptly when reboot begins. This policy covers all
logind reboot keys. It cannot reset a hung kernel or control factory U-Boot.

If the WD button node is absent the unit is skipped. A failed input
check leaves both actions ignored. Check `journalctl -b -u wdmc2-reset-arm`
and retry with `systemctl start wdmc2-reset-arm` only after resolving the
cause and releasing the switch. To return to diagnostic behaviour, run
`systemctl disable wdmc2-reset-arm` and reboot normally. The runtime
policy disappears on reboot.

## Optional SSH root password

Leave **ssh_password_auth** unchecked for key-only login. To enable a
password fallback for both USB builds, select **usb** and
**ssh_password_auth** in the manual workflow. For a local build, prefix
the existing command with `SSH_PASSWORD_AUTH=true`. For example, for 6.12
with an existing verified kernel directory, run

```bash
SSH_PASSWORD_AUTH=true bash tests/build-usb.sh "$work/password-images" \
    6.12.123 "$work/trixie-6.12/output"
```

Only `true` and `false` are valid. The default is `false`. This option
applies to the USB build only. It has no effect on the kernel or ramdisk.
Both modes leave root locked in the generic image and require a public key
during local provisioning. The enabled mode also requires a local password.
Root can then log in using **either** credential independently. Anyone who
knows that password can log in as root without the key. Other users retain
the key-only SSH policy. Setting the root password also enables it for local
console login. A password cannot help if the network or SSH server fails.

Keep real passwords and hashes out of workflow inputs, build arguments
and logs. CI uses a disposable password only when testing the enabled mode.

## Provision a copy offline

On a trusted Linux Docker host, set `dir` to the absolute version directory
and `public_key` to the path of one existing OpenSSH **public** key.
Use an Ed25519, RSA or ECDSA key without options. Do not supply a private
key. This example creates a new uncompressed, private image for Linux 6.12.
It does not write a physical device. Allow space for two raw copies and
a temporary root partition. The command fails if the output exists.

For the default key-only build, run

```bash
(cd "$dir" && sha256sum -c SHA256SUMS) &&
docker run --rm -i --pull never --network none --security-opt no-new-privileges \
    -e "OWNER=$(id -u):$(id -g)" \
    --mount "type=bind,src=$PWD/usb,dst=/scripts,readonly" \
    --mount "type=bind,src=$dir,dst=/images" \
    wdmc2-builder:usb bash /scripts/provision.sh \
    /images/wdmc2-6.12.123-usb.img.gz /images/diagnostic.img < "$public_key"
```

For a password-enabled build, set `dir` to that build's version directory.
Set `public_key` to the absolute path of your public key on the Docker host.
Run the following in an interactive local terminal and enter a strong, unique
root password twice at the hidden prompts. The private image contains a
salted yescrypt password hash. Keep it private.

```bash
(cd "$dir" && sha256sum -c SHA256SUMS) &&
docker run --rm -it --pull never --network none --security-opt no-new-privileges \
    -e "OWNER=$(id -u):$(id -g)" \
    --mount "type=bind,src=$PWD/usb,dst=/scripts,readonly" \
    --mount "type=bind,src=$dir,dst=/images" \
    --mount "type=bind,src=$public_key,dst=/operator.pub,readonly" \
    wdmc2-builder:usb bash /scripts/provision.sh \
    /images/wdmc2-6.12.123-usb.img.gz /images/diagnostic.img --root-password /operator.pub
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

The first ARM test runs the actual WD kernel decompressor and generated
USB ramdisk from the FAT readback on a QEMU Cortex-A9. It models the
[WD legacy boot layout](https://github.com/Heisath/wdmc2-kernel/issues/8)
with 512 MiB of RAM. Both the 15 MiB ramdisk address and the payload
after the 64-byte header are tested. At raw kernel entry the test checks
the Image digest, the device tree's initrd bounds, page overlap and all
ramdisk bytes. It stops before hardware initialisation.

Linux 6.12.123 keeps the original zImage load and entry at `0x00008000`.
Linux 7.3.11 uses `0x02008000`, following the
[ARM boot guidance](https://docs.kernel.org/arch/arm/booting.html).
This avoids relocating the larger compressed kernel and appended DTB
through the ramdisk. Both raw Images still start at `0x00008000`.
Changing the legacy header changes the kernel hash and the derived disk
and root identifiers. Always assemble a complete matching image.

The second ARM test uses QEMU's virtual board and a Debian armmp test kernel. The
VM boot drivers and synthetic factory MAC live in a test-only ramdisk
overlay. Only boot-test copies get the extra Debian VM kernel modules. The test boots a copy of the USB root and the generated init script
through emulated USB, with private DHCP and SSH inside an isolated container.
The VM has no WD reset switch. Both modes must remain disarmed on
startup. On a disposable operational guest the test also runs the policy
section after the input probe and checks logind over D-Bus. The following
boot must be disarmed again. This does not exercise physical GPIO events.
The WD kernels have no virtual-board support. Their legacy images, DTBs
and modules are verified separately. Differences in filesystem metadata
and installation timestamps can change whole-image hashes across runs.
Compare package manifests, kernels, generated ramdisks and module manifests
across hosts. Verify the local image itself against its own checksum.

Factory U-Boot, boot addresses, physical USB enumeration, the actual
Ethernet label and clock, the WD kernel and drivers, and a real cold boot
still require the appliance. Check the root mount, swap, SSH, firewall,
reset policy and absence of HDD mounts before attempting any migration.
