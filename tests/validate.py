"""Read-only checks for WD My Cloud Gen 2 build inputs. No root or kernel tree needed."""

from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
BUILT_INS = """
ARCH_MVEBU MACH_ARMADA_375 ARM_APPENDED_DTB ARM_ATAG_DTB_COMPAT
BLK_DEV_INITRD RD_GZIP DEVTMPFS SCSI BLK_DEV_SD ATA SATA_MV EFI_PARTITION
USB_STORAGE USB_XHCI_HCD USB_XHCI_PLATFORM USB_EHCI_HCD USB_EHCI_HCD_ORION
EXT4_FS VFAT_FS MVPP2 MARVELL_PHY SPI_ORION MTD_OF_PARTS MTD_SPI_NOR
RTC_DRV_MV LEDS_GPIO CRYPTO_DEV_MARVELL_CESA PINCTRL_ARMADA_375
GPIOLIB GPIO_MVEBU INPUT
""".split()


def check_shell():
    scripts = {
        "bash": (
            "build.sh", "build_initramfs.sh", "tests/build-kernel.sh", "inc/helpers.sh", "inc/kernel.sh",
            "inc/rootfs.sh", "tweaks/usr/lib/armbian/armbian-ramlog",
            "tweaks/usr/lib/armbian/armbian-zram-config",
        ),
        "sh": (
            "docker/builder.sh", "tests/builder-smoke.sh", "tests/trixie-metadata.sh",
            "tweaks/etc/rc.local",
            "tweaks/etc/cron.daily/armbian-ram-logging",
        ),
    }
    for shell, paths in scripts.items():
        for path in paths:
            subprocess.run([shell, "-n", path], cwd=ROOT, check=True)
    print("Shell syntax passed for all listed scripts")


def check_config(path):
    settings = {}
    for line in path.read_text().splitlines():
        match = re.fullmatch(r"(?:# )?CONFIG_(\w+)(?:=(.*)| is not set)", line)
        if match:
            key, value = match.groups()
            if key in settings:
                raise ValueError(f"{path.name} repeats CONFIG_{key}")
            settings[key] = value or "n"
    missing = [key for key in BUILT_INS if settings.get(key) != "y"]
    if missing:
        raise ValueError(f"{path.name} needs built-in support for {', '.join(missing)}")
    if settings.get("SECURITY") != "n":
        raise ValueError(f"{path.name} must keep CONFIG_SECURITY disabled")
    print(f"{path.name} passed {len(BUILT_INS)} built-in checks and the security setting")


def check_board(path):
    # Check source conventions only. The build must also inspect the compiled DTB.
    source = re.sub(r"/\*.*?\*/|//[^\n]*", "", path.read_text(), flags=re.S)
    if not re.search(r'^\s*#include\s+"armada-375\.dtsi"', source, re.M):
        raise ValueError("Missing Armada 375 include")
    if not re.search(r'\bcompatible\s*=[^;]*"marvell,armada375"', source):
        raise ValueError("Missing Armada 375 compatibility")
    for label in ("sata", "usb1", "usb2", "ethernet", "eth0", "spi0"):
        node = re.search(rf"&{label}\s*\{{([^{{}}]*)", source)
        if not node or not re.search(r'status\s*=\s*"okay"\s*;', node[1]):
            raise ValueError(f"Expected enabled &{label} in board source")
        if label == "sata" and not re.search(r"nr-ports\s*=\s*<\s*1\s*>\s*;", node[1]):
            raise ValueError("Expected one SATA port")
    if not re.search(r"spi-max-frequency\s*=\s*<\s*108000000\s*>\s*;", source):
        raise ValueError("Expected a 108 MHz SPI flash limit")
    print(f"{path.name} passed source checks")


def main():
    check_shell()
    check_board(ROOT / "dts/armada-375-wdmc-gen2.dts")
    check_config(ROOT / "config/linux-6.12.y.config")
    candidate = ROOT / "config/linux-7.3.y.config"
    if candidate.exists():
        check_config(candidate)
    else:
        print("7.3 configuration not present yet. Only 6.12 was checked.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
