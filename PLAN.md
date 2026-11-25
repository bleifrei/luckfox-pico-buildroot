# Luckfox Pico Pro/Max minimal Buildroot: design and decisions

A BR2_EXTERNAL tree for the Luckfox Pico **Pro** (RV1106G2, 128 MB) and **Max** (RV1106G3, 256 MB): one image for
both, booting from the onboard 256 MB SPI NAND. Build, flash and login: [README.md](README.md).

## Goals

- Upstream Buildroot as a BR2_EXTERNAL tree, with a glibc toolchain built by Buildroot
- One image for Pro and Max, SPI NAND boot only
- Vendor kernel and U-Boot from `rockchip-linux`, loader blobs from `rockchip-linux/rkbin`
- Minimal rootfs: BusyBox, Ethernet + DHCP, dropbear SSH, USB ACM gadget, SD card mounting
- No camera/ISP, video encoder, RGA, NPU, audio or display; no CMA reservation
- Everything pinned (commit SHAs, sha256) into `dl/`, which survives deleting the build trees

## Pinned sources

| Component | Source | Pin | Hash |
|---|---|---|---|
| Buildroot | buildroot.org tarball | 2026.02.3 (LTS) | `Makefile` (`BR_SHA256`) |
| Kernel | `rockchip-linux/kernel` `develop-5.10`, GitHub archive | `95a3ad83` (Linux 5.10.252) | `board/…/patches/linux/linux.hash` |
| U-Boot | `rockchip-linux/u-boot` `next-dev`, GitHub archive | `1c535d65` (2017.09 base) | `board/…/patches/uboot/uboot.hash` |
| rkbin | `rockchip-linux/rkbin`, 7 single files | `3e288fe8` (2026-06-26) | `package/rkbin/rkbin.hash` |
| Kernel headers | kernel.org 5.10.257 (Buildroot default) | 5.10.257 | `board/…/patches/linux-headers/linux-headers.hash` |
| rkdeveloptool | `bleifrei/rkdeveloptool` release (adds `el`) | 1.32-el | `Makefile` (`RKDEVELOPTOOL_SHA256`) |

`BR2_DOWNLOAD_FORCE_CHECK_HASHES=y`: every download needs a matching sha256. When changing a kernel or U-Boot commit,
update its `.hash` in the same change.

## Layout

```
Makefile                      wrapper: downloads/verifies Buildroot, O=output, BR2_EXTERNAL=., flash targets
external.desc / external.mk   BR2_EXTERNAL "LUCKFOX_PICO"; external.mk has the packing + kernel hooks
external.mk hooks             U-Boot/Rockchip packing, kernel boot.img, gcc-wrapper/logo drop
Config.in                     sources the local packages' Config.in
configs/luckfox_pico_pro_max_spinand_defconfig
package/rkbin/                host-rkbin: RV1106 blobs + boot_merger (rkbin.mk, rkbin.hash)
board/luckfox-pico-pro-max/
  linux.defconfig             kernel config: base + kernel-defconfig.diff + decisions
  uboot.config                U-Boot config: rv1106_defconfig + decisions
  busybox.config              BusyBox config: Buildroot default + decisions
  dts/rv1106g-luckfox-pico-pro-max.dts   self-contained board DTS
  env.txt                     ENVF env: mtdparts + sys_bootargs
  post-build.sh               ttyGS0 getty; post-image.sh: env.img + flash.img
  flash.sh / FLASHING.txt     USB flashing (ERASE_LBA erase via patched rkdeveloptool)
  rootfs-overlay/             /etc/default/dropbear, /etc/init.d/S30usbgadget, S35keepmac
  patches/                    BR2_GLOBAL_PATCH_DIR: hashes for linux, uboot, linux-headers
  kernel-defconfig.diff / buildroot-defconfig.diff / dts.diff   input patches (reference)
```

## Toolchain and system

- Cortex-A7, NEON-VFPv4, EABIhf; glibc, gcc 14.3.0, binutils 2.44, headers 5.10, **no C++**
- `BR2_OPTIMIZE_3`; NLS off (English-only); hostname `p1w`, empty root password
- Packages: BusyBox, ntp, bash, time, nano, host-dtc, dropbear; no target filesystem tools
- `BR2_DL_DIR="$(BR2_EXTERNAL_LUCKFOX_PICO_PATH)/dl"` (same with or without the wrapper)

## Kernel

`rockchip-linux/kernel` `95a3ad83`, `linux.defconfig` (base + `kernel-defconfig.diff` + decisions), XZ zImage, DTB
from the board DTS. The diff strips SCSI/UFS, WiFi, keys/touchscreen, media/V4L/ISP/sensors, DRM/display,
RGA/RVE/DVBM, sound, USB host, fbtft/rtl8723bs, SARADC, CSI DPHY, ANDROID, ext4/vfat/exfat/jffs2/squashfs/NFS, NLS
and the DMA-BUF CMA heap, and adds USB gadget configfs ACM.

Decisions: OTP, ext4/vfat, IKCONFIG on; `PHY_ROCKCHIP_MIPI_RX`, `OF_OVERLAY`, `ROCKCHIP_AMP`, `KSM`, `MTD_SPI_NOR`,
`BLK_DEV_LOOP`, `IIO`, `WERROR` off; the later vendor networking/extras off; `CMA_SIZE_MBYTES=0` (no reservation).
boot.img: `LINUX_POST_BUILD_HOOKS` runs the kernel's `make <dts>.img BOOT_ITS=boot.its` (mkimg → `resource.img` with
just the DTB, and a FIT with zImage + DTB + resource via host-uboot-tools).

## Device tree

`dts/rv1106g-luckfox-pico-pro-max.dts`: self-contained, includes only `rv1106.dtsi`. No camera/NPU/encoder/RGA/MPP/
audio/SPI display. Enabled: gmac, fiq-debugger (UART2 console), i2c3 (M1 → `/dev/i2c-3`), sdmmc, usb (phy + dwc3,
`peripheral`), rng, rtc, sfc (SPI NAND, 75 MHz quad read), tsadc, uart4 (M1 → `/dev/ttyS4`). I2C1/UART3/SPI0
disabled; DHT11 removed. No memory node — U-Boot fixes it up, so one DTB serves both boards.

## U-Boot and boot chain

`rockchip-linux/u-boot` `1c535d65`, `uboot.config` (= `rv1106_defconfig` + decisions): `ROCKCHIP_SFC_IOMUX=y` (from
`rk-sfc.config`), Rockchip's SPI NAND vendor selection (SPL must fit 160 KiB SRAM), `KCFLAGS=-Wno-error`. Packing
(`UBOOT_POST_BUILD_HOOKS`) copies host-rkbin and runs Rockchip's `fit.sh --ini-trust RV1106TOS.ini --ini-loader
RV1106MINIALL.ini --chip RV1106 --spl-new`:

| Image | Content |
|---|---|
| `download.bin` | DDR init + usbplug + our SPL (USB loader, RAM only) |
| `idblock.img` | DDR init + our SPL |
| `uboot.img` | FIT: U-Boot + DTB + OP-TEE, lzma |

`env.img` is `mkenvimage -s 0x40000 -p 0x0 env.txt`; U-Boot's ENVF passes `mtdparts` and `sys_bootargs` to the kernel.

## SPI NAND layout

`mtdparts=spi-nand0:256K(env),256K@256K(idblock),512K(uboot),4M(boot),-(rootfs)`
`sys_bootargs= ubi.mtd=4 root=ubi0:rootfs rootfstype=ubifs`

| # | Partition | Offset | Size | Image |
|---|---|---|---|---|
| 0 | env | 0 | 256K | env.img |
| 1 | idblock | 256K | 256K | idblock.img |
| 2 | uboot | 512K | 512K | uboot.img |
| 3 | boot | 1M | 4M | boot.img |
| 4 | rootfs | 5M | rest (~251M) | rootfs.ubi |

No oem/userdata partitions; rootfs is `-` (not a fixed size). Flash: Winbond W25N02KVZE (ID `EF AA 22`), 2048 blocks ×
64 pages × 2048 B, 128 KiB erase blocks, 128 B OOB, on-die ECC.

## Rootfs

- UBI (PEB 128 KiB, sub-page 2048, LEB 0x1f000, min I/O 2048, lzo), one autoresize `rootfs` volume → `rootfs.ubi`,
  built with `mkfs.ubifs -F`. Fastmap is off (autoresize leaves no free PEBs) → full attach scan (~220 ms).
- getty on `ttyFIQ0`; eth0 via DHCP (ifupdown + udhcpc; `S35keepmac` pins the MAC); dropbear `-B` (dev only)
- USB ACM gadget `g1` (1d6b:0104) with a `ttyGS0` getty

## Flashing

`flash.sh [-n] [-q] [-t rkdeveloptool|upgrade_tool] [-p] [IMAGES_DIR]`, `make flash FLASH_ARGS=…`: `db` → erase
(skip `-n`) → `wl 0 flash.img` (or per-partition) → `rd`. The erase must use USB opcode `ERASE_LBA` (0x25): the
patched `rkdeveloptool el 0 -1` if present, else an `upgrade_tool el 0 -1` in `PATH`, else stock `rkdeveloptool ef`
plus a read-back verify. The patched `rkdeveloptool` is a pinned release fetched into `dl/rkdeveloptool/`.
`make flash-bundle` → `output/luckfox-flash-<rev>.tgz` (images + flash.sh + rkdeveloptool + SHA256SUMS).

## Design decisions

- BR2_EXTERNAL on a downloaded upstream Buildroot tarball (not a fork or a patched vendor tree)
- One image for Pro and Max; SPI NAND boot only
- Kernel/U-Boot: `rockchip-linux` `develop-5.10` / `next-dev`
- Toolchain: Buildroot glibc, no C++; Buildroot 2026.02.3 LTS
- No media/NPU, no CMA reservation; OTP + ext4/vfat kept
- DTS: no runtime overlays; SD on the native SDMMC; SPI0 disabled
- Packages: BusyBox + ntp/bash/time/nano/dropbear; no fs tools; empty root password with dropbear `-B`
- Downloads in `dl/`, all hash-checked; flashing via the pinned patched `rkdeveloptool`

## Known issues

- UBI read-only after the first write → `BR2_TARGET_ROOTFS_UBIFS_OPTS="-F"` (needs a re-flash with erase)
- gcc 14 vs vendor code: `KCFLAGS=-Wno-error` (U-Boot) and `# CONFIG_WERROR is not set` (kernel); fallback gcc 13
- Rockchip packing from a Buildroot hook runs outside Rockchip's own build flow
- SPL size (160 KiB): keep Rockchip's vendor selection; next lever is dropping SD boot from SPL
- `-(rootfs)` in mtdparts: fixed sizes are the safe fallback
- boot.img ≤ 4 MiB (flash.sh checks; ~3 MiB)

## Verification

1. UART (UART2, 115200) shows SPL → U-Boot → kernel; login as root
2. `cat /proc/meminfo`: ~128 MB (Pro) / ~256 MB (Max)
3. `cat /proc/mtd`: 5 partitions; `df -h /`: rootfs ~240 MB; dmesg UBI clean
4. eth0 gets DHCP; `ssh root@<ip>` works
5. USB-C: host sees `ttyACM0` with a login prompt
6. `/dev/i2c-3`, `/dev/ttyS4` exist; SD card mounts (vfat/ext4)
7. cpufreq `scaling_available_frequencies`; `/sys/class/thermal/thermal_zone0/temp`
8. `zcat /proc/config.gz | grep -E 'NETFILTER|WIREGUARD'` shows nothing
