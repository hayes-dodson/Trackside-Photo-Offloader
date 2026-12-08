#!/bin/bash
# Run once on the Raspberry Pi as root, from this folder:
#   sudo ./install.sh            # normal: photos go to the NVMe SSD at /srv/photos
#   sudo ./install.sh --no-ssd   # test:   photos go to the microSD card, no SSD needed
set -e
MODE=ssd
[ "${1:-}" = "--no-ssd" ] && MODE=sd

apt-get update
apt-get install -y libimage-exiftool-perl exfatprogs
install -d /opt/offloader /srv/photos /media/card
install -m 755 offload.py offload-card.sh /opt/offloader/
install -m 644 offload@.service /etc/systemd/system/
install -m 644 99-cfexpress-offload.rules /etc/udev/rules.d/

if [ "$MODE" = sd ]; then
  cat > /etc/offloader.conf <<'CONF'
# No-SSD test mode: photos are saved to /srv/photos on the microSD card.
DEST=/srv/photos
REQUIRE_SSD=no
RESERVE_GB=4      # keep room so the OS never runs out of space
KEEP="--keep"     # copy-only while testing; set to "" to clear the card
CONF
else
  cat > /etc/offloader.conf <<'CONF'
DEST=/srv/photos
REQUIRE_SSD=yes
RESERVE_GB=1
KEEP=""
CONF
fi

systemctl daemon-reload
udevadm control --reload
echo
if [ "$MODE" = sd ]; then
  echo "Installed in NO-SSD test mode. Photos go to /srv/photos on the microSD card."
  echo "Copy-only is ON (the card is never cleared). Edit /etc/offloader.conf to change."
  echo "Free space for photos: $(df -h --output=avail /srv/photos | tail -1)"
else
  echo "Installed. Make sure the NVMe SSD is mounted at /srv/photos via /etc/fstab, e.g.:"
  echo "  LABEL=photos  /srv/photos  ext4  defaults,noatime,nofail  0 2"
fi
