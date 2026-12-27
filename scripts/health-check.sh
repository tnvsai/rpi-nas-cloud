#!/bin/bash
# Alert-only health check. Sends Telegram message ONLY when something is wrong.
set -u

ENV_FILE="/etc/pi-telegram.env"
if [ ! -f "$ENV_FILE" ]; then
    exit 0
fi
# shellcheck source=/dev/null
source "$ENV_FILE"

MP="${MOUNT_POINT:-/mnt/sai_personal}"
FB_PORT="${FILEBROWSER_PORT:-8080}"
NAS_ON="${NAS_ENABLED:-true}"
PROBLEMS=()

# Check enabled/installed services
for svc in smbd nmbd apache2 mariadb redis-server filebrowser; do
    if systemctl list-unit-files "${svc}.service" --no-legend 2>/dev/null | grep -q "^${svc}.service"; then
        systemctl is-active --quiet "$svc" || PROBLEMS+=("Service <b>${svc}</b> is NOT running")
    fi
done

# Drive mount (only when NAS mode is enabled)
if [ "$NAS_ON" = "true" ]; then
    mountpoint -q "$MP" || PROBLEMS+=("Drive <b>${MP}</b> is NOT mounted")
fi

# Nextcloud HTTP check (only if apache2 is installed)
if systemctl list-unit-files "apache2.service" --no-legend 2>/dev/null | grep -q "^apache2.service"; then
    HTTP=$(curl -s -m 5 -o /dev/null -w "%{http_code}" http://localhost/ 2>/dev/null || echo "000")
    [ "$HTTP" = "200" ] || [ "$HTTP" = "302" ] || PROBLEMS+=("Nextcloud HTTP returned <b>${HTTP}</b>")
fi

# FileBrowser HTTP check (only if filebrowser is installed)
if systemctl list-unit-files "filebrowser.service" --no-legend 2>/dev/null | grep -q "^filebrowser.service"; then
    FB_HTTP=$(curl -s -m 5 -o /dev/null -w "%{http_code}" "http://localhost:${FB_PORT}/" 2>/dev/null || echo "000")
    [ "$FB_HTTP" = "200" ] || [ "$FB_HTTP" = "302" ] || PROBLEMS+=("FileBrowser HTTP returned <b>${FB_HTTP}</b>")
fi

# Disk usage thresholds (>= 90%)
DISK_PATHS=("/")
[ "$NAS_ON" = "true" ] && DISK_PATHS+=("$MP")
for path in "${DISK_PATHS[@]}"; do
    if mountpoint -q "$path" || [ "$path" = "/" ]; then
        USE=$(df --output=pcent "$path" 2>/dev/null | tail -1 | tr -dc '0-9')
        if [ -n "$USE" ] && [ "$USE" -ge 90 ]; then
            PROBLEMS+=("Disk usage on <b>${path}</b> is <b>${USE}%</b>")
        fi
    fi
done

# CPU temperature (>= 75C)
if [ -f /sys/class/thermal/thermal_zone0/temp ]; then
    T=$(( $(cat /sys/class/thermal/thermal_zone0/temp) / 1000 ))
    [ "$T" -ge 75 ] && PROBLEMS+=("CPU temperature is high: <b>${T}°C</b>")
fi

# Power / under-voltage & throttling check (Raspberry Pi)
if command -v vcgencmd >/dev/null 2>&1; then
    THROTTLED_HEX=$(vcgencmd get_throttled 2>/dev/null | cut -d= -f2 || true)
    if [ -n "$THROTTLED_HEX" ]; then
        THROTTLED_VAL=$((THROTTLED_HEX))
        [ $((THROTTLED_VAL & 0x1)) -ne 0 ] && PROBLEMS+=("Under-voltage detected <b>NOW</b> (${THROTTLED_HEX})")
        [ $((THROTTLED_VAL & 0x4)) -ne 0 ] && PROBLEMS+=("CPU is <b>throttled NOW</b> (${THROTTLED_HEX})")
        if [ $((THROTTLED_VAL & 0x1)) -eq 0 ] && [ $((THROTTLED_VAL & 0x10000)) -ne 0 ]; then
            PROBLEMS+=("Under-voltage occurred <b>since boot</b> (${THROTTLED_HEX}) — check PSU/cable")
        fi
        if [ $((THROTTLED_VAL & 0x4)) -eq 0 ] && [ $((THROTTLED_VAL & 0x40000)) -ne 0 ]; then
            PROBLEMS+=("CPU throttling occurred <b>since boot</b> (${THROTTLED_HEX})")
        fi
    fi
fi

# Stay silent when healthy
[ ${#PROBLEMS[@]} -eq 0 ] && exit 0

HOSTNAME=$(hostname)
LOCAL_IP=$(ip -4 -o addr show dev eth0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
[ -z "$LOCAL_IP" ] && LOCAL_IP=$(ip -4 -o addr show dev wlan0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
[ -z "$LOCAL_IP" ] && LOCAL_IP=$(hostname -I | awk '{print $1}')

MSG="[ALERT] Health problem on <b>${HOSTNAME}</b> (${LOCAL_IP}):"$'\n'
for p in "${PROBLEMS[@]}"; do
    MSG="${MSG}"$'\n'"- ${p}"
done

curl -s -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
    -d "chat_id=${CHAT_ID}" \
    -d "parse_mode=HTML" \
    -d "disable_web_page_preview=true" \
    --data-urlencode "text=${MSG}" > /dev/null
