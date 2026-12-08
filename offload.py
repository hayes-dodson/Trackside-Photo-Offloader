#!/usr/bin/env python3
"""
CFexpress offloader: copy every file under the card's DCIM folder to
<dest>/YYYY-MM-DD/<original name>, verify each copy with SHA-256, and only
then delete the originals from the card.

Safety rules:
  * Nothing is deleted unless EVERY file on the card was copied and verified.
  * Verification re-reads the copy from the SSD (page cache dropped first).
  * A file already on the SSD with the same hash is treated as copied.
  * A different file with the same name gets a suffix (DSC_0001_2.NEF),
    so Nikon's file-number rollover never overwrites anything.
  * Only files under DCIM/ are touched; camera settings folders are left alone.

Usage:
  offload.py --card /media/card --dest /srv/photos [--keep] [--reserve-gb 1]

The status light is driven by offload-card.sh, which calls this script.
"""
import argparse
import datetime as dt
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time

CHUNK = 8 * 1024 * 1024


def log(msg):
    print(f"{dt.datetime.now():%Y-%m-%d %H:%M:%S} {msg}", flush=True)


# ---------------------------------------------------------------- capture date
def capture_dates(paths):
    """Return {path: date} using EXIF DateTimeOriginal when exiftool exists,
    falling back to the file's modified time (the camera sets it at capture)."""
    dates = {}
    if shutil.which("exiftool") and paths:
        try:
            out = subprocess.run(
                ["exiftool", "-j", "-q", "-fast2", "-DateTimeOriginal",
                 "-CreateDate", "-d", "%Y-%m-%d", "-@", "-"],
                input="\n".join(paths), capture_output=True, text=True,
                timeout=600,
            ).stdout
            for item in json.loads(out or "[]"):
                d = item.get("DateTimeOriginal") or item.get("CreateDate")
                if d and d[:4].isdigit() and not d.startswith("0000"):
                    dates[item["SourceFile"]] = d[:10]
        except Exception as e:
            log(f"exiftool failed, using file times: {e}")
    for p in paths:
        if p not in dates:
            dates[p] = dt.datetime.fromtimestamp(os.stat(p).st_mtime).strftime("%Y-%m-%d")
    return dates


# ---------------------------------------------------------------- hashing/copy
def sha256_file(path, drop_cache=False):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        if drop_cache and hasattr(os, "posix_fadvise"):
            os.posix_fadvise(f.fileno(), 0, 0, os.POSIX_FADV_DONTNEED)
        while chunk := f.read(CHUNK):
            h.update(chunk)
    return h.hexdigest()


def copy_hashing(src, dst):
    """Copy src to dst via a temp file, fsync, return SHA-256 of the source."""
    tmp = dst + ".partial"
    h = hashlib.sha256()
    with open(src, "rb") as fi, open(tmp, "wb") as fo:
        while chunk := fi.read(CHUNK):
            h.update(chunk)
            fo.write(chunk)
        fo.flush()
        os.fsync(fo.fileno())
    st = os.stat(src)
    os.utime(tmp, (st.st_atime, st.st_mtime))
    os.replace(tmp, dst)
    dfd = os.open(os.path.dirname(dst), os.O_RDONLY)
    try:
        os.fsync(dfd)
    finally:
        os.close(dfd)
    return h.hexdigest()


def pick_destination(day_dir, name, src_hash):
    """Return (path, already_there). Never returns an existing different file."""
    base, ext = os.path.splitext(name)
    n = 1
    while True:
        cand = os.path.join(day_dir, name if n == 1 else f"{base}_{n}{ext}")
        if not os.path.exists(cand):
            return cand, False
        if sha256_file(cand) == src_hash:
            return cand, True
        n += 1


# ---------------------------------------------------------------- main
def offload(card, dest, keep, reserve_gb=1.0):
    dcim = os.path.join(card, "DCIM")
    if not os.path.isdir(dcim):
        log(f"No DCIM folder on {card}; nothing to do")
        return 0

    files = []
    for root, _, names in os.walk(dcim):
        for n in sorted(names):
            if n.startswith(".") or n.endswith(".partial"):
                continue
            files.append(os.path.join(root, n))
    if not files:
        log("Card has no photos")
        return 0

    total = sum(os.path.getsize(p) for p in files)
    free = shutil.disk_usage(dest).free
    reserve = int(reserve_gb * 1024**3)  # headroom left free on the destination
    if total > free - reserve:
        log(f"Not enough space: need {total/1e9:.1f} GB + {reserve_gb:g} GB reserve, "
            f"have {free/1e9:.1f} GB")
        return 2

    log(f"Found {len(files)} files, {total/1e9:.2f} GB")
    dates = capture_dates(files)
    manifest_rows = []
    verified = []
    start = time.time()

    for i, src in enumerate(files, 1):
        day_dir = os.path.join(dest, dates[src])
        os.makedirs(day_dir, exist_ok=True)
        src_hash = sha256_file(src)
        dst, already = pick_destination(day_dir, os.path.basename(src), src_hash)
        if not already:
            copied_hash = copy_hashing(src, dst)
            if copied_hash != src_hash:
                log(f"ERROR card read changed between passes: {src}")
                return 3
            if sha256_file(dst, drop_cache=True) != src_hash:
                log(f"ERROR verification failed: {dst}")
                os.remove(dst)
                return 3
        verified.append(src)
        manifest_rows.append((dates[src], os.path.relpath(src, card),
                              os.path.relpath(dst, dest), src_hash))
        log(f"[{i}/{len(files)}] {'skip (already saved)' if already else 'ok'} "
            f"{os.path.relpath(src, card)} -> {os.path.relpath(dst, dest)}")

    # Write one manifest line per file, grouped in each day's folder.
    stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    by_day = {}
    for day, s, d, h in manifest_rows:
        by_day.setdefault(day, []).append(f"{h}  {d}  (from {s})")
    for day, rows in by_day.items():
        with open(os.path.join(dest, day, f"_offload-{stamp}.sha256"), "w") as f:
            f.write("\n".join(rows) + "\n")
            f.flush()
            os.fsync(f.fileno())

    secs = time.time() - start
    log(f"All {len(verified)} files verified ({total/1e6/max(secs,1):.0f} MB/s)")

    if keep:
        log("--keep given: card left untouched")
        return 0

    for src in verified:
        os.remove(src)
    os.sync()
    log(f"Cleared {len(verified)} files from card")
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--card", required=True, help="mounted card path")
    ap.add_argument("--dest", required=True, help="photo library on the SSD")
    ap.add_argument("--keep", action="store_true", help="copy only, never delete")
    ap.add_argument("--reserve-gb", type=float, default=1.0,
                    help="space to leave free on the destination (default 1)")
    a = ap.parse_args()
    try:
        return offload(a.card, a.dest, a.keep, a.reserve_gb)
    except Exception as e:
        log(f"ERROR {e!r}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
