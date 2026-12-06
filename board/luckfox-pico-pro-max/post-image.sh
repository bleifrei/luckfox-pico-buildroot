#!/usr/bin/env bash
# Buildroot post-image script. $1 = BINARIES_DIR.
set -euo pipefail

BOARD_DIR="$(dirname "$0")"
BINARIES_DIR="$1"

to_bytes() {	# 256K / 4M / 0x40000 -> bytes
	case "$1" in
	*[kK]) echo $(( ${1%?} * 1024 )) ;;
	*[mM]) echo $(( ${1%?} * 1024 * 1024 )) ;;
	*) echo $(( $1 )) ;;
	esac
}

# pack ENV_TXT PARTS_KEY FILL OUT IMGMAP: write each image at its partition
# offset from the PARTS_KEY line (mtdparts/blkdevparts) of ENV_TXT, gaps FILL
# (octal byte for tr), into BINARIES_DIR/OUT. IMGMAP names an associative
# array partition -> image.
pack() {
	local env_txt="$1" key="$2" fill="$3" out="${BINARIES_DIR}/$4"
	local -n map="$5"
	local parts_line p size name img isz cur offset=0 found=0
	local -a parts

	parts_line=$(sed -n "s/^${key}=[^:]*://p" "${env_txt}")
	[ -n "${parts_line}" ] || { echo "error: no ${key} in ${env_txt}" >&2; exit 1; }

	rm -f "${out}"
	: > "${out}.tmp"
	IFS=, read -ra parts <<< "${parts_line}"
	for p in "${parts[@]}"; do
		size="${p%%(*}"
		name="${p#*(}"; name="${name%%)*}"
		# a part without @offset starts where the previous one ended
		if [[ "${size}" == *@* ]]; then
			offset=$(to_bytes "${size#*@}")
			size="${size%@*}"
		fi
		img="${map[${name}]:-}"
		[ -n "${img}" ] || { echo "error: no image for partition ${name}" >&2; exit 1; }
		isz=$(stat -c %s "${BINARIES_DIR}/${img}")
		if [ "${size}" != "-" ]; then
			size=$(to_bytes "${size}")
			[ "${isz}" -le "${size}" ] || {
				echo "error: ${img} (${isz} bytes) is larger than partition ${name} (${size} bytes)" >&2
				exit 1; }
		fi
		cur=$(stat -c %s "${out}.tmp")
		[ "${offset}" -ge "${cur}" ] || { echo "error: partition ${name} overlaps the previous one" >&2; exit 1; }
		head -c $(( offset - cur )) /dev/zero | tr '\000' "${fill}" >> "${out}.tmp"
		cat "${BINARIES_DIR}/${img}" >> "${out}.tmp"
		printf '  %-8s @ 0x%07x  %s\n' "${name}" "${offset}" "${img}"
		[ "${size}" = "-" ] || offset=$(( offset + size ))
		found=$(( found + 1 ))
	done
	[ "${found}" -eq "${#map[@]}" ] ||
		{ echo "error: not every image has a partition in ${key} (${parts_line})" >&2; exit 1; }
	mv "${out}.tmp" "${out}"
	echo "$4: $(stat -c %s "${out}") bytes"
}

# NAND. env.img: ENVF environment for the 256K env partition (mtdparts,
# sys_bootargs). flash.img: the whole NAND, gaps 0xFF, ending with rootfs.ubi.
# download.bin isn't in it (RAM only).
"${HOST_DIR}/bin/mkenvimage" -s 0x40000 -p 0x0 \
	-o "${BINARIES_DIR}/env.img" "${BOARD_DIR}/env.txt"
declare -A NAND_IMG=(
	[env]=env.img
	[idblock]=idblock.img
	[uboot]=uboot.img
	[boot]=boot.img
	[rootfs]=rootfs.ubi
)
pack "${BOARD_DIR}/env.txt" mtdparts '\377' flash.img NAND_IMG

# SD card. env-sd.img: 32K ENVF environment at offset 0 (blkdevparts,
# sys_bootargs), U-Boot's CONFIG_ENV_SIZE for MMC. sdcard.img: raw 128 MiB
# image for dd, no partition table, gaps 0x00, ending with rootfs.ext4 (its
# size, BR2_TARGET_ROOTFS_EXT2_SIZE, fills the image), sparse.
"${HOST_DIR}/bin/mkenvimage" -s 0x8000 -p 0x0 \
	-o "${BINARIES_DIR}/env-sd.img" "${BOARD_DIR}/env-sd.txt"
declare -A SD_IMG=(
	[env]=env-sd.img
	[idblock]=idblock.img
	[uboot]=uboot.img
	[boot]=boot.img
	[rootfs]=rootfs.ext4
)
pack "${BOARD_DIR}/env-sd.txt" blkdevparts '\000' sdcard.img SD_IMG

SD_SIZE=$(( 128 * 1024 * 1024 ))
sd_size=$(stat -c %s "${BINARIES_DIR}/sdcard.img")
[ "${sd_size}" -eq "${SD_SIZE}" ] || {
	echo "error: sdcard.img is ${sd_size} bytes, not ${SD_SIZE}: fix BR2_TARGET_ROOTFS_EXT2_SIZE or env-sd.txt" >&2
	exit 1; }
# Runs of zeros become holes; the contents don't change.
if command -v fallocate >/dev/null; then
	fallocate --dig-holes "${BINARIES_DIR}/sdcard.img"
else
	echo "warning: no fallocate, sdcard.img is not sparse" >&2
fi
