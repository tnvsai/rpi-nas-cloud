#!/usr/bin/env python3
"""2-way Telegram control bot for Raspberry Pi NAS.

Reads configuration from /etc/pi-telegram.env (mode 0640, owned by root:<pi_user>).
"""
import html
import json
import os
import subprocess
import time
import urllib.parse
import urllib.request

ENV_FILE = "/etc/pi-telegram.env"


def load_env(path):
    cfg = {}
    with open(path, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            cfg[k.strip()] = v.strip().strip('"').strip("'")
    return cfg


CFG = load_env(ENV_FILE)
BOT_TOKEN = CFG.get("BOT_TOKEN", "")
AUTHORIZED_CHAT_ID = int(CFG.get("CHAT_ID", "0"))
NAS_ENABLED = CFG.get("NAS_ENABLED", "true").lower() == "true"
MOUNT_POINT = CFG.get("MOUNT_POINT", "/mnt/sai_personal")
FILEBROWSER_PORT = CFG.get("FILEBROWSER_PORT", "8080")
SAMBA_SHARE_NAME = CFG.get("SAMBA_SHARE_NAME", "Sai Personal")
HOTSPOT_SSID = CFG.get("HOTSPOT_SSID", "SaiDrive")
HOTSPOT_IP = CFG.get("HOTSPOT_IP", "192.168.4.1")
PRIMARY_WIFI_SSID = CFG.get("PRIMARY_WIFI_SSID", "")

if not BOT_TOKEN or not AUTHORIZED_CHAT_ID:
    raise SystemExit(f"BOT_TOKEN or CHAT_ID missing in {ENV_FILE}")

API_BASE = f"https://api.telegram.org/bot{BOT_TOKEN}/"


def send_message(text, parse_mode="HTML"):
    url = API_BASE + "sendMessage"
    data = urllib.parse.urlencode({
        "chat_id": AUTHORIZED_CHAT_ID,
        "text": text,
        "parse_mode": parse_mode,
        "disable_web_page_preview": "true",
    }).encode("utf-8")
    try:
        req = urllib.request.Request(url, data=data)
        with urllib.request.urlopen(req, timeout=15) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except Exception as e:
        print(f"Error sending message: {e}", flush=True)
        return None


def run_cmd(cmd, timeout=30):
    try:
        res = subprocess.run(
            cmd,
            shell=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=timeout,
        )
        return (res.stdout + res.stderr).strip()
    except subprocess.TimeoutExpired:
        return f"Error: Command timed out after {timeout} seconds"
    except Exception as e:
        return f"Error executing command: {e}"


def get_local_ip():
    ip = run_cmd("ip -4 -o addr show dev eth0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1")
    if not ip:
        ip = run_cmd("ip -4 -o addr show dev wlan0 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1")
    if not ip:
        ip = run_cmd("hostname -I | awk '{print $1}'")
    return ip or "Unavailable"


def get_power_status():
    raw = run_cmd("vcgencmd get_throttled 2>/dev/null")
    if "=" not in raw:
        return "N/A"
    hex_val = raw.split("=", 1)[1].strip()
    try:
        val = int(hex_val, 16)
    except ValueError:
        return html.escape(raw)
    flags = []
    if val & 0x1:
        flags.append("Under-voltage NOW")
    if val & 0x4:
        flags.append("Throttled NOW")
    if val & 0x10000:
        flags.append("Under-voltage since boot")
    if val & 0x40000:
        flags.append("Throttled since boot")
    if not flags:
        return "✅ OK"
    return f"⚠️ {', '.join(flags)} ({hex_val})"


def get_system_status():
    hostname = html.escape(run_cmd("hostname"))
    wifi_ssid = run_cmd("nmcli -t -f active,ssid dev wifi 2>/dev/null | awk -F: '$1==\"yes\"{print $2; exit}'")
    wifi_ssid = html.escape(wifi_ssid) if wifi_ssid else "Ethernet / Unknown"
    local_ip = get_local_ip()
    tailscale_ip = run_cmd("tailscale ip -4 2>/dev/null").strip()
    tailscale_ok = bool(tailscale_ip) and tailscale_ip[0].isdigit()

    temp = html.escape(run_cmd("vcgencmd measure_temp 2>/dev/null || cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null"))
    power = html.escape(get_power_status())
    load = html.escape(run_cmd("cat /proc/loadavg | awk '{print $1 \", \" $2 \", \" $3}'"))
    mem = html.escape(run_cmd("free -h | awk 'NR==2 {print $3 \" / \" $2}'"))
    root_disk = html.escape(run_cmd("df -h / | awk 'NR==2 {print $5 \" (Used: \" $3 \" of \" $2 \")\"}'"))
    uptime = html.escape(run_cmd("uptime -p"))

    def svc_badge(name):
        st = run_cmd(f"systemctl is-active {name} 2>/dev/null")
        return "🟢 Active" if st == "active" else f"🔴 {html.escape(st or 'unknown')}"

    links_block = ""
    nas_block = ""
    if NAS_ENABLED:
        drive_mounted = "✅ Mounted" if os.path.ismount(MOUNT_POINT) else "❌ Not Mounted"
        drive_disk = html.escape(run_cmd(f"df -h '{MOUNT_POINT}' 2>/dev/null | awk 'NR==2 {{print $5 \" (Used: \" $3 \" of \" $2 \")\"}}'"))
        fb_code = run_cmd(f"curl -s -m 5 -o /dev/null -w '%{{http_code}}' http://localhost:{FILEBROWSER_PORT}/ 2>/dev/null")
        nc_installed = bool(run_cmd("systemctl list-unit-files apache2.service --no-legend 2>/dev/null | grep '^apache2.service'"))
        nc_code = run_cmd("curl -s -m 5 -o /dev/null -w '%{http_code}' http://localhost/ 2>/dev/null") if nc_installed else ""

        fb_badge = "🟢 Running" if fb_code in ("200", "302") else f"🔴 Down (HTTP {html.escape(fb_code)})"
        nc_badge = (
            ("🟢 Running" if nc_code in ("200", "302") else f"🔴 Down (HTTP {html.escape(nc_code)})")
            if nc_installed
            else "⚪ Not installed"
        )

        ts_serve_url = run_cmd("tailscale serve status 2>/dev/null | grep -oE 'https://[^ ]+' | head -n1").strip()

        links = []
        if local_ip != "Unavailable":
            links.append(f"• Local FileBrowser: http://{local_ip}:{FILEBROWSER_PORT}")
            if nc_installed:
                links.append(f"• Local Nextcloud: http://{local_ip}/")
        if ts_serve_url and nc_installed:
            links.append(f"• Nextcloud (HTTPS): {ts_serve_url}/")
        if tailscale_ok:
            links.append(f"• Tailscale FileBrowser: http://{tailscale_ip}:{FILEBROWSER_PORT}")
            if nc_installed:
                links.append(f"• Tailscale Nextcloud (HTTP): http://{tailscale_ip}/")
            links.append(f"• Windows SMB: <code>\\\\{tailscale_ip}\\{html.escape(SAMBA_SHARE_NAME)}</code>")

        links_text = "\n".join(links) if links else "• No network links available"
        links_block = f"\n\n🔗 <b>Quick Links:</b>\n{links_text}"
        nas_block = f"""

💾 <b>External Storage:</b>
• Path: <code>{html.escape(MOUNT_POINT)}</code>
• Status: {drive_mounted}
• Usage: <code>{drive_disk}</code>

⚙️ <b>Services:</b>
• FileBrowser: {fb_badge}
• Nextcloud: {nc_badge}
• Samba (SMB): {svc_badge('smbd')}
• MariaDB: {svc_badge('mariadb')}
• Redis: {svc_badge('redis-server')}
• Tailscale: {svc_badge('tailscaled')}"""
    else:
        nas_block = f"\n\n⚙️ <b>Services:</b>\n• Tailscale: {svc_badge('tailscaled')}"

    ts_display = html.escape(tailscale_ip) if tailscale_ok else "Not connected"

    return f"""🖥️ <b>{hostname} — Live Status</b>

📌 <b>Network:</b>
• Wi-Fi: <code>{wifi_ssid}</code>
• Local IP: <code>{html.escape(local_ip)}</code>
• Tailscale IP: <code>{ts_display}</code>{links_block}

📊 <b>System:</b>
• Temperature: <code>{temp}</code>
• Power: <code>{power}</code>
• CPU Load: <code>{load}</code>
• Memory (RAM): <code>{mem}</code>
• Root Disk: <code>{root_disk}</code>
• Uptime: <code>{uptime}</code>{nas_block}"""


def handle_command(text):
    parts = text.strip().split()
    if not parts:
        return None
    cmd = parts[0].split("@")[0].lower()

    if cmd in ("/start", "/help"):
        return f"""🤖 <b>Pi NAS Control Bot</b>

<b>Commands:</b>
/status — Live health, IPs, storage &amp; clickable links
/wifi — Scan available Wi-Fi networks
/connect &lt;SSID&gt; &lt;password&gt; — Connect to a Wi-Fi network
/hotspot on — Turn ON offline {html.escape(HOTSPOT_SSID)} hotspot
/hotspot off — Turn OFF hotspot &amp; reconnect to Wi-Fi
/mount — Remount external drive
/restart &lt;service&gt; — Restart a service (filebrowser, smbd, apache2, mariadb)
/reboot — Reboot the Pi
/cmd &lt;command&gt; — Run a shell command"""

    if cmd == "/status":
        return get_system_status()

    if cmd == "/wifi":
        run_cmd("sudo nmcli dev wifi rescan 2>/dev/null || true", timeout=15)
        out = run_cmd("sudo nmcli -t -f SSID,SIGNAL,SECURITY dev wifi list")
        if not out:
            return "⚠️ No Wi-Fi networks found."
        networks = []
        seen = set()
        for line in out.splitlines():
            p = line.split(":")
            if len(p) >= 2 and p[0] and p[0] not in seen:
                seen.add(p[0])
                sig = html.escape(p[1])
                sec = html.escape(p[2] if len(p) > 2 and p[2] else "Open")
                networks.append(f"📶 <b>{html.escape(p[0])}</b> ({sig}%) - {sec}")
        return "📡 <b>Available Wi-Fi Networks:</b>\n\n" + "\n".join(networks[:12]) if networks else "⚠️ No Wi-Fi networks found."

    if cmd == "/connect":
        if len(parts) < 3:
            return "⚠️ Usage: <code>/connect &lt;SSID&gt; &lt;password&gt;</code>"
        ssid = parts[1]
        password = parts[2]
        send_message(f"🔄 Connecting to <b>{html.escape(ssid)}</b>...")
        safe_ssid = ssid.replace('"', '\\"')
        safe_pw = password.replace('"', '\\"')
        res = run_cmd(f'sudo nmcli dev wifi connect "{safe_ssid}" password "{safe_pw}"', timeout=45)
        return f"Result:\n<pre>{html.escape(res)}</pre>"

    if cmd == "/hotspot":
        if len(parts) > 1 and parts[1].lower() == "on":
            exists = run_cmd(f"nmcli -t -f NAME connection show | grep -Fx '{HOTSPOT_SSID}'")
            if not exists:
                return f"⚠️ The <code>{html.escape(HOTSPOT_SSID)}</code> hotspot profile is not configured on the Pi yet. Run <code>./setup.sh --with-hotspot</code>."
            send_message(f"📡 Turning ON {html.escape(HOTSPOT_SSID)} hotspot ({HOTSPOT_IP})...")
            res = run_cmd(f"sudo nmcli connection up '{HOTSPOT_SSID}'")
            return f"Hotspot result:\n<pre>{html.escape(res)}</pre>\nFileBrowser: http://{HOTSPOT_IP}:{FILEBROWSER_PORT}"
        if len(parts) > 1 and parts[1].lower() == "off":
            target = f"sudo nmcli connection up '{PRIMARY_WIFI_SSID}'" if PRIMARY_WIFI_SSID else "sudo nmcli device connect wlan0"
            send_message("🔄 Turning OFF hotspot &amp; reconnecting to Wi-Fi...")
            res = run_cmd(f"sudo nmcli connection down '{HOTSPOT_SSID}' 2>/dev/null; {target}")
            return f"Switched back to Wi-Fi.\n<pre>{html.escape(res)}</pre>"
        return "Usage: <code>/hotspot on</code> or <code>/hotspot off</code>"

    if cmd == "/mount":
        mount_unit = run_cmd(f"systemd-escape -p --suffix=mount '{MOUNT_POINT}'")
        res = run_cmd(f"sudo systemctl start '{mount_unit}' && df -h '{MOUNT_POINT}'")
        return f"💾 <b>Mount Result:</b>\n<pre>{html.escape(res)}</pre>"

    if cmd == "/restart":
        if len(parts) < 2:
            return "⚠️ Usage: <code>/restart &lt;service&gt;</code> (e.g. filebrowser, smbd, apache2)"
        svc = parts[1]
        if not all(c.isalnum() or c in "-_." for c in svc):
            return "⚠️ Invalid service name."
        run_cmd(f"sudo systemctl restart {svc}")
        status = run_cmd(f"systemctl is-active {svc}")
        return f"Service <b>{html.escape(svc)}</b> restarted. Status: <code>{html.escape(status)}</code>"

    if cmd == "/reboot":
        send_message("🔄 Rebooting Raspberry Pi now...")
        run_cmd("sudo reboot")
        return None

    if cmd == "/cmd":
        if len(parts) < 2:
            return "⚠️ Usage: <code>/cmd &lt;shell command&gt;</code>"
        shell_cmd = text.split(None, 1)[1].strip()
        res = run_cmd(shell_cmd)
        if len(res) > 3500:
            res = res[:3500] + "\n...[truncated]"
        return f"Output:\n<pre>{html.escape(res or '(no output)')}</pre>"

    return "❓ Unknown command. Type /help for available commands."


def get_initial_offset():
    try:
        url = f"{API_BASE}getUpdates?offset=-1&timeout=5"
        with urllib.request.urlopen(url, timeout=10) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        if data.get("ok") and data.get("result"):
            return data["result"][-1]["update_id"] + 1
    except Exception as e:
        print(f"Initial offset check failed: {e}", flush=True)
    return 0


def register_bot_commands():
    commands = [
        {"command": "status", "description": "Live status, IPs, storage & links"},
        {"command": "wifi", "description": "Scan nearby Wi-Fi networks"},
        {"command": "mount", "description": "Remount external hard drive"},
        {"command": "restart", "description": "Restart a service"},
        {"command": "hotspot", "description": "Turn offline hotspot on/off"},
        {"command": "reboot", "description": "Reboot the Raspberry Pi"},
        {"command": "cmd", "description": "Run a shell command"},
        {"command": "help", "description": "Show available commands"},
    ]
    try:
        url = API_BASE + "setMyCommands"
        data = urllib.parse.urlencode({"commands": json.dumps(commands)}).encode("utf-8")
        req = urllib.request.Request(url, data=data)
        with urllib.request.urlopen(req, timeout=10) as resp:
            resp.read()
    except Exception as e:
        print(f"Failed to register commands: {e}", flush=True)


def main():
    print("Telegram bot service starting...", flush=True)
    register_bot_commands()
    offset = get_initial_offset()
    print(f"Listening for commands (offset={offset})...", flush=True)

    while True:
        try:
            url = f"{API_BASE}getUpdates?offset={offset}&timeout=30"
            req = urllib.request.Request(url)
            with urllib.request.urlopen(req, timeout=40) as resp:
                data = json.loads(resp.read().decode("utf-8"))

            if data.get("ok"):
                for update in data.get("result", []):
                    offset = update["update_id"] + 1
                    message = update.get("message")
                    if not message:
                        continue
                    chat_id = message.get("chat", {}).get("id")
                    text = message.get("text", "")

                    if chat_id != AUTHORIZED_CHAT_ID:
                        print(f"Ignored unauthorized message from chat {chat_id}", flush=True)
                        continue

                    if text.startswith("/"):
                        print(f"Handling command: {text.split()[0]}", flush=True)
                        reply = handle_command(text)
                        if reply:
                            send_message(reply)
        except Exception as e:
            print(f"Polling error: {e}", flush=True)
            time.sleep(5)


if __name__ == "__main__":
    main()
