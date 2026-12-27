# Linux 6.12 baseline assessment

Use Debian Trixie with GCC 14.2 for development. Keep the Jammy builder
available for comparisons against the original board and configuration.

## Evidence from Phase 2C

[The reference build](https://github.com/a-t-eight/wdmc2-kernel/actions/runs/52145846895)
used [the fork at f6b777a](https://github.com/a-t-eight/wdmc2-kernel/tree/f6b777af1c25885f4b9120f22a79abdcf604d01f)
and Linux 6.12.123. Each toolchain reproduced the same config, kernel,
board, legacy boot image, ramdisk and module files on independent local and
hosted builds. The following SHA-256 values are for that pinned baseline.

| Output | Jammy GCC 10.3.1 | Trixie GCC 14.2.0 |
| --- | --- | --- |
| Legacy uImage | `96320914ce31d5b87629f1b627130911d20f447e0083aa91d1b4a9d2cebc55bd` | `2169519c20a6284452ab8852067d5d694812ebc0c57a6a976adae453c8cdff4b` |
| Module manifest | `c4638779c1907dffa017856d9b8347db6ced9d7166bec7dd39a8dc3dc97afe3c` | `2e3311b03ae05926e18da9d0ac8c569918b00a67d32fb1e86441b172c967fe92` |

Both compilers passed the 31 required built-in checks and generated the same
DTB. The Trixie uImage was 22,472 bytes smaller. Each toolchain produced 237
modules with the same filenames and release but different binary contents.
Trixie also supplies debootstrap 1.0.141 and the Debian 13 archive keys for
mandatory signature checks. The old Jammy debootstrap lacks `--force-check-sig`.

## Conditions for adopting Trixie

- Preserve the reference payloads for each toolchain on the same inputs.
  Check both the module set and the bytes of the legacy boot files.
- Resolve new stable kernel options noninteractively. The 6.12.44 seed
  prompted for four settings on 6.12.123. `olddefconfig` matched the reference
  configuration for each compiler.
- Stop on build errors and keep unrelated archived releases. Linux 6.12's
  [module installer](https://github.com/gregkh/linux/blob/013075f5de70b3c9e3d12bd3fd15e18faad91552/scripts/Makefile.modinst#L17-L23)
  creates a build link. A source link is optional. Remove only existing links
  belonging to the current release, including dangling links.
- Keep [Linux's ARM linker flags](https://github.com/gregkh/linux/blob/013075f5de70b3c9e3d12bd3fd15e18faad91552/arch/arm/Makefile#L13)
  on Trixie. The Jammy bare-metal linker ignores `-z norelro` on each vmlinux
  link. The comparison harness checks for the expected flag before dropping
  it from that one temporary Makefile. The pinned source archive stays intact.
- Compare tarball hashes separately from the file manifests. The initial
  archives varied across machines. Repeated local runs differed in member
  timestamps. The new packaging normalizes metadata on reproducible builds.
- Keep boot testing separate. This comparison leaves the device tree,
  prebuilt ramdisk, factory U-Boot and storage layout unchanged.

## Sources

The baseline follows [Heisath at 5f257a3](https://github.com/Heisath/wdmc2-kernel/commit/5f257a3413a46ca029641e7b60a101a7fcd584cf).
This fork adapts josephok's [compiler selection](https://github.com/josephok/wdmc2-kernel/commit/9e765b00c9c8d88739584ccadb6f7b64c35f1230),
[Debian toolchain](https://github.com/josephok/wdmc2-kernel/commit/d88350403fbf865cf85c6d87ab1454ea33b9480b),
[optional source link handling](https://github.com/josephok/wdmc2-kernel/commit/c7f64da1ac1f7f6fe0374bd7f6f22988942a3ee1),
[inactive patch removal](https://github.com/josephok/wdmc2-kernel/commit/98b0bad344053d3a6326752038aa9a90e6eee6f6)
and [runner control flow](https://github.com/josephok/wdmc2-kernel/commit/aaa5b1b4ec2c7a0026de9ddea360a02b08467c1b).
The boot format remains legacy uImage with appended DTB.
