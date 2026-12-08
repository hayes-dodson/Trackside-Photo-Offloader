# Trackside-Photo-Offloader
Dec 8, 2026
What it does
Plug your Nikon Z6's CFexpress Type B card (in a USB reader) into the box. With no computer, phone or button press, it:
1.  Copies everything in the card's DCIM folder to the NVMe SSD, sorted into one folder per shooting day: photos/2026-12-07/DSC_0002.NEF.
2.  Checks every copy with a SHA-256 checksum, re-reading it from the SSD.
3.  Only if every single file checks out, deletes the photos from the card. If anything fails, nothing is deleted.
4.  Shows its status on one LED: slow blink means copying (leave it alone), solid means done and safe to pull the card, fast blink means error and the card was not cleared.
The software is written and tested against a simulated card (see Testing). The hardware below is a recommended build that has not been assembled yet.
Parts list
Prices are rough US estimates from December 2026; check before buying.
Part
Suggested pick
Approx. price
Computer
Raspberry Pi 5, 4 GB
$60–85
SSD adapter
Raspberry Pi M.2 HAT+ (fits 2230/2242 SSDs)
$12
SSD
2230 or 2242 NVMe, 1–2 TB
$80–160
Cooling
Raspberry Pi Active Cooler
$5
Card reader
USB 3.2 Gen 2 (10 Gbps) CFexpress Type B reader, e.g. Sabrent CR-CFER, Nextorage NX-SB1SE, Lexar, StarTech
$30–60
Boot card
32 GB microSD (or boot from the SSD later)
$8
Power
USB-C PD power bank, 20,000 mAh+, at least 5 V / 3 A (5 V / 5 A ideal)
$30–60
Status light
5 mm LED + 330 Ω resistor + 2 jumper wires
$3
Case
A Pi 5 case with room for the M.2 HAT+, or a 3D-printed one
$10–25
Total: roughly $240–420, mostly depending on SSD size.
Why a USB reader rather than wiring the card straight in: CFexpress Type B is an NVMe drive internally, but the Pi 5 has only one PCIe lane and it is used by the SSD. A 10 Gbps USB reader on the Pi's blue USB 3 port is the simplest reliable route, and Linux sees it as an ordinary drive.
Expected speed
My estimate, not measured: the Pi 5's USB 3 ports and its single PCIe lane each top out around 350–450 MB/s, and the box reads each file twice (copy, then verify). Expect roughly 150–250 MB/s end to end, so a full 64 GB card takes about 5–8 minutes and a 256 GB card about 20–30 minutes. Video files and NEFs are handled the same way.
Power on the go
The Pi 5 limits USB devices to 600 mA total unless its power supply reports 5 A, and a CFexpress card can draw more than that while copying. Two fixes:
• Use a power bank that supplies 5 V / 5 A (few do), or
• Add usb_max_current_enable=1 to /boot/firmware/config.txt. This lifts the limit on a 3 A power bank; it works well in practice but test it with your reader and card before relying on it.
The Pi draws about 5–8 W while copying, so a 20,000 mAh bank should cover a long day of offloads. It boots in about 30 seconds after power is connected.
Wiring the LED
GPIO17 (physical pin 11) → 330 Ω resistor → LED long leg; LED short leg → any GND pin (e.g. physical pin 9). To use a different pin, change LED_PIN in offload-card.sh and the pin number in the udev rule.
Software setup
1.  Flash Raspberry Pi OS Lite (64-bit) to the microSD with Raspberry Pi Imager. Enable SSH and Wi‑Fi in the Imager settings so you can log in from a laptop at home.
2.  Fit the M.2 HAT+ and SSD, boot, then format the SSD as ext4: sudo mkfs.ext4 -L photos /dev/nvme0n1 (this erases the SSD).
3.  Add it to /etc/fstab so it mounts at boot: LABEL=photos  /srv/photos  ext4  defaults,noatime,nofail  0 2
4.  Copy the offloader folder to the Pi and run sudo ./install.sh. It installs exiftool (for reading the true capture date), the udev rule, and the service.
5.  Reboot, plug in a card with a few test shots, and watch the LED. The log is at /var/log/offload.log.
Files in the offloader folder:
• offload.py: copies, verifies, sorts by date and clears the card.
• offload-card.sh: mounts the card, runs the copy, unmounts, drives the LED.
• 99-cfexpress-offload.rules: starts an offload whenever a USB card appears.
• offload@.service: the systemd job the rule starts.
• install.sh: one-time installer.
How the photos are sorted
The date comes from each photo's EXIF capture time (falling back to the file's timestamp), so set the Z6's clock correctly. Photos are grouped by capture day, not by the day you offloaded. Each day's folder also gets a small _offload-<time>.sha256 file listing every file and its checksum, so you can re-check the copies later with sha256sum -c.
When Nikon's file numbers roll over and a new DSC_0001.NEF arrives on a day that already has one, the new file is saved as DSC_0001_2.NEF. Nothing on the SSD is ever overwritten. Plugging the same card in twice is harmless: files already saved are recognized by checksum and skipped.
Safety notes
• The SSD becomes your only copy. Once the card is cleared, the box holds the only copy of those photos until you back it up. Copy the SSD to your computer or a second drive when you get home.
• Start in copy-only mode. Set KEEP="--keep" in offload-card.sh for your first few outings. The card is left untouched, so you can confirm the box works before trusting it to delete.
• Pull the card only on a solid light. Pulling during the blink is safe for the card's photos (nothing is deleted until the end), but that offload will not finish.
• Format in camera now and then. The box deletes files, which the camera is fine with, but Nikon recommends formatting cards in the camera periodically.
• Only the DCIM folder is touched; other folders on the card are left alone.
Getting photos off the box at home
Simplest first:
• Copy over Wi‑Fi from a laptop: scp -r pi@offloader.local:/srv/photos ./ or set up a Samba share so it appears as a network drive.
• Shut the Pi down, move the SSD into a $15 USB NVMe enclosure and plug it into your computer (ext4 needs extra software on Windows and macOS).
Testing done so far
Run against a simulated card with NEF, JPG and MOV files across two days:
• Files landed in the correct date folders and every checksum matched.
• Copy-only mode left the card untouched; the next run skipped already-saved files and then cleared the card.
• A same-named but different file already on the SSD was kept, and the new one saved as _2.
• A forced verification failure stopped the run with an error and left the photo on the card.
• An empty card and a card with no DCIM folder exit cleanly.
Not yet tested: real hardware (Pi, reader, LED, udev trigger), exiftool date reading, and real-world speed.
Possible upgrades
• A small OLED screen showing progress, file count and free space.
• A second SSD or USB drive to make two copies before clearing the card.
• A Wi‑Fi hotspot so you can preview photos on your phone in the field.
If you would rather buy one
Standalone backup boxes with CFexpress Type B slots exist, such as the NextoDI NPS-10 with its CFexpress module. They cost more and are less customizable, but need no building.
Sources
• Raspberry Pi M.2 HAT+
• Raspberry Pi launches $12 M.2 HAT+ (Tom's Hardware)
• Sabrent CR-CFER CFexpress Type B reader
• Nextorage NX-SB1SE reader
• StarTech USB-C CFexpress Type B reader
• NextoDI NPS-10 portable backup device (CineD)
