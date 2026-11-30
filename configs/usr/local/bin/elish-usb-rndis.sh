#!/bin/sh
# Configure USB Gadget RNDIS via ConfigFS and assign 172.16.42.1/24
set -e

GADGET_DIR="/sys/kernel/config/usb_gadget/elish_rndis"
DEFAULT_IP="${ELISH_RNDIS_IP:-172.16.42.1/24}"

load_modules() {
    modprobe configfs 2>/dev/null || true
    modprobe libcomposite 2>/dev/null || true
    modprobe usb_f_rndis 2>/dev/null || true
}

ensure_configfs() {
    if ! grep -q " /sys/kernel/config configfs " /proc/mounts 2>/dev/null; then
        mkdir -p /sys/kernel/config
        mount -t configfs none /sys/kernel/config
    fi
}

find_udc() {
    local udc="" i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        udc="$(ls /sys/class/udc 2>/dev/null | head -n1 || true)"
        [ -n "$udc" ] && { echo "$udc"; return 0; }
        sleep 1
    done
    return 1
}

start_rndis() {
    load_modules
    ensure_configfs

    local udc
    udc="$(find_udc)" || { echo "elish-usb-rndis: no UDC found in /sys/class/udc" >&2; exit 1; }

    # If already bound, just ensure IP is configured
    if [ -d "$GADGET_DIR" ] && [ -s "$GADGET_DIR/UDC" ]; then
        configure_net
        exit 0
    fi

    mkdir -p "$GADGET_DIR"
    cd "$GADGET_DIR"

    echo 0x1d6b > idVendor   # Linux Foundation
    echo 0x0104 > idProduct  # Multifunction Composite Gadget
    echo 0x0100 > bcdDevice
    echo 0x0200 > bcdUSB
    echo 0xEF   > bDeviceClass
    echo 0x02   > bDeviceSubClass
    echo 0x01   > bDeviceProtocol

    mkdir -p strings/0x409
    local serial="0123456789"
    if [ -r /sys/devices/soc0/serial_number ]; then
        serial="$(cat /sys/devices/soc0/serial_number 2>/dev/null || echo 0123456789)"
    elif [ -r /etc/machine-id ]; then
        serial="$(cut -c1-12 /etc/machine-id)"
    fi
    echo "$serial" > strings/0x409/serialnumber
    echo "Xiaomi" > strings/0x409/manufacturer
    echo "Xiaomi Pad 5 Pro (elish) RNDIS" > strings/0x409/product

    # Microsoft OS descriptors for automatic Windows 11 RNDIS driver binding
    echo 1       > os_desc/use
    echo 0xcd    > os_desc/b_vendor_code
    echo MSFT100 > os_desc/qw_sign

    mkdir -p functions/rndis.usb0
    echo RNDIS   > functions/rndis.usb0/os_desc/interface.rndis/compatible_id
    echo 5162001 > functions/rndis.usb0/os_desc/interface.rndis/sub_compatible_id

    mkdir -p configs/c.1/strings/0x409
    echo "RNDIS" > configs/c.1/strings/0x409/configuration
    echo 500 > configs/c.1/MaxPower

    ln -sf functions/rndis.usb0 configs/c.1/
    ln -sf configs/c.1 os_desc/

    echo "$udc" > UDC
    configure_net
}

configure_net() {
    local iface="" i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        if [ -r "$GADGET_DIR/functions/rndis.usb0/ifname" ]; then
            iface="$(cat "$GADGET_DIR/functions/rndis.usb0/ifname" 2>/dev/null || true)"
        fi
        [ -n "$iface" ] && [ -d "/sys/class/net/$iface" ] && break
        sleep 0.5
    done

    if [ -z "$iface" ] || [ ! -d "/sys/class/net/$iface" ]; then
        echo "elish-usb-rndis: RNDIS network interface did not appear" >&2
        exit 1
    fi

    if command -v ip >/dev/null 2>&1; then
        ip link set "$iface" up
        ip addr replace "$DEFAULT_IP" dev "$iface"
    elif command -v ifconfig >/dev/null 2>&1; then
        ifconfig "$iface" "${DEFAULT_IP%/*}" netmask 255.255.255.0 up
    fi
    echo "elish-usb-rndis: $iface configured with $DEFAULT_IP"
}

stop_rndis() {
    [ -d "$GADGET_DIR" ] || exit 0
    cd "$GADGET_DIR"
    [ -w UDC ] && echo "" > UDC 2>/dev/null || true
    rm -f os_desc/c.1 configs/c.1/rndis.usb0 2>/dev/null || true
    rmdir configs/c.1/strings/0x409 configs/c.1 functions/rndis.usb0 strings/0x409 "$GADGET_DIR" 2>/dev/null || true
}

case "${1:-start}" in
    start) start_rndis ;;
    stop)  stop_rndis ;;
    restart) stop_rndis; start_rndis ;;
    *) echo "Usage: $0 {start|stop|restart}" >&2; exit 1 ;;
esac
