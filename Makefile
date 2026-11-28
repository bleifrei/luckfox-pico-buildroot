# Wrapper around a pinned, sha256-checked Buildroot with this dir as BR2_EXTERNAL.
# Targets not defined here go to Buildroot.
#
#   make                  # full build (applies the defconfig if needed)
#   make savedefconfig    # writes back to configs/$(DEFCONFIG)
#   make flash            # flash over USB (Maskrom); FLASH_ARGS=-n skips the erase
#   make rkdeveloptool    # fetch the patched rkdeveloptool
#   make flash-bundle     # output/luckfox-flash-<rev>.tgz for another PC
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

# Tarball for flashing on another PC: images, flash.sh, FLASHING.txt,
# rkdeveloptool and SHA256SUMS. Unpack and run ./flash.sh.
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

# Removes only the Buildroot tree, not output/ or dl/.
distclean-buildroot:
	rm -rf $(BR_DIR)

help-wrapper:
	@sed -n '1,/^$$/p' $(firstword $(MAKEFILE_LIST))

Makefile: ;

# Everything else goes to Buildroot.
%: $(O)/.config
	$(BR_MAKE) $@
