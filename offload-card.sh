#!/bin/bash
# Called by systemd when a card partition appears (e.g. sda1).
# Mounts it, runs offload.py, unmounts, and drives the status LED.
#   LED slow blink = copying (don't pull the card)
#   LED solid on   = done, card cleared and unmounted, safe to remove
#   LED fast blink = error, card NOT cleared (see /var/log/offload.log)
set -u
DEV="/dev/$1"
CARD=/media/card
DEST=/srv/photos            # NVMe SSD mount point
LED_PIN=17                  # GPIO17 (physical pin 11) -> resistor -> LED -> GND
KEEP=""                     # set to "--keep" to never clear the card
LOG=/var/log/offload.log

led() { pinctrl set $LED_PIN op "$1" 2>/dev/null; }
blink() {  # $1 = half-period in seconds; runs until killed
  while true; do led dh; sleep "$1"; led dl; sleep "$1"; done
}
stop_blink() { [ -n "${BLINK_PID:-}" ] && kill "$BLINK_PID" 2>/dev/null; pkill -f "offload-blink" 2>/dev/null; }

pkill -f "offload-blink" 2>/dev/null   # clear any old error blink
( exec -a offload-blink bash -c "$(declare -f led blink); LED_PIN=$LED_PIN; blink 0.5" ) &
BLINK_PID=$!

{
  echo "=== $(date) card $DEV ==="
  mountpoint -q "$DEST" || { echo "SSD not mounted at $DEST"; exit 10; }
  mkdir -p "$CARD"
  # Nikon formats CFexpress cards as exFAT; mount with sync off for speed.
  mount -o rw,noatime "$DEV" "$CARD" || { echo "mount failed"; exit 11; }
  python3 /opt/offloader/offload.py --card "$CARD" --dest "$DEST" $KEEP
  RC=$?
  sync
  umount "$CARD" || RC=12
  exit $RC
} >>"$LOG" 2>&1
RC=$?

stop_blink
if [ "$RC" -eq 0 ]; then
  led dh                      # solid: safe to remove
else
  ( exec -a offload-blink bash -c "$(declare -f led blink); LED_PIN=$LED_PIN; blink 0.1" ) &
  disown
fi
exit $RC
