#!/bin/bash
# Run once on the Raspberry Pi as root, from this folder:  sudo ./install.sh
set -e
apt-get update
apt-get install -y libimage-exiftool-perl exfatprogs
install -d /opt/offloader /srv/photos /media/card
install -m 755 offload.py offload-card.sh /opt/offloader/
install -m 644 offload@.service /etc/systemd/system/
install -m 644 99-cfexpress-offload.rules /etc/udev/rules.d/
systemctl daemon-reload
udevadm control --reload
echo
echo "Installed. Make sure the NVMe SSD is mounted at /srv/photos via /etc/fstab, e.g.:"
echo "  UUID=<ssd-uuid>  /srv/photos  ext4  defaults,noatime,nofail  0 2"
echo "Find the UUID with: lsblk -f"
