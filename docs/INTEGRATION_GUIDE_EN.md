# Integration, Firmware Packing & Verification Guide

This guide covers using the universal one-click driver package, integrating it into any Linux rootfs (e.g., Deepin, Arch Linux ARM, Ubuntu, Alpine), packing Fastboot-flashable `.img` files, and running `elish-verify`.

---

## 1. Driver Package Structure (Standard Linux FHS)

Extracting `dist/elish-driver-pkg-<kver>.tar.gz` yields:

```text
elish-driver-pkg-<kver>/
├── install.sh                 # Generic one-click installer (live / or offline --root)
├── templates/fstab.elish      # PARTLABEL mount entries (merged safely)
├── VERSION                    # Kernel version & build metadata
├── MANIFEST.txt               # File list
└── rootfs/
    ├── boot/                  # Image, elish-csot.dtb, elish-boe.dtb, SwitchSlotsApp.efi, simpleinit.uefi.cfg
    ├── usr/lib/modules/<kver>/# Matching kernel modules
    ├── usr/lib/firmware/      # qcom/sm8250/xiaomi/elish, cirrus, novatek, ath11k
    ├── usr/share/qcom/sm8250/Xiaomi/elish/  # HexagonFS sensor registry
    ├── usr/share/alsa/ucm2/   # 8-speaker ALSA UCM2 configs & conf.d symlink
    ├── usr/local/bin/         # elish-btaddr.sh, elish-qs-wait-accel.sh, qbootctl, elish-verify
    └── etc/                   # udev/polkit rules, systemd units, OpenRC init.d, skel dotfiles
```

---

## 2. Option A: One-Click Install on a Live Tablet Linux System

```bash
tar -xzf elish-driver-pkg-7.3.0-elish-arm64.tar.gz
cd elish-driver-pkg-7.3.0-elish-arm64
sudo ./install.sh --panel csot --user <your_username> --mask-sleep
```

`install.sh` automatically:
- Resolves merged-usr vs. split-usr (`/lib` vs. `/usr/lib`);
- Installs kernel, DTBs, modules, vendor firmware, ALSA UCM2, udev/polkit rules, and helper binaries;
- Safely merges `PARTLABEL=esp` and `PARTLABEL=persist` into `/etc/fstab`;
- Creates `fastrpc` & `input` groups, fixes `/mnt/vendor/persist/sensors/registry` permissions (`chgrp fastrpc`, `g+rw`, `g+s`), and adds `--user` to `input`;
- Runs `depmod -a`;
- Detects **systemd** or **OpenRC** and enables `pcie-rescan`, `qbootctl`, and `elish-btaddr`;
- Runs `elish-verify` to display a post-install status report.

---

## 3. Option B: Integrate Any Rootfs & Pack Fastboot Images

```bash
./elish.sh firmware \
  --rootfs /path/to/deepin_rootfs.tar.gz \
  --panel csot \
  --esp-size 0   # default 0 = auto-fit actual size (min 40MB), rootfs shrunk via resize2fs -M \
  --user deepin
```

Outputs in `dist/firmware/`:
- `edk2-boot.img`: UEFI boot image for `boot_b`
- `esp.img`: FAT32 ESP image (`Image`, DTBs, `SwitchSlotsApp.efi`, `simpleinit.uefi.cfg`)
- `rootfs.img`: ext4 rootfs image with all drivers, firmware, services, and permissions integrated (add `--sparse` to convert with `img2simg` if available)
- `pre-flash-verify.txt`: Offline verification report generated before packing

---

## 4. Flashing via Fastboot & Dual-Boot Switching

```bash
fastboot getvar product          # Must return: elish
fastboot flash boot_b dist/firmware/edk2-boot.img
fastboot flash esp    dist/firmware/esp.img
fastboot flash linux  dist/firmware/rootfs.img
fastboot set_active b
fastboot reboot
```

- **Switch back to Android**: Choose `Reboot to Android (switch to slot A)` in the SimpleInit boot menu, or run `fastboot set_active a`.

---

## 5. One-Click Post-Install Verification (`elish-verify`)

On the tablet after booting into Linux:

```bash
sudo elish-verify                     # Colored terminal report (auto language)
sudo elish-verify --lang en           # Force English output
sudo elish-verify --report ~/elish-status.txt
sudo elish-verify --json              # Machine-readable JSON output
```

Checks Kernel & Boot, Modules, Firmware blobs, ALSA UCM2, Wi-Fi/BT MAC addresses, `persist` mount & sensor registry permissions, systemd/OpenRC services, and udev rules, reporting `PASS` / `WARN` / `FAIL` counts with remediation hints.

---

## 7. USB RNDIS Gadget Service (Default IP `172.16.42.1/24`)

The project includes the `elish-usb-rndis` service (for both systemd and OpenRC). On boot, it configures a ConfigFS `usb_f_rndis` gadget with Microsoft `MSFT100` OS descriptors (plug-and-play on Windows 11) and assigns **`172.16.42.1/24`** to the USB network interface (`usb0`/`rndis0`), with `NetworkManager` and `systemd-networkd` rules to prevent address overrides.

- **Connecting from PC**: Connect via USB-C, assign `172.16.42.2/24` to the host RNDIS adapter, and connect via `ssh <user>@172.16.42.1`.

---

## 8. Shrunk Images & Boot-Time Auto-Expansion

- **Build-time shrinking**: `build-firmware.sh` auto-sizes `esp.img` to actual `/boot` usage + 16 MB (40 MB minimum for FAT32) and shrinks `rootfs.img` via `resize2fs -M` (plus optional `--sparse`).
- **Boot-time auto-expansion**: The `elish-resize-fs` service (systemd & OpenRC) automatically expands `PARTLABEL=linux` (online `resize2fs`) and `PARTLABEL=esp` (`fatresize` or safe backup/`mkfs.vfat`/restore) to fill the tablet's full partition sizes after booting.
