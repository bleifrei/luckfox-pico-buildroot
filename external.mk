include $(sort $(wildcard $(BR2_EXTERNAL_LUCKFOX_PICO_PATH)/package/*/*.mk))

LUCKFOX_BOARD_DIR = $(BR2_EXTERNAL_LUCKFOX_PICO_PATH)/board/luckfox-pico-pro-max
LUCKFOX_DTS_NAME = rv1106g-luckfox-pico-pro-max

################################################################################
# U-Boot: pack the Rockchip images after the normal Buildroot build.
#
# This mirrors `./make.sh --spl-new` after `make all`
# (PLAT_TYPE=FIT, because rv1106_defconfig has ROCKCHIP_FIT_IMAGE_PACK=y):
#   uboot.img                FIT: u-boot-nodtb + dtb + OP-TEE (RV1106TOS.ini), lzma
#   rv1106_download_v*.bin   USB loader: DDR init + usbplug + our new SPL
#   rv1106_idblock_v*.img    flash idblock: DDR init + our new SPL
# make.sh/fit.sh expect rkbin at ../rkbin and the cross prefix in .cc.
################################################################################
ifeq ($(BR2_TARGET_UBOOT),y)
# external.mk is read after uboot.mk has been evaluated, so appending to
# UBOOT_DEPENDENCIES here has no effect on the build order (only on
# show-info/graph-depends). Add the edges to U-Boot's configure step directly.
# host-openssl (`openssl dgst` in fit_nodes.sh) comes from
# BR2_TARGET_UBOOT_NEEDS_OPENSSL, host-dtc from BR2_TARGET_UBOOT_NEEDS_DTC.
UBOOT_DEPENDENCIES += host-rkbin host-xz
$(UBOOT_TARGET_CONFIGURE): | host-rkbin host-xz

define LUCKFOX_UBOOT_PACK_RV1106
	rm -rf $(@D)/../rkbin
	cp -a $(HOST_DIR)/share/rkbin $(@D)/../rkbin
	echo "$(TARGET_CROSS)" > $(@D)/.cc
	rm -f $(@D)/uboot.img $(@D)/rv1106_download_v*.bin $(@D)/rv1106_idblock_v*.img
	cd $(@D) && $(TARGET_MAKE_ENV) ./scripts/fit.sh \
		--ini-trust ../rkbin/RKTRUST/RV1106TOS.ini \
		--ini-loader ../rkbin/RKBOOT/RV1106MINIALL.ini \
		--chip RV1106 --spl-new
endef
UBOOT_POST_BUILD_HOOKS += LUCKFOX_UBOOT_PACK_RV1106

define LUCKFOX_UBOOT_INSTALL_RV1106
	$(INSTALL) -m 0644 $(@D)/uboot.img $(BINARIES_DIR)/uboot.img
	$(INSTALL) -m 0644 $(@D)/rv1106_download_v*.bin $(BINARIES_DIR)/download.bin
	$(INSTALL) -m 0644 $(@D)/rv1106_idblock_v*.img $(BINARIES_DIR)/idblock.img
endef
UBOOT_POST_INSTALL_IMAGES_HOOKS += LUCKFOX_UBOOT_INSTALL_RV1106
endif

################################################################################
# Kernel: build boot.img with the kernel's own Rockchip target:
# `make <dts>.img BOOT_ITS=boot.its` runs scripts/mkimg, which makes
# resource.img (scripts/resource_tool) and the FIT boot.img (zImage + DTB +
# resource) with mkimage from host-uboot-tools.
################################################################################
ifeq ($(BR2_LINUX_KERNEL),y)
# mkimage: linux.mk already depends on host-uboot-tools because
# BR2_PACKAGE_HOST_UBOOT_TOOLS=y (an append here would come too late anyway).

# Remove Rockchip/Android build helpers that don't work here:
# - scripts/gcc-wrapper.py: if present, the top Makefile sets
#   CC = gcc-wrapper.py $(CROSS_COMPILE)gcc. It's Python 2
#   (#!/usr/bin/env python, usually absent on modern hosts, which breaks the
#   Kconfig assembler check), and it turns every gcc warning outside its fixed
#   allowlist into an error, regardless of CONFIG_WERROR.
# - logo.bmp, logo_kernel.bmp: scripts/mkimg converts them with the Python 2
#   scripts/bmpconvert and puts them into resource.img for a boot logo. There is
#   no display, so resource.img only gets the DTB.
define LUCKFOX_LINUX_DROP_VENDOR_HELPERS
	rm -f $(@D)/scripts/gcc-wrapper.py $(@D)/logo.bmp $(@D)/logo_kernel.bmp
endef
LINUX_POST_PATCH_HOOKS += LUCKFOX_LINUX_DROP_VENDOR_HELPERS

define LUCKFOX_LINUX_BOOT_IMG
	rm -f $(@D)/boot.img
	$(LINUX_MAKE_ENV) BOOT_ITS=$(@D)/boot.its $(LINUX_MAKE) $(LINUX_MAKE_FLAGS) \
		-C $(@D) $(LUCKFOX_DTS_NAME).img
endef
LINUX_POST_BUILD_HOOKS += LUCKFOX_LINUX_BOOT_IMG

define LUCKFOX_LINUX_INSTALL_BOOT_IMG
	$(INSTALL) -m 0644 $(@D)/boot.img $(BINARIES_DIR)/boot.img
endef
LINUX_POST_INSTALL_IMAGES_HOOKS += LUCKFOX_LINUX_INSTALL_BOOT_IMG
endif
