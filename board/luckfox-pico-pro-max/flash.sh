#!/usr/bin/env bash
#
# Flash the Luckfox Pico Pro/Max SPI NAND over USB (Maskrom mode):
#
#   rkdeveloptool db download.bin   load the USB loader (DDR init + usbplug) into RAM
#   rkdeveloptool el 0 -1           erase the whole flash
#   rkdeveloptool wl 0 flash.img    write the whole flash image
#   rkdeveloptool rd                reset
#
# The erase is required: flash.img ends with rootfs.ubi, and stale UBI PEBs left
# after it make the kernel refuse to attach the volume ("bad image sequence
# number") and panic. It must use USB opcode ERASE_LBA (0x25, `el`): stock
# rkdeveloptool's `ef` is a no-op on this NAND. So this needs the patched
# rkdeveloptool, from `make rkdeveloptool` (dl/rkdeveloptool/) or next to this
# script in a flash bundle.
#
# Usage: flash.sh [-n] [IMAGES_DIR]
#   -n  do not erase (the flash must already be erased)
#   IMAGES_DIR defaults to the script's own dir if it holds the images (an
#   unpacked `make flash-bundle`), otherwise output/images.
#
# Maskrom: unplug the board, hold BOOT, plug USB-C into the PC, release.
# Check with: rkdeveloptool ld   (should list a Maskrom device)
set -euo pipefail

ERASE=1
while getopts "nh" opt; do
	case "$opt" in
	n) ERASE=0 ;;
	*) sed -n '2,/^set -e/p' "$0" | sed 's/^# \{0,1\}//; /^set -e/d'; exit 1 ;;
	esac
done
shift $((OPTIND - 1))

# Prefer the rkdeveloptool next to the script (flash bundle), then dl/rkdeveloptool/.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
export PATH="$SCRIPT_DIR:$SCRIPT_DIR/../../dl/rkdeveloptool:$PATH"

if [ -n "${1:-}" ]; then IMAGES="$1"
elif [ -f "$SCRIPT_DIR/download.bin" ]; then IMAGES="$SCRIPT_DIR"
else IMAGES="output/images"
fi

for f in download.bin flash.img; do
	[ -f "$IMAGES/$f" ] || { echo "error: missing $IMAGES/$f (run make first)" >&2; exit 1; }
done

# A flash bundle carries checksums: refuse to flash corrupted images.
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
