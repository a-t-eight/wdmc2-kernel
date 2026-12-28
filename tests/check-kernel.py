"""Verify upstream archives without extracting them or executing any ARM code."""

from hashlib import sha256
from pathlib import Path
import struct
import sys
import tarfile
import zlib

from validate import check_config


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def archive_files(path):
    files = {}
    with tarfile.open(path, "r:gz") as tar:
        for member in tar:
            if member.isdir():
                continue
            require(member.isfile() and member.name not in files, f"Unexpected {member.name}")
            files[member.name] = tar.extractfile(member).read()
    return files


def verify_image(image, payload, version):
    # Legacy U-Boot header, followed by zImage and the appended DTB.
    header = bytearray(image[:64])
    magic, crc, _, size, load, entry, data_crc, os_id, arch, kind, compression = (
        struct.unpack_from(">7I4B", header)
    )
    header[4:8] = bytes(4)
    require(magic == 0x27051956 and zlib.crc32(header) == crc, "Invalid uImage header")
    require((os_id, arch, kind, compression) == (5, 2, 2, 0), "Expected ARM Linux kernel")
    expected = {"6.12.123": 0x8000, "7.3.11": 0x02008000}[version]
    require(load == entry == expected, f"{version} needs load and entry {expected:#010x}")
    require(0xA00000 + len(image) <= 0xF00000, "Staged uImage overlaps the ramdisk")
    require(image[64:] == payload and size == len(payload), "Wrong zImage or DTB")
    require(zlib.crc32(payload) == data_crc, "Invalid uImage payload CRC")


def verify_modules(out, version):
    files = archive_files(out / f"modules-{version}.tar.gz")
    order = files[f"{version}/modules.order"].decode().splitlines()
    names = {f"{version}/{name}" for name in order}
    require(names and len(names) == len(order) and names == {p for p in files if p.endswith(".ko")},
            "Incomplete or duplicate module set")
    require(files[f"{version}/modules.dep"], "Missing module dependencies")
    for name in names:
        data = files[name]
        require(data.startswith(b"\x7fELF\x01\x01") and data[18:20] == b"\x28\x00",
                f"{name} is not an ARM ELF32 module")
        require(b"vermagic=" + version.encode() + b" " in data, f"Wrong vermagic in {name}")
    # Compare actual filenames and bytes independently of tar ordering and mtimes.
    manifest = "".join(f"{sha256(files[name]).hexdigest()}  {name}\n" for name in sorted(files))
    print(f"Validated {len(names)} ARM modules")
    objects = "".join(f"{sha256(files[name]).hexdigest()}  {name}\n" for name in sorted(names))
    print(f"{sha256(objects.encode()).hexdigest()}  ARM modules only")
    (out / "modules.sha256").write_text(manifest)
    return manifest.encode()


def main(work, version):
    series = version.rsplit(".", 1)[0]
    tree = work / f"cache/linux-{series}.y"
    out = work / "output"
    arm = tree / "arch/arm/boot"
    require((tree / "include/config/kernel.release").read_text().strip() == version,
            "Unexpected kernel release")
    check_config(tree / ".config")
    config = (tree / ".config").read_bytes()
    zimage = (arm / "zImage").read_bytes()
    dtb = (arm / "dts/marvell/armada-375-wdmc-gen2.dtb").read_bytes()
    require(zimage[36:40] == b"\x18\x28\x6f\x01", "Bad ARM zImage magic")
    require(dtb[:4] == b"\xd0\x0d\xfe\xed" and b"marvell,armada375\0" in dtb,
            "Missing Armada 375 DTB")
    boot = archive_files(out / f"boot-{version}.tar.gz")
    image = boot["boot/uImage"]
    verify_image(image, zimage + dtb, version)
    # The USB handoff test compares emulated RAM with the uncompressed build.
    raw = (arm / "Image").read_bytes()
    require(raw and 0x8000 + len(raw) <= 0xF00000, "Raw Image exceeds the WD ramdisk boundary")
    reference = f"{sha256(raw).hexdigest()} {len(raw)}"
    (out / "arm-image.txt").write_text(reference + "\n")
    print(f"Raw ARM Image {reference}")
    ramdisk = (work / "prebuilt/uRamdisk").read_bytes()
    require(boot == {"boot/uImage": image, f"boot/uImage-{version}": image,
                     f"boot/linux-{version}.config": config, "boot/uRamdisk": ramdisk},
            "Boot archive does not match the kernel build")
    payloads = {".config": config, "zImage": zimage, "board.dtb": dtb, "uImage": image,
                "uRamdisk": ramdisk, "modules.sha256": verify_modules(out, version)}
    report = "".join(f"{sha256(blob).hexdigest()}  {name}\n" for name, blob in payloads.items())
    (out / "payloads.sha256").write_text(report)
    print(report, end="")
    for path in sorted(out.glob("*.tar.gz")):
        print(f"{sha256(path.read_bytes()).hexdigest()}  {path.name}")


if __name__ == "__main__":
    main(Path(sys.argv[1]), sys.argv[2])
