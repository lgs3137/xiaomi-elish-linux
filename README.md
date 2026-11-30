# xiaomi-elish-linux

[English](README_EN.md)

基于 postmarketOS SM8250 主线内核（**7.3.0**，`https://gitlab.nura.eco/soc/qualcomm-sm8250/linux`）的**小米平板 5 Pro（xiaomi-elish，骁龙 870）**一键内核编译、通用驱动包生成、任意 Linux Rootfs 集成与 Fastboot 固件打包项目。

> **⚠️ 重要提醒**：刷写分区与 Fastboot 操作前请务必确认分区名与槽位，并提前备份 `persist` 分区与 GPT 分区表。

## 核心特性

1. **一键编译 7.3.0 内核并生成标准驱动安装包**：
   - 自动克隆 `soc/qualcomm-sm8250/linux`（默认 `7.3.0-dev`，支持自定义分支），幂等应用音频修复补丁（S16 限幅、8 路 CS35L41 左右声道映射、PUP_DONE 超时降级）。
   - 编译 `Image`、双面板 DTB（`elish-csot.dtb` / `elish-boe.dtb`）与内核模块，输出符合 Linux FHS 目录结构的通用一键安装包 `dist/elish-driver-pkg-<kver>.tar.gz`。
2. **通用一键安装（跨发行版、跨 Init 系统）**：
   - `install.sh` 自动识别目标系统的 `/lib` 与 `/usr/lib`（兼容 Arch、Debian/Ubuntu、Deepin、Alpine/postmarketOS），自动适配 **systemd** 与 **OpenRC**。
   - 一键部署内核、`boot` 文件、厂商固件（DSP/CS35L41/Novatek/QCA6390/HexagonFS）、ALSA UCM2 音频路由、udev/polkit 规则、Wi-Fi/蓝牙 MAC 修复，自动合并 `/etc/fstab`、创建 `fastrpc`/`input` 用户组、修复 `persist` 传感器权限、执行 `depmod` 并启用服务。
3. **任意 Linux Rootfs 一键集成 & Fastboot 固件直出**：
   - 支持指定任意本地 rootfs 压缩包或目录（如 `deepin_rootfs.tar.gz`、`ArchLinuxARM-aarch64-latest.tar.gz`、`ubuntu-base-arm64.tar.gz`、`alpine-minirootfs.tar.gz`），无需 `mount -o loop`（基于 `mtools` 与 `mke2fs -d`），直接生成可刷入的 `edk2-boot.img`、`esp.img`、`rootfs.img`。
4. **原生支持 Win11 WSL2 Alpine 3.24 与 x64 Ubuntu 24.04**：
   - 提供 `scripts/setup-env.sh` 自动安装两个平台的全部构建依赖，并内置 WSL2 DrvFs（`/mnt/c`）大小写敏感检测与提醒。
5. **安装后一键校验状态报告**：
   - 内置 `elish-verify`（`scripts/verify-elish.sh`），支持实机在线与离线 rootfs 校验，输出包含内核、ESP、模块、固件、Wi-Fi/BT、声卡 UCM2、传感器与服务状态的可读报告与修复建议（支持 `--report` 导出与 `--json` 输出）。

## 目录结构

```text
elish.sh                  统一命令行入口
scripts/
  setup-env.sh            Ubuntu 24.04 / Alpine 3.24 环境依赖一键安装
  build-kernel.sh         克隆 7.3.0 内核、打补丁并编译 Image/DTB/Modules
  package-driver.sh       生成通用一键驱动包 dist/elish-driver-pkg-*.tar.gz
  install-elish.sh        通用一键安装脚本（支持在线 / 与离线 --root）
  build-firmware.sh       集成任意 rootfs 并打包 edk2-boot.img / esp.img / rootfs.img
  verify-elish.sh         一键校验状态报告脚本（安装为 /usr/local/bin/elish-verify）
edk2/                     UEFI 镜像 boot-elish.img
esp/                      SwitchSlotsApp.efi 与 simpleinit.uefi.cfg 模板
firmware/                 厂商固件 blob（sm8250, cirrus, novatek, qcom, ath11k, hexagonfs）
kernel/                   基础 .config 与音频修复补丁（kernel/patches/）
configs/                  systemd / OpenRC / udev / polkit / ALSA UCM2 / 桌面配置
patches/                  用户态可选补丁（iio-sensor-proxy 竞态修复、skvirt OSK）
docs/                     详细中英文编译、集成与校验文档
```

## 快速开始

```bash
# 1. 安装构建依赖（Ubuntu 24.04 或 WSL2 Alpine 3.24）
./elish.sh setup

# 2. 编译 7.3.0 内核并生成一键驱动安装包
./elish.sh kernel --branch 7.3.0-dev
./elish.sh package

# 3. （可选）集成任意 rootfs 并直接打包 Fastboot 镜像
./elish.sh firmware --rootfs /path/to/deepin-wsl-rootfs-arm64.tar.gz --panel csot --root-pass 123456 --install-deps

# 或一条命令全流程完成：
./elish.sh all --branch 7.3.0-dev --rootfs /path/to/deepin-wsl-rootfs-arm64.tar.gz --panel csot --root-pass 123456 --install-deps
```

刷入 Fastboot 固件：

```bash
fastboot flash boot_b dist/firmware/edk2-boot.img
fastboot flash esp    dist/firmware/esp.img
fastboot flash linux  dist/firmware/rootfs.img
fastboot set_active b
fastboot reboot
```

在平板进入 Linux 后运行一键校验报告：

```bash
sudo elish-verify
```

## 详细文档

- [编译指南（中文）](docs/BUILD_GUIDE.md) | [Build Guide (EN)](docs/BUILD_GUIDE_EN.md)
- [集成与刷机指南（中文）](docs/INTEGRATION_GUIDE.md) | [Integration & Flashing Guide (EN)](docs/INTEGRATION_GUIDE_EN.md)

## 致谢

- [luckyle7749/elish-alarm](https://github.com/luckyle7749/elish-alarm)

## 许可证

内核补丁与脚本遵循各自上游项目的许可条款。
`firmware/` 中的厂商固件 blob 版权归原厂商所有
(Qualcomm / Xiaomi / Cirrus / Novatek)，仅为设备启用而镜像分发 ——
详见 [firmware/README.md](firmware/README.md)。
