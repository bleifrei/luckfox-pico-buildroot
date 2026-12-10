################################################################################
#
# host-rkbin
#
# The RV1106 loader blobs and boot_merger from rockchip-linux/rkbin, file
# by file (the repo is ~150 MB). external.mk copies them to ../rkbin for fit.sh.
#
################################################################################

HOST_RKBIN_VERSION = 3e288fe814e059dd06833495f845cab04ac20a5c
HOST_RKBIN_SITE = https://raw.githubusercontent.com/rockchip-linux/rkbin/$(HOST_RKBIN_VERSION)/RKBOOT
# The first file is the main source, the rest extra downloads.
HOST_RKBIN_SOURCE = RV1106MINIALL.ini
HOST_RKBIN_FILES = \
	RKBOOT/RV1106MINIALL.ini \
	RKTRUST/RV1106TOS.ini \
	bin/rv11/rv1106_ddr_924MHz_v1.16.bin \
	bin/rv11/rv1106_usbplug_v1.09.bin \
	tools/boot_merger \
	tools/ddrbin_tool.py
HOST_RKBIN_EXTRA_DOWNLOADS = \
	$(addprefix https://raw.githubusercontent.com/rockchip-linux/rkbin/$(HOST_RKBIN_VERSION)/,\
		$(filter-out RKBOOT/RV1106MINIALL.ini,$(HOST_RKBIN_FILES)))
HOST_RKBIN_LICENSE = PROPRIETARY
HOST_RKBIN_REDISTRIBUTE = NO
HOST_RKBIN_DEPENDENCIES = host-python3

define HOST_RKBIN_EXTRACT_CMDS
	$(foreach f,$(HOST_RKBIN_FILES),\
		$(INSTALL) -D -m 0644 $(HOST_RKBIN_DL_DIR)/$(notdir $(f)) $(@D)/$(f)$(sep))
	chmod 0755 $(@D)/tools/boot_merger
endef

# Silence the DDR init blob: patch its UART off (see ddrbin_param.txt).
# The SPL blob isn't fetched: fit.sh --spl-new packs U-Boot's own SPL.
# No OP-TEE: drop TOSTA from the trust ini, so make.sh packs no tee.bin. The
# ini stays, as fit.sh wants it for uboot.img (and its COMPRESSION=lzma).
define HOST_RKBIN_BUILD_CMDS
	sed -i '/^TOSTA=/d' $(@D)/RKTRUST/RV1106TOS.ini
	$(HOST_DIR)/bin/python3 $(@D)/tools/ddrbin_tool.py rv1106 \
		$(HOST_RKBIN_PKGDIR)/ddrbin_param.txt \
		$(@D)/bin/rv11/rv1106_ddr_924MHz_v1.16.bin
endef

define HOST_RKBIN_INSTALL_CMDS
	rm -rf $(HOST_DIR)/share/rkbin
	mkdir -p $(HOST_DIR)/share/rkbin
	cp -a $(@D)/RKBOOT $(@D)/RKTRUST $(@D)/bin $(@D)/tools $(HOST_DIR)/share/rkbin/
endef

$(eval $(host-generic-package))
