#!/bin/bash
# Shared helpers for rpi-nas-cloud modules

BLUE='\033[1;34m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
RED='\033[1;31m'
NC='\033[0m'

log_step() { echo -e "\n${BLUE}==>${NC} $*"; }
log_ok()   { echo -e "${GREEN}[OK]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_err()  { echo -e "${RED}[ERR]${NC} $*" >&2; }

require_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        log_err "Please run with sudo: sudo ./setup.sh"
        exit 1
    fi
}

render_template() {
    local src="$1"
    local dst="$2"
    shift 2
    local content
    content=$(cat "$src")
    local pair key val
    for pair in "$@"; do
        key="${pair%%=*}"
        val="${pair#*=}"
        content="${content//__${key}__/${val}}"
    done
    mkdir -p "$(dirname "$dst")"
    printf '%s\n' "$content" > "$dst"
}

prompt_if_empty() {
    local var_name="$1"
    local prompt_text="$2"
    local is_secret="${3:-false}"
    local current="${!var_name:-}"

    if [ -n "$current" ]; then
        return 0
    fi
    if [ "${NON_INTERACTIVE:-false}" = "true" ]; then
        return 0
    fi

    local input=""
    if [ "$is_secret" = "true" ]; then
        read -r -s -p "${prompt_text}: " input
        echo ""
    else
        read -r -p "${prompt_text}: " input
    fi
    printf -v "$var_name" '%s' "$input"
}

detect_local_ip() {
    local ip
    ip=$(ip -4 -o addr show dev eth0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)
    if [ -z "$ip" ]; then
        ip=$(ip -4 -o addr show dev wlan0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)
    fi
    if [ -z "$ip" ]; then
        ip=$(hostname -I | awk '{print $1}' || true)
    fi
    echo "$ip"
}
