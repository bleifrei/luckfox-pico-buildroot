include $(sort $(wildcard $(BR2_EXTERNAL_LUCKFOX_PICO_PATH)/package/*/*.mk))

LUCKFOX_BOARD_DIR = $(BR2_EXTERNAL_LUCKFOX_PICO_PATH)/board/luckfox-pico-pro-max
LUCKFOX_DTS_NAME = rv1106g-luckfox-pico-pro-max

################################################################################
# U-Boot: pack the Rockchip images, as `./make.sh --spl-new` (FIT):
#   uboot.img                u-boot + dtb + OP-TEE, lzma
#   rv1106_download_v*.bin   USB loader: DDR init + usbplug + SPL
#   rv1106_idblock_v*.img    DDR init + SPL
# fit.sh wants rkbin at ../rkbin and the cross prefix in .cc.
################################################################################
ifeq ($(BR2_TARGET_UBOOT),y)
# uboot.mk is already evaluated here, so UBOOT_DEPENDENCIES only feeds
# show-info; the configure-step edge sets the build order.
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
# Kernel: `make <dts>.img BOOT_ITS=boot.its` builds the DTB and zImage, then
# scripts/mkimg makes resource.img and the FIT boot.img (mkimage from
# host-uboot-tools, via BR2_PACKAGE_HOST_UBOOT_TOOLS).
################################################################################
ifeq ($(BR2_LINUX_KERNEL),y)
# No display: drop the logo BMPs, which mkimg would convert with Python 2.
define LUCKFOX_LINUX_DROP_LOGOS
	rm -f $(@D)/logo.bmp $(@D)/logo_kernel.bmp
endef
LINUX_POST_PATCH_HOOKS += LUCKFOX_LINUX_DROP_LOGOS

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
