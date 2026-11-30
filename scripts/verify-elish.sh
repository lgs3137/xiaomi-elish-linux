#!/usr/bin/env bash
# One-click post-install verification & status report for Xiaomi Pad 5 Pro (xiaomi-elish)
# Can run live on the tablet (/usr/local/bin/elish-verify) or offline against --root <dir>
set -u

TARGET_ROOT="/"
REPORT_FILE=""
OUTPUT_JSON=0
LANG_MODE=""

while [ $# -gt 0 ]; do
    case "$1" in
        --root) TARGET_ROOT="${2%/}"; [ -z "$TARGET_ROOT" ] && TARGET_ROOT="/"; shift 2 ;;
        --report) REPORT_FILE="$2"; shift 2 ;;
        --json) OUTPUT_JSON=1; shift ;;
        --lang) LANG_MODE="$2"; shift 2 ;;
        -h|--help)
            cat <<EOF
Usage: $(basename "$0") [options]
  --root <dir>     Check an offline rootfs directory instead of live /
  --report <file>  Save plain-text report to file
  --json           Output JSON summary
  --lang <zh|en>   Force report language (default: auto-detect)
EOF
            exit 0
            ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

if [ -z "$LANG_MODE" ]; then
    case "${LANG:-en}" in
        zh*) LANG_MODE="zh" ;;
        *) LANG_MODE="en" ;;
    esac
fi

IS_LIVE=0
[ "$TARGET_ROOT" = "/" ] && IS_LIVE=1

if [ -t 1 ] && [ "$OUTPUT_JSON" -eq 0 ]; then
    G='\033[0;32m' Y='\033[1;33m' R='\033[0;31m' B='\033[0;34m' W='\033[1m' N='\033[0m'
else
    G='' Y='' R='' B='' W='' N=''
fi

PASS_CNT=0
WARN_CNT=0
FAIL_CNT=0
JSON_ITEMS=()

rp() {
    local status="$1" cat="$2" msg="$3" hint="${4:-}"
    case "$status" in
        PASS) PASS_CNT=$((PASS_CNT + 1)) ;;
        WARN) WARN_CNT=$((WARN_CNT + 1)) ;;
        FAIL) FAIL_CNT=$((FAIL_CNT + 1)) ;;
    esac
    if [ "$OUTPUT_JSON" -eq 1 ]; then
        local emsg ehint
        emsg=$(printf '%s' "$msg" | sed 's/\\/\\\\/g; s/"/\\"/g')
        ehint=$(printf '%s' "$hint" | sed 's/\\/\\\\/g; s/"/\\"/g')
        JSON_ITEMS+=("{\"status\":\"$status\",\"category\":\"$cat\",\"message\":\"$emsg\",\"hint\":\"$ehint\"}")
    else
        local col="$G"
        [ "$status" = "WARN" ] && col="$Y"
        [ "$status" = "FAIL" ] && col="$R"
        printf "${col}[%-4s]${N} [%-10s] %s\n" "$status" "$cat" "$msg"
        [ -n "$hint" ] && printf "       -> %s\n" "$hint"
    fi
}

msg() {
    if [ "$LANG_MODE" = "zh" ]; then echo "$1"; else echo "$2"; fi
}

p() {
    if [ "$TARGET_ROOT" = "/" ]; then echo "$1"; else echo "${TARGET_ROOT}$1"; fi
}

find_fw_base() {
    if [ -d "$(p /usr/lib/firmware)" ] && [ ! -L "$(p /usr/lib/firmware)" ]; then
        echo "$(p /usr/lib/firmware)"
    elif [ -d "$(p /lib/firmware)" ]; then
        echo "$(p /lib/firmware)"
    else
        echo "$(p /usr/lib/firmware)"
    fi
}

find_mod_base() {
    if [ -d "$(p /usr/lib/modules)" ] && [ ! -L "$(p /usr/lib/modules)" ]; then
        echo "$(p /usr/lib/modules)"
    elif [ -d "$(p /lib/modules)" ]; then
        echo "$(p /lib/modules)"
    else
        echo "$(p /usr/lib/modules)"
    fi
}

run_checks() {
    local fw_base mod_base kver=""
    fw_base="$(find_fw_base)"
    mod_base="$(find_mod_base)"

    if [ "$OUTPUT_JSON" -eq 0 ]; then
        printf "${W}================================================================${N}\n"
        if [ "$LANG_MODE" = "zh" ]; then
            printf "${W} 小米平板 5 Pro (xiaomi-elish) 系统与驱动状态校验报告${N}\n"
            printf " 检查模式: %s | 时间: %s\n" "$([ "$IS_LIVE" -eq 1 ] && echo '在线实机 (/)' || echo "离线 Rootfs ($TARGET_ROOT)")" "$(date '+%Y-%m-%d %H:%M:%S')"
        else
            printf "${W} Xiaomi Pad 5 Pro (xiaomi-elish) Verification Status Report${N}\n"
            printf " Mode: %s | Date: %s\n" "$([ "$IS_LIVE" -eq 1 ] && echo 'Live System (/)' || echo "Offline Rootfs ($TARGET_ROOT)")" "$(date '+%Y-%m-%d %H:%M:%S')"
        fi
        printf "${W}================================================================${N}\n"
    fi

    # 1. Kernel & Boot
    if [ "$IS_LIVE" -eq 1 ]; then
        kver="$(uname -r)"
        if echo "$kver" | grep -q 'elish'; then
            rp PASS Kernel "$(msg "当前运行内核: $kver" "Running kernel: $kver")"
        else
            rp WARN Kernel "$(msg "当前运行内核: $kver (非 elish 定制后缀)" "Running kernel: $kver (non-elish suffix)")"
        fi
        if [ -r /proc/device-tree/model ]; then
            local model
            model="$(tr -d '\0' < /proc/device-tree/model)"
            rp PASS Kernel "$(msg "设备树型号: $model" "Device-Tree model: $model")"
        else
            rp WARN Kernel "$(msg "无法读取 /proc/device-tree/model" "Cannot read /proc/device-tree/model")"
        fi
    else
        kver="$(find "$mod_base" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | head -n1 || true)"
    fi

    for f in /boot/Image /boot/SwitchSlotsApp.efi /boot/simpleinit.uefi.cfg; do
        if [ -s "$(p "$f")" ]; then
            rp PASS Boot "$(msg "ESP 文件存在: $f" "ESP file present: $f")"
        else
            rp FAIL Boot "$(msg "ESP 文件缺失或为空: $f" "ESP file missing or empty: $f")" \
                "$(msg "请确认 ESP 分区已挂载到 /boot 并重新安装驱动包" "Ensure ESP is mounted at /boot and re-run install.sh")"
        fi
    done

    if [ -s "$(p /boot/elish-csot.dtb)" ] || [ -s "$(p /boot/elish-boe.dtb)" ]; then
        rp PASS Boot "$(msg "设备树 DTB 已部署到 /boot" "Device-Tree DTBs deployed in /boot")"
    else
        rp FAIL Boot "$(msg "/boot 中未找到 elish-csot.dtb 或 elish-boe.dtb" "Missing elish-csot.dtb / elish-boe.dtb in /boot")"
    fi

    # 1.5 Init & Essential Mountpoints
    local mp_ok=1
    for d in /proc /sys /dev /run /tmp; do
        [ -d "$(p "$d")" ] || mp_ok=0
    done
    if [ "$mp_ok" -eq 1 ]; then
        rp PASS Init "$(msg "核心挂载点目录 (/proc /sys /dev /run /tmp) 完整" "Core mountpoints (/proc /sys /dev /run /tmp) present")"
    else
        rp FAIL Init "$(msg "缺少核心挂载点目录 (/proc /sys /dev /run /tmp)" "Missing core mountpoint dirs (/proc /sys /dev /run /tmp)")"
    fi
    if [ -e "$(p /sbin/init)" ] || [ -e "$(p /bin/init)" ] || [ -e "$(p /etc/init)" ]; then
        rp PASS Init "$(msg "系统 init 入口 (/sbin/init) 存在" "System init (/sbin/init) present")"
    else
        rp FAIL Init "$(msg "缺少 /sbin/init，内核启动必定 panic (WSL/Docker rootfs 需补装 systemd-sysv)" "Missing /sbin/init; kernel will panic on boot")"
    fi

    # 2. Kernel Modules
    if [ -n "$kver" ] && [ -d "$mod_base/$kver" ]; then
        rp PASS Modules "$(msg "内核模块目录存在: $mod_base/$kver" "Kernel modules dir exists: $mod_base/$kver")"
        if [ -f "$mod_base/$kver/modules.dep" ]; then
            rp PASS Modules "$(msg "modules.dep 索引完整" "modules.dep index present")"
        else
            rp WARN Modules "$(msg "缺少 modules.dep" "Missing modules.dep")" "$(msg "运行 depmod -a $kver" "Run: depmod -a $kver")"
        fi
    else
        rp FAIL Modules "$(msg "未找到匹配的内核模块目录 ($mod_base)" "Kernel modules directory missing in $mod_base")"
    fi

    if [ "$IS_LIVE" -eq 1 ]; then
        local m
        for m in ath11k_pci snd_soc_sm8250 snd_soc_cs35l41_i2c msm qcom_q6v5_pas; do
            if grep -q "^${m} " /proc/modules 2>/dev/null || [ -d "/sys/module/${m}" ] || { [ "$m" = "snd_soc_cs35l41_i2c" ] && [ -d /sys/bus/i2c/drivers/cs35l41 ]; }; then
                rp PASS Modules "$(msg "模块已加载: $m" "Module loaded: $m")"
            else
                rp WARN Modules "$(msg "模块未加载: $m (可能是内建或硬件未触发)" "Module not loaded: $m (may be built-in or idle)")"
            fi
        done
    fi

    # 3. Firmware Blobs
    local fw_checks=(
        "$fw_base/qcom/sm8250/xiaomi/elish/adsp.mbn"
        "$fw_base/qcom/sm8250/xiaomi/elish/cdsp.mbn"
        "$fw_base/qcom/sm8250/xiaomi/elish/slpi.mbn"
        "$fw_base/qcom/sm8250/xiaomi/elish/venus.mbn"
        "$fw_base/qcom/a650_gmu.bin"
        "$fw_base/cirrus/cs35l41-dsp1-spk-prot.wmfw"
        "$fw_base/novatek/nt36523-csot.bin"
        "$fw_base/ath11k/QCA6390/hw2.0/amss.bin"
        "$fw_base/qca/htbtfw20.tlv"
        "$fw_base/qca/htnv20.bin"
    )
    local fw_missing=0
    for fw in "${fw_checks[@]}"; do
        [ -s "$fw" ] || fw_missing=$((fw_missing + 1))
    done
    if [ "$fw_missing" -eq 0 ]; then
        rp PASS Firmware "$(msg "核心厂商固件全部就绪 ($fw_base)" "All core vendor firmware blobs present ($fw_base)")"
    else
        rp FAIL Firmware "$(msg "缺失 $fw_missing 项核心固件文件 ($fw_base)" "$fw_missing core firmware file(s) missing in $fw_base")"
    fi

    if [ -d "$(p /usr/share/qcom/sm8250/Xiaomi/elish/sensors)" ]; then
        rp PASS Firmware "$(msg "HexagonFS 传感器注册表已安装" "HexagonFS sensor registry installed")"
    else
        rp FAIL Firmware "$(msg "缺少 /usr/share/qcom/sm8250/Xiaomi/elish/sensors" "Missing HexagonFS sensor registry")"
    fi

    # 4. Audio UCM2
    if [ -f "$(p /usr/share/alsa/ucm2/Xiaomi/elish/HiFi.conf)" ] && \
       [ -e "$(p /usr/share/alsa/ucm2/conf.d/sm8250/Xiaomi-MiPad5Pro-elish.conf)" ]; then
        rp PASS Audio "$(msg "ALSA UCM2 音频路由配置及软链接完整" "ALSA UCM2 configs & symlink present")"
    else
        rp FAIL Audio "$(msg "ALSA UCM2 配置或 conf.d 软链接缺失" "ALSA UCM2 config or conf.d symlink missing")"
    fi
    if [ "$IS_LIVE" -eq 1 ] && command -v aplay >/dev/null 2>&1; then
        if grep -qiE 'elish|sm8250|Xiaomi Mi Pad 5 Pro' /proc/asound/cards 2>/dev/null || timeout 3 aplay -l 2>/dev/null | grep -qiE 'elish|sm8250|Xiaomi Mi Pad 5 Pro'; then
            rp PASS Audio "$(msg "ALSA 已识别声卡设备" "ALSA sound card detected")"
        else
            rp WARN Audio "$(msg "aplay -l 未检测到 elish 声卡" "No elish sound card in aplay -l")"
        fi
    fi


    # 4b. GPU & Display (msm + Adreno 650 / Freedreno)
    if [ "$IS_LIVE" -eq 1 ]; then
        if ls /dev/dri/renderD* >/dev/null 2>&1 && grep -qs 'DRIVER=msm' /sys/class/drm/card*/device/uevent /sys/class/drm/render*/device/uevent 2>/dev/null; then
            rp PASS GPU "$(msg "DRM/KMS 渲染节点就绪 (DRIVER=msm)" "DRM/KMS render node ready (DRIVER=msm)")"
        else
            rp WARN GPU "$(msg "未检测到 msm DRM 渲染节点 (/dev/dri/renderD*)" "No msm DRM render node found (/dev/dri/renderD*)")"
        fi
        if command -v eglinfo >/dev/null 2>&1; then
            if { timeout 6 eglinfo -p gbm -B 2>/dev/null || timeout 6 eglinfo -B 2>/dev/null; } | grep -qiE 'FD650|freedreno'; then
                rp PASS GPU "$(msg "3D 硬件加速已启用 (freedreno FD650)" "3D hardware acceleration active (freedreno FD650)")"
            else
                rp WARN GPU "$(msg "eglinfo 未检测到 FD650 硬件渲染器" "FD650 hardware renderer not reported by eglinfo")"
            fi
        fi
    fi

    # 5. Wi-Fi & Bluetooth
    if [ -f "$(p /etc/systemd/network/10-ath11k.link)" ]; then
        rp PASS Network "$(msg "已配置 ath11k MAC 规则 (10-ath11k.link)" "ath11k MAC link rule present")"
    else
        rp WARN Network "$(msg "未找到 10-ath11k.link" "Missing 10-ath11k.link")"
    fi

    if [ "$IS_LIVE" -eq 1 ]; then
        if ip link show wlan0 >/dev/null 2>&1; then
            local wmac
            wmac="$(cat /sys/class/net/wlan0/address 2>/dev/null || echo unknown)"
            if [ "$wmac" != "00:00:00:00:00:00" ] && [ "$wmac" != "unknown" ]; then
                rp PASS WiFi "$(msg "wlan0 已就绪, MAC=$wmac" "wlan0 up/ready, MAC=$wmac")"
            else
                rp FAIL WiFi "$(msg "wlan0 MAC 地址仍为全零 ($wmac)" "wlan0 has all-zero MAC ($wmac)")"
            fi
        else
            rp WARN WiFi "$(msg "未检测到 wlan0 接口 (检查 pcie-rescan/ath11k_pci)" "wlan0 interface not found")"
        fi

        if command -v btmgmt >/dev/null 2>&1; then
            local bmac
            bmac="$(timeout 3 btmgmt --index 0 info 2>/dev/null | sed -n 's/^[[:space:]]*addr \([0-9A-Fa-f:]*\).*/\1/p' || true)"
            if [ -n "$bmac" ] && [ "$bmac" != "00:00:00:00:00:00" ]; then
                rp PASS Bluetooth "$(msg "hci0 蓝牙地址已配置: $bmac" "hci0 BDADDR configured: $bmac")"
            else
                rp WARN Bluetooth "$(msg "hci0 未配置或蓝牙地址为全零" "hci0 unconfigured or zero BDADDR")" \
                    "$(msg "检查 elish-btaddr 服务与 persist 分区" "Check elish-btaddr service and persist mount")"
            fi
        fi
    fi


    # 5.5 USB RNDIS Gadget (172.16.42.1/24)
    if [ -s "$(p /usr/local/bin/elish-usb-rndis.sh)" ]; then
        rp PASS RNDIS "$(msg "USB RNDIS 网卡配置脚本已就绪 (默认 172.16.42.1/24)" "USB RNDIS gadget script present (default 172.16.42.1/24)")"
    else
        rp WARN RNDIS "$(msg "缺少 /usr/local/bin/elish-usb-rndis.sh" "Missing /usr/local/bin/elish-usb-rndis.sh")"
    fi
    if [ "$IS_LIVE" -eq 1 ]; then
        local rndis_if=""
        for cand in usb0 rndis0; do
            [ -d "/sys/class/net/$cand" ] && { rndis_if="$cand"; break; }
        done
        if [ -n "$rndis_if" ]; then
            local rip
            rip="$(ip -4 addr show dev "$rndis_if" 2>/dev/null | awk '/inet /{print $2}' | head -n1 || true)"
            if [ "$rip" = "172.16.42.1/24" ]; then
                rp PASS RNDIS "$(msg "USB 网卡 $rndis_if 已配置默认 IP: $rip" "USB RNDIS $rndis_if IP OK: $rip")"
            else
                rp WARN RNDIS "$(msg "USB 网卡 $rndis_if 当前 IP 为 '${rip:-未分配}' (预期 172.16.42.1/24)" "USB RNDIS $rndis_if IP is '${rip:-none}' (expected 172.16.42.1/24)")"
            fi
        else
            rp WARN RNDIS "$(msg "未检测到 usb0/rndis0 接口 (检查 elish-usb-rndis 服务与 UDC)" "No usb0/rndis0 interface found")"
        fi
    fi

    # 6. Persist, Sensors & Services
    if grep -q 'PARTLABEL=persist' "$(p /etc/fstab)" 2>/dev/null; then
        rp PASS Storage "$(msg "fstab 包含 PARTLABEL=persist 挂载项" "fstab contains PARTLABEL=persist")"
    else
        rp WARN Storage "$(msg "fstab 缺少 PARTLABEL=persist" "fstab missing PARTLABEL=persist")"
    fi

    if [ "$IS_LIVE" -eq 1 ]; then
        if mountpoint -q /mnt/vendor/persist 2>/dev/null; then
            rp PASS Storage "$(msg "/mnt/vendor/persist 已挂载" "/mnt/vendor/persist is mounted")"
            if [ -d /mnt/vendor/persist/sensors/registry ]; then
                local grp mode
                grp="$(stat -c '%G' /mnt/vendor/persist/sensors/registry 2>/dev/null || echo '?')"
                mode="$(stat -c '%a' /mnt/vendor/persist/sensors/registry 2>/dev/null || echo '?')"
                if [ "$grp" = "fastrpc" ]; then
                    rp PASS Sensors "$(msg "传感器注册表权限正常 (group=$grp, mode=$mode)" "Sensor registry perms OK (group=$grp, mode=$mode)")"
                else
                    rp WARN Sensors "$(msg "传感器注册表属组为 $grp (应为 fastrpc)" "Sensor registry group is $grp (expected fastrpc)")" \
                        "$(msg "运行: sudo chgrp -R fastrpc /mnt/vendor/persist/sensors/registry && sudo chmod -R g+rw /mnt/vendor/persist/sensors/registry" "Run: sudo chgrp -R fastrpc /mnt/vendor/persist/sensors/registry && sudo chmod -R g+rw /mnt/vendor/persist/sensors/registry")"
                fi
            fi
        else
            rp WARN Storage "$(msg "/mnt/vendor/persist 未挂载" "/mnt/vendor/persist is not mounted")"
        fi

        if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
            local svc
            for svc in pcie-rescan qbootctl elish-btaddr elish-usb-rndis elish-resize-fs; do
                if systemctl is-enabled --quiet "$svc" 2>/dev/null; then
                    rp PASS Service "$(msg "systemd 服务已启用: $svc" "systemd service enabled: $svc")"
                else
                    rp WARN Service "$(msg "systemd 服务未启用: $svc" "systemd service not enabled: $svc")"
                fi
            done
        elif command -v rc-service >/dev/null 2>&1; then
            local svc
            for svc in pcie-rescan qbootctl elish-btaddr elish-usb-rndis elish-resize-fs; do
                if [ -e "/etc/runlevels/default/$svc" ]; then
                    rp PASS Service "$(msg "OpenRC 服务已启用: $svc" "OpenRC service enabled: $svc")"
                else
                    rp WARN Service "$(msg "OpenRC 服务未启用: $svc" "OpenRC service not enabled: $svc")"
                fi
            done
        fi

        if [ -x /usr/local/bin/qbootctl ]; then
            local slot_info
            slot_info="$(qbootctl -c 2>/dev/null || true)"
            [ -n "$slot_info" ] && rp PASS Boot "$(msg "当前 A/B 槽位: $slot_info" "Active A/B slot: $slot_info")"
        fi
    fi

    # 7. Udev & Polkit
    for cmd in modprobe ip; do
        if [ -e "$(p "/sbin/$cmd")" ] || [ -e "$(p "/usr/sbin/$cmd")" ] || [ -e "$(p "/bin/$cmd")" ] || [ -e "$(p "/usr/bin/$cmd")" ]; then
            rp PASS Tools "$(msg "基础工具 $cmd 已安装" "Core tool $cmd present")"
        else
            rp WARN Tools "$(msg "缺少基础工具 $cmd (WSL rootfs 常见，可能影响模块加载或 RNDIS 设 IP)" "Missing $cmd (common in WSL rootfs; may affect modprobe or RNDIS IP)")"
        fi
    done
    if [ -x "$(p /lib/systemd/systemd-udevd)" ] || [ -x "$(p /usr/lib/systemd/systemd-udevd)" ] || [ -x "$(p /sbin/udevd)" ]; then
        rp PASS Udev "$(msg "udev 守护进程 (systemd-udevd/udevd) 已安装" "udev daemon (systemd-udevd/udevd) present")"
    else
        rp WARN Udev "$(msg "缺少 udev 守护进程 (WSL rootfs 常见)，/dev/disk/by-partlabel 与输入热插拔将受限" "Missing udev daemon (common in WSL rootfs); by-partlabel & hotplug limited")" \
            "$(msg "建议在 chroot 中安装 udev (apt install udev)" "Install udev package in rootfs (e.g. apt install udev)")"
    fi
    if [ -f "$(p /etc/shadow)" ] && grep -qE '^root:[!*]:' "$(p /etc/shadow)"; then
        rp WARN Auth "$(msg "root 账户当前处于锁定状态 (WSL rootfs 默认)，无法在控制台直接登录" "root account is locked in /etc/shadow (default in WSL rootfs)")" \
            "$(msg "打包时可传 --root-pass <密码> 解锁 root" "Pass --root-pass <password> when building/installing")"
    fi
    local udev_ok=1
    for r in 61-libssc.rules 75-elish-ignore-tablet-mode.rules 80-uinput-input.rules; do
        [ -f "$(p "/etc/udev/rules.d/$r")" ] || udev_ok=0
    done
    if [ "$udev_ok" -eq 1 ]; then
        rp PASS Udev "$(msg "全部 udev 规则已安装" "All elish udev rules installed")"
    else
        rp WARN Udev "$(msg "部分 udev 规则缺失" "Some elish udev rules missing")"
    fi

    if [ "$OUTPUT_JSON" -eq 1 ]; then
        local joined
        joined=$(IFS=,; echo "${JSON_ITEMS[*]}")
        printf '{"pass":%d,"warn":%d,"fail":%d,"checks":[%s]}\n' "$PASS_CNT" "$WARN_CNT" "$FAIL_CNT" "$joined"
    else
        printf -- "${W}----------------------------------------------------------------${N}\n"
        if [ "$LANG_MODE" = "zh" ]; then
            printf " 汇总: ${G}PASS=%d${N}  ${Y}WARN=%d${N}  ${R}FAIL=%d${N}\n" "$PASS_CNT" "$WARN_CNT" "$FAIL_CNT"
        else
            printf " Summary: ${G}PASS=%d${N}  ${Y}WARN=%d${N}  ${R}FAIL=%d${N}\n" "$PASS_CNT" "$WARN_CNT" "$FAIL_CNT"
        fi
        printf "${W}================================================================${N}\n"
    fi
}

if [ -n "$REPORT_FILE" ]; then
    NO_COLOR=1
    run_checks | tee "$REPORT_FILE"
else
    run_checks
fi

[ "$FAIL_CNT" -eq 0 ]
