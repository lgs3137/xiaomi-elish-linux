# Build Guide (x64 Ubuntu 24.04 & Win11 WSL2 Alpine 3.24)

This guide explains how to set up the build environment, compile the Linux **7.3.0** kernel for Xiaomi Pad 5 Pro (`xiaomi-elish`), and generate the universal one-click driver package on **x64 Ubuntu 24.04** or **Windows 11 WSL2 Alpine 3.24**.

## 1. WSL2 Prerequisites

If building under Windows 11 WSL2:

1. **Always build inside the native WSL2 ext4 filesystem** (e.g. `~/xiaomi-elish-linux-7.3`), **NOT** under `/mnt/c/` or `/mnt/d/`. The Linux kernel tree contains case-sensitive filenames (e.g. `xt_MARK.c` vs `xt_mark.c`) and requires proper POSIX permissions.
2. Allocate at least 8 GB RAM and ~20 GB free disk space to WSL2.

## 2. Install Build Dependencies

Run from the project root:

```bash
./elish.sh setup
```

`scripts/setup-env.sh` automatically detects your host OS:
- **Ubuntu 24.04 (`apt-get`)**: installs `clang`, `lld`, `llvm`, `gcc-aarch64-linux-gnu`, `libelf-dev`, `libssl-dev`, `dosfstools`, `mtools`, `e2fsprogs`, `fakeroot`, `android-sdk-libsparse-utils`, and standard build tools.
- **Alpine 3.24 (`apk`)**: installs `clang`, `lld`, `llvm`, `musl-dev`, `elfutils-dev`, `openssl-dev`, `linux-headers`, `argp-standalone`, `fts-dev`, `dosfstools`, `mtools`, `e2fsprogs`, `e2fsprogs-extra`, `fakeroot`, and `bash`.

> **Note**: Both `esp.img` and `rootfs.img` are generated using `mtools` and `mke2fs -d`, so **no loop-device mounting is required**, making it 100% compatible with WSL2 and unprivileged environments.

## 3. Compile Kernel 7.3.0

```bash
./elish.sh kernel --branch 7.3.0-dev
```

Key options:
- `--repo <url>`: Override kernel Git repository (default: `https://gitlab.nura.eco/soc/qualcomm-sm8250/linux.git`).
- `--branch <name>`: Branch/tag/commit (default: `7.3.0-dev`, auto-falls back to `7.3.0` if `7.3.0-dev` is not present).
- `--toolchain <llvm|gcc>`: Default `llvm` (Clang + LLD; recommended for both Ubuntu 24.04 and Alpine 3.24).
- `--localversion <str>`: Default `-elish-arm64`.
- `--jobs <N>`: Parallel make jobs (defaults to `nproc`).
- `--menuconfig`: Launch `make menuconfig` before compiling.
- `--skip-patches`: Skip `kernel/patches/*.patch`.
- `--clean`: Run `make mrproper` first.

`build-kernel.sh` applies `kernel/patches/*.patch` **idempotently**: if an upstream 7.3.0 commit already includes one of the audio fixes, it is automatically skipped.

Build outputs are staged in `build/kernel-out/`:
- `esp/Image`, `esp/elish-csot.dtb`, `esp/elish-boe.dtb`
- `modules/lib/modules/<kver>/`
- `kernel.env`

## 4. Generate the One-Click Driver Package

```bash
./elish.sh package
```

This creates `dist/elish-driver-pkg-<kver>.tar.gz` (and `dist/elish-driver-pkg-latest.tar.gz`) containing a standard Linux FHS `rootfs/` overlay, `templates/fstab.elish`, `install.sh`, and `elish-verify`.

## 6. Minimal Rootfs Dependency Injection (`--install-deps`)
For minimal WSL/container rootfs tarballs lacking `udev`, `kmod`, or `NetworkManager` (such as `deepin-wsl-rootfs-arm64.tar.gz`), combine `--root-pass` and `--install-deps`:

```bash
./elish.sh all \
  --rootfs build/deepin-wsl-rootfs-arm64.tar.gz \
  --panel csot \
  --root-pass 123456 \
  --install-deps
```

On x86_64 hosts (Ubuntu 24.04 or Win11 WSL2 Alpine 3.24), `--install-deps` automatically installs `qemu-aarch64` / `qemu-user-static` and registers `binfmt_misc` if missing.
