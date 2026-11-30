#!/usr/bin/env bash
# Clone, patch, configure, and build Xiaomi Pad 5 Pro (xiaomi-elish) kernel 7.3.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

KERNEL_REPO="${KERNEL_REPO:-https://gitlab.nura.eco/soc/qualcomm-sm8250/linux.git}"
KERNEL_BRANCH="${KERNEL_BRANCH:-7.3.0-dev}"
SRC_DIR="${SRC_DIR:-$PROJ_ROOT/build/linux-src}"
OUT_DIR="${OUT_DIR:-$PROJ_ROOT/build/kernel-out}"
TOOLCHAIN="${TOOLCHAIN:-llvm}"
LOCALVERSION="${LOCALVERSION:--elish-arm64}"
JOBS="${JOBS:-$(get_nproc)}"
SKIP_PATCHES=0
RUN_MENUCONFIG=0
CLEAN_BUILD=0
KEEP_BUILD_LINKS=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]
  --repo <url>           Kernel git repository (default: $KERNEL_REPO)
  --branch <name>        Git branch/tag/commit (default: $KERNEL_BRANCH)
  --src-dir <dir>        Kernel source checkout directory (default: $SRC_DIR)
  --out-dir <dir>        Output staging directory (default: $OUT_DIR)
  --toolchain <llvm|gcc> Compiler toolchain (default: $TOOLCHAIN)
  --localversion <str>   CONFIG_LOCALVERSION (default: $LOCALVERSION)
  --jobs <N>             Parallel build jobs (default: $JOBS)
  --menuconfig           Run interactive menuconfig before building
  --skip-patches         Do not apply kernel/patches/*.patch
  --keep-build-links     Keep build/ and source/ symlinks in /lib/modules
  --clean                Run make mrproper before configuring
  -h, --help             Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --repo) KERNEL_REPO="$2"; shift 2 ;;
        --branch) KERNEL_BRANCH="$2"; shift 2 ;;
        --src-dir) SRC_DIR="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --toolchain) TOOLCHAIN="$2"; shift 2 ;;
        --localversion) LOCALVERSION="$2"; shift 2 ;;
        --jobs) JOBS="$2"; shift 2 ;;
        --menuconfig) RUN_MENUCONFIG=1; shift ;;
        --skip-patches) SKIP_PATCHES=1; shift ;;
        --keep-build-links) KEEP_BUILD_LINKS=1; shift ;;
        --clean) CLEAN_BUILD=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) die "Unknown option: $1" ;;
    esac
done

need_cmd git make perl bc bison flex tar depmod
check_wsl_fs_safety "$PROJ_ROOT"

MAKE_ARGS=(ARCH=arm64 -j"$JOBS")
if [ "$TOOLCHAIN" = "llvm" ]; then
    need_cmd clang ld.lld
    MAKE_ARGS+=(LLVM=1)
    # Cross-compile host/target cleanly on x86_64
    if [ "$(uname -m)" != "aarch64" ]; then
        MAKE_ARGS+=(CROSS_COMPILE=aarch64-linux-gnu-)
    fi
elif [ "$TOOLCHAIN" = "gcc" ]; then
    if [ "$(uname -m)" != "aarch64" ]; then
        need_cmd aarch64-linux-gnu-gcc
        MAKE_ARGS+=(CROSS_COMPILE=aarch64-linux-gnu-)
    fi
else
    die "Invalid --toolchain '$TOOLCHAIN' (must be 'llvm' or 'gcc')"
fi

# 1. Clone or update kernel source
if [ ! -d "$SRC_DIR/.git" ]; then
    mkdir -p "$(dirname "$SRC_DIR")"
    log_info "Checking remote branches on $KERNEL_REPO..."
    if ! git ls-remote --exit-code --heads "$KERNEL_REPO" "$KERNEL_BRANCH" >/dev/null 2>&1; then
        log_warn "Branch '$KERNEL_BRANCH' not found on remote. Available 7.x branches:"
        git ls-remote --heads "$KERNEL_REPO" 'refs/heads/7.*' | awk '{print "  " $2}' | sed 's|refs/heads/||' || true
        # Auto-fallback to 7.3.0 if 7.3.0-dev is absent
        if [ "$KERNEL_BRANCH" = "7.3.0-dev" ] && git ls-remote --exit-code --heads "$KERNEL_REPO" "7.3.0" >/dev/null 2>&1; then
            KERNEL_BRANCH="7.3.0"
            log_warn "Auto-selected branch '$KERNEL_BRANCH'."
        else
            die "Specify a valid branch via --branch <name>."
        fi
    fi
    log_info "Cloning $KERNEL_REPO (branch: $KERNEL_BRANCH)..."
    git clone --depth 1 --branch "$KERNEL_BRANCH" "$KERNEL_REPO" "$SRC_DIR"
else
    log_info "Using existing kernel source at $SRC_DIR"
fi

cd "$SRC_DIR"

# 2. Apply local patches idempotently
if [ "$SKIP_PATCHES" -eq 0 ] && compgen -G "$PROJ_ROOT/kernel/patches/*.patch" >/dev/null; then
    log_info "Checking and applying patches from kernel/patches/..."
    for p in "$PROJ_ROOT/kernel/patches/"*.patch; do
        pname="$(basename "$p")"
        if git apply --reverse --check "$p" >/dev/null 2>&1; then
            log_info "Patch already applied (or merged upstream), skipping: $pname"
        elif git apply --check "$p" >/dev/null 2>&1; then
            git -c user.name="elish-builder" -c user.email="builder@localhost" am --3way "$p" || git apply "$p"
            log_ok "Applied patch: $pname"
        else
            log_warn "Patch $pname does not apply cleanly on $KERNEL_BRANCH; trying 3-way apply..."
            if git apply --3way "$p"; then
                log_ok "Applied patch (3-way): $pname"
            else
                die "Failed to apply $pname. Inspect $SRC_DIR or run with --skip-patches."
            fi
        fi
    done
fi

# 3. Configure kernel
if [ "$CLEAN_BUILD" -eq 1 ]; then
    log_info "Cleaning kernel tree (mrproper)..."
    make "${MAKE_ARGS[@]}" mrproper
fi

cp "$PROJ_ROOT/kernel/config" "$SRC_DIR/.config"
if [ -n "$LOCALVERSION" ]; then
    sed -i "s|^CONFIG_LOCALVERSION=.*|CONFIG_LOCALVERSION=\"$LOCALVERSION\"|" "$SRC_DIR/.config"
fi

log_info "Updating .config via olddefconfig..."
make "${MAKE_ARGS[@]}" olddefconfig

if [ "$RUN_MENUCONFIG" -eq 1 ]; then
    make "${MAKE_ARGS[@]}" menuconfig
fi

KVER="$(make -s "${MAKE_ARGS[@]}" kernelrelease)"
log_info "Target kernel release: $KVER"

# 4. Build Image, DTBs, and Modules
log_info "Building Image, dtbs, and modules with $JOBS jobs ($TOOLCHAIN)..."
make "${MAKE_ARGS[@]}" Image dtbs modules

# 5. Stage output
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/esp" "$OUT_DIR/modules"

cp -f "$SRC_DIR/arch/arm64/boot/Image" "$OUT_DIR/esp/Image"

CSOT_DTB="$(find "$SRC_DIR/arch/arm64/boot/dts" -name "*xiaomi-elish-csot.dtb" | head -n1 || true)"
BOE_DTB="$(find "$SRC_DIR/arch/arm64/boot/dts" -name "*xiaomi-elish-boe.dtb" | head -n1 || true)"
[ -n "$CSOT_DTB" ] || die "Could not find built *xiaomi-elish-csot.dtb!"
[ -n "$BOE_DTB" ]  || die "Could not find built *xiaomi-elish-boe.dtb!"

cp -f "$CSOT_DTB" "$OUT_DIR/esp/elish-csot.dtb"
cp -f "$BOE_DTB"  "$OUT_DIR/esp/elish-boe.dtb"

log_info "Installing kernel modules to staging directory..."
make "${MAKE_ARGS[@]}" INSTALL_MOD_PATH="$OUT_DIR/modules" modules_install

if [ "$KEEP_BUILD_LINKS" -eq 0 ]; then
    rm -f "$OUT_DIR/modules/lib/modules/$KVER/build" "$OUT_DIR/modules/lib/modules/$KVER/source"
fi

depmod -b "$OUT_DIR/modules" "$KVER"

cat > "$OUT_DIR/kernel.env" <<EOF
KVER=$KVER
KERNEL_REPO=$KERNEL_REPO
KERNEL_BRANCH=$KERNEL_BRANCH
TOOLCHAIN=$TOOLCHAIN
BUILD_DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

log_ok "Kernel build complete!"
log_info "  Kernel Version : $KVER"
log_info "  Image + DTBs   : $OUT_DIR/esp/"
log_info "  Modules        : $OUT_DIR/modules/lib/modules/$KVER"
