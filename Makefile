# Wrapper around upstream Buildroot for the Luckfox Pico Pro/Max.
#
# It downloads a pinned Buildroot release, checks its sha256, unpacks it,
# and runs Buildroot with this directory as BR2_EXTERNAL.
# Every target that isn't defined here goes to Buildroot, e.g.:
#
#   make                  # full build (runs the defconfig first if needed)
#   make toolchain        # only the cross toolchain
#   make menuconfig
#   make savedefconfig    # writes back to configs/$(DEFCONFIG)
#   make linux-menuconfig
#   make flash            # flash output/images over USB (board in Maskrom mode);
#                         # fetches the patched rkdeveloptool first; FLASH_ARGS='-n' skips the erase
#   make rkdeveloptool    # download the patched rkdeveloptool (reliable ERASE_LBA); put in flash-bundle
#   make flash-bundle     # output/luckfox-flash-<rev>.tgz: download.bin + flash.img + flash.sh
#
# Overridable: O (output dir), BR2_DL_DIR (download cache), DEFCONFIG, RKDEVELOPTOOL.

BR_VERSION   := 2026.02.3
BR_SHA256    := 5a59e7501b0b4ec52c41f4bfa79412320e0b37eae5f719605a258e8d0c6fc7fb
BR_TARBALL   := buildroot-$(BR_VERSION).tar.xz
BR_URL       := https://buildroot.org/downloads/$(BR_TARBALL)

TOPDIR       := $(CURDIR)
BR_DIR       := $(TOPDIR)/buildroot-$(BR_VERSION)
BR_STAMP     := $(BR_DIR)/.stamp_unpacked
O            ?= $(TOPDIR)/output
DEFCONFIG    ?= luckfox_pico_pro_max_spinand_defconfig

# Patched rkdeveloptool (bleifrei/rkdeveloptool, release 1.32-el): stock
# rkdeveloptool can't erase this NAND; the fork adds `el` (ERASE_LBA).
# `make rkdeveloptool` (and the flash targets) download a prebuilt release into
# dl/, pinned by RKDEVELOPTOOL_SHA256. Override RKDEVELOPTOOL_VERSION/_URL/_SHA256
# to use a different build.
RKDEVELOPTOOL_VERSION ?= 1.32-el
RKDEVELOPTOOL_DIR  := $(TOPDIR)/dl/rkdeveloptool
RKDEVELOPTOOL      ?= $(RKDEVELOPTOOL_DIR)/rkdeveloptool
RKDEVELOPTOOL_ASSET := rkdeveloptool-$(RKDEVELOPTOOL_VERSION)-linux-x86_64.tar.gz
RKDEVELOPTOOL_URL  ?= https://github.com/bleifrei/rkdeveloptool/releases/download/$(RKDEVELOPTOOL_VERSION)/$(RKDEVELOPTOOL_ASSET)
RKDEVELOPTOOL_SHA256 ?= 1c0ff4d4a4367f738264cb7d10ad1477d92e0f70f425a28936ca89e582db4598

# Buildroot reads BR2_DL_DIR from the environment; it overrides .config.
export BR2_DL_DIR ?= $(TOPDIR)/dl

BR_MAKE := $(MAKE) -C $(BR_DIR) O=$(O) BR2_EXTERNAL=$(TOPDIR)

.DEFAULT_GOAL := all
.PHONY: all buildroot-source distclean-buildroot help-wrapper flash flash-bundle \
	menuconfig savedefconfig rkdeveloptool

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

# Apply the defconfig if the output dir has no config yet, or if the defconfig
# file is newer (e.g. after a fresh checkout). Changes made with menuconfig but
# not saved with `make savedefconfig` are overwritten in that case.
$(O)/.config: $(TOPDIR)/configs/$(DEFCONFIG) | $(BR_STAMP)
	@echo ">>> applying configs/$(DEFCONFIG) (output/.config missing or older)"
	$(BR_MAKE) $(DEFCONFIG)

# The defconfig file is a source file: never try to (re)make it. Without this,
# the `%_defconfig` pattern rule below matches its path and runs Buildroot on it.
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

# Patched rkdeveloptool (RKDEVELOPTOOL above): stock rkdeveloptool can't erase
# this NAND; the fork (bleifrei/rkdeveloptool) adds `el` (ERASE_LBA). Download the
# prebuilt release into dl/ and verify it against the pinned sha256.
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
	@echo ">>> $@ ($$($@ -v 2>&1 | head -n 1 || true))"

# Self-contained tarball for flashing on another PC: download.bin (USB loader),
# flash.img (whole SPI NAND, made by post-image.sh), flash.sh, FLASHING.txt and
# SHA256SUMS in one directory. Unpack it and run ./flash.sh there. It ships the
# patched rkdeveloptool (so the ERASE_LBA erase works); fetched as a prerequisite.
FLASH_IMAGES := download.bin flash.img
BUNDLE_NAME   = luckfox-flash-$(shell git -C $(TOPDIR) describe --always --dirty 2>/dev/null || date +%Y%m%d)
BUNDLE_DIR    = $(O)/$(BUNDLE_NAME)

flash-bundle: $(RKDEVELOPTOOL)
	@for f in $(FLASH_IMAGES); do \
		test -f $(O)/images/$$f || { echo "error: missing $(O)/images/$$f (run make first)" >&2; exit 1; }; \
	done
	rm -rf $(BUNDLE_DIR) $(BUNDLE_DIR).tgz
	mkdir -p $(BUNDLE_DIR)
	cp $(addprefix $(O)/images/,$(FLASH_IMAGES)) $(BUNDLE_DIR)/
	cp $(TOPDIR)/board/luckfox-pico-pro-max/flash.sh $(TOPDIR)/board/luckfox-pico-pro-max/FLASHING.txt $(BUNDLE_DIR)/
	cp "$(RKDEVELOPTOOL)" $(BUNDLE_DIR)/
	cd $(BUNDLE_DIR) && sha256sum $(FLASH_IMAGES) flash.sh rkdeveloptool > SHA256SUMS
	tar -C $(O) -czf $(BUNDLE_DIR).tgz $(BUNDLE_NAME)
	rm -rf $(BUNDLE_DIR)
	@echo ">>> flash bundle: $(BUNDLE_DIR).tgz"

# Removes only the unpacked Buildroot tree; output/ and dl/ are kept.
distclean-buildroot:
	rm -rf $(BR_DIR)

help-wrapper:
	@sed -n '1,/^$$/p' $(firstword $(MAKEFILE_LIST))

Makefile: ;

# Everything else goes to Buildroot.
%: $(O)/.config
	$(BR_MAKE) $@
