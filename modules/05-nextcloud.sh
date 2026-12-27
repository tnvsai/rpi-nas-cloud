#!/bin/bash
# Module 05: Nextcloud + Apache + MariaDB (datadir optionally on external HDD) + Redis + Cron
set -euo pipefail

log_step "05 — Nextcloud, MariaDB & Redis setup"

if ! mountpoint -q "$MOUNT_POINT"; then
    log_warn "${MOUNT_POINT} is not mounted! Nextcloud data should live on the external drive."
    if [ "${NON_INTERACTIVE:-false}" = "true" ]; then
        log_err "Aborting Nextcloud setup because ${MOUNT_POINT} is not mounted."
        exit 1
    fi
    read -r -p "Continue anyway? [y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get install -y \
    apache2 libapache2-mod-php mariadb-server redis-server php-redis \
    php php-cli php-mysql php-intl php-imagick php-gmp php-bcmath \
    php-curl php-gd php-mbstring php-xml php-zip php-bz2 bzip2 cron

PHP_VER=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;')
log_ok "Detected PHP ${PHP_VER}"

# Ensure MariaDB waits for external mount
mkdir -p /etc/systemd/system/mariadb.service.d
render_template "${REPO_DIR}/templates/mariadb-mount-override.conf.tpl" \
    /etc/systemd/system/mariadb.service.d/override.conf \
    "MOUNT_POINT=${MOUNT_POINT}"

# Optionally move MariaDB datadir onto external drive (reduces SD card wear)
if [ "${MARIADB_ON_DRIVE:-true}" = "true" ] && mountpoint -q "$MOUNT_POINT"; then
    DB_TARGET="${MOUNT_POINT}/.pi-system/mysql"
    if [ ! -f /etc/mysql/mariadb.conf.d/99-datadir.cnf ]; then
        systemctl stop mariadb || true
        mkdir -p "$DB_TARGET"
        if [ -d /var/lib/mysql ] && [ ! -d "${DB_TARGET}/mysql" ]; then
            cp -a /var/lib/mysql/. "$DB_TARGET/"
        fi
        chown -R mysql:mysql "$DB_TARGET"
        render_template "${REPO_DIR}/templates/mariadb-datadir.cnf.tpl" \
            /etc/mysql/mariadb.conf.d/99-datadir.cnf \
            "MOUNT_POINT=${MOUNT_POINT}"
        log_ok "Moved MariaDB datadir to ${DB_TARGET}"
    else
        log_ok "MariaDB custom datadir config already present."
    fi
fi

systemctl daemon-reload
systemctl enable --now mariadb redis-server

# Prompts for DB / admin passwords if not set in .env
prompt_if_empty NEXTCLOUD_DB_PASSWORD "Enter MariaDB password for '${NEXTCLOUD_DB_USER}'" true
prompt_if_empty NEXTCLOUD_ADMIN_PASSWORD "Enter Nextcloud admin password for '${NEXTCLOUD_ADMIN_USER}'" true

if [ -z "${NEXTCLOUD_DB_PASSWORD:-}" ]; then
    log_err "NEXTCLOUD_DB_PASSWORD is required."
    exit 1
fi

# Create MariaDB database and user (idempotent)
mariadb -u root <<SQL
CREATE DATABASE IF NOT EXISTS \`${NEXTCLOUD_DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
CREATE USER IF NOT EXISTS '${NEXTCLOUD_DB_USER}'@'localhost' IDENTIFIED BY '${NEXTCLOUD_DB_PASSWORD}';
ALTER USER '${NEXTCLOUD_DB_USER}'@'localhost' IDENTIFIED BY '${NEXTCLOUD_DB_PASSWORD}';
GRANT ALL PRIVILEGES ON \`${NEXTCLOUD_DB_NAME}\`.* TO '${NEXTCLOUD_DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL
log_ok "MariaDB database '${NEXTCLOUD_DB_NAME}' and user '${NEXTCLOUD_DB_USER}' ready."

# PHP tuning drop-in (survives package upgrades better than editing php.ini directly)
render_template "${REPO_DIR}/templates/php-nextcloud.ini.tpl" \
    "/etc/php/${PHP_VER}/apache2/conf.d/99-nextcloud.ini" \
    "PHP_MEMORY_LIMIT=${PHP_MEMORY_LIMIT}" \
    "PHP_UPLOAD_MAX_SIZE=${PHP_UPLOAD_MAX_SIZE}" \
    "PHP_MAX_EXECUTION_TIME=${PHP_MAX_EXECUTION_TIME}" \
    "TIMEZONE=${TIMEZONE}"

# Apache VirtualHost
render_template "${REPO_DIR}/templates/apache-nextcloud.conf.tpl" \
    /etc/apache2/sites-available/nextcloud.conf \
    "HOSTNAME=${HOSTNAME_NAME}"

a2enmod rewrite headers env dir mime >/dev/null
a2dissite 000-default.conf >/dev/null 2>&1 || true
a2ensite nextcloud.conf >/dev/null

# Prepare Nextcloud data directory
NC_DATA="${MOUNT_POINT}/nextcloud_data"
mkdir -p "$NC_DATA"
chown -R www-data:www-data "$NC_DATA"
chmod 2750 "$NC_DATA"

# Download Nextcloud if not already present
NC_DIR="/var/www/html/nextcloud"
if [ ! -f "${NC_DIR}/occ" ]; then
    log_step "Downloading latest Nextcloud..."
    TMP_NC=$(mktemp -d)
    curl -fsSL "https://download.nextcloud.com/server/releases/latest.tar.bz2" -o "${TMP_NC}/nextcloud.tar.bz2"
    tar -xjf "${TMP_NC}/nextcloud.tar.bz2" -C "$TMP_NC"
    mv "${TMP_NC}/nextcloud" "$NC_DIR"
    rm -rf "$TMP_NC"
    chown -R www-data:www-data "$NC_DIR"
    chmod -R 755 "$NC_DIR"
    log_ok "Nextcloud extracted to ${NC_DIR}"
else
    log_ok "Nextcloud already present at ${NC_DIR}"
fi

# Run unattended occ installation if not installed yet
if ! sudo -u www-data php "${NC_DIR}/occ" status 2>/dev/null | grep -q "installed: true"; then
    if [ -z "${NEXTCLOUD_ADMIN_PASSWORD:-}" ]; then
        log_err "NEXTCLOUD_ADMIN_PASSWORD is required for initial Nextcloud installation."
        exit 1
    fi
    sudo -u www-data php "${NC_DIR}/occ" maintenance:install \
        --database "mysql" \
        --database-name "${NEXTCLOUD_DB_NAME}" \
        --database-user "${NEXTCLOUD_DB_USER}" \
        --database-pass "${NEXTCLOUD_DB_PASSWORD}" \
        --data-dir "${NC_DATA}" \
        --admin-user "${NEXTCLOUD_ADMIN_USER}" \
        --admin-pass "${NEXTCLOUD_ADMIN_PASSWORD}"
    log_ok "Nextcloud installed."
else
    log_ok "Nextcloud is already installed."
fi

# Configure trusted domains, Redis caching, phone region, and cron background mode
LOCAL_IP=$(detect_local_ip)
TS_IP=$(tailscale ip -4 2>/dev/null || true)
TS_DNS=$(tailscale status --json 2>/dev/null | jq -r '.Self.DNSName // empty' | sed 's/\.$//' || true)

IDX=0
for dom in localhost "$HOSTNAME_NAME" "${HOSTNAME_NAME}.local" "$LOCAL_IP" "$TS_IP" "$TS_DNS"; do
    if [ -n "$dom" ]; then
        sudo -u www-data php "${NC_DIR}/occ" config:system:set trusted_domains "$IDX" --value="$dom" >/dev/null
        IDX=$((IDX + 1))
    fi
done

sudo -u www-data php "${NC_DIR}/occ" config:system:set memcache.local --value='\OC\Memcache\Redis' >/dev/null
sudo -u www-data php "${NC_DIR}/occ" config:system:set memcache.locking --value='\OC\Memcache\Redis' >/dev/null
sudo -u www-data php "${NC_DIR}/occ" config:system:set redis host --value='localhost' >/dev/null
sudo -u www-data php "${NC_DIR}/occ" config:system:set redis port --value=6379 --type=integer >/dev/null
sudo -u www-data php "${NC_DIR}/occ" config:system:set maintenance_window_start --value=1 --type=integer >/dev/null
sudo -u www-data php "${NC_DIR}/occ" config:system:set default_phone_region --value="${DEFAULT_PHONE_REGION}" >/dev/null
sudo -u www-data php "${NC_DIR}/occ" background:cron >/dev/null

# Optional Tailscale Serve proxy trust settings
if [ "${ENABLE_TAILSCALE_SERVE:-false}" = "true" ] && [ -n "$TS_DNS" ]; then
    sudo -u www-data php "${NC_DIR}/occ" config:system:set trusted_proxies 0 --value="127.0.0.1" >/dev/null
    sudo -u www-data php "${NC_DIR}/occ" config:system:set trusted_proxies 1 --value="::1" >/dev/null
    sudo -u www-data php "${NC_DIR}/occ" config:system:set overwritehost --value="$TS_DNS" >/dev/null
    sudo -u www-data php "${NC_DIR}/occ" config:system:set overwriteprotocol --value="https" >/dev/null
    sudo -u www-data php "${NC_DIR}/occ" config:system:set overwritecondaddr --value='^127\.0\.0\.1$' >/dev/null
    sudo -u www-data php "${NC_DIR}/occ" config:system:set overwrite.cli.url --value="https://${TS_DNS}" >/dev/null
fi

# System cron job for Nextcloud every 5 minutes (idempotent)
CRON_LINE="*/5 * * * * php ${NC_DIR}/cron.php"
EXISTING_CRON=$(crontab -u www-data -l 2>/dev/null || true)
if ! echo "$EXISTING_CRON" | grep -Fq "${NC_DIR}/cron.php"; then
    (echo "$EXISTING_CRON"; echo "$CRON_LINE") | sed '/^$/d' | crontab -u www-data -
    log_ok "Added 5-minute Nextcloud cron job for www-data."
fi

systemctl enable apache2
systemctl restart apache2
log_ok "Nextcloud stack active."
