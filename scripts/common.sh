#!/usr/bin/env bash
# Common utilities for xiaomi-elish-linux-7.3

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_RESET='\033[0m'
    C_RED='\033[0;31m'
    C_GREEN='\033[0;32m'
    C_YELLOW='\033[1;33m'
    C_BLUE='\033[0;34m'
    C_BOLD='\033[1m'
else
    C_RESET='' C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_BOLD=''
fi

log_info()  { printf "${C_BLUE}[INFO]${C_RESET} %s\n" "$*"; }
log_ok()    { printf "${C_GREEN}[ OK ]${C_RESET} %s\n" "$*"; }
log_warn()  { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*" >&2; }
log_err()   { printf "${C_RED}[ERR ]${C_RESET} %s\n" "$*" >&2; }
die()       { log_err "$*"; exit 1; }

need_cmd() {
    local c
    for c in "$@"; do
        command -v "$c" >/dev/null 2>&1 || die "Required command not found: $c (run scripts/setup-env.sh first)"
    done
}

detect_host_os() {
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        echo "${ID:-unknown}"
    else
        uname -s | tr '[:upper:]' '[:lower:]'
    fi
}

is_wsl2() {
    grep -qiE 'microsoft|wsl' /proc/version 2>/dev/null
}

check_wsl_fs_safety() {
    local target_dir="${1:-$PWD}"
    if is_wsl2; then
        local fstype
        fstype=$(df -T "$target_dir" 2>/dev/null | awk 'NR==2{print $2}')
        case "$fstype" in
            drvfs|9p|cifs)
                log_warn "You are running inside WSL2 on a Windows-mounted filesystem ($fstype: $target_dir)."
                log_warn "Linux kernel source contains case-sensitive filenames and POSIX permissions."
                log_warn "Building inside WSL2 native ext4 (e.g. ~/xiaomi-elish) is strongly recommended!"
                ;;
        esac
    fi
}

get_nproc() {
    nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4
}
