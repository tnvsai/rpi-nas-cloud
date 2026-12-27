#!/bin/bash
# Module 01: Base OS packages, timezone, hostname, Wi-Fi tuning
set -euo pipefail

log_step "01 — Base system setup"

if ! id "$PI_USER" >/dev/null 2>&1; then
    log_err "User '$PI_USER' does not exist on this Pi. Set PI_USER in .env."
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y curl wget git htop iotop ca-certificates jq python3 iw rfkill iputils-ping sudo

if [ -n "${TIMEZONE:-}" ] && command -v timedatectl >/dev/null 2>&1; then
    timedatectl set-timezone "$TIMEZONE" || log_warn "Could not set timezone to $TIMEZONE"
    log_ok "Timezone set to $TIMEZONE"
fi

if [ -n "${HOSTNAME_NAME:-}" ] && command -v hostnamectl >/dev/null 2>&1; then
    if [ "$(hostname)" != "$HOSTNAME_NAME" ]; then
        hostnamectl set-hostname "$HOSTNAME_NAME"
        log_ok "Hostname set to $HOSTNAME_NAME (takes full effect after reboot)"
    fi
fi

# Configure NetworkManager Wi-Fi priority if requested
if [ -n "${PRIMARY_WIFI_SSID:-}" ] && command -v nmcli >/dev/null 2>&1; then
    if nmcli -t -f NAME connection show | grep -Fxq "$PRIMARY_WIFI_SSID"; then
        nmcli connection modify "$PRIMARY_WIFI_SSID" \
            connection.autoconnect yes \
            connection.autoconnect-priority "${PRIMARY_WIFI_PRIORITY:-10}"
        log_ok "Set Wi-Fi '$PRIMARY_WIFI_SSID' autoconnect priority to ${PRIMARY_WIFI_PRIORITY:-10}"
    else
        log_warn "Saved Wi-Fi profile '$PRIMARY_WIFI_SSID' not found — skipping priority setting."
    fi
fi

# Disable Wi-Fi power saving persistently (improves NAS stability and speed)
if [ "${DISABLE_WIFI_POWERSAVE:-true}" = "true" ]; then
    mkdir -p /etc/NetworkManager/conf.d
    cat > /etc/NetworkManager/conf.d/wifi-powersave-off.conf <<'EOF'
[connection]
wifi.powersave = 2
EOF
    if command -v iw >/dev/null 2>&1 && ip link show wlan0 >/dev/null 2>&1; then
        iw dev wlan0 set power_save off 2>/dev/null || true
    fi
    log_ok "Wi-Fi power save disabled (persists via NetworkManager config)"
fi

log_ok "Base system complete."
