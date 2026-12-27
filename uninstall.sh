#!/bin/bash
# Safe uninstaller for rpi-nas-cloud.
# By default, stops/removes services, configs, and scripts while KEEPING all files
# on your external drive, your /etc/fstab entry, and installed apt packages.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=modules/lib.sh
source "${REPO_DIR}/modules/lib.sh"

REMOVE_FSTAB="false"
PURGE_PACKAGES="false"
PURGE_DATA="false"
ASSUME_YES="false"

usage() {
    cat <<EOF
Usage: sudo ./uninstall.sh [options]

Default behavior:
  Removes rpi-nas-cloud services, scripts, Nextcloud web files, Samba share block,
  FileBrowser, Telegram configs, and hotspot profile.
  KEEPS all files on the external drive, /etc/fstab, Tailscale, and apt packages.

Options:
  --remove-fstab     Also remove the MOUNT_POINT line from /etc/fstab (backs up first)
  --purge-packages   Also purge Samba, Apache, MariaDB, Redis, and PHP packages
  --purge-data       DESTRUCTIVE: also delete nextcloud_data and .pi-system on the drive
                     (still keeps your other personal files; requires typing DELETE DATA)
  --yes              Skip the initial YES confirmation prompt (does NOT skip --purge-data)
  -h, --help         Show this help message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --remove-fstab)   REMOVE_FSTAB="true" ;;
        --purge-packages) PURGE_PACKAGES="true" ;;
        --purge-data)     PURGE_DATA="true" ;;
        --yes)            ASSUME_YES="true" ;;
        -h|--help)        usage; exit 0 ;;
        *)                log_err "Unknown option: $1"; usage; exit 1 ;;
    esac
    shift
done

require_root

if [ -f "${REPO_DIR}/.env" ]; then
    set -a
    # shellcheck source=/dev/null
    source "${REPO_DIR}/.env"
    set +a
fi

PI_USER="${PI_USER:-tnvsai}"
MOUNT_POINT="${MOUNT_POINT:-/mnt/sai_personal}"
HOTSPOT_SSID="${HOTSPOT_SSID:-SaiDrive}"
NEXTCLOUD_DB_NAME="${NEXTCLOUD_DB_NAME:-nextcloud}"
NEXTCLOUD_DB_USER="${NEXTCLOUD_DB_USER:-nextclouduser}"

echo "============================================================"
echo "  rpi-nas-cloud uninstaller"
echo "============================================================"
echo "  Mount point (data kept unless --purge-data): ${MOUNT_POINT}"
echo "  Remove /etc/fstab entry : ${REMOVE_FSTAB}"
echo "  Purge apt packages      : ${PURGE_PACKAGES}"
echo "  Purge Nextcloud/DB data : ${PURGE_DATA}"
echo "============================================================"

if [ "$ASSUME_YES" != "true" ]; then
    read -r -p "Type YES to uninstall rpi-nas-cloud: " confirm
    if [ "$confirm" != "YES" ]; then
        log_err "Uninstall aborted."
        exit 1
    fi
fi

# 1. Stop, disable, and remove systemd units
log_step "Stopping and removing systemd services"
UNITS=(
    pi-auto-hotspot.service
    pi-telegram-bot.service
    pi-health.timer
    pi-health.service
    pi-boot-report.service
    filebrowser.service
)
for u in "${UNITS[@]}"; do
    systemctl stop "$u" 2>/dev/null || true
    systemctl disable "$u" 2>/dev/null || true
    rm -f "/etc/systemd/system/${u}"
done

if [ -f /etc/systemd/system/mariadb.service.d/override.conf ]; then
    rm -f /etc/systemd/system/mariadb.service.d/override.conf
    rmdir /etc/systemd/system/mariadb.service.d 2>/dev/null || true
fi
systemctl daemon-reload
log_ok "Systemd units cleaned."

# 2. Remove scripts, Telegram env, scoped sudoers, and FileBrowser
log_step "Removing scripts, Telegram config, and FileBrowser"
rm -f \
    /usr/local/bin/pi_status_boot.sh \
    /usr/local/bin/pi_status_boot.sh.bak \
    /usr/local/bin/pi_health_check.sh \
    /usr/local/bin/pi_health_check.sh.bak \
    /usr/local/bin/pi_telegram_bot.py \
    /usr/local/bin/pi_telegram_bot.py.bak \
    /usr/local/bin/pi_auto_hotspot.sh \
    /usr/local/bin/filebrowser \
    /etc/pi-telegram.env \
    /etc/sudoers.d/010_pi_nas_bot \
    /etc/NetworkManager/conf.d/wifi-powersave-off.conf
rm -rf /etc/filebrowser
log_ok "Scripts and FileBrowser removed."

# 3. Remove optional offline hotspot profile (never disconnects active home Wi-Fi)
if command -v nmcli >/dev/null 2>&1 && nmcli -t -f NAME connection show | grep -Fxq "$HOTSPOT_SSID"; then
    log_step "Removing hotspot profile '${HOTSPOT_SSID}'"
    nmcli connection down "$HOTSPOT_SSID" 2>/dev/null || true
    nmcli connection delete "$HOTSPOT_SSID" 2>/dev/null || true
    log_ok "Hotspot profile removed."
fi

# 4. Remove managed Samba share block
SMB_CONF="/etc/samba/smb.conf"
if [ -f "$SMB_CONF" ] && grep -q "# >>> rpi-nas-cloud >>>" "$SMB_CONF"; then
    log_step "Removing Samba share block from ${SMB_CONF}"
    cp "$SMB_CONF" "${SMB_CONF}.bak.$(date +%Y%m%d%H%M%S)"
    python3 - <<PY
import re
with open("${SMB_CONF}", "r") as f:
    src = f.read()
src = re.sub(r"\n?# >>> rpi-nas-cloud >>>.*?# <<< rpi-nas-cloud <<<\n?", "\n", src, flags=re.S)
with open("${SMB_CONF}", "w") as f:
    f.write(src)
PY
    if systemctl is-active --quiet smbd 2>/dev/null; then
        systemctl restart smbd nmbd 2>/dev/null || true
    fi
    log_ok "Samba share block removed."
fi

# 5. Clean up Nextcloud web app, Apache vhost, PHP drop-in, cron, and MariaDB override
log_step "Removing Nextcloud web config and cron job"
if [ -d /var/www/html/nextcloud ]; then
    rm -rf /var/www/html/nextcloud
    log_ok "Removed /var/www/html/nextcloud"
fi

if [ -f /etc/apache2/sites-available/nextcloud.conf ]; then
    a2dissite nextcloud.conf >/dev/null 2>&1 || true
    rm -f /etc/apache2/sites-available/nextcloud.conf
    a2ensite 000-default.conf >/dev/null 2>&1 || true
    systemctl reload apache2 2>/dev/null || true
    log_ok "Removed Apache Nextcloud vhost."
fi

rm -f /etc/php/*/apache2/conf.d/99-nextcloud.ini

if command -v crontab >/dev/null 2>&1; then
    EXISTING_CRON=$(crontab -u www-data -l 2>/dev/null || true)
    if echo "$EXISTING_CRON" | grep -q "/var/www/html/nextcloud/cron.php"; then
        FILTERED=$(echo "$EXISTING_CRON" | grep -v "/var/www/html/nextcloud/cron.php" || true)
        if [ -n "$FILTERED" ]; then
            printf '%s\n' "$FILTERED" | crontab -u www-data -
        else
            crontab -u www-data -r 2>/dev/null || true
        fi
        log_ok "Removed Nextcloud cron entry."
    fi
fi

# Optionally drop DB & user if NOT purging packages/data yet? Leave DB intact unless --purge-data.
if [ "$PURGE_DATA" = "true" ]; then
    echo ""
    log_warn "You passed --purge-data."
    log_warn "This will PERMANENTLY DELETE:"
    echo "  - ${MOUNT_POINT}/nextcloud_data"
    echo "  - ${MOUNT_POINT}/.pi-system (MariaDB data)"
    echo "  - MariaDB database '${NEXTCLOUD_DB_NAME}' and user '${NEXTCLOUD_DB_USER}'"
    read -r -p "Type DELETE DATA to confirm: " data_confirm
    if [ "$data_confirm" = "DELETE DATA" ]; then
        systemctl stop mariadb 2>/dev/null || true
        rm -f /etc/mysql/mariadb.conf.d/99-datadir.cnf
        rm -rf "${MOUNT_POINT}/nextcloud_data" "${MOUNT_POINT}/.pi-system"
        if [ "$PURGE_PACKAGES" != "true" ] && systemctl start mariadb 2>/dev/null; then
            mariadb -u root <<SQL 2>/dev/null || true
DROP DATABASE IF EXISTS \`${NEXTCLOUD_DB_NAME}\`;
DROP USER IF EXISTS '${NEXTCLOUD_DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL
        fi
        log_ok "Deleted Nextcloud and MariaDB data."
    else
        log_warn "Data deletion skipped (confirmation did not match)."
    fi
elif [ -f /etc/mysql/mariadb.conf.d/99-datadir.cnf ]; then
    log_warn "Keeping /etc/mysql/mariadb.conf.d/99-datadir.cnf so your MariaDB data on ${MOUNT_POINT}/.pi-system/mysql remains safe."
fi

# 6. Optionally purge server packages
if [ "$PURGE_PACKAGES" = "true" ]; then
    log_step "Purging NAS/Nextcloud apt packages"
    systemctl stop apache2 mariadb redis-server smbd nmbd 2>/dev/null || true
    export DEBIAN_FRONTEND=noninteractive
    apt-get purge -y samba samba-common-bin apache2 mariadb-server redis-server php-redis 'php*' || true
    apt-get autoremove -y || true
    log_ok "Server packages purged (Tailscale and base utilities were left intact)."
fi

# 7. Optionally remove fstab mount entry and unmount
if [ "$REMOVE_FSTAB" = "true" ]; then
    log_step "Removing ${MOUNT_POINT} from /etc/fstab"
    if grep -q "[[:space:]]${MOUNT_POINT}[[:space:]]" /etc/fstab; then
        cp /etc/fstab "/etc/fstab.bak.$(date +%Y%m%d%H%M%S)"
        grep -v "[[:space:]]${MOUNT_POINT}[[:space:]]" /etc/fstab > /etc/fstab.tmp
        mv /etc/fstab.tmp /etc/fstab
        systemctl daemon-reload
        log_ok "Removed ${MOUNT_POINT} from /etc/fstab (backup created)."
    fi
    if mountpoint -q "$MOUNT_POINT"; then
        systemctl stop mariadb filebrowser apache2 smbd nmbd 2>/dev/null || true
        umount "$MOUNT_POINT" && log_ok "Unmounted ${MOUNT_POINT}" || log_warn "Could not unmount ${MOUNT_POINT} (device may be busy)."
    fi
fi

echo ""
log_ok "Uninstall complete!"
echo "  Note: Tailscale was kept so you don't lose remote SSH access."
echo "        To remove Tailscale later: sudo tailscale logout && sudo apt purge -y tailscale"
echo "  Note: Your personal files on ${MOUNT_POINT} were NOT deleted."
