#!/usr/bin/env bash
# Integrate driver package into any Linux rootfs (e.g. deepin_rootfs.tar.gz)
# and generate fastboot-flashable images: edk2-boot.img, esp.img, rootfs.img.
# Works without loop-mounting (uses mtools + mke2fs -d) for full WSL2 Alpine/Ubuntu compatibility!
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

# Re-exec under fakeroot if not root so rootfs uid/gid (0:0) & permissions are preserved in rootfs.img
if [ "$(id -u)" -ne 0 ] && [ -z "${ELISH_IN_FAKEROOT:-}" ]; then
    if command -v fakeroot >/dev/null 2>&1; then
        log_info "Running under fakeroot to preserve rootfs ownership (0:0)..."
        export ELISH_IN_FAKEROOT=1
        exec fakeroot "$0" "$@"
    else
        log_warn "Not running as root and 'fakeroot' not found; rootfs.img file ownership may be wrong!"
    fi
fi



ROOTFS_INPUT=""
DRIVER_PKG=""
OUT_DIR="${OUT_DIR:-$PROJ_ROOT/dist/firmware}"
WORK_DIR="${WORK_DIR:-$PROJ_ROOT/build/fw-work}"
PANEL="csot"
ESP_SIZE_MB="${ESP_SIZE_MB:-0}"
ROOTFS_SIZE_MB="${ROOTFS_SIZE_MB:-0}"
ROOTFS_EXTRA_MB="${ROOTFS_EXTRA_MB:-96}"
SHRINK_IMG=1
SPARSE_IMG=0
MASK_SLEEP=1
TARGET_USER=""
WIFI_SSID=""
WIFI_PSK=""
ROOT_PASS=""
INSTALL_DEPS=0
FORCE_INSTALL_DEPS=0
USE_DEPS_CACHE=1
DEPS_CACHE_DIR="${DEPS_CACHE_DIR:-$PROJ_ROOT/build/deps-cache}"
EXTRA_PKGS=""

usage() {
    cat <<EOF
Usage: $(basename "$0") --rootfs <path> [options]
  --rootfs <path>        Target Linux rootfs (.tar.gz/.tar.xz/.tar.zst or directory)
  --driver-pkg <path>    Path to elish-driver-pkg-*.tar.gz (default: dist/elish-driver-pkg-latest.tar.gz)
  --out-dir <dir>        Output directory for .img files (default: dist/firmware)
  --panel <csot|boe>     Display panel DTB (default: csot)
  --esp-size <MB>        esp.img size in MB (default: 0 = auto-fit actual /boot size, min 40MB)
  --rootfs-size <MB>     rootfs.img size in MB (default: 0 = auto-size + ${ROOTFS_EXTRA_MB}MB headroom)
  --no-shrink            Skip resize2fs -M minimal shrink on rootfs.img
  --sparse               Convert rootfs.img to Android sparse image via img2simg (if installed)
  --user <username>      Configure target user permissions/dotfiles in rootfs
  --wifi-ssid <SSID>     Pre-configure iwd Wi-Fi SSID
  --wifi-psk <PSK>       Pre-configure iwd Wi-Fi PSK
  --root-pass <PASS>     Set/unlock root password in rootfs
  --install-deps         Chroot into rootfs and install essential deps (cached for subsequent builds)
  --force-install-deps   Force re-running --install-deps and refresh the dependency cache
  --no-deps-cache        Do not read or write the --install-deps rootfs cache
  --extra-pkgs "<pkgs>"  Additional packages to install when --install-deps is enabled
  --no-mask-sleep        Do not mask sleep/suspend targets
  -h, --help             Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --rootfs) ROOTFS_INPUT="$2"; shift 2 ;;
        --driver-pkg) DRIVER_PKG="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --panel) PANEL="$2"; shift 2 ;;
        --esp-size) ESP_SIZE_MB="$2"; shift 2 ;;
        --rootfs-size) ROOTFS_SIZE_MB="$2"; shift 2 ;;
        --no-shrink) SHRINK_IMG=0; shift ;;
        --sparse) SPARSE_IMG=1; shift ;;
        --user) TARGET_USER="$2"; shift 2 ;;
        --wifi-ssid) WIFI_SSID="$2"; shift 2 ;;
        --wifi-psk) WIFI_PSK="$2"; shift 2 ;;
        --root-pass) ROOT_PASS="$2"; shift 2 ;;
        --install-deps) INSTALL_DEPS=1; shift ;;
        --force-install-deps) INSTALL_DEPS=1; FORCE_INSTALL_DEPS=1; shift ;;
        --no-deps-cache) USE_DEPS_CACHE=0; shift ;;
        --extra-pkgs) EXTRA_PKGS="$2"; shift 2 ;;
        --no-mask-sleep) MASK_SLEEP=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done

[ -n "$ROOTFS_INPUT" ] || die "Missing --rootfs <path>."
[ -e "$ROOTFS_INPUT" ] || die "Rootfs not found: $ROOTFS_INPUT"

if [ -z "$DRIVER_PKG" ]; then
    DRIVER_PKG="$PROJ_ROOT/dist/elish-driver-pkg-latest.tar.gz"
fi
[ -f "$DRIVER_PKG" ] || die "Driver package not found: $DRIVER_PKG (run scripts/package-driver.sh first)"

need_cmd mkfs.vfat mcopy mke2fs tar dd du
check_wsl_fs_safety "$PROJ_ROOT"

ROOTFS_STAGE="$WORK_DIR/rootfs"
PKG_STAGE="$WORK_DIR/pkg"
rm -rf "$WORK_DIR"
mkdir -p "$ROOTFS_STAGE" "$PKG_STAGE" "$OUT_DIR"

# Compute dependency cache key when --install-deps is enabled
CACHE_ENTRY=""
CACHE_HIT=0
APT_PKGS="udev kmod systemd-sysv iproute2 iputils-ping network-manager wpasupplicant iw wireless-regdb bluez alsa-utils alsa-ucm-conf rfkill openssh-server systemd-timesyncd hexagonrpcd iio-sensor-proxy sudo ca-certificates"
APK_PKGS="eudev kmod iproute2 networkmanager wpa_supplicant iw wireless-regdb bluez alsa-utils alsa-ucm-conf rfkill openssh sudo ca-certificates"
PACMAN_PKGS="systemd kmod iproute2 networkmanager wpa_supplicant iw wireless-regdb bluez bluez-utils alsa-utils alsa-ucm-conf rfkill openssh sudo"

if [ "$INSTALL_DEPS" -eq 1 ] && [ "$USE_DEPS_CACHE" -eq 1 ]; then
    if [ -d "$ROOTFS_INPUT" ]; then
        ROOTFS_SIG="dir:$(cd "$ROOTFS_INPUT" && pwd)"
    else
        ROOTFS_SIG="file:$(basename "$ROOTFS_INPUT"):$(stat -c '%s:%Y' "$ROOTFS_INPUT" 2>/dev/null || wc -c < "$ROOTFS_INPUT")"
    fi
    CACHE_RAW="${ROOTFS_SIG}|${EXTRA_PKGS}|${APT_PKGS}|${APK_PKGS}|${PACMAN_PKGS}"
    if command -v sha256sum >/dev/null 2>&1; then
        CACHE_KEY="$(printf '%s' "$CACHE_RAW" | sha256sum | awk '{print substr($1,1,16)}')"
    else
        CACHE_KEY="$(printf '%s' "$CACHE_RAW" | cksum | awk '{print $1"-"$2}')"
    fi
    CACHE_ENTRY="$DEPS_CACHE_DIR/$CACHE_KEY"
    if [ "$FORCE_INSTALL_DEPS" -eq 0 ] && [ -f "$CACHE_ENTRY/.deps-ok" ] && [ -d "$CACHE_ENTRY/rootfs" ]; then
        CACHE_HIT=1
    fi
fi

# 1. Extract or copy target rootfs (or restore from --install-deps cache)
if [ "$CACHE_HIT" -eq 1 ]; then
    log_ok "Using cached rootfs with installed dependencies ($CACHE_ENTRY) — skipping chroot install (pass --force-install-deps to rebuild)."
    cp -a "$CACHE_ENTRY/rootfs/." "$ROOTFS_STAGE/"
elif [ -d "$ROOTFS_INPUT" ]; then
    log_info "Copying rootfs directory $ROOTFS_INPUT..."
    cp -a "$ROOTFS_INPUT/." "$ROOTFS_STAGE/"
else
    log_info "Extracting rootfs archive $ROOTFS_INPUT..."
    case "$ROOTFS_INPUT" in
        *.tar.zst|*.tzst) need_cmd zstd; zstd -dc "$ROOTFS_INPUT" | tar -xpf - -C "$ROOTFS_STAGE" ;;
        *.tar.xz|*.txz)   tar -xJpf "$ROOTFS_INPUT" -C "$ROOTFS_STAGE" ;;
        *.tar.gz|*.tgz)   tar -xzpf "$ROOTFS_INPUT" -C "$ROOTFS_STAGE" ;;
        *.tar.bz2)        tar -xjpf "$ROOTFS_INPUT" -C "$ROOTFS_STAGE" ;;
        *.tar)            tar -xpf "$ROOTFS_INPUT" -C "$ROOTFS_STAGE" ;;
        *)                tar -xpf "$ROOTFS_INPUT" -C "$ROOTFS_STAGE" ;;
    esac
fi


# 1b. Optional: chroot into rootfs to install essential runtime/wireless/udev/kmod dependencies
if [ "$INSTALL_DEPS" -eq 1 ] && [ "$CACHE_HIT" -eq 0 ]; then
    [ "$(id -u)" -eq 0 ] && [ -z "${ELISH_IN_FAKEROOT:-}" ] || die "--install-deps requires real root (run with sudo or as root in WSL2, not fakeroot)."
    log_info "Installing essential dependencies inside rootfs via chroot..."

    QEMU_COPIED=""
    QEMU_LIBS_COPIED=()
    HOST_ARCH="$(uname -m)"
    if [ "$HOST_ARCH" != "aarch64" ] && [ "$HOST_ARCH" != "arm64" ]; then
        if ! chroot "$ROOTFS_STAGE" /bin/sh -c 'true' >/dev/null 2>&1; then
            find_qemu_bin() {
                for qbin in /usr/bin/qemu-aarch64-static /usr/bin/qemu-aarch64; do
                    if [ -x "$qbin" ]; then
                        echo "$qbin"
                        return 0
                    fi
                done
                return 1
            }

            QEMU_BIN="$(find_qemu_bin || true)"
            if [ -z "$QEMU_BIN" ]; then
                log_info "QEMU arm64 user emulator not found on $HOST_ARCH; installing automatically..."
                if command -v apk >/dev/null 2>&1; then
                    apk add --no-cache qemu-aarch64 >/dev/null
                elif command -v apt-get >/dev/null 2>&1; then
                    DEBIAN_FRONTEND=noninteractive apt-get update -qq
                    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends qemu-user-static binfmt-support >/dev/null
                elif command -v pacman >/dev/null 2>&1; then
                    pacman -Sy --noconfirm qemu-user-static qemu-user-static-binfmt >/dev/null
                else
                    die "No supported host package manager found to auto-install qemu-aarch64 / qemu-user-static."
                fi
                QEMU_BIN="$(find_qemu_bin || true)"
            fi
            [ -n "$QEMU_BIN" ] || die "Failed to locate qemu-aarch64 binary after installation."

            # Ensure binfmt_misc is mounted and qemu-aarch64 is registered (needed on WSL2 Alpine)
            if [ ! -d /proc/sys/fs/binfmt_misc ]; then
                mkdir -p /proc/sys/fs/binfmt_misc 2>/dev/null || true
            fi
            if [ -d /proc/sys/fs/binfmt_misc ] && [ ! -w /proc/sys/fs/binfmt_misc/register ]; then
                mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
            fi
            if [ -w /proc/sys/fs/binfmt_misc/register ] && [ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
                log_info "Registering qemu-aarch64 in binfmt_misc ($QEMU_BIN)..."
                printf '%s\n' ":qemu-aarch64:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7\x00:\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:${QEMU_BIN}:POCF" > /proc/sys/fs/binfmt_misc/register 2>/dev/null || true
            fi

            # Copy QEMU binary into chroot if not already working via F-flag
            if ! chroot "$ROOTFS_STAGE" /bin/sh -c 'true' >/dev/null 2>&1; then
                mkdir -p "$ROOTFS_STAGE/usr/bin"
                QEMU_DEST="$ROOTFS_STAGE$QEMU_BIN"
                if [ ! -e "$QEMU_DEST" ]; then
                    cp -f "$QEMU_BIN" "$QEMU_DEST"
                    chmod 755 "$QEMU_DEST"
                    QEMU_COPIED="$QEMU_DEST"
                fi
                # If QEMU binary is dynamically linked (e.g. Alpine musl), stage missing runtime libs temporarily
                if command -v ldd >/dev/null 2>&1; then
                    while IFS= read -r libpath; do
                        [ -n "$libpath" ] && [ -e "$libpath" ] || continue
                        if [ ! -e "$ROOTFS_STAGE$libpath" ]; then
                            mkdir -p "$(dirname "$ROOTFS_STAGE$libpath")"
                            cp -L "$libpath" "$ROOTFS_STAGE$libpath"
                            QEMU_LIBS_COPIED+=("$ROOTFS_STAGE$libpath")
                        fi
                    done < <(ldd "$QEMU_BIN" 2>/dev/null | grep -oE '/[^[:space:]]+' || true)
                fi
            fi
        fi
        chroot "$ROOTFS_STAGE" /bin/sh -c 'true' >/dev/null 2>&1 || die "Cannot execute arm64 binaries in chroot on $HOST_ARCH even after QEMU setup. Ensure binfmt_misc is supported by your kernel/WSL2."
    fi

    RESOLV_BAK=""
    if [ -e "$ROOTFS_STAGE/etc/resolv.conf" ] || [ -L "$ROOTFS_STAGE/etc/resolv.conf" ]; then
        RESOLV_BAK="$WORK_DIR/resolv.conf.bak"
        mv "$ROOTFS_STAGE/etc/resolv.conf" "$RESOLV_BAK"
    fi
    cp -L /etc/resolv.conf "$ROOTFS_STAGE/etc/resolv.conf" 2>/dev/null || printf "nameserver 223.5.5.5\nnameserver 8.8.8.8\n" > "$ROOTFS_STAGE/etc/resolv.conf"

    cleanup_chroot() {
        set +e
        umount -lf "$ROOTFS_STAGE/dev/pts" 2>/dev/null || true
        umount -lf "$ROOTFS_STAGE/dev" 2>/dev/null || true
        umount -lf "$ROOTFS_STAGE/proc" 2>/dev/null || true
        umount -lf "$ROOTFS_STAGE/sys" 2>/dev/null || true
        rm -f "$ROOTFS_STAGE/usr/sbin/policy-rc.d"
        [ -n "${QEMU_COPIED:-}" ] && rm -f "$QEMU_COPIED"
        for qlib in "${QEMU_LIBS_COPIED[@]:-}"; do
            [ -n "$qlib" ] && rm -f "$qlib"
        done
        if [ -n "${RESOLV_BAK:-}" ] && [ -e "$RESOLV_BAK" ]; then
            rm -f "$ROOTFS_STAGE/etc/resolv.conf"
            mv "$RESOLV_BAK" "$ROOTFS_STAGE/etc/resolv.conf"
        fi
    }
    trap cleanup_chroot EXIT

    mkdir -p "$ROOTFS_STAGE/dev/pts" "$ROOTFS_STAGE/proc" "$ROOTFS_STAGE/sys"
    mount --bind /dev "$ROOTFS_STAGE/dev"
    mount --bind /dev/pts "$ROOTFS_STAGE/dev/pts"
    mount -t proc proc "$ROOTFS_STAGE/proc"
    mount -t sysfs sysfs "$ROOTFS_STAGE/sys"

    # Prevent dpkg/apt from starting services in chroot
    mkdir -p "$ROOTFS_STAGE/usr/sbin"
    printf '#!/bin/sh\nexit 101\n' > "$ROOTFS_STAGE/usr/sbin/policy-rc.d"
    chmod 755 "$ROOTFS_STAGE/usr/sbin/policy-rc.d"

    if [ -x "$ROOTFS_STAGE/usr/bin/apt-get" ]; then
        chroot "$ROOTFS_STAGE" /bin/sh -c "DEBIAN_FRONTEND=noninteractive apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends $APT_PKGS $EXTRA_PKGS && apt-get clean && rm -rf /var/lib/apt/lists/*"
    elif [ -x "$ROOTFS_STAGE/sbin/apk" ]; then
        chroot "$ROOTFS_STAGE" /bin/sh -c "apk update && apk add --no-cache $APK_PKGS $EXTRA_PKGS"
    elif [ -x "$ROOTFS_STAGE/usr/bin/pacman" ]; then
        chroot "$ROOTFS_STAGE" /bin/sh -c "pacman -Sy --noconfirm $PACMAN_PKGS $EXTRA_PKGS && pacman -Scc --noconfirm"
    else
        die "Unsupported package manager in rootfs for --install-deps."
    fi

    cleanup_chroot
    trap - EXIT
    log_ok "Chroot dependency installation completed."

    if [ "$USE_DEPS_CACHE" -eq 1 ] && [ -n "$CACHE_ENTRY" ]; then
        log_info "Saving rootfs dependency cache ($CACHE_ENTRY)..."
        rm -rf "$CACHE_ENTRY" "${CACHE_ENTRY}.tmp"
        mkdir -p "${CACHE_ENTRY}.tmp/rootfs"
        cp -a "$ROOTFS_STAGE/." "${CACHE_ENTRY}.tmp/rootfs/"
        touch "${CACHE_ENTRY}.tmp/.deps-ok"
        mv "${CACHE_ENTRY}.tmp" "$CACHE_ENTRY"
        log_ok "Saved dependency cache for future builds."
    fi
fi

# Verify rootfs has a valid init binary (WSL/Docker tarballs often lack systemd-sysv or /sbin/init)
HAS_INIT=0
for ipath in /sbin/init /etc/init /bin/init /lib/systemd/systemd /usr/lib/systemd/systemd; do
    if [ -e "$ROOTFS_STAGE$ipath" ] || [ -L "$ROOTFS_STAGE$ipath" ]; then
        # Check symlink target inside ROOTFS_STAGE
        if [ -L "$ROOTFS_STAGE$ipath" ]; then
            tgt="$(readlink "$ROOTFS_STAGE$ipath")"
            case "$tgt" in
                /*) [ -e "$ROOTFS_STAGE$tgt" ] && HAS_INIT=1 ;;
                *)  [ -e "$(dirname "$ROOTFS_STAGE$ipath")/$tgt" ] && HAS_INIT=1 ;;
            esac
        else
            HAS_INIT=1
        fi
    fi
done
if [ "$HAS_INIT" -eq 0 ]; then
    die "Target rootfs lacks /sbin/init (or systemd)! WSL/Docker tarballs often omit systemd-sysv/udev. Use a full base rootfs or install systemd-sysv in chroot first."
fi

# 2. Extract driver package & run install.sh --root
log_info "Integrating driver package into rootfs..."
tar -xzf "$DRIVER_PKG" -C "$PKG_STAGE"
INSTALLER="$(find "$PKG_STAGE" -maxdepth 2 -name install.sh | head -n1)"
[ -x "$INSTALLER" ] || die "install.sh not found inside $DRIVER_PKG"

INSTALL_ARGS=(--root "$ROOTFS_STAGE" --panel "$PANEL" --skip-verify)
[ "$MASK_SLEEP" -eq 1 ] && INSTALL_ARGS+=(--mask-sleep)
[ -n "$TARGET_USER" ] && INSTALL_ARGS+=(--user "$TARGET_USER")
[ -n "$WIFI_SSID" ] && [ -n "$WIFI_PSK" ] && INSTALL_ARGS+=(--wifi-ssid "$WIFI_SSID" --wifi-psk "$WIFI_PSK")
[ -n "$ROOT_PASS" ] && INSTALL_ARGS+=(--root-pass "$ROOT_PASS")

"$INSTALLER" "${INSTALL_ARGS[@]}"

# Run offline verification report
if [ -x "$ROOTFS_STAGE/usr/local/bin/elish-verify" ]; then
    "$ROOTFS_STAGE/usr/local/bin/elish-verify" --root "$ROOTFS_STAGE" --report "$OUT_DIR/pre-flash-verify.txt" || true
fi

# 3. Copy edk2-boot.img
log_info "Preparing edk2-boot.img..."
cp -f "$PROJ_ROOT/edk2/boot-elish.img" "$OUT_DIR/edk2-boot.img"

# 4. Build esp.img (FAT32 via mkfs.vfat + mtools, auto-sized to actual /boot contents)
ESP_USED_MB=$(du -sm "$ROOTFS_STAGE/boot" | awk '{print $1}')
if [ "$ESP_SIZE_MB" -eq 0 ]; then
    ESP_SIZE_MB=$((ESP_USED_MB + 16))
    # FAT32 with 4K logical sectors (-S 4096 for UFS) requires >= 65525 * 4KiB (~256MB)
    [ "$ESP_SIZE_MB" -lt 260 ] && ESP_SIZE_MB=260
fi
log_info "Building esp.img (${ESP_SIZE_MB}MB FAT32, 4K sectors, used=${ESP_USED_MB}MB)..."
ESP_IMG="$OUT_DIR/esp.img"
dd if=/dev/zero of="$ESP_IMG" bs=1M count=0 seek="$ESP_SIZE_MB" status=none
mkfs.vfat -F 32 -S 4096 -n "ESP" "$ESP_IMG" >/dev/null
MTOOLS_SKIP_CHECK=1 mcopy -i "$ESP_IMG" -s "$ROOTFS_STAGE/boot/"* ::/

# 5. Build rootfs.img (ext4 via mke2fs -d, no loop mount needed)
USED_MB=$(du -sm "$ROOTFS_STAGE" | awk '{print $1}')
if [ "$ROOTFS_SIZE_MB" -eq 0 ]; then
    ROOTFS_SIZE_MB=$((USED_MB + ROOTFS_EXTRA_MB))
fi
[ "$ROOTFS_SIZE_MB" -gt "$USED_MB" ] || die "ROOTFS_SIZE_MB ($ROOTFS_SIZE_MB) must exceed used size (${USED_MB}MB)"

log_info "Building rootfs.img (${ROOTFS_SIZE_MB}MB ext4 initial, used=${USED_MB}MB)..."
ROOTFS_IMG="$OUT_DIR/rootfs.img"
rm -f "$ROOTFS_IMG"
mke2fs -t ext4 -L "linux" -d "$ROOTFS_STAGE" -m 1 -O ^metadata_csum_seed "$ROOTFS_IMG" "${ROOTFS_SIZE_MB}M"

if [ "$SHRINK_IMG" -eq 1 ] && command -v resize2fs >/dev/null 2>&1; then
    log_info "Shrinking rootfs.img to minimum size (resize2fs -M)..."
    command -v e2fsck >/dev/null 2>&1 && e2fsck -fy "$ROOTFS_IMG" >/dev/null 2>&1 || true
    resize2fs -M "$ROOTFS_IMG" >/dev/null 2>&1 || true
fi

if [ "$SPARSE_IMG" -eq 1 ]; then
    if command -v img2simg >/dev/null 2>&1; then
        log_info "Converting rootfs.img to Android sparse format..."
        img2simg "$ROOTFS_IMG" "${ROOTFS_IMG}.sparse"
        mv -f "${ROOTFS_IMG}.sparse" "$ROOTFS_IMG"
    else
        log_warn "img2simg not found; keeping raw ext4 rootfs.img"
    fi
fi

log_ok "Fastboot firmware images ready in $OUT_DIR:"
ls -lh "$OUT_DIR/edk2-boot.img" "$OUT_DIR/esp.img" "$OUT_DIR/rootfs.img"
cat <<EOF

Flash commands (verify partition names on your device first!):
  fastboot flash boot_b $OUT_DIR/edk2-boot.img
  fastboot flash esp    $OUT_DIR/esp.img
  fastboot flash linux  $OUT_DIR/rootfs.img
  fastboot set_active b
  fastboot reboot
EOF
