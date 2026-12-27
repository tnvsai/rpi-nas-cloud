#!/bin/bash
# Module 07: Telegram boot report, hourly health alert timer, and 2-way control bot
set -euo pipefail

log_step "07 — Telegram notifications & 2-way control bot"

prompt_if_empty TELEGRAM_BOT_TOKEN "Enter Telegram Bot Token (leave empty to skip Telegram)" true
prompt_if_empty TELEGRAM_CHAT_ID "Enter authorized Telegram Chat ID (leave empty to skip)"

if [ -z "${TELEGRAM_BOT_TOKEN:-}" ] || [ -z "${TELEGRAM_CHAT_ID:-}" ]; then
    log_warn "TELEGRAM_BOT_TOKEN or TELEGRAM_CHAT_ID empty — skipping Telegram setup."
    return 0
fi

# Shared env file read by boot report, hourly health check, and 2-way bot.
# Mode 0640 root:<PI_USER> lets both root oneshot scripts and the user bot read it safely.
ENV_FILE="/etc/pi-telegram.env"
cat > "$ENV_FILE" <<EOF
BOT_TOKEN="${TELEGRAM_BOT_TOKEN}"
CHAT_ID="${TELEGRAM_CHAT_ID}"
NAS_ENABLED="${NAS_ENABLED:-true}"
MOUNT_POINT="${MOUNT_POINT}"
FILEBROWSER_PORT="${FILEBROWSER_PORT}"
SAMBA_SHARE_NAME="${SAMBA_SHARE_NAME}"
PRIMARY_WIFI_SSID="${PRIMARY_WIFI_SSID}"
HOTSPOT_SSID="${HOTSPOT_SSID}"
HOTSPOT_IP="${HOTSPOT_IP}"
HOTSPOT_BOOT_WAIT_SECONDS="${HOTSPOT_BOOT_WAIT_SECONDS}"
EOF
chown "root:${PI_USER}" "$ENV_FILE"
chmod 640 "$ENV_FILE"

# Install runtime scripts
install -m 700 -o root -g root "${REPO_DIR}/scripts/pi_status_boot.sh" /usr/local/bin/pi_status_boot.sh
install -m 700 -o root -g root "${REPO_DIR}/scripts/pi_health_check.sh" /usr/local/bin/pi_health_check.sh
install -m 700 -o "${PI_USER}" -g "${PI_USER}" "${REPO_DIR}/scripts/pi_telegram_bot.py" /usr/local/bin/pi_telegram_bot.py

# Install systemd units
cp "${REPO_DIR}/systemd/pi-boot-report.service" /etc/systemd/system/pi-boot-report.service
cp "${REPO_DIR}/systemd/pi-health.service" /etc/systemd/system/pi-health.service
cp "${REPO_DIR}/systemd/pi-health.timer" /etc/systemd/system/pi-health.timer
render_template "${REPO_DIR}/systemd/pi-telegram-bot.service.tpl" \
    /etc/systemd/system/pi-telegram-bot.service \
    "PI_USER=${PI_USER}"

systemctl daemon-reload
systemctl enable pi-boot-report.service
systemctl enable --now pi-health.timer
systemctl enable --now pi-telegram-bot.service

# Grant narrow passwordless sudo only if user doesn't already have NOPASSWD
if [ ! -f /etc/sudoers.d/010_pi_nas_bot ] && [ ! -f "/etc/sudoers.d/010_${PI_USER}-nopasswd" ]; then
    NMCLI_BIN=$(command -v nmcli || echo /usr/bin/nmcli)
    SYSTEMCTL_BIN=$(command -v systemctl || echo /usr/bin/systemctl)
    REBOOT_BIN=$(command -v reboot || echo /usr/sbin/reboot)
    cat > /etc/sudoers.d/010_pi_nas_bot <<EOF
${PI_USER} ALL=(ALL) NOPASSWD: ${NMCLI_BIN}, ${SYSTEMCTL_BIN} start *, ${SYSTEMCTL_BIN} restart *, ${REBOOT_BIN}
EOF
    chmod 440 /etc/sudoers.d/010_pi_nas_bot
    log_ok "Added scoped passwordless sudo rule for Telegram bot commands."
fi

log_ok "Telegram boot report, hourly health timer, and 2-way bot enabled."
