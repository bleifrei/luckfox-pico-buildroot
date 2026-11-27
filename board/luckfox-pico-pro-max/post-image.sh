#!/usr/bin/env bash
# Buildroot post-image script. $1 = BINARIES_DIR.
set -euo pipefail

BOARD_DIR="$(dirname "$0")"
BINARIES_DIR="$1"

# env.img: Rockchip ENVF environment for the 256K "env" partition, made the
# same way (mkenvimage -s <env size> -p 0x0).
# U-Boot reads mtdparts and sys_bootargs from it and passes them to the kernel.
"${HOST_DIR}/bin/mkenvimage" -s 0x40000 -p 0x0 \
	-o "${BINARIES_DIR}/env.img" "${BOARD_DIR}/env.txt"

# flash.img: the whole SPI NAND contents in one file. Each partition image goes
# at its offset from mtdparts in env.txt, gaps are 0xFF (erased NAND), and the
# file ends with rootfs.ubi. flash.sh writes it at sector 0 after
# `db download.bin` and a full erase. download.bin is not part of it: it's the
# USB loader and only runs in RAM.
declare -A IMG=(
	[env]=env.img
	[idblock]=idblock.img
	[uboot]=uboot.img
	[boot]=boot.img
	[rootfs]=rootfs.ubi
)

to_bytes() {	# 256K / 4M / 0x40000 -> bytes
	case "$1" in
	*[kK]) echo $(( ${1%?} * 1024 )) ;;
	*[mM]) echo $(( ${1%?} * 1024 * 1024 )) ;;
	*) echo $(( $1 )) ;;
	esac
}

mtdparts=$(sed -n 's/^mtdparts=[^:]*://p' "${BOARD_DIR}/env.txt")
[ -n "${mtdparts}" ] || { echo "error: no mtdparts in env.txt" >&2; exit 1; }

OUT="${BINARIES_DIR}/flash.img"
rm -f "${OUT}"
: > "${OUT}.tmp"
offset=0
found=0
IFS=, read -ra parts <<< "${mtdparts}"
for p in "${parts[@]}"; do
	size="${p%%(*}"
	name="${p#*(}"; name="${name%%)*}"
	# a part without @offset starts where the previous one ended
	if [[ "${size}" == *@* ]]; then
		offset=$(to_bytes "${size#*@}")
		size="${size%@*}"
	fi
	img="${IMG[${name}]:-}"
	[ -n "${img}" ] || { echo "error: no image for partition ${name}" >&2; exit 1; }
	isz=$(stat -c %s "${BINARIES_DIR}/${img}")
	if [ "${size}" != "-" ]; then
		size=$(to_bytes "${size}")
		[ "${isz}" -le "${size}" ] || {
			echo "error: ${img} (${isz} bytes) is larger than partition ${name} (${size} bytes)" >&2
			exit 1; }
	fi
	cur=$(stat -c %s "${OUT}.tmp")
	[ "${offset}" -ge "${cur}" ] || { echo "error: partition ${name} overlaps the previous one" >&2; exit 1; }
	head -c $(( offset - cur )) /dev/zero | tr '\000' '\377' >> "${OUT}.tmp"
	cat "${BINARIES_DIR}/${img}" >> "${OUT}.tmp"
	printf '  %-8s @ 0x%07x  %s\n' "${name}" "${offset}" "${img}"
	[ "${size}" = "-" ] || offset=$(( offset + size ))
	found=$(( found + 1 ))
done
[ "${found}" -eq "${#IMG[@]}" ] ||
	{ echo "error: not every image has a partition in mtdparts (${mtdparts})" >&2; exit 1; }
mv "${OUT}.tmp" "${OUT}"
echo "flash.img: $(stat -c %s "${OUT}") bytes"
