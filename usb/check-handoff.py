"""Check the WD boot files extracted from FAT through ARM kernel entry.

This models the legacy WD loader using QEMU without any board peripherals.
Stop before driver probes. The separate armmp guest tests Debian userspace.
"""
import gzip
import hashlib
import os
from pathlib import Path
import select
import struct
import subprocess as sp
import sys
import tempfile
import zlib

MIB = 1024 * 1024
IMAGE = 0x8000
STAGED = 0x00A00000
RAMDISK = 0x00F00000
ENTRY = {"6.12.123": IMAGE, "7.3.11": 0x02008000}


def validate(blob, kind, load, entry):
    magic, crc, _, n, addr, pc, dcrc, system, arch, typ, comp = struct.unpack_from(">7I4B", blob)
    assert magic == 0x27051956 and (system, arch, typ, comp) == (5, 2, kind, int(kind == 3))
    assert (addr, pc) == (load, entry), f"Unexpected load/entry {addr:#x}/{pc:#x}"
    assert len(blob) == 64 + n
    assert zlib.crc32(blob[:4] + bytes(4) + blob[8:64]) == crc
    assert zlib.crc32(blob[64:]) == dcrc


def tags(rd, length):
    # Synthetic ATAG_CORE, MEM, INITRD2 and CMDLINE. No claim of exact WD bootargs.
    def tag(t, raw):
        return struct.pack("<II", 2 + (len(raw) + 3) // 4, t) + raw + bytes(-len(raw) % 4)

    return (tag(0x54410001, struct.pack("<III", 1, 4096, 0))
            + tag(0x54410002, struct.pack("<II", 512 * MIB, 0))
            + tag(0x54420005, struct.pack("<II", rd, length))
            + tag(0x54410009, b"console=ttyS0,115200 root=/dev/ram\0") + bytes(8))


class Emulator:
    """GDB remote packets over this child process's stdin/stdout only."""

    def __init__(self, process):
        self.p = process

    def receive(self, n):
        if not select.select([self.p.stdout], [], [], 20)[0]:
            raise TimeoutError("QEMU failed to reach the expected stop")
        data = os.read(self.p.stdout.fileno(), n)
        if not data:
            raise RuntimeError("QEMU exited before replying")
        return data

    def packet(self, cmd):
        raw = cmd.encode()
        self.p.stdin.write(b"$" + raw + b"#%02x" % (sum(raw) % 256))
        assert self.receive(1) == b"+"
        data = b""
        while b"#" not in data or len(data) < data.index(b"#") + 3:
            data += self.receive(8192)
        assert data[:1] == b"$" and data[-3:-2] == b"#"
        assert int(data[-2:], 16) == sum(data[1:-3]) % 256
        self.p.stdin.write(b"+")
        return data[1:-3].decode()

    def read(self, addr, n):
        result = b"".join(bytes.fromhex(self.packet(f"m{addr+i:x},{min(n-i,1792):x}"))
                          for i in range(0, n, 1792))
        assert len(result) == n
        return result

    def registers(self):
        return struct.unpack_from("<16I", bytes.fromhex(self.packet("g")))


def initrd_properties(fdt):
    magic, n, pos, strings = struct.unpack_from(">4I", fdt)
    assert magic == 0xD00DFEED and n == len(fdt)
    nodes = []
    while pos < n:
        token, = struct.unpack_from(">I", fdt, pos)
        pos += 4
        if token == 1:
            end = fdt.index(0, pos)
            nodes.append(fdt[pos:end])
            pos = (end + 4) & ~3
        elif token == 2:
            nodes.pop()
        elif token == 3:
            size, offset = struct.unpack_from(">II", fdt, pos)
            pos += 8
            name = fdt[strings+offset:].split(b"\0", 1)[0]
            if nodes == [b"", b"chosen"] and name.startswith(b"linux,initrd-"):
                yield name.decode(), int.from_bytes(fdt[pos:pos+size], "big")
            pos = (pos + size + 3) & ~3
        elif token == 9:
            return
        else:
            assert token == 4


def replay(kernel, ram, rd, digest, length, work):
    entry = struct.unpack_from(">I", kernel, 20)[0]
    payload = ram[64:]
    # Test the payload immediately after a legacy header and at the base
    # itself. The ramdisk header's load field does not prove placement.
    files = [("stage", STAGED, kernel), ("kernel", entry, kernel[64:]),
             ("tags", 0x100, tags(rd, len(payload)))]
    if rd == RAMDISK + 64:
        files.append(("rd", RAMDISK, ram))
    else:
        files.append(("rd", rd, payload))
    args = ["qemu-system-arm", "-M", "none", "-cpu", "cortex-a9", "-m", "512M",
            "-display", "none", "-nodefaults", "-nic", "none", "-monitor", "none",
            "-gdb", "stdio", "-S"]
    for name, address, data in files:
        (work / name).write_bytes(data)
        args += ["-device", f"loader,file={name},force-raw=on,addr={address:#x}"]
    args += ["-device", f"loader,addr={entry:#x},cpu-num=0"]
    with sp.Popen(args, cwd=work, stdin=sp.PIPE, stdout=sp.PIPE, bufsize=0) as p:
        try:
            cpu = Emulator(p)
            assert cpu.packet("?").startswith(("T", "S"))
            assert cpu.registers()[15] == entry
            regs = bytes.fromhex(cpu.packet("g"))
            state = struct.pack("<III", 0, 0xFFFFFFFF, 0x100) + regs[12:]
            assert cpu.packet("G" + state.hex()) == "OK"
            assert cpu.registers()[2] == 0x100 and cpu.read(rd, len(payload)) == payload
            # Step off the zImage entry before breaking at the raw Image entry.
            assert cpu.packet("s").startswith(("T05", "S05"))
            assert cpu.packet(f"Z1,{IMAGE:x},4") == "OK"
            assert cpu.packet("c").startswith(("T05", "S05"))
            regs = cpu.registers()
            assert regs[15] == IMAGE
            assert hashlib.sha256(cpu.read(IMAGE, length)).hexdigest() == digest, "Wrong ARM Image in RAM"
            dt = regs[2]
            size, = struct.unpack(">I", cpu.read(dt + 4, 4))
            assert 0 < size < MIB
            assert dict(initrd_properties(cpu.read(dt, size))) == {
                "linux,initrd-start": rd, "linux,initrd-end": rd + len(payload)}
            after = cpu.read(rd, len(payload))
        finally:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=3)
                except sp.TimeoutExpired:
                    p.kill()
    # The kernel reserves whole pages for the initrd after reserving the DTB.
    start = rd & ~4095
    end = (rd + len(payload) + 4095) & ~4095
    assert dt + size <= start or dt >= end, f"DTB at {dt:#x} overlaps initrd pages at {rd:#x}"
    assert after == payload, f"Decompressor changed the ramdisk at {rd:#x}"
    assert gzip.decompress(after), "Empty USB initramfs"
    print(f"WD ARM handoff passed: entry={entry:#010x} initrd={rd:#010x} "
          f"dtb={dt:#010x} Image={digest} ramdisk intact")


def main(version):
    kernel = Path("boot-check/uImage").read_bytes()
    ram = Path("boot-check/uRamdisk").read_bytes()
    validate(kernel, 2, ENTRY[version], ENTRY[version])
    validate(ram, 3, 0xE00000, 0)
    assert STAGED + len(kernel) <= RAMDISK, "Staged uImage overlaps the ramdisk"
    digest, size = Path("/kernel/arm-image.txt").read_text().split()
    length = int(size)
    assert 0 < length <= RAMDISK - IMAGE
    with tempfile.TemporaryDirectory() as work:
        for address in (RAMDISK + 64, RAMDISK):
            replay(kernel, ram, address, digest, length, Path(work))


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Assertions must be enabled")
    main(sys.argv[1])
