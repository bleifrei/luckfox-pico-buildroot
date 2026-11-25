#!/bin/sh
# Buildroot post-build script. $1 = TARGET_DIR.
set -e
TARGET_DIR="$1"

# Second login prompt on the USB ACM gadget (/dev/ttyGS0, set up by
# /etc/init.d/S30usbgadget). The UART console getty (ttyFIQ0) comes from
# BR2_TARGET_GENERIC_GETTY_PORT.
grep -q '^ttyGS0::' "${TARGET_DIR}/etc/inittab" ||
	sed -i '/GENERIC_SERIAL/a ttyGS0::respawn:/sbin/getty -L ttyGS0 0 vt100 # USB ACM gadget' \
		"${TARGET_DIR}/etc/inittab"
grep -q '^ttyGS0::' "${TARGET_DIR}/etc/inittab"
