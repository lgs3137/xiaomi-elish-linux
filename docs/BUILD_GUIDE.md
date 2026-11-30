# 编译指南（Ubuntu 24.04 & Win11 WSL2 Alpine 3.24）

本指南说明如何在 **x64 Ubuntu 24.04** 以及 **Windows 11 WSL2 下的 Alpine 3.24** 环境中编译 Xiaomi Pad 5 Pro (`xiaomi-elish`) 的 Linux 7.3.0 内核并生成一键驱动安装包。

## 1. WSL2 重要前置要求

如果你在 Windows 11 WSL2 中运行构建：

1. **必须在 WSL2 原生 ext4 文件系统中构建**（例如 `~/xiaomi-elish-linux-7.3`）。
   - **不要**放在 `/mnt/c/...` 或 `/mnt/d/...` 下：Linux 内核源码包含仅大小写不同的文件（如 `xt_MARK.c` 与 `xt_mark.c`），NTFS/DrvFs 默认不区分大小写且 POSIX 权限模拟不完整，会导致源码检出损坏或 rootfs 权限丢失。
2. 建议为 WSL2 分配足够内存（`.wslconfig` 中 `memory=8GB` 以上）与磁盘空间（源码+构建产物约需 15–20 GB）。

## 2. 一键安装构建依赖

在项目根目录执行：

```bash
./elish.sh setup
```

`scripts/setup-env.sh` 会自动识别当前宿主机系统并安装对应依赖：

| 宿主机环境 | 包管理器 | 安装的核心工具链与镜像工具 |
|---|---|---|
| **x64 Ubuntu 24.04** | `apt-get` | `clang`, `lld`, `llvm`, `gcc-aarch64-linux-gnu`, `libelf-dev`, `libssl-dev`, `dosfstools`, `mtools`, `e2fsprogs`, `fakeroot`, `android-sdk-libsparse-utils` |
| **Win11 WSL2 Alpine 3.24** | `apk` | `clang`, `lld`, `llvm`, `musl-dev`, `elfutils-dev`, `openssl-dev`, `linux-headers`, `argp-standalone`, `fts-dev`, `dosfstools`, `mtools`, `e2fsprogs`, `e2fsprogs-extra`, `fakeroot`, `bash` |

> **Alpine 3.24 提示**：确保 `/etc/apk/repositories` 中已启用 `main` 与 `community` 仓库（如需 `img2simg` 稀疏镜像转换）。脚本内部使用 `mtools`（`mcopy`）与 `mke2fs -d` 生成镜像，**无需 `mount -o loop`**，在 WSL2 容器/非特权环境下均可直接运行。

## 3. 编译 7.3.0 内核

### 默认编译（LLVM/Clang + 7.3.0-dev）

```bash
./elish.sh kernel
```

常用参数说明：

| 参数 | 默认值 | 说明 |
|---|---|---|
| `--repo <url>` | `https://gitlab.nura.eco/soc/qualcomm-sm8250/linux.git` | 上游内核 Git 仓库 |
| `--branch <name>` | `7.3.0-dev` | 目标分支或 Tag（若 `7.3.0-dev` 不存在会自动检测 `7.3.0`） |
| `--toolchain <llvm\|gcc>` | `llvm` | 推荐使用 `llvm`（Clang + LLD）；Alpine 上请保持 `llvm` |
| `--localversion <str>` | `-elish-arm64` | 内核版本号后缀 |
| `--jobs <N>` | 自动检测 CPU 核心数 | 并行编译线程数 |
| `--menuconfig` | 关闭 | 编译前打开交互式配置菜单 |
| `--skip-patches` | 关闭 | 跳过应用 `kernel/patches/*.patch` |
| `--clean` | 关闭 | 编译前执行 `make mrproper` |

### 关于内核补丁（`kernel/patches/`）

`build-kernel.sh` 会自动检查 `kernel/patches/` 下的 3 个音频修复补丁：
1. `0001-ASoC-qcom-q6asm-restrict-playback-to-S16-on-sm8250.patch`：限制播放采样格式为 S16，解决音量过小/失真问题。
2. `0002-ASoC-qcom-sm8250-set-codec-RX-channel-map-for-elish-.patch`：修正 8 路 CS35L41 功放的左右声道 RX 时隙映射。
3. `0003-ASoC-cs35l41-skip-PUP_DONE-wait-on-INT_BOOST-warn-on.patch`：跳过 `INT_BOOST` 模式下的 `PUP_DONE` 轮询等待，消除功放上电超时失败。

脚本采用**幂等检测**：如果 7.3.0 上游已经合并了其中某个补丁（`git apply --reverse --check` 通过），会自动跳过该补丁而不会中断构建。

### 编译产物位置

编译完成后产物保存在 `build/kernel-out/`：
- `build/kernel-out/esp/Image`：ARM64 内核镜像
- `build/kernel-out/esp/elish-csot.dtb`：华星光电（CSOT）面板设备树
- `build/kernel-out/esp/elish-boe.dtb`：京东方（BOE）面板设备树
- `build/kernel-out/modules/lib/modules/<kver>/`：配套内核模块树
- `build/kernel-out/kernel.env`：版本与构建元数据

## 4. 生成一键驱动安装包

```bash
./elish.sh package
```

生成的驱动包位于 `dist/elish-driver-pkg-<kver>.tar.gz`（同时生成 `dist/elish-driver-pkg-latest.tar.gz`）。
该压缩包可直接拷贝到任意运行 Linux 的小米平板 5 Pro 上解压后执行 `sudo ./install.sh`，或在本机直接用于打包 Rootfs Fastboot 固件。

## 6. 精简 Rootfs 一键补全依赖与快速打包
对于缺少 `udev`、`kmod`、`NetworkManager` 的精简镜像（如 `deepin-wsl-rootfs-arm64.tar.gz`），推荐使用 `--root-pass` 与 `--install-deps` 组合参数：

```bash
./elish.sh all \
  --rootfs build/deepin-wsl-rootfs-arm64.tar.gz \
  --panel csot \
  --root-pass 123456 \
  --install-deps
```

若内核已编译过，仅需重新打包 Rootfs 镜像，可改为：
```bash
./elish.sh firmware \
  --rootfs build/deepin-wsl-rootfs-arm64.tar.gz \
  --panel csot \
  --root-pass 123456 \
  --install-deps
```

在 x86_64 宿主机（Ubuntu 24.04 / Win11 WSL2 Alpine 3.24）首次运行 `--install-deps` 时，脚本会自动安装 `qemu-aarch64` / `qemu-user-static` 并注册 `binfmt_misc`，无需手动配置交叉 `chroot` 环境。
