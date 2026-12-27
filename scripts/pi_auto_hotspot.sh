#!/bin/bash
# Auto-start offline Wi-Fi hotspot only if no saved Wi-Fi / Ethernet connects on boot.
set -u

ENV_FILE="/etc/pi-telegram.env"
if [ -f "$ENV_FILE" ]; then
    # shellcheck source=/dev/null
    source "$ENV_FILE"
fi

HOTSPOT_SSID="${HOTSPOT_SSID:-SaiDrive}"
WAIT_SECS="${HOTSPOT_BOOT_WAIT_SECONDS:-25}"

# Wait for Ethernet or Wi-Fi connection to come up
for ((i=0; i<WAIT_SECS; i++)); do
    if nmcli -t -f TYPE,STATE device 2>/dev/null | grep -qE "^(wifi|ethernet):connected$"; then
        echo "Network already connected — skipping hotspot."
        exit 0
    fi
    sleep 1
done

# Only start hotspot if profile exists
if nmcli -t -f NAME connection show | grep -Fxq "$HOTSPOT_SSID"; then
    echo "No network detected after ${WAIT_SECS}s — starting offline hotspot '${HOTSPOT_SSID}'."
    nmcli connection up "$HOTSPOT_SSID"
else
    echo "Hotspot profile '${HOTSPOT_SSID}' not found." >&2
    exit 1
fi
