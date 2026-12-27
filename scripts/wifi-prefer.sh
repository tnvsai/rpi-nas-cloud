#!/bin/bash
# Periodically switches back to PRIMARY_WIFI_SSID if it becomes visible.
# Skips switching when Ethernet is connected, already on PRIMARY_WIFI_SSID,
# or intentionally running the offline hotspot (HOTSPOT_SSID).
set -u

ENV_FILE="/etc/pi-wifi.env"
[ -f "$ENV_FILE" ] || exit 0
# shellcheck source=/dev/null
source "$ENV_FILE"

TARGET="${PRIMARY_WIFI_SSID:-}"
AP_NAME="${HOTSPOT_SSID:-SaiDrive}"
[ -n "$TARGET" ] || exit 0

# Never switch away from wired Ethernet
if nmcli -t -f TYPE,STATE device 2>/dev/null | grep -q "^ethernet:connected$"; then
    exit 0
fi

ACTIVE_CON=$(nmcli -t -f NAME,DEVICE connection show --active 2>/dev/null | awk -F: '$2=="wlan0"{print $1; exit}')

# Already on preferred network or intentionally in offline AP mode
if [ "$ACTIVE_CON" = "$TARGET" ] || [ "$ACTIVE_CON" = "$AP_NAME" ]; then
    exit 0
fi

# Only switch if target profile exists and SSID is currently in range
if ! nmcli -t -f NAME connection show | grep -Fxq "$TARGET"; then
    exit 0
fi

nmcli dev wifi rescan >/dev/null 2>&1 || true
sleep 2
if nmcli -t -f SSID dev wifi list 2>/dev/null | grep -Fxq "$TARGET"; then
    echo "Preferred Wi-Fi '${TARGET}' detected — switching..."
    nmcli connection up "$TARGET" >/dev/null 2>&1 || true
fi
