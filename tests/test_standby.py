"""Exercise the shutdown helper with synthetic Linux metadata and no real device."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "usb/wdmc2-standby").read_text()
HOOK = "usr/lib/systemd/system-shutdown/wdmc2-standby"
PID1 = "/usr/lib/systemd/systemd"
STATE = "run/wdmc2-standby"
SOC = "sys/devices/platform/soc/soc:internal-regs/"
PORT = SOC + "f10a0000.sata"
SCSI = PORT + "/ata2/host2/target2:0:0/2:0:0:0"
DISK = SCSI + "/block/sdc"
USB = SOC + "f1054000.usb/usb2/2-1/host0/target0:0:0/0:0:0:0/block/sda"
POLICY = SCSI + "/scsi_disk/2:0:0:0/manage_"
FLAG = POLICY + "system_start_stop"
STATS = "17 0 85 0 0 0 0 0 0 0 0 0 0 0 0 0 0"

# Keep all path lookups inside a new fixture. Simulate PID 1, ownership,
# filesystem types and descriptor metadata. Check the sole write destination.
SHIMS = r"""
test "$PWD" = "$FIXTURE" && test "$PWD" != / || exit 90
id() { echo 0; }
systemctl() { cat manager; exit 1; }
stat() {
    case "$1" in
        -f) cat "fs-$4" ;;
        -L) cat "$4" ;;
        *) command stat "$@" | sed 's/^[0-9]*:[0-9]*:/0:0:/' ;;
    esac
}
"""
WRITE = "printf '1\\n' > \"$flag\""
GUARD = r"""
[ "$flag" = "$FIXTURE/$ONLY_TARGET" ] || exit 91
[ "$(readlink -e "$flag")" = "$flag" ] || exit 92
"""
if SOURCE.count("\ncd /\n") != 1 or SOURCE.count(WRITE) != 1:
    raise RuntimeError("Cannot isolate the HDD spin-down helper")
SCRIPT = SOURCE.replace("\ncd /\n", SHIMS).replace(WRITE, GUARD + WRITE)


@unittest.skipUnless(sys.platform == "linux", "Linux metadata fixtures")
class Standby(unittest.TestCase):
    def put(self, path, value):
        f = self.base / path
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(f"{value}\n")
        return f

    def link(self, path, dest):
        f = self.base / path
        f.parent.mkdir(parents=True, exist_ok=True)
        f.unlink(missing_ok=True)
        f.symlink_to(dest)

    def mount_state(self, verb=None):
        exe = PID1 + ("-shutdown" if verb else "")
        self.link("proc/1/exe", exe)
        self.put("proc/1/cmdline", exe + "\0" + (verb or "") + "\0--timeout=90s\0")
        opts = "ro" if verb else "rw"
        mounts = f"1 0 8:2 / / {opts},noatime - ext4 /dev/sda2 {opts}"
        if not verb:
            mounts += "\n2 1 8:1 / /boot ro,relatime - vfat /dev/sda1 ro"
        self.put("proc/1/mountinfo", mounts)
        self.put("proc/swaps", "Filename Type Size Used Priority" +
                 ("" if verb else "\n/dev/zram0 partition 1024 0 -1"))

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.flag = self.base / FLAG
        self.state = self.base / STATE
        self.put(HOOK, SOURCE).chmod(0o755)
        (self.base / "run").mkdir()
        (self.base / "run").chmod(0o755)
        for name, fs in (("proc", "proc"), ("sys", "sysfs"), ("run", "tmpfs")):
            self.put("fs-" + name, fs)
        self.link("proc/self", "1")
        self.link("proc/1/ns/mnt", "mnt:[41]")
        (self.base / "proc/1/fd").mkdir()
        self.put("proc/sys/kernel/random/boot_id", "boot-A")
        self.put("proc/uptime", "1000.01 0.01")
        self.put("manager", "stopping")
        self.mount_state()
        self.put("sys/firmware/devicetree/base/compatible", "wd,cloud-gen2\0marvell,armada375\0")
        self.link("sys/block/sdc", self.base / DISK)
        self.link("sys/block/sda", self.base / USB)
        self.link("sys/bus/platform/drivers/sata_mv/f10a0000.sata", self.base / PORT)
        self.link(DISK + "/device", self.base / SCSI)
        for name, value in {"diskseq": 7, "removable": 0, "queue/rotational": 1,
                            "size": 1000000, "stat": STATS, "dev": "8:32"}.items():
            self.put(DISK + "/" + name, value)
        self.put(USB + "/diskseq", 3)
        self.put(USB + "/removable", 1)
        for name, value in {"type": 0, "state": "running", "power/control": "on",
                            "wwid": "naa.5000000000000001", "power/runtime_status": "active",
                            "scsi_generic/sg2/dev": "21:2", "bsg/2:0:0:0/dev": "249:2"}.items():
            self.put(SCSI + "/" + name, value)
        for name, value in [("system_start_stop", 0), ("shutdown", 1), ("restart", 0), ("runtime_start_stop", 1)]:
            self.put(POLICY + name, value).chmod(0o644)
        self.link("sys/dev/block/8:32", self.base / DISK)
        (self.base / DISK / "holders").mkdir()
        for n in (1, 2):
            p = f"{DISK}/sdc{n}"
            for attr, value in [("partition", n), ("size", 4096), ("start", 8192*n), ("dev", f"8:{32+n}")]:
                self.put(p + "/" + attr, value)
            (self.base / p / "holders").mkdir()
            self.link(f"sys/dev/block/8:{32+n}", self.base / p)
            p = f"{USB}/sda{n}"
            self.put(p + "/dev", f"8:{n}")
            self.link(f"sys/dev/block/8:{n}", self.base / p)

    def invoke(self, *args, code=SCRIPT):
        return subprocess.run(["sh", "-c", code, "/" + HOOK, *args], cwd=self.base,
                              env={"FIXTURE": str(self.base), "ONLY_TARGET": FLAG, "PATH": "/usr/bin:/bin"},
                              text=True, capture_output=True, timeout=10)

    def call(self, *args, reject=False, **kwargs):
        result = self.invoke(*args, **kwargs)
        self.assertNotIn(result.returncode, [90, 91, 92], result.stderr)
        self.assertEqual(result.returncode == 0, not reject, (args, result.stdout, result.stderr))

    def prepare(self, verb="poweroff"):
        self.call("--remember")
        self.assertFalse((self.state / "ticket").exists())
        self.call("--prepare")
        self.assertEqual(self.flag.read_text(), "0\n")
        self.mount_state(verb)

    def test_exited_parallel_hook(self):
        self.prepare()
        self.put("proc/12/status", "State:\tZ (zombie)\nPid:\t12\nThreads:\t1")
        self.call("poweroff")
        self.assertEqual(self.flag.read_text(), "1\n")

    def test_no_namespace_while_running(self):
        self.call("--remember")
        self.put("proc/12/status", "State:\tZ (zombie)\nPid:\t12\nThreads:\t1")
        self.call("--prepare", reject=True)
        self.assertFalse((self.state / "ticket").exists())

    def test_older_driver(self):
        (self.base / (POLICY + "restart")).unlink()
        self.prepare("halt")
        self.put("proc/uptime", "1179.75 0.01")
        self.call("halt")
        self.assertEqual(self.flag.read_text(), "1\n")

    def test_single_claim(self):
        self.prepare()
        with ThreadPoolExecutor(max_workers=2) as pool:
            results = list(pool.map(self.invoke, ["poweroff", "poweroff"]))
        self.assertEqual(sorted(r.returncode for r in results), [0, 1])
        self.assertEqual(self.flag.read_text(), "1\n")
        self.flag.write_text("0\n")
        self.call("poweroff", reject=True)
        self.assertEqual(self.flag.read_text(), "0\n")

    def test_disarmed(self):
        for args in [(), ("--check",), ("halt",), ("poweroff",), ("bad",), ("--remember", "extra")]:
            self.call(*args)
        self.assertFalse(self.state.exists())
        self.assertEqual(self.flag.read_text(), "0\n")

    def test_restart(self):
        self.prepare()
        for verb in ("reboot", "kexec"):
            self.mount_state(verb)
            self.call(verb)
        self.assertFalse((self.state / "claimed").exists())
        self.assertEqual(self.flag.read_text(), "0\n")

    def test_manual_stop(self):
        self.call("--remember")
        self.put("manager", "running")
        self.call("--prepare", reject=True)
        self.assertFalse((self.state / "ticket").exists())

    def test_disk_replaced_during_runtime(self):
        self.call("--remember")
        self.put(SCSI + "/wwid", "naa.5000000000000002")
        self.call("--prepare", reject=True)
        self.assertFalse((self.state / "ticket").exists())

    def test_wrong_root_before_shutdown(self):
        self.put("proc/1/mountinfo", "1 0 8:33 / / rw,noatime - ext4 /dev/sdc1 rw")
        self.call("--remember", reject=True)
        self.assertFalse(self.state.exists())

    def test_missing_prepare(self):
        self.call("--remember")
        self.mount_state("poweroff")
        self.call("poweroff")
        self.assertEqual(self.flag.read_text(), "0\n")

    def test_mount_before_prepare(self):
        self.call("--remember")
        self.put(DISK + "/holders/md0", "active")
        self.call("--prepare", reject=True)
        self.assertFalse((self.state / "ticket").exists())

    def test_hidden_mount(self):
        self.prepare()
        self.link("proc/41/ns/mnt", "mnt:[42]")
        self.put("proc/41/mountinfo", "4 1 8:34 / /data ro - ext4 /dev/sdc2 ro")
        (self.base / "proc/41/fd").mkdir()
        self.call("poweroff", reject=True)
        self.assertEqual(self.flag.read_text(), "0\n")

    def test_extra_target(self):
        self.prepare()
        more = self.base / SCSI / "block/sdd"
        more.mkdir()
        self.link("sys/block/sdd", more)
        self.call("poweroff", reject=True)
        self.assertEqual(self.flag.read_text(), "0\n")

    def test_redirected_attribute(self):
        self.prepare()
        other = self.put("other", "0")
        self.link(FLAG, other)
        self.call("poweroff", reject=True)
        self.assertEqual(other.read_text(), "0\n")

    def test_failed_readback(self):
        self.prepare()
        self.call("poweroff", reject=True, code=SCRIPT.replace(WRITE, ":"))
        self.assertEqual(self.flag.read_text(), "0\n")


def reject_change(path, value):
    def test(self):
        self.prepare()
        if path == "fd":
            self.link("proc/1/fd/22", self.put("meta", value))
        else:
            self.put(path, value)
        self.call("poweroff", reject=True)
        self.assertEqual(self.flag.read_text(), "0\n")
    return test


for label, (path, data) in {
    "live_task": ("proc/12/status", "State: S (sleeping)\nPid: 12\nThreads: 1"),
    "live_threads": ("proc/12/status", "State: Z (zombie)\nPid: 12\nThreads: 2"),
    "missing_status": ("proc/12/other", ""),
    "partial_status": ("proc/12/status", "State: Z (zombie)\nPid: 12"),
    "wrong_pid": ("proc/12/status", "State: Z (zombie)\nPid: 13\nThreads: 1"),
    "duplicate_status": ("proc/12/status", "State: S\nState: Z\nPid: 12\nThreads: 1"),
    "changed_disk": (SCSI + "/wwid", "naa.5000000000000002"),
    "no_wwid": (SCSI + "/wwid", ""),
    "capacity": (DISK + "/size", "990000"),
    "non_rotational": (DISK + "/queue/rotational", "0"),
    "removable": (DISK + "/removable", "1"),
    "suspended": (SCSI + "/power/runtime_status", "suspended"),
    "changed_partitions": (DISK + "/sdc2/start", "2048"),
    "holder": (DISK + "/holders/md0", "active"),
    "partition_holder": (DISK + "/sdc1/holders/dm-0", "active"),
    "swap": ("proc/swaps", "Filename Type Size Used Priority\n/dev/sdc1 partition 99 0 -1"),
    "diskseq": (DISK + "/diskseq", 24),
    "usb_change": (USB + "/diskseq", 26),
    "wrong_board": ("sys/firmware/devicetree/base/compatible", "other-device"),
    "wrong_boot": ("proc/sys/kernel/random/boot_id", "boot-B"),
    "disk_root": ("proc/1/mountinfo", "1 0 8:33 / / ro,noatime - ext4 /dev/sdc1 ro"),
    "rw_root": ("proc/1/mountinfo", "1 0 8:2 / / rw,noatime - ext4 /dev/sda2 rw"),
    "restart": (POLICY + "restart", 1),
    "shutdown": (POLICY + "shutdown", 0),
    "runtime": (POLICY + "runtime_start_stop", 0),
    "read": (DISK + "/stat", STATS.replace("17", "18")),
    "writes": (DISK + "/stat", "17 0 85 0 1 0 8 0 0 0 0 0 0 0 0 0 0"),
    "inflight": (DISK + "/stat", "17 0 85 0 0 0 0 0 1 0 0 0 0 0 0 0 0"),
    "malformed": (DISK + "/stat", ""),
    "expired": ("proc/uptime", "1180.01 1.00"),
    "time": ("proc/uptime", "999.00 1.00"),
    "wrong_verb": ("proc/1/cmdline", PID1 + "-shutdown\0reboot\0"),
    "ticket": (STATE + "/ticket", "1000\nwrong"),
    "script_change": (HOOK, "changed"),
    "nonvolatile_permit": ("fs-run", "ext2/ext3"),
    "block": ("fd", "block special file 8:21"),
    "sg": ("fd", "character special file 15:2"),
    "bsg": ("fd", "character special file f9:2"),
}.items():
    setattr(Standby, "test_deny_" + label, reject_change(path, data))


if __name__ == "__main__":
    unittest.main()
