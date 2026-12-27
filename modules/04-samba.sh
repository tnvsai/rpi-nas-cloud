#!/bin/bash
# Module 04: Samba (SMB) share for Windows/macOS/Linux File Explorer
set -euo pipefail

log_step "04 — Samba share setup ([${SAMBA_SHARE_NAME}])"

export DEBIAN_FRONTEND=noninteractive
apt-get install -y samba samba-common-bin

SMB_CONF="/etc/samba/smb.conf"
if grep -q "# >>> rpi-nas-cloud >>>" "$SMB_CONF"; then
    python3 - <<PY
import re
with open("${SMB_CONF}", "r") as f:
    src = f.read()
src = re.sub(r"\n?# >>> rpi-nas-cloud >>>.*?# <<< rpi-nas-cloud <<<\n?", "\n", src, flags=re.S)
with open("${SMB_CONF}", "w") as f:
    f.write(src)
PY
fi

TMP_SHARE=$(mktemp)
render_template "${REPO_DIR}/templates/samba-share.conf.tpl" "$TMP_SHARE" \
    "SAMBA_SHARE_NAME=${SAMBA_SHARE_NAME}" \
    "MOUNT_POINT=${MOUNT_POINT}" \
    "PI_USER=${PI_USER}"

printf '\n' >> "$SMB_CONF"
cat "$TMP_SHARE" >> "$SMB_CONF"
rm -f "$TMP_SHARE"

testparm -s >/dev/null

# Set Samba password
if [ -n "${SAMBA_PASSWORD:-}" ]; then
    printf '%s\n%s\n' "$SAMBA_PASSWORD" "$SAMBA_PASSWORD" | smbpasswd -s -a "$PI_USER"
    log_ok "Samba password configured for '${PI_USER}'"
elif [ "${NON_INTERACTIVE:-false}" != "true" ]; then
    if ! pdbedit -L 2>/dev/null | grep -q "^${PI_USER}:"; then
        echo "Set a Samba password for user '${PI_USER}':"
        smbpasswd -a "$PI_USER"
    else
        log_ok "Samba user '${PI_USER}' already exists (keeping existing password)."
    fi
fi

systemctl enable smbd nmbd
systemctl restart smbd nmbd
log_ok "Samba running — access via \\\\<pi-ip>\\${SAMBA_SHARE_NAME}"
