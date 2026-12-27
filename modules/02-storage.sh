#!/bin/bash
# Module 02: External ext4 hard drive mount in /etc/fstab
# Never formats a drive unless FORMAT_DRIVE="true" (--format-drive) and confirmed.
set -euo pipefail

log_step "02 — External storage setup (${MOUNT_POINT})"

mkdir -p "$MOUNT_POINT"

if [ "${FORMAT_DRIVE:-false}" = "true" ]; then
    if [ ! -b "$DRIVE_DEVICE" ]; then
        log_err "Block device '$DRIVE_DEVICE' not found. Available devices:"
        lsblk -f
        exit 1
    fi
    if [ "${NON_INTERACTIVE:-false}" = "true" ]; then
        log_err "Refusing to format $DRIVE_DEVICE in non-interactive mode."
        exit 1
    fi
    echo ""
    lsblk -f "$DRIVE_DEVICE"
    log_warn "THIS WILL PERMANENTLY ERASE ALL DATA ON ${DRIVE_DEVICE}!"
    read -r -p "Type YES to format ${DRIVE_DEVICE} as ext4 (${DRIVE_LABEL}): " confirm
    if [ "$confirm" != "YES" ]; then
        log_err "Format aborted by user."
        exit 1
    fi
    umount "$DRIVE_DEVICE" 2>/dev/null || true
    mkfs.ext4 -F -L "$DRIVE_LABEL" "$DRIVE_DEVICE"
    DRIVE_UUID=$(blkid -s UUID -o value "$DRIVE_DEVICE")
    log_ok "Formatted ${DRIVE_DEVICE} as ext4 (UUID=${DRIVE_UUID})"
fi

if [ -z "${DRIVE_UUID:-}" ]; then
    echo "Available partitions:"
    lsblk -f
    prompt_if_empty DRIVE_UUID "Enter the ext4 partition UUID to mount at ${MOUNT_POINT}"
fi

if [ -z "${DRIVE_UUID:-}" ]; then
    log_warn "No DRIVE_UUID provided — skipping fstab mount configuration."
    return 0
fi

FSTAB_LINE="UUID=${DRIVE_UUID}  ${MOUNT_POINT}  ext4  defaults,noatime,nofail,x-systemd.device-timeout=30  0  2"

if grep -q "UUID=${DRIVE_UUID}" /etc/fstab; then
    log_ok "fstab already contains UUID=${DRIVE_UUID}"
elif grep -q "[[:space:]]${MOUNT_POINT}[[:space:]]" /etc/fstab; then
    log_warn "fstab already has a different entry for ${MOUNT_POINT}; leaving it unchanged."
else
    cp /etc/fstab "/etc/fstab.bak.$(date +%Y%m%d%H%M%S)"
    echo "$FSTAB_LINE" >> /etc/fstab
    log_ok "Added ${MOUNT_POINT} entry to /etc/fstab"
fi

systemctl daemon-reload
MOUNT_UNIT=$(systemd-escape -p --suffix=mount "$MOUNT_POINT")
systemctl start "$MOUNT_UNIT" || mount "$MOUNT_POINT" || true

if mountpoint -q "$MOUNT_POINT"; then
    chown "${PI_USER}:www-data" "$MOUNT_POINT" 2>/dev/null || chown "${PI_USER}:${PI_USER}" "$MOUNT_POINT"
    chmod 2775 "$MOUNT_POINT"
    df -h "$MOUNT_POINT"
    log_ok "Drive mounted at ${MOUNT_POINT}"
else
    log_warn "Drive is NOT currently mounted at ${MOUNT_POINT}. Plug it in and run: sudo mount -a"
fi
