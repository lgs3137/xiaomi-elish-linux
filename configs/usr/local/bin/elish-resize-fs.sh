#!/bin/sh
# Auto-expand rootfs (PARTLABEL=linux) and ESP (PARTLABEL=esp) to fill their
# partitions after flashing shrunk/compressed images. Idempotent on every boot.
set -e

log() { echo "[elish-resize-fs] $*"; }

# 1. Expand rootfs (ext4 online resize)
ROOT_DEV="$(readlink -f /dev/disk/by-partlabel/linux 2>/dev/null || blkid -t PARTLABEL=linux -o device 2>/dev/null || findmnt -n -o SOURCE / 2>/dev/null || true)"
if [ -n "$ROOT_DEV" ] && [ -b "$ROOT_DEV" ] && command -v resize2fs >/dev/null 2>&1; then
    log "Checking/expanding rootfs ($ROOT_DEV)..."
    resize2fs "$ROOT_DEV" >/dev/null 2>&1 || true
fi

# 2. Expand ESP (/boot, FAT32)
ESP_DEV="$(readlink -f /dev/disk/by-partlabel/esp 2>/dev/null || blkid -t PARTLABEL=esp -o device 2>/dev/null || true)"
if [ -n "$ESP_DEV" ] && [ -b "$ESP_DEV" ] && command -v blockdev >/dev/null 2>&1; then
    part_bytes="$(blockdev --getsize64 "$ESP_DEV" 2>/dev/null || echo 0)"
    # Ensure /boot is mounted to measure current filesystem size
    if ! mountpoint -q /boot 2>/dev/null; then
        mount /boot 2>/dev/null || true
    fi
    if mountpoint -q /boot 2>/dev/null; then
        fs_bytes="$(df -B1 /boot 2>/dev/null | awk 'NR==2{print $2}')"
        fs_bytes="${fs_bytes:-0}"
        # Only expand if partition has >16MB unallocated space
        diff_bytes=$((part_bytes - fs_bytes))
        if [ "$diff_bytes" -gt 16777216 ]; then
            log "ESP partition ($part_bytes B) > filesystem ($fs_bytes B); expanding..."
            if command -v fatresize >/dev/null 2>&1; then
                umount /boot
                fatresize -s "$part_bytes" "$ESP_DEV" || true
                mount /boot
                log "Expanded ESP via fatresize."
            elif command -v mkfs.vfat >/dev/null 2>&1 && [ -s /boot/Image ]; then
                BAK_DIR="$(mktemp -d /tmp/esp_bak.XXXXXX)"
                cp -a /boot/. "$BAK_DIR/"
                if [ -s "$BAK_DIR/Image" ]; then
                    umount /boot
                    mkfs.vfat -F 32 -n "ESP" "$ESP_DEV" >/dev/null
                    mount /boot
                    cp -a "$BAK_DIR/." /boot/
                    sync
                    log "Expanded ESP via mkfs.vfat + restore."
                fi
                rm -rf "$BAK_DIR"
            else
                log "WARN: Neither fatresize nor mkfs.vfat found; skipping ESP expand."
            fi
        fi
    fi
fi
