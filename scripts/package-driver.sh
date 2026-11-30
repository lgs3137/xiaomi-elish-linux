#!/usr/bin/env bash
# Package compiled kernel, modules, firmware, configs, and one-click installer into dist/
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=common.sh
. "$SCRIPT_DIR/common.sh"

OUT_DIR="${OUT_DIR:-$PROJ_ROOT/build/kernel-out}"
DIST_DIR="${DIST_DIR:-$PROJ_ROOT/dist}"
STAGE_DIR="$PROJ_ROOT/build/pkg-stage"

[ -f "$OUT_DIR/kernel.env" ] || die "Kernel build not found at $OUT_DIR. Run scripts/build-kernel.sh first."
# shellcheck disable=SC1090
. "$OUT_DIR/kernel.env"

PKG_NAME="elish-driver-pkg-${KVER}"
PKG_ROOT="$STAGE_DIR/$PKG_NAME"
ROOTFS="$PKG_ROOT/rootfs"

log_info "Packaging $PKG_NAME..."
rm -rf "$PKG_ROOT"
mkdir -p "$ROOTFS"/{boot,usr/lib/modules,usr/lib/firmware,usr/share/qcom/sm8250/Xiaomi/elish,usr/share/alsa/ucm2,usr/local/bin,etc/skel} "$PKG_ROOT/templates"

# 1. Boot / ESP
cp -f "$OUT_DIR/esp/Image" "$ROOTFS/boot/"
cp -f "$OUT_DIR/esp/elish-csot.dtb" "$ROOTFS/boot/"
cp -f "$OUT_DIR/esp/elish-boe.dtb" "$ROOTFS/boot/"
cp -f "$PROJ_ROOT/esp/SwitchSlotsApp.efi" "$ROOTFS/boot/"
cp -f "$PROJ_ROOT/esp/simpleinit.uefi.cfg" "$ROOTFS/boot/"

# 2. Kernel modules
cp -a "$OUT_DIR/modules/lib/modules/." "$ROOTFS/usr/lib/modules/"

# 3. Vendor firmware
mkdir -p "$ROOTFS/usr/lib/firmware/qcom/sm8250/xiaomi/elish" \
         "$ROOTFS/usr/lib/firmware/cirrus" \
         "$ROOTFS/usr/lib/firmware/novatek" \
         "$ROOTFS/usr/lib/firmware/ath11k" \
         "$ROOTFS/usr/lib/firmware/qca"
cp -a "$PROJ_ROOT/firmware/sm8250/." "$ROOTFS/usr/lib/firmware/qcom/sm8250/xiaomi/elish/"
cp -a "$PROJ_ROOT/firmware/qcom/." "$ROOTFS/usr/lib/firmware/qcom/"
cp -a "$PROJ_ROOT/firmware/cirrus/." "$ROOTFS/usr/lib/firmware/cirrus/"
cp -a "$PROJ_ROOT/firmware/novatek/." "$ROOTFS/usr/lib/firmware/novatek/"
cp -a "$PROJ_ROOT/firmware/ath11k/." "$ROOTFS/usr/lib/firmware/ath11k/"
[ -d "$PROJ_ROOT/firmware/qca" ] && cp -a "$PROJ_ROOT/firmware/qca/." "$ROOTFS/usr/lib/firmware/qca/"
cp -a "$PROJ_ROOT/firmware/hexagonfs/." "$ROOTFS/usr/share/qcom/sm8250/Xiaomi/elish/"

# 4. Configs, UCM2, binaries, scripts
cp -a "$PROJ_ROOT/configs/usr/share/alsa/ucm2/." "$ROOTFS/usr/share/alsa/ucm2/"
cp -a "$PROJ_ROOT/configs/usr/local/bin/." "$ROOTFS/usr/local/bin/"
cp -f "$SCRIPT_DIR/verify-elish.sh" "$ROOTFS/usr/local/bin/elish-verify"
cp -a "$PROJ_ROOT/configs/etc/." "$ROOTFS/etc/"
# Move fstab to templates/ so install.sh merges instead of overwriting
if [ -f "$ROOTFS/etc/fstab" ]; then
    mv -f "$ROOTFS/etc/fstab" "$PKG_ROOT/templates/fstab.elish"
fi
if [ -d "$PROJ_ROOT/configs/home" ]; then
    cp -a "$PROJ_ROOT/configs/home/." "$ROOTFS/etc/skel/"
fi

chmod 755 "$ROOTFS/usr/local/bin/"* "$ROOTFS/etc/init.d/"* 2>/dev/null || true

# 5. Standalone installer & metadata
cp -f "$SCRIPT_DIR/install-elish.sh" "$PKG_ROOT/install.sh"
chmod 755 "$PKG_ROOT/install.sh"

cat > "$PKG_ROOT/VERSION" <<EOF
PKG_NAME=$PKG_NAME
KVER=$KVER
KERNEL_BRANCH=$KERNEL_BRANCH
BUILD_DATE=$BUILD_DATE
EOF

(cd "$ROOTFS" && find . -maxdepth 4 | sort) > "$PKG_ROOT/MANIFEST.txt"

mkdir -p "$DIST_DIR"
TAR_PATH="$DIST_DIR/${PKG_NAME}.tar.gz"
tar -C "$STAGE_DIR" -czf "$TAR_PATH" "$PKG_NAME"
cp -f "$TAR_PATH" "$DIST_DIR/elish-driver-pkg-latest.tar.gz"

log_ok "Driver package created: $TAR_PATH"
log_info "Size: $(du -h "$TAR_PATH" | awk '{print $1}')"
