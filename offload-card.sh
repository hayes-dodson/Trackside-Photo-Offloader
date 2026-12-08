#!/bin/bash
# Called by systemd when a card partition appears (e.g. sda1).
# Mounts it, runs offload.py, unmounts, and drives the status LED.
#   LED slow blink = copying (don't pull the card)
#   LED solid on   = done, card cleared and unmounted, safe to remove
#   LED fast blink = error, card NOT cleared (see /var/log/offload.log)
set -u
DEV="/dev/$1"
CARD=/media/card
LOG=/var/log/offload.log

# Defaults. Override any of these in /etc/offloader.conf (written by install.sh).
DEST=/srv/photos            # where photos are saved
REQUIRE_SSD=yes             # yes: refuse to run unless DEST is a mounted drive
                            # no:  save to a plain folder (e.g. on the microSD)
RESERVE_GB=1                # space to always leave free on the destination
LED_PIN=17                  # GPIO17 (physical pin 11) -> resistor -> LED -> GND
KEEP=""                     # set to "--keep" to never clear the card
[ -f /etc/offloader.conf ] && . /etc/offloader.conf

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
  if [ "$REQUIRE_SSD" = "yes" ]; then
    mountpoint -q "$DEST" || { echo "SSD not mounted at $DEST"; exit 10; }
  else
    mkdir -p "$DEST"
  fi
  mkdir -p "$CARD"
  # Nikon formats CFexpress cards as exFAT; mount with sync off for speed.
  mount -o rw,noatime "$DEV" "$CARD" || { echo "mount failed"; exit 11; }
  python3 /opt/offloader/offload.py --card "$CARD" --dest "$DEST" --reserve-gb "$RESERVE_GB" $KEEP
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
