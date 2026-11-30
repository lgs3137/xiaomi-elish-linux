#!/usr/bin/env bash
# Unified CLI entrypoint for Xiaomi Pad 5 Pro (xiaomi-elish) 7.3.0 Builder
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    cat <<EOF
Xiaomi Pad 5 Pro (xiaomi-elish) Linux 7.3.0 Builder & Integrator

Usage: $(basename "$0") <command> [options]

Commands:
  setup                  Install build dependencies (Ubuntu 24.04 / Alpine 3.24)
  kernel [opts]          Clone, patch, configure & compile Linux 7.3.0 kernel + DTBs + modules
  package [opts]         Generate standalone one-click driver package (dist/elish-driver-pkg-*.tar.gz)
  firmware [opts]        Integrate driver package into a Linux rootfs & pack fastboot .img files
  install [opts]         One-click install drivers/configs onto live / or --root <dir>
  verify [opts]          Run one-click post-install verification & status report
  all [opts]             Run kernel + package (+ firmware if --rootfs <path> is provided)

Examples:
  ./elish.sh setup
  ./elish.sh kernel --branch 7.3.0-dev
  ./elish.sh package
  ./elish.sh firmware --rootfs ~/deepin-wsl-rootfs-arm64.tar.gz --panel csot --root-pass 123456 --install-deps
  ./elish.sh all --rootfs ~/deepin-wsl-rootfs-arm64.tar.gz --panel csot --root-pass 123456 --install-deps
EOF
}

[ $# -ge 1 ] || { usage; exit 1; }
CMD="$1"; shift

case "$CMD" in
    setup)    exec "$ROOT_DIR/scripts/setup-env.sh" "$@" ;;
    kernel)   exec "$ROOT_DIR/scripts/build-kernel.sh" "$@" ;;
    package)  exec "$ROOT_DIR/scripts/package-driver.sh" "$@" ;;
    firmware) exec "$ROOT_DIR/scripts/build-firmware.sh" "$@" ;;
    install)  exec "$ROOT_DIR/scripts/install-elish.sh" "$@" ;;
    verify)   exec "$ROOT_DIR/scripts/verify-elish.sh" "$@" ;;
    all)
        K_ARGS=()
        F_ARGS=()
        HAS_ROOTFS=0
        while [ $# -gt 0 ]; do
            case "$1" in
                --branch|--repo|--toolchain|--jobs|--localversion|--src-dir)
                    K_ARGS+=("$1" "$2"); shift 2 ;;
                --clean|--skip-patches|--menuconfig|--keep-build-links)
                    K_ARGS+=("$1"); shift ;;
                --rootfs|--driver-pkg|--out-dir|--panel|--esp-size|--rootfs-size|--user|--wifi-ssid|--wifi-psk|--root-pass|--extra-pkgs)
                    [ "$1" = "--rootfs" ] && HAS_ROOTFS=1
                    F_ARGS+=("$1" "$2"); shift 2 ;;
                --sparse|--no-shrink|--no-mask-sleep|--install-deps|--force-install-deps|--no-deps-cache)
                    F_ARGS+=("$1"); shift ;;
                -h|--help)
                    usage; exit 0 ;;
                *)
                    echo "Unknown option for 'all': $1" >&2; exit 1 ;;
            esac
        done
        "$ROOT_DIR/scripts/build-kernel.sh" "${K_ARGS[@]}"
        "$ROOT_DIR/scripts/package-driver.sh"
        if [ "$HAS_ROOTFS" -eq 1 ]; then
            "$ROOT_DIR/scripts/build-firmware.sh" "${F_ARGS[@]}"
        fi
        ;;
    -h|--help|help) usage ;;
    *) echo "Unknown command: $CMD" >&2; usage; exit 1 ;;
esac
