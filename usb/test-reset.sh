#!/bin/sh
# Run via SSH inside disposable ARM guests only. Never copied into the image.
set -eu
mode=$1
boot=$2
unit=wdmc2-reset-arm.service
helper=/usr/local/libexec/wdmc2-reset-arm
override=/run/systemd/logind.conf.d/95-wdmc2-hold.conf
check_policy() {
    for key in HandleRebootKey HandleRebootKeyLongPress; do
        value=$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 \
            org.freedesktop.login1.Manager "$key")
        expected=ignore
        if [ "$key" = HandleRebootKeyLongPress ]; then expected=$1; fi
        test "$value" = "s \"$expected\""
    done
}

# The virt board has no WD switch. Even after a previous arming, a new
# boot must start disarmed and remain usable without that device.
test ! -e /sys/firmware/devicetree/base/gpio-keys/btn-reset
test ! -e "$override"
check_policy ignore
case "$mode" in
    diagnostic)
        test ! -e "$helper"
        test "$(systemctl show "$unit" -p LoadState --value)" = not-found
        ;;
    operational)
        test -x "$helper"
        test "$(systemctl is-enabled "$unit")" = enabled
        test "$(systemctl show "$unit" -p Result --value)" = success
        if [ "$boot" = first ]; then
            # Exercise just the post-probe policy against the guest's real
            # logind. This does not simulate physical button events.
            sed -n '/^property() {$/,$p' "$helper" | sh -se
            test -f "$override"
            check_policy reboot
            echo "Operational post-probe logind policy passed"
        fi
        ;;
    *) exit 2 ;;
esac
echo "USB reset $mode on $boot boot: no WD input, initially disarmed"
