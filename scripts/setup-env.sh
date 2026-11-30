#!/usr/bin/env bash
# Install build dependencies for Ubuntu 24.04 (x64/WSL2) or Alpine 3.24 (WSL2)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

OS_ID="$(detect_host_os)"
ARCH="$(uname -m)"

log_info "Detected host OS: $OS_ID ($ARCH)"
check_wsl_fs_safety "$SCRIPT_DIR/.."

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
        SUDO="sudo"
    elif command -v doas >/dev/null 2>&1; then
        SUDO="doas"
    else
        die "Please run as root or install sudo/doas."
    fi
fi

install_ubuntu() {
    log_info "Installing dependencies for Ubuntu/Debian..."
    $SUDO apt-get update
    $SUDO apt-get install -y --no-install-recommends \
        bash bc bison flex make git perl cpio kmod xz-utils zstd tar rsync \
        python3 findutils coreutils gawk sed grep ca-certificates \
        clang lld llvm gcc-aarch64-linux-gnu \
        libelf-dev libssl-dev libncurses-dev \
        dosfstools mtools e2fsprogs qemu-user-static binfmt-support qemu-aarch64 fakeroot \
        android-sdk-libsparse-utils || \
    $SUDO apt-get install -y --no-install-recommends \
        bash bc bison flex make git perl cpio kmod xz-utils zstd tar rsync \
        python3 findutils coreutils gawk sed grep ca-certificates \
        clang lld llvm gcc-aarch64-linux-gnu \
        libelf-dev libssl-dev libncurses-dev \
        dosfstools mtools e2fsprogs fakeroot
    log_ok "Ubuntu/Debian dependencies installed."
}

install_alpine() {
    log_info "Installing dependencies for Alpine Linux..."
    $SUDO apk update
    $SUDO apk add --no-cache \
        bash bc bison flex make git perl cpio kmod xz zstd tar rsync \
        python3 findutils coreutils gawk sed grep ca-certificates \
        clang lld llvm musl-dev gcc \
        elfutils-dev openssl-dev linux-headers ncurses-dev \
        argp-standalone fts-dev \
        dosfstools mtools e2fsprogs e2fsprogs-extra fakeroot
    # Optional sparse image converter if available in enabled repos
    if apk search -q android-tools 2>/dev/null | grep -q '^android-tools$'; then
        $SUDO apk add --no-cache android-tools || true
    fi
    log_ok "Alpine Linux dependencies installed."
}

install_arch() {
    log_info "Installing dependencies for Arch Linux..."
    $SUDO pacman -S --needed --noconfirm \
        bash bc bison flex make git perl cpio kmod xz zstd tar rsync \
        python findutils coreutils gawk sed grep ca-certificates \
        clang lld llvm aarch64-linux-gnu-gcc \
        libelf openssl ncurses \
        dosfstools mtools e2fsprogs fakeroot android-tools
    log_ok "Arch Linux dependencies installed."
}

case "$OS_ID" in
    ubuntu|debian|deepin)
        install_ubuntu
        ;;
    alpine|postmarketos)
        install_alpine
        ;;
    arch|archarm)
        install_arch
        ;;
    *)
        die "Unsupported host OS '$OS_ID'. Supported: Ubuntu 24.04, Alpine 3.24, Debian, Arch."
        ;;
esac

log_info "Verifying key tools..."
for cmd in clang ld.lld make git tar xz zstd mkfs.vfat mcopy mke2fs depmod; do
    if command -v "$cmd" >/dev/null 2>&1; then
        printf "  [OK] %s (%s)\n" "$cmd" "$(command -v "$cmd")"
    else
        printf "  [MISSING] %s\n" "$cmd"
    fi
done
