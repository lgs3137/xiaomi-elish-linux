# 驱动包集成、固件打包与安装校验指南

本文档详细介绍如何使用一键驱动安装包、将驱动集成到任意 Linux Rootfs（如 Deepin、Arch Linux ARM、Ubuntu、Alpine）、打包 Fastboot 刷机镜像，以及使用 `elish-verify` 进行安装后一键校验。

---

## 1. 一键驱动包目录结构（标准 Linux FHS）

解压 `dist/elish-driver-pkg-<kver>.tar.gz` 后结构如下：

```text
elish-driver-pkg-<kver>/
├── install.sh                 # 通用一键安装脚本（支持在线 / 与离线 --root）
├── templates/fstab.elish      # PARTLABEL 挂载模板（安全合并，不覆盖原 fstab）
├── VERSION                    # 内核版本与构建元信息
├── MANIFEST.txt               # 文件清单
└── rootfs/
    ├── boot/                  # Image、elish-csot.dtb、elish-boe.dtb、SwitchSlotsApp.efi、simpleinit.uefi.cfg
    ├── usr/lib/modules/<kver>/# 完整内核模块树
    ├── usr/lib/firmware/      # qcom/sm8250/xiaomi/elish, cirrus, novatek, ath11k
    ├── usr/share/qcom/sm8250/Xiaomi/elish/  # HexagonFS 传感器注册表
    ├── usr/share/alsa/ucm2/   # 8 扬声器 UCM2 音频路由 + conf.d 软链接
    ├── usr/local/bin/         # elish-btaddr.sh, elish-qs-wait-accel.sh, qbootctl, elish-verify
    └── etc/                   # fstab 模板、udev/polkit 规则、systemd 单元、OpenRC init.d、skel 桌面配置
```

---

## 2. 方式 A：在已运行的平板 Linux 上一键安装

适用于已经在平板上启动了 Linux（Arch / Debian / Ubuntu / Deepin / Alpine），需要升级到 7.3.0 内核或补齐全部硬件驱动与配置：

```bash
tar -xzf elish-driver-pkg-7.3.0-elish-arm64.tar.gz
cd elish-driver-pkg-7.3.0-elish-arm64

# 华星光电屏幕（csot）或京东方屏幕（boe）
sudo ./install.sh --panel csot --user <你的用户名> --mask-sleep
```

`install.sh` 会自动完成：
- 自动识别目标系统的 `/lib` 与 `/usr/lib` 合并或分离布局；
- 部署内核、DTB、模块、厂商固件、ALSA UCM2、udev/polkit 规则；
- 将 `PARTLABEL=esp` 与 `PARTLABEL=persist` 安全追加到 `/etc/fstab`；
- 创建 `fastrpc` 与 `input` 用户组，修复 `/mnt/vendor/persist/sensors/registry` 的组权限（`chgrp fastrpc` + `g+rw` + `g+s`），并将指定用户加入 `input` 组；
- 执行 `depmod -a`；
- 自动识别 **systemd** 或 **OpenRC**，启用 `pcie-rescan`、`qbootctl`、`elish-btaddr` 等服务；
- 自动调用 `elish-verify` 输出校验报告。

### 可选参数

- `--wifi-mac AA:BB:CC:DD:EE:FF`：固定出厂 Wi-Fi MAC（默认使用基于 `machine-id` 的持久随机 MAC）。
- `--bt-mac AA:BB:CC:DD:EE:FF`：固定出厂蓝牙 MAC（默认开机从 `persist` 自动读取）。
- `--wifi-ssid "MyWiFi" --wifi-psk "MyPass"`：预写入 `iwd` Wi-Fi 凭据，首启自动联网。
- `--skip-boot` / `--skip-fstab` / `--skip-verify`：按需跳过对应步骤。

---

## 3. 方式 B：一键集成任意 Rootfs 并打包 Fastboot 固件

适用于在 PC / WSL2（Ubuntu 24.04 或 Alpine 3.24）上将驱动包直接集成到任意本地 Rootfs（例如 `deepin_rootfs.tar.gz`、`ArchLinuxARM-aarch64-latest.tar.gz`、`ubuntu-base-24.04-arm64.tar.gz`、`alpine-minirootfs.tar.gz`）并直接打包为 Fastboot 可刷入的镜像：

```bash
./elish.sh firmware \
  --rootfs /path/to/deepin_rootfs.tar.gz \
  --panel csot \
  --esp-size 0   # 默认 0 = 自动压缩为实际大小(最小40MB)，rootfs 自动 resize2fs -M 压缩 \
  --user deepin
```

可选参数：
- `--rootfs-size <MB>`：手动指定 `rootfs.img` 大小（默认自动按实际占用 + 1024 MB 余量生成）。
- `--sparse`：如果宿主机安装了 `img2simg`，将 `rootfs.img` 转换为 Android sparse 镜像（便于大镜像 Fastboot 传输）。
- `--wifi-ssid` / `--wifi-psk`：预配置首启 Wi-Fi。

### 生成的 Fastboot 固件（`dist/firmware/`）

| 文件 | 说明 | 对应分区 |
|---|---|---|
| `edk2-boot.img` | 小米平板 5 Pro UEFI 引导镜像 | `boot_b`（Android 保留在 `boot_a`） |
| `esp.img` | FAT32 ESP 镜像（含 `Image`、双面板 DTB、`SwitchSlotsApp.efi`、`simpleinit.uefi.cfg`） | `esp`（PARTLABEL=`esp`） |
| `rootfs.img` | ext4 根文件系统镜像（已完整集成 7.3.0 驱动、固件、服务与权限） | `linux`（PARTLABEL=`linux`） |
| `pre-flash-verify.txt` | 打包前自动执行的离线校验报告 | — |

---

## 4. Fastboot 刷入与双系统切换

> **前置**：设备需已解锁 Bootloader，且已在设备分区表尾部划分好 PARTLABEL 为 `esp` 和 `linux` 的分区（参考原项目分区步骤，切勿覆盖 Android 系统分区）。

```bash
fastboot getvar product          # 确认返回 elish
fastboot flash boot_b dist/firmware/edk2-boot.img
fastboot flash esp    dist/firmware/esp.img
fastboot flash linux  dist/firmware/rootfs.img
fastboot set_active b
fastboot reboot
```

- **切回 Android**：在开机 SimpleInit 菜单选择 `Reboot to Android (switch to slot A)`，或在 Fastboot 中执行 `fastboot set_active a`。
- **注意**：`qbootctl.service` 会在每次 Linux 启动时自动将当前槽位标记为 successful，防止重启数次后被 Bootloader 回滚到 slot A。

---

## 5. 安装后一键校验状态报告（`elish-verify`）

安装完成后，在平板上运行：

```bash
sudo elish-verify                # 终端彩色报告（自动识别中/英文）
sudo elish-verify --lang zh      # 强制中文报告
sudo elish-verify --report ~/elish-status.txt   # 同时保存文本报告
sudo elish-verify --json         # 输出 JSON 格式供脚本自动化解析
```

报告包含 7 大模块的状态检查（`PASS` / `WARN` / `FAIL`）及修复建议：
1. **Kernel & Boot**：内核版本、`Device-Tree` 型号、`/boot/Image`、`elish-*.dtb`、`SwitchSlotsApp.efi`、`simpleinit.uefi.cfg` 及当前 A/B 槽位。
2. **Modules**：`/lib/modules/<kver>`、`modules.dep` 索引及核心驱动（`ath11k_pci`、`snd_soc_sm8250`、`snd_soc_cs35l41_i2c`、`msm`、`qcom_q6v5_pas`）加载状态。
3. **Firmware**：`adsp/cdsp/slpi/venus`、`a650_gmu.bin`、`cs35l41` 功放固件、`nt36523` 触摸固件、`QCA6390` Wi-Fi 固件与 HexagonFS 传感器注册表。
4. **Audio**：ALSA UCM2 `Xiaomi/elish/HiFi.conf`、`conf.d/sm8250/Xiaomi-MiPad5Pro-elish.conf` 软链接及 `aplay -l` 声卡识别。
5. **Wi-Fi & Bluetooth**：`10-ath11k.link`、`wlan0` MAC 非全零校验、`hci0` 蓝牙 BDADDR 配置校验。
6. **Storage & Sensors**：`/etc/fstab` 的 `PARTLABEL=persist` 挂载、`/mnt/vendor/persist/sensors/registry` 的 `fastrpc` 组权限。
7. **Services & Udev**：systemd / OpenRC 服务（`pcie-rescan`、`qbootctl`、`elish-btaddr`）启用状态与 udev 规则完整性。

---

## 6. 用户态可选补丁（`patches/`）

- `patches/iio-sensor-proxy/0001-poll-sensors-claimed-during-enumeration.patch`：修复 `iio-sensor-proxy` 3.9 枚举期间被提前 claim 导致自动旋转无数据的问题。
- `patches/skvirt/*.patch`：适配 Wayland/KWin 平板模式虚拟键盘（不占用 Fcitx5 IM 槽位、接入物理键盘自动隐藏、倒 T 方向键与收起按钮）。

---

## 7. USB RNDIS 网卡服务（默认 IP `172.16.42.1/24`）

项目已内置 `elish-usb-rndis` 服务（同时支持 systemd 与 OpenRC），系统启动后自动通过 ConfigFS 挂载 `usb_f_rndis` 复合设备（含 Windows 11 `MSFT100` OS 描述符，即插即用免驱）并为生成的 USB 网卡（`usb0` / `rndis0`）分配默认静态 IP **`172.16.42.1/24`**，同时已配置 `NetworkManager` 与 `systemd-networkd` 规则避免覆盖该地址。

- **PC 端连接**：通过 USB-C 线连接平板与电脑后，将电脑端新增的 RNDIS 网卡设置为 `172.16.42.2/24`（子网掩码 `255.255.255.0`），即可直接 `ssh <user>@172.16.42.1`。
- **自定义 IP**：如需修改默认网段，可在 `/etc/systemd/system/elish-usb-rndis.service` 或 `/etc/systemd/network/20-elish-rndis.network` 中调整 `ELISH_RNDIS_IP` / `Address`。

---

## 8. 镜像压缩与开机自动扩容（`esp.img` & `rootfs.img`）

- **构建阶段自动压缩**：`build-firmware.sh` 默认按 `/boot` 实际占用 + 16 MB（FAT32 最小 40 MB）生成紧凑的 `esp.img`，并对 `rootfs.img` 执行 `resize2fs -M` 收缩至最小实际体积，大幅缩短 `fastboot flash` 传输时间（也可附加 `--sparse` 进一步稀疏压缩）。
- **开机自动扩容**：镜像内置 `elish-resize-fs` 服务（systemd / OpenRC），系统启动后会自动将 `PARTLABEL=linux`（在线 `resize2fs`）与 `PARTLABEL=esp`（通过 `fatresize` 或安全备份+`mkfs.vfat`+还原）扩展填满设备上的实际分区空间。
