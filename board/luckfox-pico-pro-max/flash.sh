#!/usr/bin/env bash
#
# Flash the SPI NAND over USB (Maskrom): db download.bin, el 0 -1 (erase all),
# wl 0 flash.img, rd. The erase is required (stale UBI PEBs after rootfs.ubi
# panic the kernel) and must be ERASE_LBA (`el`), which needs the patched
# rkdeveloptool: stock `ef` is a no-op on this NAND.
#
# Usage: flash.sh [-n] [IMAGES_DIR]
#   -n  skip the erase
#   IMAGES_DIR: the script's dir if it holds the images (flash bundle), else
#   output/images.
#
# Maskrom: unplug, hold BOOT, plug USB-C, release (`rkdeveloptool ld` lists it).
set -euo pipefail

ERASE=1
while getopts "nh" opt; do
	case "$opt" in
	n) ERASE=0 ;;
	*) sed -n '2,/^set -e/p' "$0" | sed 's/^# \{0,1\}//; /^set -e/d'; exit 1 ;;
	esac
done
shift $((OPTIND - 1))

# rkdeveloptool from the bundle first, then dl/rkdeveloptool/.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export PATH="$SCRIPT_DIR:$SCRIPT_DIR/../../dl/rkdeveloptool:$PATH"

if [ -n "${1:-}" ]; then IMAGES="$1"
elif [ -f "$SCRIPT_DIR/download.bin" ]; then IMAGES="$SCRIPT_DIR"
else IMAGES="output/images"
fi

for f in download.bin flash.img; do
	[ -f "$IMAGES/$f" ] || { echo "error: missing $IMAGES/$f (run make first)" >&2; exit 1; }
done

# Flash bundle: refuse corrupted images.
if [ -f "$IMAGES/SHA256SUMS" ]; then
	(cd "$IMAGES" && sha256sum --quiet -c SHA256SUMS) ||
		{ echo "error: checksum mismatch in $IMAGES" >&2; exit 1; }
	echo "checksums: OK"
fi

rkdeveloptool -h 2>&1 | grep -q EraseLBA || {
	echo "error: no rkdeveloptool with the 'el' (EraseLBA) command in PATH" >&2
	echo "       run 'make rkdeveloptool' (downloads the patched one)" >&2
	exit 1; }

run() { echo "+ $*"; "$@"; }

run rkdeveloptool db "$IMAGES/download.bin"
sleep 1
[ $ERASE = 0 ] || run rkdeveloptool el 0 -1
run rkdeveloptool wl 0 "$IMAGES/flash.img"
run rkdeveloptool rd
echo "done"
