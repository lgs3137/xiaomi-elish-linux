#!/usr/bin/env bash
# Generic One-Click Installer for Xiaomi Pad 5 Pro (xiaomi-elish) Drivers & Configs
# Works both on a live target Linux system (/) and offline against a rootfs (--root <dir>).
# Supports Arch/ALARM, Debian/Ubuntu/Deepin (systemd), and Alpine/postmarketOS (OpenRC).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Auto-detect whether running inside an extracted driver package or inside the source repo
if [ -d "$SCRIPT_DIR/rootfs" ]; then
    PKG_MODE=1
    ROOTFS_SRC="$SCRIPT_DIR/rootfs"
    FSTAB_TMPL="$SCRIPT_DIR/templates/fstab.elish"
else
    PKG_MODE=0
    PROJ_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
    FSTAB_TMPL="$PROJ_ROOT/configs/etc/fstab"
fi

TARGET_ROOT="/"
PANEL="csot"
TARGET_USER=""
WIFI_MAC=""
BT_MAC=""
WIFI_SSID=""
WIFI_PSK=""
ROOT_PASS=""
MASK_SLEEP=0
SKIP_BOOT=0
SKIP_FSTAB=0
SKIP_VERIFY=0
KERNEL_OUT="${KERNEL_OUT:-}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]
  --root <dir>           Install into target rootfs directory (default: /)
  --panel <csot|boe>     Display panel DTB in simpleinit.uefi.cfg (default: csot)
  --user <username>      Add user to input/audio/video groups & copy desktop dotfiles
  --wifi-mac <MAC>       Hardcode factory Wi-Fi MAC in 10-ath11k.link (optional)
  --bt-mac <MAC>         Hardcode factory BT MAC in elish-btaddr override (optional)
  --wifi-ssid <SSID>     Pre-configure iwd Wi-Fi network SSID (optional)
  --wifi-psk <PSK>       Pre-configure iwd Wi-Fi passphrase (optional)
  --root-pass <PASS>     Set/unlock root password (recommended for WSL rootfs)
  --mask-sleep           Mask sleep/suspend targets (recommended: SLPI breaks on s2idle)
  --skip-boot            Skip installing /boot (ESP) files
  --skip-fstab           Skip merging PARTLABEL entries into /etc/fstab
  --skip-verify          Skip running post-install verification report
  -h, --help             Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --root) TARGET_ROOT="${2%/}"; [ -z "$TARGET_ROOT" ] && TARGET_ROOT="/"; shift 2 ;;
        --panel) PANEL="$2"; shift 2 ;;
        --user) TARGET_USER="$2"; shift 2 ;;
        --wifi-mac) WIFI_MAC="$2"; shift 2 ;;
        --bt-mac) BT_MAC="$2"; shift 2 ;;
        --wifi-ssid) WIFI_SSID="$2"; shift 2 ;;
        --wifi-psk) WIFI_PSK="$2"; shift 2 ;;
        --root-pass) ROOT_PASS="$2"; shift 2 ;;
        --mask-sleep) MASK_SLEEP=1; shift ;;
        --skip-boot) SKIP_BOOT=1; shift ;;
        --skip-fstab) SKIP_FSTAB=1; shift ;;
        --skip-verify) SKIP_VERIFY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

case "$PANEL" in
    csot|boe) ;;
    *) echo "Invalid --panel '$PANEL' (expected 'csot' or 'boe')" >&2; exit 1 ;;
esac

p() {
    if [ "$TARGET_ROOT" = "/" ]; then echo "$1"; else echo "${TARGET_ROOT}$1"; fi
}

log() { printf '[install-elish] %s\n' "$*"; }

# Resolve target /lib vs /usr/lib (handles merged-usr and split-usr distros cleanly)
resolve_lib_dir() {
    local sub="$1"
    if [ -L "$(p "/lib")" ] && [ ! -L "$(p "/usr/lib")" ]; then
        echo "$(p "/usr/lib/$sub")"
    elif [ -d "$(p "/usr/lib/$sub")" ] && [ ! -d "$(p "/lib/$sub")" ]; then
        echo "$(p "/usr/lib/$sub")"
    else
        echo "$(p "/lib/$sub")"
    fi
}

detect_init_system() {
    if [ -x "$(p /sbin/openrc)" ] || [ -d "$(p /etc/init.d)" ] && [ ! -d "$(p /etc/systemd/system)" ]; then
        echo "openrc"
    elif [ -d "$(p /etc/systemd/system)" ] || command -v systemctl >/dev/null 2>&1; then
        echo "systemd"
    elif [ -d "$(p /etc/init.d)" ]; then
        echo "openrc"
    else
        echo "unknown"
    fi
}

ensure_group() {
    local grp="$1"
    local gfile
    gfile="$(p /etc/group)"
    [ -f "$gfile" ] || return 0
    if ! grep -q "^${grp}:" "$gfile"; then
        if [ "$TARGET_ROOT" = "/" ] && command -v groupadd >/dev/null 2>&1; then
            groupadd -r "$grp" 2>/dev/null || true
        elif [ "$TARGET_ROOT" = "/" ] && command -v addgroup >/dev/null 2>&1; then
            addgroup -S "$grp" 2>/dev/null || true
        else
            # Offline group creation: pick unused system GID in 900..999 or 400..499
            local gid=950
            while grep -q ":${gid}:" "$gfile"; do
                gid=$((gid + 1))
            done
            echo "${grp}:x:${gid}:" >> "$gfile"
            log "Created offline group '$grp' (gid=$gid)"
        fi
    fi
}

log "Target root: $TARGET_ROOT | Panel: $PANEL"
MOD_DEST="$(resolve_lib_dir modules)"
FW_DEST="$(resolve_lib_dir firmware)"
INIT_SYS="$(detect_init_system)"
log "Detected target init: $INIT_SYS | modules: $MOD_DEST | firmware: $FW_DEST"

# 0. Ensure essential Linux mountpoints & /sbin/init sanity (critical for WSL/Docker rootfs)
mkdir -p "$(p /proc)" "$(p /sys)" "$(p /dev)" "$(p /run)" "$(p /tmp)" "$(p /mnt)" "$(p /boot)"
chmod 1777 "$(p /tmp)"
if [ "$(id -u)" -eq 0 ]; then
    [ -e "$(p /dev/console)" ] || mknod -m 600 "$(p /dev/console)" c 5 1 2>/dev/null || true
    [ -e "$(p /dev/null)" ]    || mknod -m 666 "$(p /dev/null)" c 1 3 2>/dev/null || true
fi
if [ ! -e "$(p /sbin/init)" ]; then
    if [ -x "$(p /lib/systemd/systemd)" ]; then
        mkdir -p "$(p /sbin)"
        ln -sf /lib/systemd/systemd "$(p /sbin/init)"
        log "Created /sbin/init -> /lib/systemd/systemd"
    elif [ -x "$(p /usr/lib/systemd/systemd)" ]; then
        mkdir -p "$(p /sbin)"
        ln -sf /usr/lib/systemd/systemd "$(p /sbin/init)"
        log "Created /sbin/init -> /usr/lib/systemd/systemd"
    fi
fi

if [ ! -e "$(p /init)" ] && [ -e "$(p /sbin/init)" ]; then
    ln -sf /sbin/init "$(p /init)"
    log "Created /init -> /sbin/init fallback symlink"
fi

# 1. Install kernel modules, firmware, boot files, configs
if [ "$PKG_MODE" -eq 1 ]; then
    if [ "$SKIP_BOOT" -eq 0 ] && [ -d "$ROOTFS_SRC/boot" ]; then
        mkdir -p "$(p /boot)"
        cp -a "$ROOTFS_SRC/boot/." "$(p /boot)/"
    fi
    if [ -d "$ROOTFS_SRC/usr/lib/modules" ]; then
        mkdir -p "$MOD_DEST"
        cp -a "$ROOTFS_SRC/usr/lib/modules/." "$MOD_DEST/"
    fi
    if [ -d "$ROOTFS_SRC/usr/lib/firmware" ]; then
        mkdir -p "$FW_DEST"
        cp -a "$ROOTFS_SRC/usr/lib/firmware/." "$FW_DEST/"
    fi
    for dir in usr/share usr/local etc; do
        if [ -d "$ROOTFS_SRC/$dir" ]; then
            mkdir -p "$(p "/$dir")"
            cp -a "$ROOTFS_SRC/$dir/." "$(p "/$dir")/"
        fi
    done
else
    [ -n "$KERNEL_OUT" ] || KERNEL_OUT="$PROJ_ROOT/build/kernel-out"
    if [ "$SKIP_BOOT" -eq 0 ]; then
        mkdir -p "$(p /boot)"
        if [ -d "$KERNEL_OUT/esp" ]; then
            cp -a "$KERNEL_OUT/esp/." "$(p /boot)/"
        else
            log "WARN: $KERNEL_OUT/esp not found; copying static esp/ files only"
        fi
        cp -f "$PROJ_ROOT/esp/SwitchSlotsApp.efi" "$(p /boot)/"
        cp -f "$PROJ_ROOT/esp/simpleinit.uefi.cfg" "$(p /boot)/"
    fi
    if [ -d "$KERNEL_OUT/modules/lib/modules" ]; then
        mkdir -p "$MOD_DEST"
        cp -a "$KERNEL_OUT/modules/lib/modules/." "$MOD_DEST/"
    fi
    mkdir -p "$FW_DEST/qcom/sm8250/xiaomi/elish" "$FW_DEST/cirrus" "$FW_DEST/novatek" "$FW_DEST/ath11k/QCA6390/hw2.0" "$FW_DEST/qca"
    cp -a "$PROJ_ROOT/firmware/sm8250/." "$FW_DEST/qcom/sm8250/xiaomi/elish/"
    cp -a "$PROJ_ROOT/firmware/qcom/." "$FW_DEST/qcom/"
    cp -a "$PROJ_ROOT/firmware/cirrus/." "$FW_DEST/cirrus/"
    cp -a "$PROJ_ROOT/firmware/novatek/." "$FW_DEST/novatek/"
    cp -a "$PROJ_ROOT/firmware/ath11k/." "$FW_DEST/ath11k/"
    [ -d "$PROJ_ROOT/firmware/qca" ] && cp -a "$PROJ_ROOT/firmware/qca/." "$FW_DEST/qca/"
    mkdir -p "$(p /usr/share/qcom/sm8250/Xiaomi/elish)"
    cp -a "$PROJ_ROOT/firmware/hexagonfs/." "$(p /usr/share/qcom/sm8250/Xiaomi/elish)/"
    mkdir -p "$(p /usr/share/alsa/ucm2)" "$(p /usr/local/bin)" "$(p /etc)"
    cp -a "$PROJ_ROOT/configs/usr/share/alsa/ucm2/." "$(p /usr/share/alsa/ucm2)/"
    cp -a "$PROJ_ROOT/configs/usr/local/bin/." "$(p /usr/local/bin)/"
    cp -f "$SCRIPT_DIR/verify-elish.sh" "$(p /usr/local/bin/elish-verify)"
    cp -a "$PROJ_ROOT/configs/etc/." "$(p /etc)/"
    # Avoid overwriting /etc/fstab directly; handle via merge below
    if [ -d "$PROJ_ROOT/configs/home" ]; then
        mkdir -p "$(p /etc/skel)"
        cp -a "$PROJ_ROOT/configs/home/." "$(p /etc/skel)/"
    fi
fi

# Ensure executables have +x
chmod 755 "$(p /usr/local/bin/elish-btaddr.sh)" "$(p /usr/local/bin/elish-usb-rndis.sh)" "$(p /usr/local/bin/elish-resize-fs.sh)" "$(p /usr/local/bin/elish-qs-wait-accel.sh)" \
          "$(p /usr/local/bin/qbootctl)" "$(p /usr/local/bin/elish-verify)" 2>/dev/null || true
chmod 755 "$(p /etc/init.d/elish-btaddr)" "$(p /etc/init.d/elish-usb-rndis)" "$(p /etc/init.d/elish-resize-fs)" "$(p /etc/init.d/pcie-rescan)" "$(p /etc/init.d/qbootctl)" 2>/dev/null || true

# 2. Configure panel DTB in simpleinit.uefi.cfg and grub.cfg
if [ "$SKIP_BOOT" -eq 0 ] && [ -f "$(p /boot/simpleinit.uefi.cfg)" ]; then
    sed -i "s|@esp:/elish-.*\.dtb|@esp:/elish-${PANEL}.dtb|g" "$(p /boot/simpleinit.uefi.cfg)"
    sed -i "s|elish-.*\.dtb|elish-${PANEL}.dtb|g" "$(p /boot/EFI/BOOT/grub.cfg)"
    log "Configured simpleinit.uefi.cfg and grub.cfg for panel: elish-${PANEL}.dtb"
fi

# 3. Merge /etc/fstab safely
if [ "$SKIP_FSTAB" -eq 0 ] && [ -f "$FSTAB_TMPL" ]; then
    mkdir -p "$(p /etc)" "$(p /mnt/vendor/persist)"
    touch "$(p /etc/fstab)"
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        case "$line" in \#*) continue ;; esac
        part_key="$(echo "$line" | awk '{print $1}')"
        if ! grep -qF "$part_key" "$(p /etc/fstab)"; then
            echo "$line" >> "$(p /etc/fstab)"
            log "Added fstab entry: $part_key"
        fi
    done < "$FSTAB_TMPL"
fi

# 4. Optional Wi-Fi / BT MAC overrides & iwd credentials
if [ -n "$WIFI_MAC" ] && [ -f "$(p /etc/systemd/network/10-ath11k.factory-mac.link.example)" ]; then
    sed "s|AA:BB:CC:DD:EE:FF|$WIFI_MAC|g" \
        "$(p /etc/systemd/network/10-ath11k.factory-mac.link.example)" \
        > "$(p /etc/systemd/network/10-ath11k.link)"
    log "Configured factory Wi-Fi MAC: $WIFI_MAC"
fi

if [ -n "$BT_MAC" ] && [ -f "$(p /etc/systemd/system/elish-btaddr.service.d/override.conf.example)" ]; then
    sed "s|AA:BB:CC:DD:EE:FF|$BT_MAC|g" \
        "$(p /etc/systemd/system/elish-btaddr.service.d/override.conf.example)" \
        > "$(p /etc/systemd/system/elish-btaddr.service.d/override.conf)"
    log "Configured factory BT MAC: $BT_MAC"
fi

if [ -n "$WIFI_SSID" ] && [ -n "$WIFI_PSK" ]; then
    mkdir -p "$(p /var/lib/iwd)"
    chmod 700 "$(p /var/lib/iwd)"
    cat > "$(p "/var/lib/iwd/${WIFI_SSID}.psk")" <<EOF
[Security]
Passphrase=${WIFI_PSK}
EOF
    chmod 600 "$(p "/var/lib/iwd/${WIFI_SSID}.psk")"
    log "Pre-configured iwd Wi-Fi profile for SSID: $WIFI_SSID"
fi

# 5. Groups & Permissions
ensure_group fastrpc
ensure_group input

if [ "$TARGET_ROOT" = "/" ] && [ -d /mnt/vendor/persist/sensors/registry ]; then
    chgrp -R fastrpc /mnt/vendor/persist/sensors/registry 2>/dev/null || true
    chmod -R g+rw /mnt/vendor/persist/sensors/registry 2>/dev/null || true
    find /mnt/vendor/persist/sensors/registry -type d -exec chmod g+s {} + 2>/dev/null || true
    log "Fixed /mnt/vendor/persist/sensors/registry permissions for fastrpc."
fi

if [ -n "$TARGET_USER" ]; then
    if [ "$TARGET_ROOT" = "/" ] && command -v usermod >/dev/null 2>&1; then
        usermod -aG input "$TARGET_USER" 2>/dev/null || true
    fi
    local_home="$(p "/home/$TARGET_USER")"
    if [ -d "$local_home" ] && [ -d "$(p /etc/skel/.config)" ]; then
        cp -an "$(p /etc/skel/.)" "$local_home/" 2>/dev/null || true
        if [ "$TARGET_ROOT" = "/" ]; then
            chown -R "$TARGET_USER:$TARGET_USER" "$local_home/.config" "$local_home/.local" 2>/dev/null || true
        fi
        log "Synced desktop/input configs to $local_home"
    fi
fi

if [ -n "$ROOT_PASS" ] && [ -f "$(p /etc/shadow)" ]; then
    HASH=""
    if command -v openssl >/dev/null 2>&1; then
        HASH="$(openssl passwd -6 "$ROOT_PASS" 2>/dev/null || true)"
    elif command -v python3 >/dev/null 2>&1; then
        HASH="$(python3 -c 'import crypt,sys; print(crypt.crypt(sys.argv[1], crypt.mksalt(crypt.METHOD_SHA512)))' "$ROOT_PASS" 2>/dev/null || true)"
    fi
    if [ -n "$HASH" ]; then
        awk -F: -v OFS=: -v h="$HASH" '$1=="root"{$2=h} {print}' "$(p /etc/shadow)" > "$(p /etc/shadow).tmp" && mv -f "$(p /etc/shadow).tmp" "$(p /etc/shadow)"
        chmod 640 "$(p /etc/shadow)"
        log "Updated/unlocked root password in /etc/shadow."
        if [ -f "$(p /etc/ssh/sshd_config)" ]; then
            sed -i -E 's/^[#[:space:]]*PermitRootLogin[[:space:]].*/PermitRootLogin yes/' "$(p /etc/ssh/sshd_config)"
            sed -i -E 's/^[#[:space:]]*PasswordAuthentication[[:space:]].*/PasswordAuthentication yes/' "$(p /etc/ssh/sshd_config)"
            grep -qE '^PermitRootLogin[[:space:]]' "$(p /etc/ssh/sshd_config)" || echo "PermitRootLogin yes" >> "$(p /etc/ssh/sshd_config)"
            grep -qE '^PasswordAuthentication[[:space:]]' "$(p /etc/ssh/sshd_config)" || echo "PasswordAuthentication yes" >> "$(p /etc/ssh/sshd_config)"
            if [ -d "$(p /etc/ssh/sshd_config.d)" ]; then
                cat > "$(p /etc/ssh/sshd_config.d/00-elish-root-login.conf)" <<'SSHEOF'
PermitRootLogin yes
PasswordAuthentication yes
SSHEOF
            fi
            log "Configured sshd_config to allow root password login."
        fi
    else
        log "WARN: Could not hash --root-pass (openssl/python3 crypt unavailable)."
    fi
fi

# 6. Run depmod
if command -v depmod >/dev/null 2>&1; then
    for kdir in "$MOD_DEST"/*; do
        [ -d "$kdir" ] || continue
        kver="$(basename "$kdir")"
        if [ "$TARGET_ROOT" = "/" ]; then
            depmod -a "$kver"
        else
            # depmod -b expects <base>/lib/modules/<kver>
            if [ -d "$(p /usr/lib/modules/$kver)" ] && [ ! -e "$(p /lib/modules/$kver)" ]; then
                depmod -b "$(p /usr)" "$kver" 2>/dev/null || depmod -b "$TARGET_ROOT" "$kver" 2>/dev/null || true
            else
                depmod -b "$TARGET_ROOT" "$kver" 2>/dev/null || true
            fi
        fi
        log "Updated module dependencies (depmod) for $kver"
    done
fi


# 6c. Default timezone (Asia/Shanghai)
ELISH_TIMEZONE="${ELISH_TIMEZONE:-Asia/Shanghai}"
if [ -f "$(p "/usr/share/zoneinfo/$ELISH_TIMEZONE")" ]; then
    ln -sf "/usr/share/zoneinfo/$ELISH_TIMEZONE" "$(p /etc/localtime)"
    echo "$ELISH_TIMEZONE" > "$(p /etc/timezone)"
    log "Configured default timezone: $ELISH_TIMEZONE"
fi

# 6d. Default hostname (xiaomi-elish)
ELISH_HOSTNAME="${ELISH_HOSTNAME:-xiaomi-elish}"
mkdir -p "$(p /etc)"
echo "$ELISH_HOSTNAME" > "$(p /etc/hostname)"
touch "$(p /etc/hosts)"
if ! grep -qE '^127\.0\.0\.1[[:space:]]' "$(p /etc/hosts)"; then
    printf "127.0.0.1\tlocalhost\n" >> "$(p /etc/hosts)"
fi
if grep -qE '^127\.0\.1\.1[[:space:]]' "$(p /etc/hosts)"; then
    sed -i -E "s/^127\.0\.1\.1[[:space:]].*/127.0.1.1\t${ELISH_HOSTNAME}/" "$(p /etc/hosts)"
else
    printf "127.0.1.1\t%s\n" "$ELISH_HOSTNAME" >> "$(p /etc/hosts)"
fi
if [ "$TARGET_ROOT" = "/" ]; then
    if command -v hostnamectl >/dev/null 2>&1; then
        hostnamectl set-hostname "$ELISH_HOSTNAME" 2>/dev/null || true
    elif command -v hostname >/dev/null 2>&1; then
        hostname "$ELISH_HOSTNAME" 2>/dev/null || true
    fi
fi
log "Configured default hostname: $ELISH_HOSTNAME"

# 7. Enable services (systemd or OpenRC, both live and offline!)
enable_systemd_unit() {
    local unit="$1" target="${2:-multi-user.target}"
    mkdir -p "$(p "/etc/systemd/system/${target}.wants")"
    ln -sf "/etc/systemd/system/${unit}" "$(p "/etc/systemd/system/${target}.wants/${unit}")"
}

if [ "$INIT_SYS" = "systemd" ]; then
    enable_systemd_unit "pcie-rescan.service" "multi-user.target"
    enable_systemd_unit "qbootctl.service" "multi-user.target"
    enable_systemd_unit "elish-usb-rndis.service" "multi-user.target"
    enable_systemd_unit "elish-resize-fs.service" "multi-user.target"
    [ -f "$(p /etc/systemd/system/elish-audio-ucm.service)" ] && enable_systemd_unit "elish-audio-ucm.service" "multi-user.target"
    [ -f "$(p /usr/lib/systemd/system/systemd-timesyncd.service)" ] && enable_systemd_unit "systemd-timesyncd.service" "sysinit.target"
    for optsvc in hexagonrpcd-sdsp.service hexagonrpcd.service iio-sensor-proxy.service NetworkManager.service wpa_supplicant.service; do
        if [ -f "$(p "/usr/lib/systemd/system/$optsvc")" ] || [ -f "$(p "/lib/systemd/system/$optsvc")" ]; then
            enable_systemd_unit "$optsvc" "multi-user.target"
        fi
    done
    if [ -f "$(p /etc/systemd/system/elish-btaddr.service)" ]; then
        enable_systemd_unit "elish-btaddr.service" "multi-user.target"
        enable_systemd_unit "elish-btaddr.service" "bluetooth.target"
    fi
    if [ "$MASK_SLEEP" -eq 1 ]; then
        for t in sleep.target suspend.target hibernate.target hybrid-sleep.target; do
            ln -sf /dev/null "$(p "/etc/systemd/system/$t")"
        done
        log "Masked sleep/suspend targets."
    fi
    if [ "$TARGET_ROOT" = "/" ] && [ -d /run/systemd/system ]; then
        systemctl daemon-reload || true
        udevadm control --reload 2>/dev/null || true
        udevadm trigger --subsystem-match=misc 2>/dev/null || true
        systemctl enable --now pcie-rescan.service qbootctl.service elish-usb-rndis.service elish-resize-fs.service 2>/dev/null || true
        systemctl enable elish-btaddr.service 2>/dev/null || true
        for opt in iwd hexagonrpcd-sdsp iio-sensor-proxy; do
            if systemctl list-unit-files "${opt}.service" >/dev/null 2>&1; then
                systemctl enable "$opt" 2>/dev/null || true
            fi
        done
    fi
    log "Enabled systemd services."
elif [ "$INIT_SYS" = "openrc" ]; then
    mkdir -p "$(p /etc/runlevels/default)"
    for svc in pcie-rescan qbootctl elish-btaddr elish-usb-rndis elish-resize-fs; do
        [ -f "$(p "/etc/init.d/$svc")" ] && ln -sf "/etc/init.d/$svc" "$(p "/etc/runlevels/default/$svc")"
    done
    log "Enabled OpenRC services in default runlevel."
fi

# 8. Post-install verification
if [ "$SKIP_VERIFY" -eq 0 ] && [ -x "$(p /usr/local/bin/elish-verify)" ]; then
    if [ "$TARGET_ROOT" = "/" ]; then
        "$(p /usr/local/bin/elish-verify)" || true
    else
        "$(p /usr/local/bin/elish-verify)" --root "$TARGET_ROOT" || true
    fi
fi

log "Installation completed!"
