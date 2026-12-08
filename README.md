# Trackside-Photo-Offloader

A small, battery-powered box that backs up a camera's CFexpress Type B card with no computer or phone. Built around a Raspberry Pi 5 and an NVMe SSD, designed for a Nikon Z6 but it should work with any camera that writes to a `DCIM` folder.

Plug the card (in a USB reader) into the box and it:

1. Copies everything in the card's `DCIM` folder to the SSD, sorted into one folder per shooting day, for example `photos/2026-12-07/DSC_0002.NEF`.
2. Checks every copy with a SHA-256 checksum, re-reading it from the SSD.
3. Only if **every** file checks out, deletes the photos from the card. If anything fails, nothing is deleted.
4. Shows its status on a single LED:

| LED | Meaning |
|---|---|
| Slow blink | Copying. Leave the card in. |
| Solid | Done. Card cleared and unmounted, safe to remove. |
| Fast blink | Error. Card was **not** cleared. See `/var/log/offload.log`. |
| Off | Idle, or card removed. |

> **Status:** the software has been tested against a simulated card. The full hardware build has not been tested yet. See [Testing](#testing).

## Contents

- [Parts list](#parts-list)
- [Expected speed](#expected-speed)
- [Power on the go](#power-on-the-go)
- [Wiring the LED](#wiring-the-led)
- [Test without an SSD](#test-without-an-ssd)
- [Software setup](#software-setup)
- [How photos are sorted](#how-photos-are-sorted)
- [Safety notes](#safety-notes)
- [Getting photos off the box](#getting-photos-off-the-box)
- [Testing](#testing)
- [Possible upgrades](#possible-upgrades)

## Repository layout

| File | Purpose |
|---|---|
| [`offload.py`](offload.py) | Copies, verifies, sorts by date and clears the card. |
| [`offload-card.sh`](offload-card.sh) | Mounts the card, runs `offload.py`, unmounts, drives the LED. |
| [`99-cfexpress-offload.rules`](99-cfexpress-offload.rules) | udev rule that starts an offload when a USB card appears. |
| [`offload@.service`](offload@.service) | systemd job started by the udev rule. |
| [`install.sh`](install.sh) | One-time installer, run on the Pi. |

## Parts list

Prices are rough US estimates from December 2026.

| Part | Suggested pick | Approx. price |
|---|---|---|
| Computer | Raspberry Pi 5, 4 GB | $60–85 |
| SSD adapter | [Raspberry Pi M.2 HAT+](https://www.raspberrypi.com/products/m2-hat-plus/) (fits 2230/2242 SSDs) | $12 |
| SSD | 2230 or 2242 NVMe, 1–2 TB | $80–160 |
| Cooling | Raspberry Pi Active Cooler | $5 |
| Card reader | USB 3.2 Gen 2 (10 Gbps) CFexpress Type B reader, e.g. [Sabrent CR-CFER](https://sabrent.com/products/cr-cfer), Nextorage NX-SB1SE, Lexar, StarTech | $30–60 |
| Boot card | 32 GB microSD | $8 |
| Power | USB-C PD power bank, 20,000 mAh+, at least 5 V / 3 A (5 V / 5 A ideal) | $30–60 |
| Status light | 5 mm LED, 330 Ω resistor, 2 jumper wires | $3 |
| Case | Pi 5 case with room for the M.2 HAT+, or 3D-printed | $10–25 |

**Total: roughly $240–420**, mostly depending on SSD size.

**Why a USB reader?** CFexpress Type B is an NVMe drive internally, but the Pi 5 has only one PCIe lane, and the SSD uses it. A 10 Gbps USB reader on one of the Pi's blue USB 3 ports is the simplest reliable option, and Linux sees it as an ordinary drive.

## Expected speed

These are estimates, not measurements. The Pi 5's USB 3 ports and its PCIe lane each top out around 350–450 MB/s, and every file is read twice (once to copy, once to verify). Expect about 150–250 MB/s overall:

| Card contents | Approx. time |
|---|---|
| 64 GB | 5–8 min |
| 256 GB | 20–30 min |

## Power on the go

Unless its power supply reports 5 A, the Pi 5 limits all USB devices together to 600 mA, and a CFexpress card can draw more than that while copying. Fix it in one of two ways:

- Use a power bank that supplies 5 V / 5 A (few do), **or**
- Add this line to `/boot/firmware/config.txt`:

  ```ini
  usb_max_current_enable=1
  ```

  This lifts the limit when you're on a 3 A power bank. It usually works fine, but test it with your own reader and card before relying on it.

While copying, the Pi draws about 5–8 W, so a 20,000 mAh bank should last a long day of offloads. It boots about 30 seconds after you connect power.

## Wiring the LED

```
GPIO17 (physical pin 11) ──[330 Ω]──▶|── GND (physical pin 9)
                                   LED
                          (long leg toward the resistor)
```

To use a different pin, set `LED_PIN` in `/etc/offloader.conf` and the pin number in `99-cfexpress-offload.rules`.

## Test without an SSD

You can try the whole idea before buying the SSD and M.2 HAT+. In this mode, photos are saved to a folder on the Pi's microSD card instead.

**What you need:** a Raspberry Pi 5, a USB CFexpress reader, a power supply, and a **64 GB or larger microSD card** (an A2-rated card is faster). The LED is optional.

**Setup:** follow [Software setup](#software-setup) but skip steps 2–4 (the SSD steps), then install with:

```bash
sudo ./install.sh --no-ssd
```

This writes `/etc/offloader.conf` with test-friendly settings:

```bash
DEST=/srv/photos   # a plain folder on the microSD card
REQUIRE_SSD=no     # don't require a mounted drive
RESERVE_GB=4       # always leave 4 GB free so the OS keeps working
KEEP="--keep"      # copy-only: the camera card is never cleared
```

**What's different from the SSD version:**

- **Speed.** The microSD card is the bottleneck. Expect roughly 30–60 MB/s (my estimate), so test with a card holding a few GB, not a full 128 GB card.
- **Space.** If the photos won't fit with 4 GB to spare, the box refuses to start and shows the error blink. Nothing is copied or deleted.
- **Copy-only by default.** Once you trust it, set `KEEP=""` in `/etc/offloader.conf` to test clearing the card too.
- Pull the photos off with `scp` as described in [Getting photos off the box](#getting-photos-off-the-box).

**Switching to the SSD later:** fit the SSD, do steps 2–4 of Software setup, then run `sudo ./install.sh` without the flag. It rewrites `/etc/offloader.conf` for SSD mode, where it refuses to run if the SSD isn't mounted, so photos can't end up on the microSD by mistake. Move any test photos off `/srv/photos` before mounting the SSD there.

## Software setup

1. **Flash the OS.** Use Raspberry Pi Imager to write **Raspberry Pi OS Lite (64-bit)** to the microSD card. In the Imager settings, enable SSH and Wi‑Fi and set the hostname to `offloader`.
2. **Fit the SSD** on the M.2 HAT+, boot the Pi, and SSH in.
3. **Format the SSD** as ext4. This erases the SSD.

   ```bash
   sudo mkfs.ext4 -L photos /dev/nvme0n1
   ```

4. **Mount it at boot.** Add this line to `/etc/fstab`:

   ```
   LABEL=photos  /srv/photos  ext4  defaults,noatime,nofail  0 2
   ```

5. **Install the offloader:**

   ```bash
   git clone <this repo> cfexpress-offloader
   cd cfexpress-offloader
   sudo ./install.sh
   ```

   The installer adds `exiftool` (to read true capture dates) and `exfatprogs`, copies the scripts to `/opt/offloader`, and installs the udev rule and systemd service.

6. **Reboot**, plug in a card with a few test shots, and watch the LED. Follow the log with:

   ```bash
   tail -f /var/log/offload.log
   ```

### Settings

All settings live in `/etc/offloader.conf`:

| Setting | Default (SSD mode) | Meaning |
|---|---|---|
| `DEST` | `/srv/photos` | Where photos are saved. |
| `REQUIRE_SSD` | `yes` | Refuse to run unless `DEST` is a mounted drive. |
| `RESERVE_GB` | `1` | Space always left free on the destination. |
| `KEEP` | `""` | Set to `"--keep"` for copy-only mode (the card is never cleared). |
| `LED_PIN` | `17` | GPIO pin for the status LED. |

**Use copy-only mode for your first few outings** until you trust the box.

### Running by hand

```bash
sudo python3 /opt/offloader/offload.py --card /media/card --dest /srv/photos --keep
```

## How photos are sorted

```
/srv/photos/
├── 2026-12-06/
│   ├── DSC_0001.NEF
│   ├── DSC_0001.JPG
│   ├── DSC_0001_2.NEF          ← same name, different photo (file numbers rolled over)
│   └── _offload-20261208-041921.sha256
└── 2026-12-07/
    ├── DSC_0002.NEF
    ├── DSC_0003.MOV
    └── _offload-20261208-041921.sha256
```

- Each file's date comes from its EXIF capture time, or from the file's timestamp if it has no EXIF date. **Set your camera's clock correctly.**
- Folders are named for the day each photo was taken, not the day you offloaded it.
- Each offload writes a `_offload-<time>.sha256` file into every day folder it touches. Use it to re-check the copies at any time:

  ```bash
  cd /srv/photos
  for m in */_offload-*.sha256; do awk '{print $1"  "$2}' "$m"; done | sha256sum -c
  ```

- Nothing on the SSD is ever overwritten. If a different file with the same name already exists, the new one gets a `_2`, `_3`, and so on suffix.
- Plugging in the same card twice is harmless. Files already saved are recognized by checksum and skipped.

## Safety notes

- **The SSD becomes your only copy.** Once the card is cleared, the photos exist only on the box. Back up the SSD when you get home.
- **Pull the card only when the LED is solid.** Pulling it while the LED blinks won't lose photos, because nothing is deleted until the very end, but that offload won't finish.
- **Format the card in the camera now and then.** The box deletes files rather than formatting, and Nikon recommends formatting cards in the camera from time to time.
- Only the `DCIM` folder is touched. Other folders on the card are left alone.
- The box won't start an offload unless the SSD has room for the whole card plus 1 GB.

## Getting photos off the box

- **Over Wi‑Fi:**

  ```bash
  scp -r pi@offloader.local:/srv/photos ./
  ```

  You can also set up a Samba share so the box shows up as a network drive.

- **Direct:** shut the Pi down, move the SSD into a USB NVMe enclosure, and plug that into your computer. Windows and macOS need extra software to read ext4.

## Testing

Tested against a simulated card holding NEF, JPG and MOV files from two different days:

- [x] Files land in the correct date folders, and every checksum matches.
- [x] Copy-only mode leaves the card untouched.
- [x] A re-run skips files already saved, then clears the card.
- [x] An existing different file with the same name is kept, and the new file is saved with a `_2` suffix.
- [x] A forced verification failure stops the run with an error and leaves the photo on the card.
- [x] An empty card, and a card with no `DCIM` folder, both exit cleanly.

Not yet tested:

- [x] Real hardware: Pi 5, reader, LED, and the udev trigger.
- [x] Reading capture dates with `exiftool` on real Nikon files.
- [x] Real-world copy speed and power-bank behavior.

## Possible upgrades

- Small OLED screen showing progress, file count and free space.
- Second drive, so the box makes two copies before it clears the card.
- Wi‑Fi hotspot for previewing photos on a phone in the field.
- Custom PCB around the Raspberry Pi Compute Module 5 with a built-in battery. See [docs/cm5-carrier-design.md](docs/cm5-carrier-design.md).

## Off-the-shelf alternative

If you'd rather buy than build, standalone backup devices with CFexpress Type B slots exist, such as the [NextoDI NPS-10](https://www.cined.com/nextodi-nps-10-portable-standalone-backup-device/) with its CFexpress module.
