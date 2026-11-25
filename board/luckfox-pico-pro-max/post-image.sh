#!/bin/sh
# Buildroot post-image script. $1 = BINARIES_DIR.
set -e

BOARD_DIR="$(dirname "$0")"
BINARIES_DIR="$1"

# env.img: Rockchip ENVF environment for the 256K "env" partition, made the
# same way (mkenvimage -s <env size> -p 0x0).
# U-Boot reads mtdparts and sys_bootargs from it and passes them to the kernel.
"${HOST_DIR}/bin/mkenvimage" -s 0x40000 -p 0x0 \
	-o "${BINARIES_DIR}/env.img" "${BOARD_DIR}/env.txt"

# flash.img: the whole SPI NAND contents in one file. Each partition image goes
# at its mtdparts offset (from flash.sh -p, the same plan flash.sh writes),
# gaps are 0xFF (erased NAND), and the file ends with rootfs.ubi. Flash it at
# sector 0 after `db download.bin` and a full erase (flash.sh does this).
# download.bin is not part of it: it's the USB loader and only runs in RAM.
OUT="${BINARIES_DIR}/flash.img"
rm -f "${OUT}" "${OUT}.tmp"
plan=$(bash "${BOARD_DIR}/flash.sh" -p "${BINARIES_DIR}")
last=$(echo "${plan}" | awk '{ print $2 }' | sort -g | tail -n 1)
head -c $(( last * 512 )) /dev/zero | tr '\000' '\377' > "${OUT}.tmp"
echo "${plan}" | while read -r name sector image; do
	dd if="${BINARIES_DIR}/${image}" of="${OUT}.tmp" bs=512 seek=$(( sector )) \
		conv=notrunc status=none
done
mv "${OUT}.tmp" "${OUT}"
echo "flash.img: $(stat -c %s "${OUT}") bytes"
echo "${plan}" | sed 's/^/  /'
