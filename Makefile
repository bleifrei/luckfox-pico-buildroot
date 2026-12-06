# Wrapper around a pinned, sha256-checked Buildroot with this dir as BR2_EXTERNAL.
# Targets not defined here go to Buildroot.
#
#   make                  # full build (applies the defconfig if needed)
#   make savedefconfig    # writes back to configs/$(DEFCONFIG)
#   make flash            # flash over USB (Maskrom); FLASH_ARGS=-n skips the erase
#   make rkdeveloptool    # fetch the patched rkdeveloptool
#   make flash-bundle     # output/luckfox-flash-<rev>.tgz for another PC
#   make sd-card-bundle   # output/luckfox-sdcard-<rev>.tgz: sdcard.img + NAND erase tools
#   make clean            # Buildroot's clean (keeps output/.config), without Buildroot
#   make distclean        # removes output/; keeps dl/ and the Buildroot tree
#
# Overridable: O, BR2_DL_DIR, DEFCONFIG, RKDEVELOPTOOL.

BR_VERSION   := 2026.02.3
BR_SHA256    := 5a59e7501b0b4ec52c41f4bfa79412320e0b37eae5f719605a258e8d0c6fc7fb
BR_TARBALL   := buildroot-$(BR_VERSION).tar.xz
BR_URL       := https://buildroot.org/downloads/$(BR_TARBALL)

TOPDIR       := $(CURDIR)
BR_DIR       := $(TOPDIR)/buildroot-$(BR_VERSION)
BR_STAMP     := $(BR_DIR)/.stamp_unpacked
O            ?= $(TOPDIR)/output
DEFCONFIG    ?= luckfox_pico_pro_max_spinand_defconfig

# Patched rkdeveloptool (bleifrei/rkdeveloptool): adds `el` (ERASE_LBA), which
# this NAND needs. Prebuilt release, pinned by sha256.
RKDEVELOPTOOL_VERSION ?= 1.32-el
RKDEVELOPTOOL_DIR  := $(TOPDIR)/dl/rkdeveloptool
RKDEVELOPTOOL      ?= $(RKDEVELOPTOOL_DIR)/rkdeveloptool
RKDEVELOPTOOL_ASSET := rkdeveloptool-$(RKDEVELOPTOOL_VERSION)-linux-x86_64.tar.gz
RKDEVELOPTOOL_URL  ?= https://github.com/bleifrei/rkdeveloptool/releases/download/$(RKDEVELOPTOOL_VERSION)/$(RKDEVELOPTOOL_ASSET)
RKDEVELOPTOOL_SHA256 ?= 1c0ff4d4a4367f738264cb7d10ad1477d92e0f70f425a28936ca89e582db4598

# Buildroot takes BR2_DL_DIR from the environment over .config.
export BR2_DL_DIR ?= $(TOPDIR)/dl

BR_MAKE := $(MAKE) -C $(BR_DIR) O=$(O) BR2_EXTERNAL=$(TOPDIR)

.DEFAULT_GOAL := all
.PHONY: all buildroot-source distclean-buildroot help-wrapper flash flash-bundle sd-card-bundle \
	menuconfig savedefconfig rkdeveloptool clean distclean

# Download, verify and unpack Buildroot.
$(BR2_DL_DIR)/$(BR_TARBALL):
	mkdir -p $(BR2_DL_DIR)
	wget -O $@.tmp $(BR_URL)
	mv $@.tmp $@

$(BR_STAMP): $(BR2_DL_DIR)/$(BR_TARBALL)
	echo "$(BR_SHA256)  $<" | sha256sum -c -
	rm -rf $(BR_DIR)
	tar -C $(TOPDIR) -xf $<
	touch $@

buildroot-source: $(BR_STAMP)

# Apply the defconfig if .config is missing or older (unsaved menuconfig
# changes are lost then).
$(O)/.config: $(TOPDIR)/configs/$(DEFCONFIG) | $(BR_STAMP)
	@echo ">>> applying configs/$(DEFCONFIG) (output/.config missing or older)"
	$(BR_MAKE) $(DEFCONFIG)

# Source file: keep the %_defconfig rule from matching it.
$(TOPDIR)/configs/$(DEFCONFIG): ;

%_defconfig: $(BR_STAMP)
	$(BR_MAKE) $@

all: $(O)/.config
	$(BR_MAKE)

# Buildroot's own config targets.
menuconfig: $(O)/.config
	$(BR_MAKE) menuconfig

savedefconfig: $(O)/.config
	$(BR_MAKE) savedefconfig

flash: $(RKDEVELOPTOOL)
	$(TOPDIR)/board/luckfox-pico-pro-max/flash.sh $(FLASH_ARGS) $(O)/images

rkdeveloptool: $(RKDEVELOPTOOL)

$(RKDEVELOPTOOL_DIR)/$(RKDEVELOPTOOL_ASSET):
	mkdir -p $(RKDEVELOPTOOL_DIR)
	wget -O $@.tmp $(RKDEVELOPTOOL_URL)
	mv $@.tmp $@

$(RKDEVELOPTOOL): $(RKDEVELOPTOOL_DIR)/$(RKDEVELOPTOOL_ASSET)
	echo "$(RKDEVELOPTOOL_SHA256)  $<" | sha256sum -c -
	tar -xzf $< -C $(RKDEVELOPTOOL_DIR) --strip-components=1 \
		$(RKDEVELOPTOOL_ASSET:.tar.gz=)/rkdeveloptool
	chmod +x $@
	@echo ">>> $@ ($(RKDEVELOPTOOL_VERSION))"

BOARD_DIR   := $(TOPDIR)/board/luckfox-pico-pro-max
BUNDLE_REV   = $(shell git -C $(TOPDIR) describe --always --dirty 2>/dev/null || date +%Y%m%d)
# Bundles are $(BUNDLE_PREFIX)-{flash,sdcard}-$(BUNDLE_REV).tgz; another tree
# wrapping this one can pass both.
BUNDLE_PREFIX ?= luckfox

# $(call make-bundle,NAME,IMAGES,SUMMED,DOCS): $(O)/NAME.tgz with IMAGES from
# $(O)/images, the SUMMED and DOCS files, and SHA256SUMS over IMAGES + SUMMED.
define make-bundle
	rm -rf $(O)/$(1) $(O)/$(1).tgz
	mkdir -p $(O)/$(1)
	cp $(addprefix $(O)/images/,$(2)) $(3) $(4) $(O)/$(1)/
	cd $(O)/$(1) && sha256sum $(2) $(notdir $(3)) > SHA256SUMS
	tar -C $(O) -czf $(O)/$(1).tgz $(1)
	rm -rf $(O)/$(1)
	@echo ">>> bundle: $(O)/$(1).tgz"
endef

# Tarball for flashing the NAND on another PC: images, flash.sh, FLASHING.txt,
# rkdeveloptool and SHA256SUMS. Unpack and run ./flash.sh.
flash-bundle: $(RKDEVELOPTOOL)
	$(call make-bundle,$(BUNDLE_PREFIX)-flash-$(BUNDLE_REV),download.bin flash.img,$(BOARD_DIR)/flash.sh $(RKDEVELOPTOOL),$(BOARD_DIR)/FLASHING.txt)

# Tarball for writing an SD card: sdcard.img, SDCARD.txt, SHA256SUMS, plus
# download.bin and rkdeveloptool for erasing the NAND so the board boots from SD.
sd-card-bundle: $(RKDEVELOPTOOL)
	$(call make-bundle,$(BUNDLE_PREFIX)-sdcard-$(BUNDLE_REV),sdcard.img download.bin,$(RKDEVELOPTOOL),$(BOARD_DIR)/SDCARD.txt)

# Buildroot's clean (keeps .config), without fetching Buildroot.
clean:
	rm -rf $(addprefix $(O)/,target images host build staging legal-info graphs per-package) $(O)/pkg-stats.*

# Removes output/ entirely; keeps dl/ and the Buildroot tree.
distclean:
	rm -rf $(O)

# Removes only the Buildroot tree, not output/ or dl/.
distclean-buildroot:
	rm -rf $(BR_DIR)

help-wrapper:
	@sed -n '1,/^$$/p' $(firstword $(MAKEFILE_LIST))

Makefile: ;

# Everything else goes to Buildroot.
%: $(O)/.config
	$(BR_MAKE) $@
