# Raspberry Pi 4 NAS & Personal Cloud Setup

One-command, idempotent installer for a complete Raspberry Pi 4 NAS server (tested on **Debian 13 / Raspberry Pi OS 64-bit**):

* **External `ext4` HDD auto-mount** (`/etc/fstab` with `nofail` and 30s USB spin-up timeout)
* **Samba (SMB)** Windows/macOS/Linux network share (vetoes internal Nextcloud & DB folders)
* **Nextcloud + Apache + MariaDB + Redis + 5-min Cron** (MariaDB datadir stored on the HDD to reduce microSD wear)
* **FileBrowser** lightweight web UI on port `8080` for fast mobile/browser upload & download
* **Tailscale** encrypted remote access (optional Tailscale Serve HTTPS)
* **Telegram suite** sharing a single `/etc/pi-telegram.env`:
  * Boot status report with Wi-Fi SSID, Local/Tailscale IPs, and **clickable links**
  * Hourly alert-only health monitor (services, mount, HTTP, disk ≥ 90%, temp ≥ 75 °C)
  * 2-way control bot (`/status`, `/wifi`, `/connect`, `/mount`, `/restart`, `/hotspot`, `/reboot`, `/cmd`)
* **Optional offline Wi-Fi hotspot (`SaiDrive`)** with automatic boot failover when no saved Wi-Fi/Ethernet is found

---

## Architecture

```text
                    Client Devices (Phone / Laptop / PC)
                                    |
        +---------------------------+---------------------------+
        | (Local Wi-Fi / Tailscale) | (Optional Offline AP)     |
        v                           v                           v
+---------------+          +----------------+          +----------------+
| Samba (SMB)   |          | Nextcloud (80) |          | FileBrowser    |
| \\IP\Share    |          | Apache+MariaDB |          | (8080) Web UI  |
+-------+-------+          | +Redis+Cron    |          +-------+--------+
        |                  +--------+-------+                  |
        +---------------------------+--------------------------+
                                    |
                       +------------v------------+
                       | /mnt/sai_personal (ext4)|
                       | External USB 3.0 Drive  |
                       | • Shared files          |
                       | • nextcloud_data/       |
                       | • .pi-system/mysql/     |
                       +-------------------------+
```

---

## Prerequisites (Only Manual Steps)

Before running `setup.sh`, the only things that cannot be automated are:

1. **Flash Raspberry Pi OS (64-bit)** using Raspberry Pi Imager (set username, password, Wi-Fi, timezone, and enable **SSH**).
2. **Plug in your external USB 3.0 drive** (blue port on Pi 4) and use an official 5.1V/3A power supply.
3. **Create a Telegram bot** (optional, via `@BotFather`) if you want boot reports, health alerts, and 2-way bot control.
4. **Tailscale sign-in** happens once via a browser link during `setup.sh` (or pass `TAILSCALE_AUTHKEY` in `.env` to make it 100% unattended). If you set `ENABLE_TAILSCALE_SERVE="true"`, enable MagicDNS + HTTPS Certificates in the Tailscale admin console first.

Everything else (packages, drive mount, Samba, MariaDB-on-HDD, Redis, Nextcloud, cron, FileBrowser, Telegram services, Wi-Fi tuning, and optional offline hotspot) is handled automatically by `setup.sh`.

---

## Quick Start (One-Command Setup)

On a fresh **Raspberry Pi OS (64-bit)** install (with SSH enabled and your external drive plugged into a **blue USB 3.0** port):

```bash
git clone https://github.com/<YOUR_USERNAME>/rpi-nas-cloud.git
cd rpi-nas-cloud
cp .env.example .env
nano .env              # Fill in DRIVE_UUID, passwords, Telegram token/chat ID
chmod +x setup.sh
sudo ./setup.sh
```

> Never commit `.env` to Git! It is already excluded in `.gitignore`.

### Setup Modes (Run with No Flags for Interactive Menu)

Just run `sudo ./setup.sh` and choose one of 3 clear modes — zero duplication, one repo for every Pi:

1. **Full NAS + Cloud** — Base + Wi-Fi tuning + Tailscale + Telegram + Drive + Samba + FileBrowser + Nextcloud
2. **Lightweight NAS** — same, without Nextcloud (`--skip-nextcloud`)
3. **Base Pi Only** — Base + Wi-Fi tuning + Tailscale + Telegram boot/health/2-way bot, **no HDD/NAS** (`--base-only`)

### Useful Flags (for Scripting)

```bash
# Base Pi only (Tailscale, Wi-Fi priority/power-save, Telegram bot — no NAS)
sudo ./setup.sh --base-only

# Lightweight NAS (Drive + Samba + FileBrowser + Tailscale + Telegram, no Nextcloud)
sudo ./setup.sh --skip-nextcloud

# Add optional offline Wi-Fi hotspot & boot failover
sudo ./setup.sh --with-hotspot

# Format a BRAND-NEW/EMPTY drive as ext4 (DESTRUCTIVE — asks you to type YES)
sudo ./setup.sh --format-drive

# Unattended install (all required fields must be set in .env)
sudo ./setup.sh --non-interactive
```

### Preferred Wi-Fi / Personal Hotspot Priority

Set these in `.env` to make your Pi prefer your personal hotspot (or any primary Wi-Fi):

```env
PRIMARY_WIFI_SSID="sai"
PRIMARY_WIFI_PASSWORD=""       # Only needed if not already saved
PRIMARY_WIFI_PRIORITY="20"     # Higher than fallback networks
DISABLE_WIFI_POWERSAVE="true"
WIFI_AUTO_SWITCH="false"       # Set "true" to switch every 2 min if in range
```

> Note: When `WIFI_AUTO_SWITCH="true"`, the timer never disconnects wired Ethernet and won’t fight manual offline `SaiDrive` hotspot mode.

---

## Finding Required `.env` Values

* **Drive UUID:** run `lsblk -f` and copy the `UUID` of your `ext4` partition (e.g. `/dev/sda1`).
* **FileBrowser password:** must be **at least 12 characters**.
* **Telegram Bot Token:** create a bot via `@BotFather` on Telegram.
* **Telegram Chat ID:** message your bot, then open `https://api.telegram.org/bot<TOKEN>/getUpdates` and read `message.chat.id`.
* **Tailscale:** leave `TAILSCALE_AUTHKEY` empty to authenticate interactively via the printed URL during setup.

---

## Repository Structure

```text
rpi-nas-cloud/
├── .env.example                 # Configuration template (no secrets)
├── .gitattributes               # Enforces Unix LF line endings
├── .gitignore                   # Blocks .env, *.db, *.bak, *.log
├── setup.sh                     # Master installer orchestrator
├── uninstall.sh                 # Safe uninstaller (keeps personal drive data by default)
├── modules/
│   ├── lib.sh                   # Logging, template renderer, prompt helpers
│   ├── 01-base-system.sh        # Packages, timezone, hostname, Wi-Fi priority & power-save off
│   ├── 02-storage.sh            # Safe ext4 UUID mount in /etc/fstab
│   ├── 03-samba.sh              # Samba share configuration & smbpasswd
│   ├── 04-tailscale.sh          # Tailscale install & optional Tailscale Serve
│   ├── 05-nextcloud.sh          # Apache, PHP tuning, MariaDB (on HDD), Redis, Nextcloud, cron
│   ├── 06-filebrowser.sh        # FileBrowser install, DB init & systemd service
│   ├── 07-telegram.sh           # /etc/pi-telegram.env, boot report, health timer & 2-way bot
│   └── 08-hotspot.sh            # Optional offline AP profile & auto-failover service
├── scripts/
│   ├── pi_status_boot.sh        # Boot notification with clickable links (base-only aware)
│   ├── pi_health_check.sh       # Hourly alert-only monitor (base-only aware)
│   ├── pi_telegram_bot.py       # 2-way Telegram control bot (base-only aware)
│   ├── pi_auto_hotspot.sh       # Auto-starts AP if no Wi-Fi/Ethernet connects on boot
│   └── pi_wifi_prefer.sh        # Optional 2-min preferred Wi-Fi/hotspot auto-switch
├── templates/
│   ├── apache-nextcloud.conf.tpl
│   ├── mariadb-datadir.cnf.tpl
│   ├── mariadb-override.conf.tpl
│   ├── php-nextcloud.ini.tpl
│   └── samba-share.conf.tpl
└── systemd/
    ├── filebrowser.service.tpl
    ├── pi-auto-hotspot.service
    ├── pi-boot-report.service
    ├── pi-health.service
    ├── pi-health.timer
    ├── pi-telegram-bot.service.tpl
    ├── pi-wifi-prefer.service
    └── pi-wifi-prefer.timer
```

---

## Telegram Bot Commands

Once `07-telegram.sh` runs, open your bot in Telegram and use the `/` menu:

| Command | Action |
| :--- | :--- |
| `/status` | Live health, Wi-Fi SSID, Local/Tailscale IPs, storage, services & clickable links |
| `/wifi` | Scan nearby Wi-Fi networks |
| `/connect <SSID> <password>` | Connect to a Wi-Fi network |
| `/mount` | Remount the external hard drive |
| `/restart <service>` | Restart a service (e.g. `filebrowser`, `smbd`, `apache2`, `mariadb`) |
| `/hotspot on` / `/hotspot off` | Toggle offline hotspot *(requires `--with-hotspot`)* |
| `/reboot` | Reboot the Raspberry Pi |
| `/cmd <command>` | Run a shell command *(restricted to your `CHAT_ID`)* |
| `/help` | Show available commands |

---

## Client Access

* **FileBrowser (browser/mobile):** `http://<LOCAL_IP>:8080` or `http://<TAILSCALE_IP>:8080`
* **Nextcloud (browser/apps):** `http://<LOCAL_IP>/` or `http://<TAILSCALE_IP>/`
* **Windows File Explorer (SMB):** `\\<IP>\<SAMBA_SHARE_NAME>`
* **Offline Hotspot mode:** connect phone to `SaiDrive`, open `http://192.168.4.1:8080`

> Note: Always use `http://` (not `https://`) unless you enabled Tailscale Serve HTTPS.

---

## Important Notes & Troubleshooting

* **External drive on Windows:** `ext4` drives are not natively readable in Windows File Explorer. **Never click "Format"** if Windows prompts you. Access files over Samba/FileBrowser, use `wsl --mount` in Windows 10/11, or a reader like DiskInternals Linux Reader.
* **Safe unplugging:** run `sudo systemctl stop mariadb filebrowser apache2 smbd && sudo umount /mnt/sai_personal` (or `sudo shutdown -h now`) before unplugging the USB drive.
* **Slow transfer speeds:** avoid routing transfers across a phone hotspot and a separate router. Keep both Pi and client on the **same 5 GHz Wi-Fi or Ethernet**, and keep Wi-Fi power saving disabled (handled automatically by `01-base-system.sh`).
* **apt IPv6 errors:** if `apt` fails on IPv6-only routes, run `sudo apt-get -o Acquire::ForceIPv4=true update` before `./setup.sh`.
* **Drive didn't mount on boot:** run `sudo systemctl start mnt-sai_personal.mount && sudo systemctl restart mariadb filebrowser`.
* **Security:** `/etc/pi-telegram.env` is stored with mode `0640 root:<PI_USER>` and `/usr/local/bin/pi_telegram_bot.py` with `0700`. The bot strictly ignores every Telegram chat other than `CHAT_ID`. On a fresh Pi, `07-telegram.sh` grants scoped passwordless `sudo` only for `nmcli`, `systemctl start/restart`, and `reboot` (so arbitrary `sudo` commands via `/cmd` are blocked unless you grant broader `sudo` yourself).

---

## Re-Running Safely (Idempotency)

You can re-run `sudo ./setup.sh` anytime to apply changes or add optional modules (like `--with-hotspot`). Existing Nextcloud installs, FileBrowser databases, Samba users, and `/etc/fstab` entries are preserved automatically.

---

## Uninstall / Cleanup

Run the interactive uninstaller — no flags to remember:

```bash
sudo ./uninstall.sh
```

It displays a menu with 5 cleanup levels (always keeping your personal files on the drive, saved Wi-Fi profiles, and Tailscale intact so you don't lose SSH), asks for confirmation, removes the selected components, and runs an **automatic post-cleanup verification check** at the end:

1. **Remove NAS & local servers only (keep Base Pi)** — removes FileBrowser, Nextcloud web files, Samba share & offline hotspot; **keeps Wi-Fi settings, Tailscale, and Telegram** (auto-sets `NAS_ENABLED="false"` so Telegram switches to clean Base Pi reports).
2. **Standard cleanup** — also removes Telegram & Wi-Fi tweaks (keeps saved Wi-Fi profiles, drive files, `/etc/fstab`, and apt packages).
3. **Standard + remove `/etc/fstab` & unmount drive** (keeps saved Wi-Fi profiles, drive files, and apt packages).
4. **Standard + remove `/etc/fstab` + purge server packages** (Samba, Apache, MariaDB, Redis, PHP).
5. **Full cleanup (except personal files)** — same as 4, plus deletes `nextcloud_data` and `.pi-system` (requires typing `DELETE DATA`).

To remove Tailscale as well (after finishing over local SSH):

```bash
sudo tailscale logout && sudo apt purge -y tailscale
```
