#!/bin/sh
# Validate the actual DTB that is appended to the legacy zImage.
set -eu
dtb=${1:?Missing board DTB}
bus=/soc/internal-regs
flash=$bus/spi@10600/spi-flash@0
port=$bus/ethernet@f0000/ethernet-port@0

expect() {
    actual=$(fdtget "$dtb" "$1" "$2")
    if [ "$actual" != "$3" ]; then
        echo "$1 $2: expected '$3', got '$actual'" >&2
        exit 1
    fi
}

expect / compatible "wd,cloud-gen2 marvell,a375-db marvell,armada375"
expect /memory@0 reg "0 536870912"
for node in sata@a0000 usb@54000 usb@58000 ethernet@f0000 ethernet@f0000/ethernet-port@0 spi@10600 crypto@90000; do
    expect "$bus/$node" status okay
done
expect "$bus/sata@a0000" nr-ports 1
expect "$port" phy-mode rgmii-id
expect "$bus/crypto@90000" compatible marvell,armada-375-crypto
expect "$bus/rtc@10300" compatible marvell,orion-rtc
test "$(fdtget -d okay "$dtb" "$bus/rtc@10300" status)" = okay
expect "$flash" compatible jedec,spi-nor
expect "$flash" spi-max-frequency 108000000
expect "$flash/partitions" compatible fixed-partitions
expect "$flash/partitions/partition@0" label u-boot
expect "$flash/partitions/partition@0" reg "0 1048576"

# Leave root selection to early userspace and MAC acquisition to the flash reader.
for pair in "/chosen bootargs" "/aliases ethernet0" "$port mac-address" "$port local-mac-address"; do
    if fdtget "$dtb" "${pair% *}" "${pair#* }" >/dev/null 2>&1; then
        echo "Unexpected board override: $pair" >&2
        exit 1
    fi
done

gpio0=$(fdtget "$dtb" "$bus/gpio@18100" phandle)
gpio1=$(fdtget "$dtb" "$bus/gpio@18140" phandle)
pins=$bus/pinctrl@18000/btn-reset-pins
expect "$pins" marvell,pins mpp44
expect "$pins" marvell,function gpio
expect /gpio-keys compatible gpio-keys
expect /gpio-keys pinctrl-0 "$(fdtget "$dtb" "$pins" phandle)"
expect /gpio-keys/btn-reset gpios "$gpio1 12 0"
expect /gpio-keys/btn-reset linux,code 408
for alias in led-boot led-failsafe led-upgrade; do
    expect /aliases "$alias" /gpio-leds/system-red
done
expect /gpio-leds/system-red label red:sys
expect /gpio-leds/system-red gpios "$gpio0 20 0"
expect /gpio-leds/system-green label green:sys
expect /gpio-leds/system-green gpios "$gpio1 11 0"
expect /gpio-leds/system-blue label blue:hdd
expect /gpio-leds/system-blue gpios "$gpio0 22 0"
echo "Compiled Armada 375 board checks passed"
