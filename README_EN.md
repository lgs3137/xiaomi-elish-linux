# xiaomi-elish-linux-7.3

[中文文档](README.md)

All-in-one Linux **7.3.0** kernel builder, generic one-click driver package generator, rootfs integrator, and Fastboot firmware packer for **Xiaomi Pad 5 Pro (`xiaomi-elish`, Snapdragon 870 / SM8250-AC)**, based on the postmarketOS SM8250 mainline kernel (`https://gitlab.nura.eco/soc/qualcomm-sm8250/linux`).

> **⚠️ Warning**: Always verify partition labels/slots and back up your `persist` partition and GPT table before flashing.

## Key Features

1. **7.3.0 Kernel Build & One-Click Driver Package**:
   - Clones `soc/qualcomm-sm8250/linux` (`7.3.0-dev` by default), idempotently applies audio fixes (S16 playback restriction, 8-amp CS35L41 channel mapping, PUP_DONE timeout workaround), and builds `Image`, DTBs (`elish-csot.dtb`, `elish-boe.dtb`), and modules.
   - Outputs a standard FHS-structured one-click installer package: `dist/elish-driver-pkg-<kver>.tar.gz`.
2. **Distro-Agnostic One-Click Installer (`install.sh`)**:
   - Auto-detects merged-usr vs. split-usr (`/lib` vs `/usr/lib`) and **systemd** vs. **OpenRC** (supports Arch/ALARM, Debian/Ubuntu, Deepin, Alpine/postmarketOS).
   - Installs kernel, `/boot` ESP assets, vendor firmware, ALSA UCM2 routing, udev/polkit rules, Wi-Fi/BT MAC fixes, safely merges `/etc/fstab`, creates `fastrpc`/`input` groups, fixes `persist` sensor permissions, runs `depmod`, and enables services.
3. **Any-Rootfs Integration & Direct Fastboot `.img` Generation**:
   - Integrates the driver package into any rootfs archive or directory (e.g., `deepin_rootfs.tar.gz`, `ArchLinuxARM-aarch64-latest.tar.gz`, `ubuntu-base-arm64.tar.gz`, `alpine-minirootfs.tar.gz`) and builds `edk2-boot.img`, `esp.img`, and `rootfs.img` **without loop mounts** (`mtools` + `mke2fs -d`).
4. **Win11 WSL2 Alpine 3.24 & x64 Ubuntu 24.04 Build Support**:
   - `scripts/setup-env.sh` installs all toolchain and image-building dependencies on both environments and checks for WSL2 DrvFs (`/mnt/c`) case-sensitivity hazards.
5. **One-Click Post-Install Verification Report (`elish-verify`)**:
   - Audits kernel, ESP, modules, firmware blobs, Wi-Fi/BT MACs, ALSA UCM2, SLPI sensors/permissions, and services (supports live `/`, offline `--root`, `--report <file>`, and `--json`).

## Quick Start

```bash
# 1. Install build dependencies (Ubuntu 24.04 or WSL2 Alpine 3.24)
./elish.sh setup

# 2. Build kernel 7.3.0 & create one-click driver package
./elish.sh kernel --branch 7.3.0-dev
./elish.sh package

# 3. (Optional) Integrate into any Linux rootfs & pack Fastboot images
./elish.sh firmware --rootfs /path/to/deepin_rootfs.tar.gz --panel csot

# Or run the entire pipeline in one command:
./elish.sh all --branch 7.3.0-dev --rootfs /path/to/deepin-wsl-rootfs-arm64.tar.gz --panel csot --root-pass 123456 --install-deps
```

Flash via Fastboot:

```bash
fastboot flash boot_b dist/firmware/edk2-boot.img
fastboot flash esp    dist/firmware/esp.img
fastboot flash linux  dist/firmware/rootfs.img
fastboot set_active b
fastboot reboot
```

Run verification on the tablet after booting Linux:

```bash
sudo elish-verify
```

## Documentation

- [Build Guide (EN)](docs/BUILD_GUIDE_EN.md) | [编译指南 (ZH)](docs/BUILD_GUIDE.md)
- [Integration & Flashing Guide (EN)](docs/INTEGRATION_GUIDE_EN.md) | [集成与刷机指南 (ZH)](docs/INTEGRATION_GUIDE.md)

## Licenses

Kernel patches and scripts: same terms as their upstream projects.
Vendor firmware blobs in `firmware/` remain property of their respective
owners (Qualcomm / Xiaomi / Cirrus / Novatek) and are mirrored here for
device enablement only — see [firmware/README.md](firmware/README.md).
