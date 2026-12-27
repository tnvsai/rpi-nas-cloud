[Unit]
Description=FileBrowser Web File Manager
After=network.target __MOUNT_UNIT__
Wants=__MOUNT_UNIT__

[Service]
ExecStart=/usr/local/bin/filebrowser --database /etc/filebrowser/filebrowser.db
Restart=always
RestartSec=5
User=__PI_USER__
Group=__PI_USER__

[Install]
WantedBy=multi-user.target
