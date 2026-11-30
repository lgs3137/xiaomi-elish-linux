#!/bin/sh
# Program the BT BDADDR into the QCA6390 before bluetoothd starts.
NV=/mnt/vendor/persist/bluetooth/.bt_nv.bin
BTMGMT=/usr/bin/btmgmt
WANT="${1:-}"

[ -x "$BTMGMT" ] || exit 0

run_btmgmt() {
    if command -v timeout >/dev/null 2>&1; then
        (sleep 2) | timeout -k 1 4 "$BTMGMT" "$@"
    else
        (sleep 2) | "$BTMGMT" "$@"
    fi
}

get_addr() {
    if command -v hciconfig >/dev/null 2>&1; then
        addr="$(hciconfig hci0 2>/dev/null | sed -n 's/.*BD Address:[[:space:]]*\([0-9A-Fa-f:]*\).*/\1/p' | head -n1 | tr 'a-f' 'A-F')"
        if [ -n "$addr" ]; then
            printf '%s\n' "$addr"
            return
        fi
    fi
    if [ -r /sys/class/bluetooth/hci0/address ]; then
        cat /sys/class/bluetooth/hci0/address 2>/dev/null | tr 'a-f' 'A-F'
        return
    fi
    run_btmgmt --index 0 info 2>/dev/null | sed -n 's/^[[:space:]]*addr \([0-9A-Fa-f:]*\).*/\1/p' | head -n1 | tr 'a-f' 'A-F'
}

for i in $(seq 1 15); do
    if [ ! -d /sys/class/bluetooth/hci0 ]; then
        sleep 1
        continue
    fi

    cur="$(get_addr)"
    if [ -n "$cur" ] && [ "$cur" != "00:00:00:00:00:00" ] && [ "$cur" != "00:00:00:00:5A:AD" ]; then
        exit 0
    fi

    mac="$WANT"
    if [ -z "$mac" ]; then
        [ -r "$NV" ] || { sleep 1; continue; }
        mac="$(od -An -tx1 -N6 "$NV" | tr ' ' ':' | sed 's/^://')"
        [ -n "$mac" ] || { sleep 1; continue; }
    fi

    if run_btmgmt --index 0 public-addr "$mac" 2>/dev/null; then
        for w in 1 2 3 4 5; do
            sleep 1
            cur="$(get_addr)"
            if [ -n "$cur" ] && [ "$cur" != "00:00:00:00:00:00" ] && [ "$cur" != "00:00:00:00:5A:AD" ]; then
                run_btmgmt --index 0 power on 2>/dev/null || true
                exit 0
            fi
        done
        exit 0
    fi
    sleep 1
done
exit 1
