#!/bin/bash
# Module 08 (OPTIONAL): Offline Wi-Fi hotspot (SaiDrive) + auto-failover on boot
set -euo pipefail

log_step "08 — Offline hotspot setup (${HOTSPOT_SSID} @ ${HOTSPOT_IP})"

export DEBIAN_FRONTEND=noninteractive
# dnsmasq-base is required by NetworkManager ipv4.method=shared (DHCP server for AP clients)
apt-get install -y dnsmasq-base
if systemctl list-unit-files dnsmasq.service --no-legend 2>/dev/null | grep -q "^dnsmasq.service"; then
    systemctl stop dnsmasq.service 2>/dev/null || true
    systemctl disable dnsmasq.service 2>/dev/null || true
fi

if [ "${#HOTSPOT_PASSWORD}" -lt 8 ]; then
    log_err "HOTSPOT_PASSWORD must be at least 8 characters."
    exit 1
fi

if nmcli -t -f NAME connection show | grep -Fxq "$HOTSPOT_SSID"; then
    log_ok "Hotspot profile '${HOTSPOT_SSID}' already exists — updating settings."
    nmcli connection modify "$HOTSPOT_SSID" \
        connection.autoconnect no \
        802-11-wireless.ssid "$HOTSPOT_SSID" \
        802-11-wireless.mode ap \
        802-11-wireless.band bg \
        ipv4.method shared \
        ipv4.addresses "${HOTSPOT_IP}/24" \
        wifi-sec.key-mgmt wpa-psk \
        wifi-sec.psk "$HOTSPOT_PASSWORD"
else
    nmcli connection add type wifi ifname wlan0 con-name "$HOTSPOT_SSID" \
        autoconnect no \
        ssid "$HOTSPOT_SSID" \
        mode ap \
        ipv4.method shared \
        ipv4.addresses "${HOTSPOT_IP}/24" \
        wifi-sec.key-mgmt wpa-psk \
        wifi-sec.psk "$HOTSPOT_PASSWORD" \
        wifi.band bg \
        wifi.channel 6
    log_ok "Created NetworkManager AP profile '${HOTSPOT_SSID}'."
fi

install -m 755 -o root -g root "${REPO_DIR}/scripts/pi_auto_hotspot.sh" /usr/local/bin/pi_auto_hotspot.sh
cp "${REPO_DIR}/systemd/pi-auto-hotspot.service" /etc/systemd/system/pi-auto-hotspot.service

systemctl daemon-reload
systemctl enable pi-auto-hotspot.service

log_ok "Auto-hotspot failover enabled! On boot, if no Wi-Fi/Ethernet connects within ${HOTSPOT_BOOT_WAIT_SECONDS}s, '${HOTSPOT_SSID}' starts at http://${HOTSPOT_IP}:${FILEBROWSER_PORT}"
