#!/usr/bin/env bash
#
# Flash the Luckfox Pico Pro/Max SPI NAND over USB (Maskrom mode).
#
#   1. db download.bin        load the USB loader (DDR init + usbplug) into RAM
#   2. erase the whole flash  via ERASE_LBA ('el 0 -1'; upgrade_tool, or a patched
#                             rkdeveloptool), else stock rkdeveloptool 'ef' + verify
#   3. write flash.img (or each partition) at its mtdparts offset
#   4. rd                     reset
#
# The erase is required: flash.img only covers up to the end of rootfs.ubi, so
# any stale UBI PEBs left in the rootfs tail make the kernel refuse to attach
# the volume ("bad image sequence number") and panic. It must be done with USB
# opcode ERASE_LBA (0x25) — the block-erase path behind `rkdeveloptool ef` is a
# no-op on this NAND. Erase tool, in order of preference:
#   - an rkdeveloptool with the `el` command (the patched release in dl/rkdeveloptool/)
#   - Rockchip's upgrade_tool (`el 0 -1`, if installed)
#   - stock rkdeveloptool (`ef`, then we read back the rootfs tail and abort if
#     it still looks like UBI, magic UBI# / UBI!)
# No manual U-Boot `mtd erase` is needed.
#
# Usage:
#   flash.sh [-n] [-q] [-t rkdeveloptool|upgrade_tool] [IMAGES_DIR]
#   flash.sh -p [IMAGES_DIR]      print "name sector image" per partition, exit
#   -n  do not erase (the chip must already be erased; also skips the verify)
#   -q  erase but skip the read-back verify (faster; only if the erase works here)
#   -t  tool to use (default: the first of rkdeveloptool-with-`el`, upgrade_tool,
#       rkdeveloptool that is in PATH)
#   -p  plan only (used by post-image.sh)
#   IMAGES_DIR defaults to the script's own dir if it holds the images (an
#   unpacked `make flash-bundle`), otherwise output/images.
#
# Maskrom: unplug the board, hold BOOT, plug USB-C into the PC, release.
# Check with: rkdeveloptool ld   (should list a Maskrom device)
set -euo pipefail

ERASE=1
VERIFY=1
TOOL=""
PLAN_ONLY=0
while getopts "nqt:ph" opt; do
	case "$opt" in
	n) ERASE=0; VERIFY=0 ;;
	q) VERIFY=0 ;;
	t) TOOL="$OPTARG" ;;
	p) PLAN_ONLY=1 ;;
	*) sed -n '2,/^set -e/p' "$0" | sed 's/^# \{0,1\}//; /^set -e/d'; exit 1 ;;
	esac
done
shift $((OPTIND - 1))

# Default: the script's own directory if the images are next to it (unpacked
# flash bundle), otherwise output/images (run from the repo root).
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# Prefer tools shipped next to the script (an unpacked flash bundle), then the
# patched rkdeveloptool downloaded into dl/rkdeveloptool/. The loop prepends, so
# list them last-to-first.
for d in "$SCRIPT_DIR/../../dl/rkdeveloptool" \
         "$SCRIPT_DIR"; do
	[ -d "$d" ] && PATH="$d:$PATH"
done
export PATH
if [ -n "${1:-}" ]; then IMAGES="$1"
elif [ -f "$SCRIPT_DIR/download.bin" ]; then IMAGES="$SCRIPT_DIR"
else IMAGES="output/images"
fi

# partition name -> image file
declare -A IMG=(
	[env]=env.img
	[idblock]=idblock.img
	[uboot]=uboot.img
	[boot]=boot.img
	[rootfs]=rootfs.ubi
)

to_bytes() {	# 256K / 4M / 0x40000 / 1024 -> bytes
	local v="$1"
	case "$v" in
	*[kK]) echo $(( ${v%?} * 1024 )) ;;
	*[mM]) echo $(( ${v%?} * 1024 * 1024 )) ;;
	*[gG]) echo $(( ${v%?} * 1024 * 1024 * 1024 )) ;;
	*) echo $(( v )) ;;
	esac
}

# mtdparts (from env.img) -> PLAN = "name start-sector image", PART_OFF/PART_SIZE
# in bytes. env.img (mkenvimage, no -r) is a 4-byte CRC32 then NUL-separated
# var=value pairs; skip the CRC so its bytes can't stick to `mtdparts`.
PLAN=()
declare -A PART_OFF PART_SIZE
make_plan() {
	local f mtdparts p size name offset=0 bytes isz
	for f in "${IMG[@]}"; do
		[ -f "$IMAGES/$f" ] || { echo "error: missing $IMAGES/$f" >&2; exit 1; }
	done
	mtdparts=$(tail -c +5 "$IMAGES/env.img" | tr '\0' '\n' | sed -n 's/^mtdparts=[^:]*://p' | head -n 1)
	[ -n "$mtdparts" ] || { echo "error: no mtdparts in $IMAGES/env.img" >&2; exit 1; }

	PLAN=(); PART_OFF=(); PART_SIZE=()
	IFS=, read -ra parts <<< "$mtdparts"
	for p in "${parts[@]}"; do
		size="${p%%(*}"
		name="${p#*(}"; name="${name%%)*}"
		# a part without @offset starts where the previous one ended
		if [[ "$size" == *@* ]]; then
			offset=$(to_bytes "${size#*@}")
			size="${size%@*}"
		fi
		if [ -n "${IMG[$name]:-}" ]; then
			[ $(( offset % 512 )) -eq 0 ] || { echo "error: $name offset not sector aligned" >&2; exit 1; }
			PLAN+=("$name $(printf '0x%x' $(( offset / 512 ))) ${IMG[$name]}")
			PART_OFF[$name]=$offset
		fi
		if [ "$size" != "-" ]; then
			bytes=$(to_bytes "$size")
			if [ -n "${IMG[$name]:-}" ]; then
				isz=$(stat -c %s "$IMAGES/${IMG[$name]}")
				[ "$isz" -le "$bytes" ] || {
					echo "error: ${IMG[$name]} ($isz bytes) is larger than partition $name ($bytes bytes)" >&2
					exit 1; }
				PART_SIZE[$name]=$bytes
			fi
			offset=$(( offset + bytes ))
		fi
	done
	[ ${#PLAN[@]} -eq ${#IMG[@]} ] ||
		{ echo "error: not every image has a partition in mtdparts ($mtdparts)" >&2; exit 1; }
}

if [ $PLAN_ONLY = 1 ]; then
	make_plan
	printf '%s\n' "${PLAN[@]}"
	exit 0
fi

[ -f "$IMAGES/download.bin" ] || { echo "error: missing $IMAGES/download.bin" >&2; exit 1; }

# A flash bundle carries checksums: refuse to flash corrupted images.
if [ -f "$IMAGES/SHA256SUMS" ]; then
	(cd "$IMAGES" && sha256sum --quiet -c SHA256SUMS) ||
		{ echo "error: checksum mismatch in $IMAGES" >&2; exit 1; }
	echo "checksums: OK"
fi

# Two layouts: a "flash bundle" holds flash.img (whole flash in one file) plus
# download.bin; a build tree holds the per-partition images. Only the latter
# needs env.img to read mtdparts.
if [ -f "$IMAGES/flash.img" ]; then
	MODE=flashimg
	WRITES=("0x0 flash.img")
else
	MODE=parts
	make_plan
	WRITES=()
	for e in "${PLAN[@]}"; do
		set -- $e
		WRITES+=("$2 $3")
	done
fi

# An rkdeveloptool with the "el" command (the patched release in dl/rkdeveloptool/)
# erases this NAND via ERASE_LBA. Stock rkdeveloptool's `ef` does not (see the note
# at the top).
supports_el() {
	command -v rkdeveloptool >/dev/null 2>&1 &&
		rkdeveloptool -h 2>&1 | grep -q EraseLBA
}

if [ -z "$TOOL" ]; then
	# Prefer an rkdeveloptool that has `el` (open source, ERASE_LBA erase). Else
	# Rockchip's upgrade_tool (`el 0 -1`, if installed), then a stock
	# rkdeveloptool (whose `ef` does not erase this NAND).
	if supports_el; then TOOL=rkdeveloptool
	elif command -v upgrade_tool >/dev/null; then TOOL=upgrade_tool
	elif command -v rkdeveloptool >/dev/null; then TOOL=rkdeveloptool
	else
		echo "error: neither upgrade_tool nor rkdeveloptool found in PATH" >&2
		echo "       run 'make rkdeveloptool' (downloads the patched one), or apt install rkdeveloptool" >&2
		exit 1
	fi
fi
command -v "$TOOL" >/dev/null || { echo "error: $TOOL not found" >&2; exit 1; }

# Abort if the part of the rootfs partition the write will not overwrite still
# looks like a previous UBI image. Tolerates bad blocks (only the UBI magic is
# checked, not "all 0xFF").
verify_erased_tail() {
	local chip_mb chip_bytes rootfs_off begin_b end_b begin_s sectors f tmp
	command -v rkdeveloptool >/dev/null ||
		{ echo "warn: rkdeveloptool not found, cannot verify the erase" >&2; return 0; }

	chip_mb=$(rkdeveloptool rfi 2>/dev/null |
		sed -n 's/.*Flash Size: *\([0-9][0-9]*\) *MB.*/\1/p' | head -n 1)
	[ -n "$chip_mb" ] ||
		{ echo "warn: could not read the flash size (rfi), skipping the erase check" >&2; return 0; }
	chip_bytes=$(( chip_mb * 1024 * 1024 ))

	# The write covers [0, begin_b); everything after it must not look like UBI.
	if [ "$MODE" = flashimg ]; then
		begin_b=$(stat -c %s "$IMAGES/flash.img")
	else
		rootfs_off=${PART_OFF[rootfs]:-}
		[ -n "$rootfs_off" ] ||
			{ echo "warn: no rootfs partition, skipping the erase check" >&2; return 0; }
		begin_b=$(( rootfs_off + $(stat -c %s "$IMAGES/${IMG[rootfs]}") ))
	fi
	begin_b=$(( (begin_b + 511) / 512 * 512 ))	# round up to a sector
	end_b=$(( chip_bytes / 512 * 512 ))
	if (( begin_b >= end_b )); then
		echo "erase check: the write covers the whole rootfs partition"
		return 0
	fi

	sectors=$(( (end_b - begin_b) / 512 ))
	begin_s=$(( begin_b / 512 ))
	echo "verifying erased tail ($(( sectors / 2048 )) MiB) ..."
	tmp=$(mktemp)
	while (( sectors > 0 )); do
		f=$(( sectors < 16384 ? sectors : 16384 ))	# 8 MiB per read
		rkdeveloptool rl "$begin_s" "$f" "$tmp" >/dev/null
		if grep -aqE 'UBI[#!]' "$tmp"; then
			rm -f "$tmp"
			echo "error: stale UBI data in the rootfs partition (sector $begin_s)." >&2
			echo "       The erase did not work (rkdeveloptool ef is unreliable on this NAND)." >&2
			echo "       Fix it one of these ways:" >&2
			echo "         - erase from U-Boot:  mtd erase spi-nand0   then 'reset' and re-run with -n" >&2
			echo "         - use -t upgrade_tool (erases with 'el 0 -1')" >&2
			echo "         - re-run with -q if you are sure the flash is already erased" >&2
			exit 1
		fi
		begin_s=$(( begin_s + f ))
		sectors=$(( sectors - f ))
	done
	rm -f "$tmp"
	echo "erase verified: no stale UBI data in the rootfs tail"
}

echo "tool:     $TOOL"
echo "images:   $IMAGES"
echo "erase:    $([ $ERASE = 1 ] && echo "yes (whole flash)" || echo no)"
for w in "${WRITES[@]}"; do
	set -- $w
	printf '  write %-12s @ sector %s\n' "$2" "$1"
done

run() { echo "+ $*"; "$@"; }

run "$TOOL" db "$IMAGES/download.bin"
sleep 1
if [ $ERASE = 1 ]; then
	case "$TOOL" in
	rkdeveloptool)
		if supports_el; then
			run rkdeveloptool el 0 -1	# ERASE_LBA: whole flash
		else
			run rkdeveloptool ef		# stock: block erase, may not erase here
		fi ;;
	upgrade_tool) run upgrade_tool el 0 -1 ;;	# as rkdownload.sh -e
	esac
	if [ $VERIFY = 1 ] && [ "$TOOL" = rkdeveloptool ] && ! supports_el; then
		verify_erased_tail
	elif [ $VERIFY = 1 ]; then
		echo "erase: $TOOL uses ERASE_LBA (el), skipping the read-back verify"
	else
		echo "warn: erase verification skipped (-q)"
	fi
fi
for w in "${WRITES[@]}"; do
	set -- $w
	run "$TOOL" wl "$1" "$IMAGES/$2"
done
run "$TOOL" rd
echo "done"
