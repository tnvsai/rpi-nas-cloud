#!/bin/bash
# Interactive & safe uninstaller for rpi-nas-cloud.
# Run `sudo ./uninstall.sh` and pick an option — no flags required.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=modules/lib.sh
source "${REPO_DIR}/modules/lib.sh"

KEEP_BASE="false"
REMOVE_FSTAB="false"
PURGE_PACKAGES="false"
PURGE_DATA="false"
ASSUME_YES="false"
FLAGS_PASSED="false"

usage() {
    cat <<EOF
Usage: sudo ./uninstall.sh [options]

Run without options to open an interactive cleanup menu.

Optional flags (for non-interactive/scripted use):
  --keep-base        Remove only NAS & local servers (FileBrowser, Nextcloud, Samba,
                     hotspot) — keeps Wi-Fi settings, Tailscale & Telegram running
  --remove-fstab     Also remove the MOUNT_POINT line from /etc/fstab and unmount
  --purge-packages   Also purge Samba, Apache, MariaDB, Redis, and PHP packages
  --purge-data       DESTRUCTIVE: also delete nextcloud_data and .pi-system on the drive
                     (keeps your other personal files; requires typing DELETE DATA)
  --yes              Skip the initial confirmation prompt (does NOT skip --purge-data)
  -h, --help         Show this help message
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --keep-base)      KEEP_BASE="true"; FLAGS_PASSED="true" ;;
        --remove-fstab)   REMOVE_FSTAB="true"; FLAGS_PASSED="true" ;;
        --purge-packages) PURGE_PACKAGES="true"; FLAGS_PASSED="true" ;;
        --purge-data)     PURGE_DATA="true"; FLAGS_PASSED="true" ;;
        --yes)            ASSUME_YES="true"; FLAGS_PASSED="true" ;;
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

# Interactive menu when no flags are provided
if [ "$FLAGS_PASSED" = "false" ]; then
    echo "============================================================"
    echo "  rpi-nas-cloud — Uninstall Menu"
    echo "============================================================"
    echo "  1) Remove NAS & local servers only (keep Base Pi)"
    echo "     Removes FileBrowser, Nextcloud web files, Samba share"
    echo "     & offline hotspot."
    echo "     Keeps: Wi-Fi settings, Tailscale, Telegram, drive"
    echo "     files, /etc/fstab & apt packages."
    echo ""
    echo "  2) Standard cleanup (also remove Telegram & Wi-Fi tweaks)"
    echo "     Keeps: saved Wi-Fi profiles, drive files, /etc/fstab,"
    echo "     Tailscale & apt packages."
    echo ""
    echo "  3) Standard + remove /etc/fstab entry & unmount drive"
    echo "     Keeps: saved Wi-Fi profiles, drive files, Tailscale &"
    echo "     apt packages."
    echo ""
    echo "  4) Standard + remove /etc/fstab + purge server packages"
    echo "     Also removes Samba, Apache, MariaDB, Redis & PHP."
    echo "     Keeps: saved Wi-Fi profiles, drive files & Tailscale."
    echo ""
    echo "  5) Full cleanup (except personal files)"
    echo "     Same as 4 + deletes nextcloud_data and .pi-system (DB)."
    echo "     Still keeps your other personal files on ${MOUNT_POINT}."
    echo ""
    echo "  6) Cancel"
    echo "============================================================"
    read -r -p "Choose an option [1-6]: " choice
    case "$choice" in
        1)
            KEEP_BASE="true"
            ;;
        2)
            ;;
        3)
            REMOVE_FSTAB="true"
            ;;
        4)
            REMOVE_FSTAB="true"
            PURGE_PACKAGES="true"
            ;;
        5)
            REMOVE_FSTAB="true"
            PURGE_PACKAGES="true"
            PURGE_DATA="true"
            ;;
        6|"")
            echo "Cancelled."
            exit 0
            ;;
        *)
            log_err "Invalid selection: $choice"
            exit 1
            ;;
    esac
fi

echo ""
echo "============================================================"
echo "  Summary of what will run"
echo "============================================================"
echo "  Keep Wi-Fi, Tailscale & Telegram : ${KEEP_BASE}"
echo "  Mount point (personal files kept): ${MOUNT_POINT}"
echo "  Remove /etc/fstab & unmount      : ${REMOVE_FSTAB}"
echo "  Purge server apt packages        : ${PURGE_PACKAGES}"
echo "  Delete Nextcloud/DB data         : ${PURGE_DATA}"
echo "============================================================"

if [ "$ASSUME_YES" != "true" ]; then
    read -r -p "Type YES to proceed: " confirm
    if [ "$confirm" != "YES" ]; then
        log_err "Uninstall aborted."
        exit 1
    fi
fi

# 1. Stop, disable, and remove NAS/hotspot systemd units
log_step "Stopping and removing systemd services"
NAS_UNITS=(
    pi-auto-hotspot.service
    filebrowser.service
)
BASE_UNITS=(
    pi-wifi-prefer.timer
    pi-wifi-prefer.service
    pi-telegram-bot.service
    pi-health.timer
    pi-health.service
    pi-boot-report.service
)

UNITS_TO_REMOVE=("${NAS_UNITS[@]}")
if [ "$KEEP_BASE" != "true" ]; then
    UNITS_TO_REMOVE+=("${BASE_UNITS[@]}")
fi

for u in "${UNITS_TO_REMOVE[@]}"; do
    systemctl stop "$u" 2>/dev/null || true
    systemctl disable "$u" 2>/dev/null || true
    rm -f "/etc/systemd/system/${u}"
done

if [ -f /etc/systemd/system/mariadb.service.d/override.conf ]; then
    rm -f /etc/systemd/system/mariadb.service.d/override.conf
    rmdir /etc/systemd/system/mariadb.service.d 2>/dev/null || true
fi
systemctl daemon-reload
log_ok "Selected systemd units removed."

# 2. Remove NAS/local-server files (and optionally Base Telegram/Wi-Fi files)
log_step "Removing scripts and FileBrowser"
NAS_FILES=(
    /usr/local/bin/pi_auto_hotspot.sh
    /usr/local/bin/filebrowser
)
BASE_FILES=(
    /usr/local/bin/pi_status_boot.sh
    /usr/local/bin/pi_status_boot.sh.bak
    /usr/local/bin/pi_health_check.sh
    /usr/local/bin/pi_health_check.sh.bak
    /usr/local/bin/pi_telegram_bot.py
    /usr/local/bin/pi_telegram_bot.py.bak
    /usr/local/bin/pi_wifi_prefer.sh
    /etc/pi-telegram.env
    /etc/pi-wifi.env
    /etc/sudoers.d/010_pi_nas_bot
    /etc/NetworkManager/conf.d/wifi-powersave-off.conf
)

FILES_TO_REMOVE=("${NAS_FILES[@]}")
if [ "$KEEP_BASE" != "true" ]; then
    FILES_TO_REMOVE+=("${BASE_FILES[@]}")
fi

rm -f "${FILES_TO_REMOVE[@]}"
rm -rf /etc/filebrowser
log_ok "Selected scripts and FileBrowser removed."

# Switch Telegram config to Base Pi mode when keeping base
if [ "$KEEP_BASE" = "true" ] && [ -f /etc/pi-telegram.env ]; then
    if grep -q '^NAS_ENABLED=' /etc/pi-telegram.env; then
        sed -i 's/^NAS_ENABLED=.*/NAS_ENABLED="false"/' /etc/pi-telegram.env
    else
        echo 'NAS_ENABLED="false"' >> /etc/pi-telegram.env
    fi
    if systemctl is-active --quiet pi-telegram-bot.service 2>/dev/null; then
        systemctl restart pi-telegram-bot.service 2>/dev/null || true
    fi
    log_ok "Switched Telegram scripts to Base Pi mode (NAS_ENABLED=\"false\")."
fi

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

# 5. Clean up Nextcloud web app, Apache vhost, PHP drop-in, and cron
log_step "Removing Nextcloud web config and cron job"
rm -rf /var/www/html/nextcloud

if [ -f /etc/apache2/sites-available/nextcloud.conf ]; then
    a2dissite nextcloud.conf >/dev/null 2>&1 || true
    rm -f /etc/apache2/sites-available/nextcloud.conf
    a2ensite 000-default.conf >/dev/null 2>&1 || true
    systemctl reload apache2 2>/dev/null || true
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
    fi
fi
log_ok "Nextcloud web files and cron removed."

# 6. Optionally delete Nextcloud and MariaDB data on the drive
DATA_PURGED="false"
if [ "$PURGE_DATA" = "true" ]; then
    echo ""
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
        DATA_PURGED="true"
        log_ok "Deleted Nextcloud and MariaDB data."
    else
        log_warn "Data deletion skipped (confirmation did not match)."
    fi
elif [ -f /etc/mysql/mariadb.conf.d/99-datadir.cnf ]; then
    log_warn "Keeping MariaDB datadir config so your DB on ${MOUNT_POINT}/.pi-system/mysql stays intact."
fi

# 7. Optionally purge server packages
if [ "$PURGE_PACKAGES" = "true" ]; then
    log_step "Purging NAS/Nextcloud apt packages"
    systemctl stop apache2 mariadb redis-server smbd nmbd 2>/dev/null || true
    export DEBIAN_FRONTEND=noninteractive
    apt-get purge -y samba samba-common-bin apache2 mariadb-server redis-server php-redis 'php*' || true
    apt-get autoremove -y || true
    log_ok "Server packages purged."
fi

# 8. Optionally remove /etc/fstab entry and unmount
if [ "$REMOVE_FSTAB" = "true" ]; then
    log_step "Removing ${MOUNT_POINT} from /etc/fstab"
    if grep -q "[[:space:]]${MOUNT_POINT}[[:space:]]" /etc/fstab; then
        grep -v "[[:space:]]${MOUNT_POINT}[[:space:]]" /etc/fstab > /etc/fstab.tmp
        mv /etc/fstab.tmp /etc/fstab
        systemctl daemon-reload
        log_ok "Removed ${MOUNT_POINT} from /etc/fstab."
    fi
    if mountpoint -q "$MOUNT_POINT"; then
        systemctl stop mariadb filebrowser apache2 smbd nmbd 2>/dev/null || true
        umount "$MOUNT_POINT" && log_ok "Unmounted ${MOUNT_POINT}." || log_warn "Could not unmount ${MOUNT_POINT} (device may be busy)."
    fi
fi

# 9. Post-cleanup verification
log_step "Verifying cleanup"
FAILURES=0

check_absent() {
    local label="$1"
    local path="$2"
    if [ -e "$path" ] || [ -L "$path" ]; then
        log_err "Still present: ${label} (${path})"
        FAILURES=$((FAILURES + 1))
    fi
}

for u in "${UNITS_TO_REMOVE[@]}"; do
    check_absent "systemd unit ${u}" "/etc/systemd/system/${u}"
    if systemctl is-active --quiet "$u" 2>/dev/null; then
        log_err "Service still active: ${u}"
        FAILURES=$((FAILURES + 1))
    fi
done
check_absent "MariaDB mount override" "/etc/systemd/system/mariadb.service.d/override.conf"

for f in "${FILES_TO_REMOVE[@]}" /etc/filebrowser /var/www/html/nextcloud /etc/apache2/sites-available/nextcloud.conf; do
    check_absent "file/dir" "$f"
done

for f in /etc/php/*/apache2/conf.d/99-nextcloud.ini; do
    [ -e "$f" ] && { log_err "Still present: ${f}"; FAILURES=$((FAILURES + 1)); } || true
done

if command -v nmcli >/dev/null 2>&1 && nmcli -t -f NAME connection show | grep -Fxq "$HOTSPOT_SSID"; then
    log_err "Hotspot profile still exists: ${HOTSPOT_SSID}"
    FAILURES=$((FAILURES + 1))
fi

if [ -f "$SMB_CONF" ] && grep -q "# >>> rpi-nas-cloud >>>" "$SMB_CONF"; then
    log_err "Samba share block still present in ${SMB_CONF}"
    FAILURES=$((FAILURES + 1))
fi

if command -v crontab >/dev/null 2>&1; then
    if crontab -u www-data -l 2>/dev/null | grep -q "/var/www/html/nextcloud/cron.php"; then
        log_err "Nextcloud cron entry still present for www-data"
        FAILURES=$((FAILURES + 1))
    fi
fi

if [ "$KEEP_BASE" = "true" ] && [ -f /etc/pi-telegram.env ]; then
    if ! grep -q '^NAS_ENABLED="false"' /etc/pi-telegram.env; then
        log_err "NAS_ENABLED was not switched to false in /etc/pi-telegram.env"
        FAILURES=$((FAILURES + 1))
    fi
    if [ -f /etc/systemd/system/pi-telegram-bot.service ] && ! systemctl is-active --quiet pi-telegram-bot.service; then
        log_warn "pi-telegram-bot.service is not active after restart."
    fi
fi

if [ "$REMOVE_FSTAB" = "true" ]; then
    if grep -q "[[:space:]]${MOUNT_POINT}[[:space:]]" /etc/fstab; then
        log_err "${MOUNT_POINT} is still in /etc/fstab"
        FAILURES=$((FAILURES + 1))
    fi
    if mountpoint -q "$MOUNT_POINT"; then
        log_err "${MOUNT_POINT} is still mounted"
        FAILURES=$((FAILURES + 1))
    fi
fi

if [ "$PURGE_PACKAGES" = "true" ]; then
    for pkg in samba apache2 mariadb-server redis-server; do
        if dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed"; then
            log_err "Package still installed: ${pkg}"
            FAILURES=$((FAILURES + 1))
        fi
    done
fi

if [ "$DATA_PURGED" = "true" ]; then
    check_absent "Nextcloud data" "${MOUNT_POINT}/nextcloud_data"
    check_absent "MariaDB data" "${MOUNT_POINT}/.pi-system"
fi

echo ""
if [ "$FAILURES" -eq 0 ]; then
    log_ok "Cleanup verification PASSED — everything selected was removed cleanly."
else
    log_warn "Cleanup verification found ${FAILURES} item(s) still present (listed above)."
fi

if [ "$KEEP_BASE" = "true" ]; then
    echo "  Kept: Wi-Fi settings, Tailscale, and Telegram (switched to Base Pi mode)."
fi
echo "  Note: Tailscale was kept so you don't lose remote SSH access."
echo "        To remove Tailscale later: sudo tailscale logout && sudo apt purge -y tailscale"
echo "  Note: Your personal files on ${MOUNT_POINT} were NOT deleted."
