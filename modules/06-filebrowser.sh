#!/bin/bash
# Module 06: FileBrowser lightweight web file manager
set -euo pipefail

log_step "06 — FileBrowser setup (port ${FILEBROWSER_PORT})"

if ! command -v filebrowser >/dev/null 2>&1; then
    curl -fsSL https://raw.githubusercontent.com/filebrowser/get/master/get.sh | bash
    log_ok "FileBrowser binary installed."
else
    log_ok "FileBrowser binary already installed."
fi

mkdir -p /etc/filebrowser
DB_PATH="/etc/filebrowser/filebrowser.db"

if [ ! -f "$DB_PATH" ]; then
    prompt_if_empty FILEBROWSER_ADMIN_PASSWORD "Enter FileBrowser admin password (min 12 chars)" true
    if [ "${#FILEBROWSER_ADMIN_PASSWORD}" -lt 12 ]; then
        log_err "FileBrowser requires an admin password of at least 12 characters."
        exit 1
    fi

    filebrowser config init \
        --address 0.0.0.0 \
        --port "${FILEBROWSER_PORT}" \
        --root "${MOUNT_POINT}" \
        --database "$DB_PATH"

    filebrowser users add "${FILEBROWSER_ADMIN_USER}" "${FILEBROWSER_ADMIN_PASSWORD}" \
        --perm.admin=true \
        --database "$DB_PATH"

    log_ok "FileBrowser DB initialized with admin user '${FILEBROWSER_ADMIN_USER}'."
else
    log_ok "Existing FileBrowser DB found at ${DB_PATH} — keeping current config/users."
fi

# Ensure the service user owns the DB directory (prevents permission denied crashes)
chown -R "${PI_USER}:${PI_USER}" /etc/filebrowser
chmod 750 /etc/filebrowser
chmod 640 "$DB_PATH"

MOUNT_UNIT=$(systemd-escape -p --suffix=mount "$MOUNT_POINT")
render_template "${REPO_DIR}/systemd/filebrowser.service.tpl" \
    /etc/systemd/system/filebrowser.service \
    "MOUNT_UNIT=${MOUNT_UNIT}" \
    "PI_USER=${PI_USER}"

systemctl daemon-reload
systemctl enable --now filebrowser
log_ok "FileBrowser running on port ${FILEBROWSER_PORT}."
