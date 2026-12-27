# >>> rpi-nas-cloud >>>
[__SAMBA_SHARE_NAME__]
   comment = Raspberry Pi NAS Drive
   path = __MOUNT_POINT__
   browseable = yes
   read only = no
   valid users = __PI_USER__
   create mask = 0775
   directory mask = 0775
   force user = __PI_USER__
   force group = __PI_USER__
   veto files = /lost+found/nextcloud_data/.pi-system/$RECYCLE.BIN/System Volume Information/.Trash-1000/
   delete veto files = no
   hide unreadable = yes
# <<< rpi-nas-cloud <<<
