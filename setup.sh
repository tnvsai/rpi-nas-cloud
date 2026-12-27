#!/bin/bash
# Master installer for Raspberry Pi 4 NAS + Personal Cloud + FileBrowser + Telegram Bot
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export REPO_DIR

# shellcheck source=modules/lib.sh
source "${REPO_DIR}/modules/lib.sh"

WITH_HOTSPOT="false"
SKIP_NEXTCLOUD="false"
FORMAT_DRIVE="false"
NON_INTERACTIVE="false"

usage() {
    cat <<EOF
Usage: sudo ./setup.sh [options]

Options:
  --with-hotspot      Configure optional offline Wi-Fi AP (SaiDrive) + auto-failover on boot
  --skip-nextcloud    Skip Apache, MariaDB, Redis, and Nextcloud (lightweight mode)
  --format-drive      Format DRIVE_DEVICE as ext4 (DESTRUCTIVE — requires typing YES)
  --non-interactive   Fail/skip instead of prompting (all required vars must be in .env)
  -h, --help          Show this help message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --with-hotspot)    WITH_HOTSPOT="true" ;;
        --skip-nextcloud)  SKIP_NEXTCLOUD="true" ;;
        --format-drive)    FORMAT_DRIVE="true" ;;
        --non-interactive) NON_INTERACTIVE="true" ;;
        -h|--help)         usage; exit 0 ;;
        *)                 log_err "Unknown option: $1"; usage; exit 1 ;;
    esac
    shift
done

export FORMAT_DRIVE NON_INTERACTIVE

require_root

# Load .env or guide the user to create it
if [ -f "${REPO_DIR}/.env" ]; then
    set -a
    # shellcheck source=/dev/null
    source "${REPO_DIR}/.env"
    set +a
    log_ok "Loaded configuration from .env"
else
    if [ "$NON_INTERACTIVE" = "true" ]; then
        log_err "Missing .env file. Copy .env.example to .env and fill in your values."
        exit 1
    fi
    log_warn "No .env found — copying .env.example to .env and using interactive prompts."
    cp "${REPO_DIR}/.env.example" "${REPO_DIR}/.env"
    set -a
    # shellcheck source=/dev/null
    source "${REPO_DIR}/.env"
    set +a
fi

# Apply defaults for optional vars
PI_USER="${PI_USER:-tnvsai}"
HOSTNAME_NAME="${HOSTNAME_NAME:-$(hostname)}"
TIMEZONE="${TIMEZONE:-UTC}"
DEFAULT_PHONE_REGION="${DEFAULT_PHONE_REGION:-US}"
DRIVE_LABEL="${DRIVE_LABEL:-SaiPersonal}"
MOUNT_POINT="${MOUNT_POINT:-/mnt/sai_personal}"
DRIVE_DEVICE="${DRIVE_DEVICE:-/dev/sda1}"
PRIMARY_WIFI_SSID="${PRIMARY_WIFI_SSID:-}"
PRIMARY_WIFI_PRIORITY="${PRIMARY_WIFI_PRIORITY:-10}"
DISABLE_WIFI_POWERSAVE="${DISABLE_WIFI_POWERSAVE:-true}"
SAMBA_SHARE_NAME="${SAMBA_SHARE_NAME:-Sai Personal}"
NEXTCLOUD_DB_NAME="${NEXTCLOUD_DB_NAME:-nextcloud}"
NEXTCLOUD_DB_USER="${NEXTCLOUD_DB_USER:-nextclouduser}"
NEXTCLOUD_ADMIN_USER="${NEXTCLOUD_ADMIN_USER:-admin}"
MARIADB_ON_DRIVE="${MARIADB_ON_DRIVE:-true}"
PHP_MEMORY_LIMIT="${PHP_MEMORY_LIMIT:-512M}"
PHP_UPLOAD_MAX_SIZE="${PHP_UPLOAD_MAX_SIZE:-16G}"
PHP_MAX_EXECUTION_TIME="${PHP_MAX_EXECUTION_TIME:-3600}"
FILEBROWSER_PORT="${FILEBROWSER_PORT:-8080}"
FILEBROWSER_ADMIN_USER="${FILEBROWSER_ADMIN_USER:-admin}"
ENABLE_TAILSCALE_SERVE="${ENABLE_TAILSCALE_SERVE:-false}"
HOTSPOT_SSID="${HOTSPOT_SSID:-SaiDrive}"
HOTSPOT_PASSWORD="${HOTSPOT_PASSWORD:-change_me_min8}"
HOTSPOT_IP="${HOTSPOT_IP:-192.168.4.1}"
HOTSPOT_BOOT_WAIT_SECONDS="${HOTSPOT_BOOT_WAIT_SECONDS:-25}"

# Offer optional hotspot prompt in interactive mode if flag wasn't passed
if [ "$WITH_HOTSPOT" = "false" ] && [ "$NON_INTERACTIVE" = "false" ]; then
    read -r -p "Also configure optional offline Wi-Fi hotspot '${HOTSPOT_SSID}'? [y/N]: " ans
    if [[ "$ans" =~ ^[Yy]$ ]]; then
        WITH_HOTSPOT="true"
    fi
fi

# Run modules in order (sourced so env vars, lib helpers, and updated DRIVE_UUID persist)
source "${REPO_DIR}/modules/01-base-system.sh"
source "${REPO_DIR}/modules/02-storage.sh"
source "${REPO_DIR}/modules/03-samba.sh"
source "${REPO_DIR}/modules/04-tailscale.sh"

if [ "$SKIP_NEXTCLOUD" = "false" ]; then
    source "${REPO_DIR}/modules/05-nextcloud.sh"
else
    log_warn "Skipping Nextcloud (--skip-nextcloud)."
fi

source "${REPO_DIR}/modules/06-filebrowser.sh"
source "${REPO_DIR}/modules/07-telegram.sh"

if [ "$WITH_HOTSPOT" = "true" ]; then
    source "${REPO_DIR}/modules/08-hotspot.sh"
else
    log_warn "Skipping offline hotspot (enable anytime with: sudo ./setup.sh --with-hotspot)."
fi

# Summary
LOCAL_IP=$(detect_local_ip)
TS_IP=$(tailscale ip -4 2>/dev/null || echo "Not connected")

echo ""
echo "============================================================"
log_ok "Raspberry Pi NAS Setup Complete!"
echo "============================================================"
echo "  Local IP        : ${LOCAL_IP:-N/A}"
echo "  Tailscale IP    : ${TS_IP}"
echo "  Storage Mount   : ${MOUNT_POINT}"
echo "  FileBrowser     : http://${LOCAL_IP:-<pi-ip>}:${FILEBROWSER_PORT}"
if [ "$SKIP_NEXTCLOUD" = "false" ]; then
    echo "  Nextcloud       : http://${LOCAL_IP:-<pi-ip>}/"
fi
echo "  Samba (Windows) : \\\\${LOCAL_IP:-<pi-ip>}\\${SAMBA_SHARE_NAME}"
if [ "$WITH_HOTSPOT" = "true" ]; then
    echo "  Offline Hotspot : ${HOTSPOT_SSID} -> http://${HOTSPOT_IP}:${FILEBROWSER_PORT}"
fi
echo "============================================================"
