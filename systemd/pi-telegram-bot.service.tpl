[Unit]
Description=2-Way Telegram Control Bot for Raspberry Pi
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=__PI_USER__
Group=__PI_USER__
ExecStart=/usr/bin/python3 /usr/local/bin/pi-telegram-bot.py
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
