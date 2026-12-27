#!/bin/bash
set -u

ENV_FILE="/etc/pi-telegram.env"
if [ ! -f "$ENV_FILE" ]; then
    echo "Missing $ENV_FILE" >&2
    exit 1
fi
# shellcheck source=/dev/null
source "$ENV_FILE"

MP="${MOUNT_POINT:-/mnt/sai_personal}"
FB_PORT="${FILEBROWSER_PORT:-8080}"
SHARE_NAME="${SAMBA_SHARE_NAME:-Sai Personal}"
NAS_ON="${NAS_ENABLED:-true}"

if [ -z "${BOT_TOKEN:-}" ] || [ -z "${CHAT_ID:-}" ]; then
    echo "BOT_TOKEN or CHAT_ID not set in $ENV_FILE" >&2
    exit 1
fi

# 1. Wait up to 60 seconds for internet connectivity
for _ in {1..30}; do
    if ping -c 1 -W 2 google.com >/dev/null 2>&1; then
        break
    fi
    sleep 2
done

# 2. Wait up to 30 seconds for Tailscale IPv4
TAILSCALE_IP=""
for _ in {1..15}; do
    TAILSCALE_IP=$(tailscale ip -4 2>/dev/null || true)
    if [ -n "$TAILSCALE_IP" ]; then
        break
    fi
    sleep 2
done
TAILSCALE_IP="${TAILSCALE_IP:-Not connected}"

# 3. Gather system details
HOSTNAME=$(hostname)
LOCAL_IP=$(ip -4 -o addr show dev eth0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
if [ -z "$LOCAL_IP" ]; then
    LOCAL_IP=$(ip -4 -o addr show dev wlan0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
fi
if [ -z "$LOCAL_IP" ]; then
    LOCAL_IP=$(hostname -I | awk '{print $1}')
fi

WIFI_SSID=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1=="yes"{print $2; exit}')
WIFI_SSID="${WIFI_SSID:-Ethernet / Unknown}"

if [ -f /sys/class/thermal/thermal_zone0/temp ]; then
    TEMP_RAW=$(cat /sys/class/thermal/thermal_zone0/temp)
    TEMP=$(awk "BEGIN {print $TEMP_RAW/1000}")"°C"
else
    TEMP="N/A"
fi

DISK_USAGE=$(df -h / | awk 'NR==2 {print $5 " (Used: " $3 " of " $2 ")"}')
RAM_USAGE=$(free -h | awk 'NR==2 {print $3 " / " $2}')
CPU_LOAD=$(awk '{print $1 ", " $2 ", " $3}' /proc/loadavg)
UPTIME=$(uptime -p)

# Power / under-voltage & throttling check (Raspberry Pi)
POWER_STATUS="N/A"
if command -v vcgencmd >/dev/null 2>&1; then
    THROTTLED_HEX=$(vcgencmd get_throttled 2>/dev/null | cut -d= -f2 || true)
    if [ -n "$THROTTLED_HEX" ]; then
        THROTTLED_VAL=$((THROTTLED_HEX))
        FLAGS=()
        [ $((THROTTLED_VAL & 0x1)) -ne 0 ] && FLAGS+=("Under-voltage NOW")
        [ $((THROTTLED_VAL & 0x4)) -ne 0 ] && FLAGS+=("Throttled NOW")
        [ $((THROTTLED_VAL & 0x10000)) -ne 0 ] && FLAGS+=("Under-voltage since boot")
        [ $((THROTTLED_VAL & 0x40000)) -ne 0 ] && FLAGS+=("Throttled since boot")
        if [ ${#FLAGS[@]} -eq 0 ]; then
            POWER_STATUS="✅ OK"
        else
            IFS=', '; POWER_STATUS="⚠️ ${FLAGS[*]} (${THROTTLED_HEX})"; unset IFS
        fi
    fi
fi

# 4. Build optional NAS status & clickable links
NAS_SECTION=""
LINKS_SECTION=""
if [ "$NAS_ON" = "true" ]; then
    SAMBA_STATUS=$(systemctl is-active smbd 2>/dev/null || echo "not installed")

    NEXTCLOUD_STATUS="not installed"
    if systemctl list-unit-files apache2.service --no-legend 2>/dev/null | grep -q "^apache2.service"; then
        NEXTCLOUD_CODE=$(curl -s -m 5 -o /dev/null -w "%{http_code}" http://localhost/ 2>/dev/null || echo "000")
        if [ "$NEXTCLOUD_CODE" = "200" ] || [ "$NEXTCLOUD_CODE" = "302" ]; then
            NEXTCLOUD_STATUS="✅ Running"
        else
            NEXTCLOUD_STATUS="❌ Down (HTTP $NEXTCLOUD_CODE)"
        fi
    fi

    FB_CODE=$(curl -s -m 5 -o /dev/null -w "%{http_code}" "http://localhost:${FB_PORT}/" 2>/dev/null || echo "000")
    if [ "$FB_CODE" = "200" ] || [ "$FB_CODE" = "302" ]; then
        FB_STATUS="✅ Running"
    else
        FB_STATUS="❌ Down (HTTP $FB_CODE)"
    fi

    if mountpoint -q "$MP"; then
        DRIVE_MOUNTED="✅ Mounted"
        DRIVE_USAGE=$(df -h "$MP" 2>/dev/null | awk 'NR==2 {print $5 " (Used: " $3 " of " $2 ")"}')
    else
        DRIVE_MOUNTED="❌ Not Mounted"
        DRIVE_USAGE="N/A"
    fi

    # Ensure current Local IP is trusted by Nextcloud (DHCP IPs can change on hotspots)
    if [ -n "$LOCAL_IP" ] && [ "$NEXTCLOUD_STATUS" != "not installed" ] && [ -f /var/www/html/nextcloud/occ ]; then
        TD_LIST=$(sudo -u www-data php /var/www/html/nextcloud/occ config:system:get trusted_domains 2>/dev/null || true)
        if ! echo "$TD_LIST" | grep -Fxq "$LOCAL_IP"; then
            NEXT_IDX=$(echo "$TD_LIST" | sed '/^$/d' | wc -l)
            sudo -u www-data php /var/www/html/nextcloud/occ config:system:set trusted_domains "$NEXT_IDX" --value="$LOCAL_IP" >/dev/null 2>&1 || true
        fi
    fi

    TS_SERVE_URL=$(tailscale serve status 2>/dev/null | grep -oE 'https://[^ ]+' | head -n1 || true)

    LINKS=""
    if [ -n "$LOCAL_IP" ]; then
        LINKS+="• Local FileBrowser: http://${LOCAL_IP}:${FB_PORT}"
        [ "$NEXTCLOUD_STATUS" != "not installed" ] && LINKS+="
• Local Nextcloud: http://${LOCAL_IP}/"
    fi
    if [ -n "$TS_SERVE_URL" ] && [ "$NEXTCLOUD_STATUS" != "not installed" ]; then
        [ -n "$LINKS" ] && LINKS+="
"
        LINKS+="• Nextcloud (HTTPS): ${TS_SERVE_URL}/"
    fi
    if [ "$TAILSCALE_IP" != "Not connected" ]; then
        [ -n "$LINKS" ] && LINKS+="
"
        LINKS+="• Tailscale FileBrowser: http://${TAILSCALE_IP}:${FB_PORT}"
        [ "$NEXTCLOUD_STATUS" != "not installed" ] && LINKS+="
• Tailscale Nextcloud (HTTP): http://${TAILSCALE_IP}/"
        LINKS+="
• Windows SMB: <code>\\\\${TAILSCALE_IP}\\${SHARE_NAME}</code>"
    fi

    LINKS_SECTION="
🔗 <b>Quick Links:</b>
${LINKS}
"
    NAS_SECTION="
💾 <b>NAS Status:</b>
• Hard Drive: <code>${DRIVE_MOUNTED}</code>
• Drive Usage: <code>${DRIVE_USAGE}</code>
• FileBrowser: <code>${FB_STATUS}</code>
• Samba: <code>${SAMBA_STATUS}</code>
• Nextcloud: <code>${NEXTCLOUD_STATUS}</code>"
fi

MESSAGE="🖥️ <b>System Boot Report: ${HOSTNAME}</b>

📌 <b>Network:</b>
• Wi-Fi: <code>${WIFI_SSID}</code>
• Local IP: <code>${LOCAL_IP}</code>
• Tailscale IP: <code>${TAILSCALE_IP}</code>
${LINKS_SECTION}
📊 <b>Status:</b>
• Temperature: <code>${TEMP}</code>
• Power: <code>${POWER_STATUS}</code>
• CPU Load: <code>${CPU_LOAD}</code>
• Memory (RAM): <code>${RAM_USAGE}</code>
• Disk Usage (/): <code>${DISK_USAGE}</code>
• Uptime: <code>${UPTIME}</code>${NAS_SECTION}"

curl -s -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
    -d "chat_id=${CHAT_ID}" \
    -d "parse_mode=HTML" \
    -d "disable_web_page_preview=true" \
    --data-urlencode "text=${MESSAGE}" > /dev/null
