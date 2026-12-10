# Luckfox Pico Pro/Max minimal Buildroot

BR2_EXTERNAL tree for the Luckfox Pico **Pro** (RV1106G2, 128 MB) and **Max** (RV1106G3, 256 MB): one image for
both, booting from the 256 MB SPI NAND (Winbond W25N02KVZE) or an SD card. Buildroot 2026.11, glibc
toolchain built by Buildroot, kernel 6.12 from `rockchip-linux`, U-Boot 2025.04 from `bleifrei/luckfox-pico-uboot`.

In the image: BusyBox, Ethernet (DHCP), dropbear SSH, USB-C serial console (ACM gadget), I2C3, UART4, SD card
(ext4/vfat), hardware watchdog, bash, nano, ntp, time. No camera, NPU, video encoder, audio or display.

## Host requirements

Linux x86_64, ~14 GB free disk, and the
[Buildroot mandatory packages](https://buildroot.org/downloads/manual/manual.html#requirement-mandatory):
`make gcc g++ patch perl python3 rsync bc cpio unzip wget file tar bzip2 gzip which sed`.
Flashing needs `libusb-1.0-0`; `make rkdeveloptool` fetches the patched `rkdeveloptool`.

## Build

```sh
make                # everything: toolchain, kernel, U-Boot, rootfs, images
make flash-bundle   # output/luckfox-flash-<rev>.tgz for flashing on another PC
make sd-card-bundle # output/luckfox-sdcard-<rev>.tgz: sdcard.img + download.bin/rkdeveloptool for the NAND erase
make toolchain      # only the cross toolchain
make source         # only download (into dl/, hash-checked)
```

The first `make` fetches and verifies Buildroot, applies `configs/luckfox_pico_pro_max_spinand_defconfig` and runs
Buildroot with `O=output/`, `BR2_DL_DIR=dl/`, `BR2_EXTERNAL=.` (all overridable). The defconfig is re-applied when
it's newer than `output/.config`, so run `make savedefconfig` before that or `menuconfig` changes are lost. Other
targets go to Buildroot. Cross compiler: `output/host/bin/arm-buildroot-linux-gnueabihf-*`.

## Output (`output/images/`)

| File | Partition | Content |
|---|---|---|
| `download.bin` | (RAM, USB only) | USB loader: DDR init + usbplug + SPL |
| `env.img` | env @ 0 (256K) | U-Boot env (`mtdparts`, `sys_bootargs`, `silent`, `bootdelay`) |
| `idblock.img` | idblock @ 256K (256K) | DDR init + SPL |
| `uboot.img` | uboot @ 512K (512K) | U-Boot + DTB (FIT, lzma; no OP-TEE) |
| `boot.img` | boot @ 1M (4M) | zImage + DTB + resource (FIT) |
| `rootfs.ubi` | rootfs @ 5M (rest, ~251M) | UBIFS `rootfs` volume (autoresize, free-space fixup) |
| **`flash.img`** | whole flash @ 0 | all of the above but download.bin, at their offsets, gaps 0xFF |
| `env-sd.img` | SD env @ 0 (32K) | U-Boot env (`blkdevparts`, `sys_bootargs`, `silent`, `bootdelay`) |
| `rootfs.ext4` | SD rootfs @ 5M+32K (rest) | ext4 rootfs, 123 MiB (fills sdcard.img to 128 MiB) |
| **`sdcard.img`** | whole SD card @ 0 | env-sd, idblock, uboot, boot, rootfs.ext4; 128 MiB, sparse, no partition table |

Partitions and bootargs come from `board/luckfox-pico-pro-max/env.txt` (NAND) and `env-sd.txt` (SD), which also set
`silent=1` (quiet U-Boot console) and `bootdelay=1`; `post-image.sh`
builds `env.img` + `flash.img` and `env-sd.img` + `sdcard.img` from them. NAND: ID `EF AA 22`, 2048 blocks × 64
pages × 2048 B, 128 KiB erase blocks, 128 B OOB, on-die ECC.

## Flashing

Maskrom: unplug, hold **BOOT**, plug USB-C, release. Then `make flash`, or on another PC unpack the
`make flash-bundle` tarball and run `sudo ./flash.sh` (needs `libusb-1.0-0`, maybe a udev rule for vendor `2207`).

`flash.sh` checks `SHA256SUMS`, loads `download.bin`, **erases the whole NAND**, writes `flash.img` at sector 0 and
resets. The erase must be `ERASE_LBA` (`el 0 -1`): stock `rkdeveloptool ef` doesn't erase this NAND, and stale UBI
data after `rootfs.ubi` panics the kernel. Hence the patched `rkdeveloptool` (`bleifrei/rkdeveloptool` 1.32-el, in
`dl/rkdeveloptool/`). `make flash FLASH_ARGS=-n` skips the erase.

## SD card

```sh
sudo dd if=output/images/sdcard.img of=/dev/sdX bs=1M conv=fsync status=progress
```

`make sd-card-bundle` packs `sdcard.img` with `SDCARD.txt` and `SHA256SUMS` for writing the card on another PC, plus
`download.bin` and `rkdeveloptool` for the NAND erase.

Layout as in the Luckfox SDK: no MBR, the env at sector 0 carries `blkdevparts=mmcblk1:…` and the kernel parses it
(`CONFIG_CMDLINE_PARTITION`); the boot ROM finds idblock at 32K. Root is `/dev/mmcblk1p5` (ext4, `rootwait`). The
image is 128 MiB (sparse on disk; `dd` still writes all of it). The rootfs partition runs to the end of the card,
but the filesystem stays 123 MiB. If the board still boots from NAND, erase it first (`rkdeveloptool el 0 -1` in
Maskrom).

## First boot after flashing

Slower than later boots: the first read-write mount relocates the 0xFF pages the loader wrote as programmed
(`mkfs.ubifs -F`), and dropbear generates its host keys. `dmesg | grep -iE 'ubi|ubifs'` should show no warnings.

## Logging in

- UART2 (`ttyFIQ0`), 115200 8N1, user `root`, no password
- USB-C CDC ACM (`/dev/ttyACM0`), same login
- SSH `root@<eth0 address>`, no password (dropbear `-B`, **development only**)

## Checking a board

1. UART2 shows the kernel boot and a root login works (the DDR blob is silenced and U-Boot runs with `silent=1`)
2. `/proc/meminfo`: ~128 MB (Pro) / ~256 MB (Max)
3. `/proc/mtd`: 5 partitions; `df -h /`: ~240 MB; UBI clean in `dmesg`
4. eth0 gets DHCP; SSH works
5. USB-C: the host sees `ttyACM0` with a login prompt
6. `/dev/i2c-3`, `/dev/ttyS4` exist; an SD card mounts
7. cpufreq lists 408000–1200000; `/sys/class/thermal/thermal_zone0/temp` reads
8. `pidof watchdog` returns a PID; `kill -STOP $(pidof watchdog)` resets the board within ~60 s

## Changing things

| What | Where | Then |
|---|---|---|
| Buildroot options / packages | `make menuconfig` | `make savedefconfig`, `make` |
| Kernel options | `board/luckfox-pico-pro-max/linux.defconfig` | `make linux-dirclean && make` |
| U-Boot options | `configs/rv1106_defconfig` in the U-Boot tree (push, then bump the tarball) | `make uboot-dirclean && make` |
| BusyBox options | `board/luckfox-pico-pro-max/busybox.fragment` | `make busybox-dirclean && make` |
| Pins / peripherals | `board/luckfox-pico-pro-max/dts/rockchip/rv1106g-luckfox-pico-pro-max.dts` | `make linux-rebuild && make` |
| Partitions / bootargs | `board/luckfox-pico-pro-max/env.txt` (NAND), `env-sd.txt` (SD) | `make` |
| Rootfs files | `board/luckfox-pico-pro-max/rootfs-overlay/` | `make` |
| Kernel / U-Boot version | tarball URL **and** its `.hash` | `make <pkg>-dirclean && make` |
| rkbin version / DDR blob settings | `HOST_RKBIN_VERSION` **and** `rkbin.hash`; `package/rkbin/ddrbin_param.txt` | `make host-rkbin-dirclean uboot-rebuild && make` |

`*-rebuild` doesn't pick up config changes; use `*-dirclean`. The rkbin blobs are packed in U-Boot's post-build hook,
so an rkbin change needs `uboot-rebuild` too. Then re-flash.

## Sources and downloads

| Component | Source | Pin | Hash |
|---|---|---|---|
| Buildroot | buildroot.org tarball | 2026.11 | `Makefile` (`BR_SHA256`) |
| Kernel | `rockchip-linux/kernel` `develop-6.12` | `470f9dcc` (Linux 6.12.69) | `board/…/patches/linux/linux.hash` |
| U-Boot | `bleifrei/luckfox-pico-uboot` `v5-rv1106` | `2032e578` (2025.04 base) | `board/…/patches/uboot/uboot.hash` |
| rkbin | `rockchip-linux/rkbin`, 6 single files | `3e288fe8` (2026-06-26) | `package/rkbin/rkbin.hash` |
| Kernel headers | from the kernel tarball | same as kernel (6.12.69) | `board/…/patches/linux-headers/linux-headers.hash` (= `linux.hash`) |
| rkdeveloptool | `bleifrei/rkdeveloptool` release (adds `el`) | 1.32-el | `Makefile` (`RKDEVELOPTOOL_SHA256`) |

Downloads go to `dl/`, which survives deleting `buildroot-*/` and `output/` and can be copied between machines.
Every download must match a sha256 (`BR2_DOWNLOAD_FORCE_CHECK_HASHES=y`), so update the `.hash` with the commit.

## How it's put together

```
Makefile                      wrapper: fetches Buildroot, O=output, BR2_EXTERNAL=., flash targets
external.desc / external.mk   BR2_EXTERNAL "LUCKFOX_PICO"; U-Boot packing and kernel boot.img hooks
configs/luckfox_pico_pro_max_spinand_defconfig
package/rkbin/                host-rkbin: RV1106 blobs, boot_merger, ddrbin_tool.py
  ddrbin_param.txt            DDR blob settings (UART off)
board/luckfox-pico-pro-max/
  linux.defconfig             kernel config
  busybox.fragment            on top of Buildroot's BusyBox config
  dts/rockchip/               board DTS
  env.txt                     mtdparts + sys_bootargs + silent/bootdelay (NAND)
  env-sd.txt                  blkdevparts + sys_bootargs + silent/bootdelay (SD card)
  post-build.sh               ttyGS0 getty
  post-image.sh               env.img + flash.img, env-sd.img + sdcard.img
  flash.sh / FLASHING.txt     USB flashing (also in the flash bundle)
  SDCARD.txt                  SD card instructions (in the SD card bundle)
  rootfs-overlay/             dropbear args, S30usbgadget, S35keepmac, soc-id
  patches/                    BR2_GLOBAL_PATCH_DIR: hashes, kernel patches
```

**Toolchain and system.** Cortex-A7, NEON-VFPv4, EABIhf; glibc, gcc 15.3.0, binutils 2.46, headers 6.12.69 (from the kernel), no C++;
`-O3`; NLS off. Hostname `p1w`, empty root password.

**Kernel.** Luckfox's `luckfox_rv1106_linux_defconfig` ported to 6.12 and trimmed to what the board uses (no
camera, display, sound, WiFi, USB host, input, modules, CMA, debugfs, …), plus the USB ACM gadget. LZ4 zImage
(fast to decompress, well within 4 MiB). Kernel patches in `patches/linux/` stop vendor drivers (dwmac-rk,
fiq_debugger, inno-usb2) logging errors for clocks, delays and IRQs RV1106 lacks. `external.mk` drops the logo
BMPs (they need Python 2) and builds boot.img with the kernel's `make <dts>.img BOOT_ITS=boot.its`.

**Device tree.** Includes only `rv1106.dtsi`. Enabled: gmac, fiq-debugger (UART2), i2c3 (M1), sdmmc (card detect,
hot-plug), USB (`peripheral`, no charger detection), rng, rtc, sfc (75 MHz quad), tsadc, uart4 (M1), watchdog.
`vdd_arm` is the fixed 0.9 V rail; cpufreq is capped at 1.2 GHz. U-Boot fills in the memory node, so one DTB fits
both boards.

**U-Boot.** The U-Boot tree's `rv1106_defconfig` as is (no fragment here): `ROCKCHIP_SFC_IOMUX=y`, Rockchip's SPI
NAND driver selection (SPL must fit 160 KiB SRAM), and UART2 on M1 (`ROCKCHIP_UART_MUX_SEL_M=1`) with
`ROCKCHIP_PRELOADER_SERIAL` off, so SPL sets up the console itself. A post-build hook in `external.mk` runs
Rockchip's `fit.sh` to make `uboot.img`, `download.bin` and `idblock.img`. ENVF passes `mtdparts` and
`sys_bootargs` from `env.img` to the kernel.

**rkbin.** `host-rkbin` fetches the RV1106 blobs (DDR init, usbplug; the SPL is U-Boot's own) and tools file by file and runs `ddrbin_tool.py` with
`ddrbin_param.txt` (`uart id=0xf`), so the DDR init blob prints nothing. Without the SPL console setup above the
board then looks dead on UART2. Check a blob with `ddrbin_tool.py rv1106 -g out.txt <blob>` (expect `uart id=15`).

**Rootfs.** UBI (PEB 128 KiB, sub-page 2048, LEB 0x1f000, lzo), one autoresize `rootfs` volume, no fastmap (autoresize
leaves no free PEBs). Gettys on `ttyFIQ0` and `ttyGS0`; eth0 via ifupdown + udhcpc (`S35keepmac` sets the MAC from the
SoC's OTP ID, printed by `soc-id`: `10:DC:B6:9` + 20 bits of its SHA-256); dropbear `-B`; USB ACM gadget `g1`
(1d6b:0104, serial number from `soc-id`). BusyBox `watchdog` pings the hardware watchdog every 5 s (60 s timeout).

## Known issues

- Rockchip packing runs from a Buildroot hook, outside Rockchip's build flow
- `-(rootfs)` in mtdparts: fixed sizes are the safe fallback
- boot.img must stay ≤ 4 MiB (`post-image.sh` checks; 2.7 MiB with LZ4)
