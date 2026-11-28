#!/bin/sh
# Buildroot post-build script. $1 = TARGET_DIR.
set -e
TARGET_DIR="$1"

# Getty on the USB ACM gadget (ttyGS0, from S30usbgadget). The ttyFIQ0 one
# comes from BR2_TARGET_GENERIC_GETTY_PORT.
grep -q '^ttyGS0::' "${TARGET_DIR}/etc/inittab" ||
	sed -i '/GENERIC_SERIAL/a ttyGS0::respawn:/sbin/getty -L ttyGS0 0 vt100 # USB ACM gadget' \
		"${TARGET_DIR}/etc/inittab"
grep -q '^ttyGS0::' "${TARGET_DIR}/etc/inittab"
