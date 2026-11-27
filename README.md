# Luckfox Pico Pro/Max minimal Buildroot

BR2_EXTERNAL tree for the Luckfox Pico **Pro** (RV1106G2, 128 MB) and **Max** (RV1106G3, 256 MB): one image for
both, booting from the onboard 256 MB SPI NAND (Winbond W25N02KVZE). Upstream Buildroot 2026.02.3 (LTS), a glibc
toolchain built by Buildroot, kernel 6.12 / U-Boot from `rockchip-linux`.

Builds, flashes, and boots to init. What's in the image: BusyBox, Ethernet with DHCP, dropbear SSH, a USB-C serial
console (ACM gadget), I2C3, UART4, SD card (ext4/vfat), plus bash, nano, ntp, time. No camera, NPU, video encoder,
audio or display.

## Host requirements

Linux x86_64 with ~14 GB free on a real disk, and the
[Buildroot mandatory packages](https://buildroot.org/downloads/manual/manual.html#requirement-mandatory):
`make gcc g++ patch perl python3 rsync bc cpio unzip wget file tar bzip2 gzip which sed`.
For flashing: `make rkdeveloptool` downloads a pinned, patched `rkdeveloptool`; the flashing PC needs the
`libusb-1.0-0` runtime.

## Build

```sh
make                # everything: toolchain, kernel, U-Boot, rootfs, images
make flash-bundle   # output/luckfox-flash-<rev>.tgz for flashing on another PC
make toolchain      # only the cross toolchain
make source         # only download (into dl/, hash-checked)
```

The first `make` downloads and verifies Buildroot, applies `configs/luckfox_pico_pro_max_spinand_defconfig`, and
runs Buildroot with `O=output/`, `BR2_DL_DIR=dl/`, `BR2_EXTERNAL=.` — all overridable (`make O=… BR2_DL_DIR=…`). The
defconfig is re-applied whenever it's newer than `output/.config` (unsaved `menuconfig` changes are lost; run `make
savedefconfig` first). Every other target goes to Buildroot (`menuconfig`, `savedefconfig`, `linux-dirclean`, …). The
cross compiler is in `output/host/bin/arm-buildroot-linux-gnueabihf-*`.

## Output (`output/images/`)

| File | Partition | Content |
|---|---|---|
| `download.bin` | (RAM, USB only) | USB loader: DDR init + usbplug + SPL |
| `env.img` | env @ 0 (256K) | U-Boot env (`mtdparts`, `sys_bootargs`) |
| `idblock.img` | idblock @ 256K (256K) | DDR init + SPL |
| `uboot.img` | uboot @ 512K (512K) | U-Boot + DTB + OP-TEE (FIT, lzma) |
| `boot.img` | boot @ 1M (4M) | zImage + DTB + resource (FIT) |
| `rootfs.ubi` | rootfs @ 5M (rest, ~251M) | UBIFS `rootfs` volume (autoresize, free-space fixup) |
| **`flash.img`** | whole flash @ 0 | all of the above except download.bin, at their offsets, gaps 0xFF |

The partitions come from `board/luckfox-pico-pro-max/env.txt`:
`mtdparts=spi-nand0:256K(env),256K@256K(idblock),512K(uboot),4M(boot),-(rootfs)` and
`sys_bootargs= ubi.mtd=4 root=ubi0:rootfs rootfstype=ubifs`. `post-image.sh` builds `env.img` and `flash.img` from
it. No oem/userdata partitions. The flash is a Winbond W25N02KVZE (ID `EF AA 22`): 2048 blocks × 64 pages × 2048 B,
128 KiB erase blocks, 128 B OOB, on-die ECC.

## Flashing

Two files: `download.bin` (the USB loader, RAM only) and `flash.img` (the whole SPI NAND).

**Build machine:** `make flash`. **Another PC:** `make flash-bundle` → `output/luckfox-flash-<rev>.tgz` with
`download.bin`, `flash.img`, `flash.sh`, `FLASHING.txt`, `SHA256SUMS` and the patched `rkdeveloptool`; unpack and
`sudo ./flash.sh` (needs `libusb-1.0-0`; maybe a udev rule for USB vendor `2207`). Maskrom: unplug, hold **BOOT**,
plug USB-C, release.

`flash.sh` verifies `SHA256SUMS`, loads `download.bin`, **erases the whole SPI NAND**, writes `flash.img` at sector 0
and resets. The erase must use USB opcode `ERASE_LBA` (`el 0 -1`): stock `rkdeveloptool ef` doesn't erase this NAND,
and stale UBI data after `rootfs.ubi` makes the kernel panic. That's why it uses the patched `rkdeveloptool`
(`bleifrei/rkdeveloptool` 1.32-el, fetched into `dl/rkdeveloptool/`). `make flash FLASH_ARGS=-n` skips the erase.
By hand: `rkdeveloptool db download.bin; rkdeveloptool el 0 -1; rkdeveloptool wl 0 flash.img; rkdeveloptool rd`.

## First boot after flashing

Slower than later boots, expected: the loader writes the image's 0xFF pages as programmed, so the image uses
`mkfs.ubifs -F` and the first read-write mount relocates them; UBI attach scans the partition (~220 ms; fastmap is
off); dropbear generates its host keys. Check `dmesg | grep -iE 'ubi|ubifs'` shows no warnings.

## Logging in

- UART2 (`ttyFIQ0`), 115200 8N1, user `root`, no password
- USB-C CDC ACM serial (`/dev/ttyACM0`), same login
- SSH: `ssh root@<eth0 dhcp address>`, no password (dropbear `-B`; **development only**)

## Checking a board

1. UART shows SPL → U-Boot → kernel; login as root
2. `cat /proc/meminfo`: ~128 MB (Pro) / ~256 MB (Max)
3. `cat /proc/mtd`: 5 partitions; `df -h /`: rootfs ~240 MB; `dmesg` UBI clean
4. eth0 gets DHCP; `ssh root@<ip>` works
5. USB-C: the host sees `ttyACM0` with a login prompt
6. `/dev/i2c-3`, `/dev/ttyS4` exist; an SD card mounts (vfat/ext4)
7. cpufreq `scaling_available_frequencies` lists 408000–1200000; `/sys/class/thermal/thermal_zone0/temp`

## Changing things

| What | Where | Then |
|---|---|---|
| Buildroot options / packages | `make menuconfig` | `make savedefconfig`, `make` |
| Kernel options | `board/luckfox-pico-pro-max/linux.defconfig` | `make linux-dirclean && make` |
| U-Boot options | `board/luckfox-pico-pro-max/uboot.config` | `make uboot-dirclean && make` |
| BusyBox options | `board/luckfox-pico-pro-max/busybox.fragment` (on top of Buildroot's default) | `make busybox-dirclean && make` |
| Pins / peripherals | `board/luckfox-pico-pro-max/dts/rockchip/rv1106g-luckfox-pico-pro-max.dts` | `make linux-rebuild && make` |
| Partitions / bootargs | `board/luckfox-pico-pro-max/env.txt` (`flash.img` follows it) | `make` |
| Rootfs files | `board/luckfox-pico-pro-max/rootfs-overlay/` | `make` |
| Kernel / U-Boot / rkbin version | tarball URL in the defconfig or `HOST_RKBIN_VERSION`, **and** the matching `.hash` | `make <pkg>-dirclean && make` |

Config changes aren't picked up by `*-rebuild`; use `*-dirclean`. Then re-flash.

## Sources and downloads

| Component | Source | Pin | Hash |
|---|---|---|---|
| Buildroot | buildroot.org tarball | 2026.02.3 (LTS) | `Makefile` (`BR_SHA256`) |
| Kernel | `rockchip-linux/kernel` `develop-6.12`, GitHub archive | `470f9dcc` (Linux 6.12.69) | `board/…/patches/linux/linux.hash` |
| U-Boot | `rockchip-linux/u-boot` `next-dev`, GitHub archive | `1c535d65` (2017.09 base) | `board/…/patches/uboot/uboot.hash` |
| rkbin | `rockchip-linux/rkbin`, 7 single files | `3e288fe8` (2026-06-26) | `package/rkbin/rkbin.hash` |
| Kernel headers | kernel.org (Buildroot default) | 6.12.91 | `board/…/patches/linux-headers/linux-headers.hash` |
| rkdeveloptool | `bleifrei/rkdeveloptool` release (adds `el`) | 1.32-el | `Makefile` (`RKDEVELOPTOOL_SHA256`) |

Everything downloads to `dl/` (`BR2_DL_DIR` is set in the defconfig). It survives deleting `buildroot-*/` and
`output/`, and can be copied between machines. Every download must match a sha256
(`BR2_DOWNLOAD_FORCE_CHECK_HASHES=y`): when changing a kernel or U-Boot commit, update its `.hash` in the same change.

## How it's put together

```
Makefile                      wrapper: downloads/verifies Buildroot, O=output, BR2_EXTERNAL=., flash targets
external.desc / external.mk   BR2_EXTERNAL "LUCKFOX_PICO"; U-Boot packing and kernel boot.img hooks
configs/luckfox_pico_pro_max_spinand_defconfig
package/rkbin/                host-rkbin: RV1106 blobs + boot_merger
board/luckfox-pico-pro-max/
  linux.defconfig             kernel config
  uboot.config                U-Boot config: rv1106_defconfig + decisions
  busybox.fragment            BusyBox changes on top of Buildroot's default config
  dts/rockchip/               self-contained board DTS
  env.txt                     ENVF env: mtdparts + sys_bootargs
  post-build.sh               ttyGS0 getty
  post-image.sh               env.img + flash.img
  flash.sh / FLASHING.txt     USB flashing (copied into the flash bundle)
  rootfs-overlay/             /etc/default/dropbear, /etc/init.d/S30usbgadget, S35keepmac
  patches/                    BR2_GLOBAL_PATCH_DIR: hashes for linux, uboot, linux-headers; kernel patches
```

**Toolchain and system.** Cortex-A7, NEON-VFPv4, EABIhf; glibc, gcc 14.3.0, binutils 2.44, headers 6.12, no C++;
`BR2_OPTIMIZE_3`; NLS off. Hostname `p1w`, empty root password. Packages: BusyBox, ntp, bash, time, nano, dropbear;
no target filesystem tools.

**Kernel.** `linux.defconfig` is Luckfox's `luckfox_rv1106_linux_defconfig`, trimmed: no SCSI/UFS, WiFi,
keys/touchscreen, media/V4L/ISP/sensors, DRM/display, RGA/RVE/DVBM, sound, USB host, fbtft/rtl8723bs, SARADC, CSI
DPHY, ANDROID, exfat/jffs2/squashfs/NFS, NLS or the DMA-BUF CMA heap, and no CMA reservation
(`CMA_SIZE_MBYTES=0`); USB gadget configfs ACM added. XZ zImage. The commented "Decisions" section at the end of
`linux.defconfig` overrides the base:
- on: OTP (`NVMEM_ROCKCHIP_OTP`), ext4/vfat, IKCONFIG, `ROCKCHIP_OPP` + `PM_DEVFREQ` (6.12's cpufreq needs them);
  Winbond SPI NAND set explicitly
- off: modules, VT, keyboard + SERIO, wireless, swap, initrd + RAM disk, debug info, gadgetfs, Android gadget
  uevents, `I2C_GPIO`, `SPI_SLAVE`, HID, `LEGACY_TIOCSTI`, `PHY_ROCKCHIP_MIPI_RX`, `OF_OVERLAY`, `ROCKCHIP_AMP`,
  `KSM`, `IOSCHED_BFQ`, MTD vendor storage, `MTD_SPI_NOR`, `BLK_DEV_LOOP`, `IIO`, `WERROR`, GPIO/PWM regulators,
  power supply class, firmware loader, mtdblock/ubiblock, UBIFS zlib and xattrs, cmdline block partitions, Rockchip
  debug procfs files, and the networking/USB gadget options later vendor configs added (netfilter, WireGuard,
  NCM/ECM, …)
- DWC3 is built peripheral-only (`USB_DWC3_GADGET`)

Ported from 5.10 with the same drivers: `EXPERT` is set directly (6.12's `EMBEDDED` no longer selects it), and
`ARM_PAN` stays off as before. Small kernel patches (`patches/linux/`) stop vendor drivers
(dwmac-rk, fiq_debugger, inno-usb2 PHY) logging errors for clocks, delays and IRQs RV1106 doesn't have. `external.mk` deletes the logo BMPs (they need Rockchip's Python 2 `bmpconvert`), then builds boot.img with the
kernel's own `make <dts>.img BOOT_ITS=boot.its` (resource.img with only the DTB, FIT via host-uboot-tools).

**Device tree.** `dts/rockchip/rv1106g-luckfox-pico-pro-max.dts` (`BR2_LINUX_KERNEL_CUSTOM_DTS_DIR`, so it lands in
the kernel's `arch/arm/boot/dts/rockchip/`) includes only `rv1106.dtsi`. Enabled: gmac, fiq-debugger
(UART2 console), i2c3 (M1 → `/dev/i2c-3`), sdmmc, usb (phy + dwc3, `peripheral`), rng, rtc, sfc (SPI NAND, 75 MHz
quad read), tsadc, uart4 (M1 → `/dev/ttyS4`). I2C1/UART3/SPI0 disabled. `vdd_arm` is the board's fixed ~0.9 V
rail (Luckfox's DTS gave it a range, which broke cpufreq), and cpufreq is capped at 1.2 GHz (408 MHz–1.2 GHz). No memory node: U-Boot fixes it up, so one
DTB serves both boards.

**U-Boot.** `uboot.config` is `rv1106_defconfig` plus `ROCKCHIP_SFC_IOMUX=y` (from `rk-sfc.config`), with
Rockchip's SPI NAND vendor driver selection (the SPL must fit 160 KiB SRAM) and `KCFLAGS=-Wno-error`. A post-build
hook in `external.mk` copies host-rkbin to `../rkbin` and runs Rockchip's `fit.sh --ini-trust RV1106TOS.ini
--ini-loader RV1106MINIALL.ini --chip RV1106 --spl-new` to make `uboot.img`, `download.bin` and `idblock.img`.
U-Boot's ENVF reads `mtdparts` and `sys_bootargs` from `env.img` and passes them to the kernel.

**Rootfs.** UBI (PEB 128 KiB, sub-page 2048, LEB 0x1f000, min I/O 2048, lzo), one autoresize `rootfs` volume, made
with `mkfs.ubifs -F`. Fastmap is off (autoresize leaves no free PEBs). getty on `ttyFIQ0`; eth0 via DHCP (ifupdown +
udhcpc; `S35keepmac` pins the MAC); dropbear `-B`; USB ACM gadget `g1` (1d6b:0104) with a `ttyGS0` getty.

## Known issues

- gcc 14 vs vendor code: `KCFLAGS=-Wno-error` (U-Boot) and `# CONFIG_WERROR is not set` (kernel); fallback gcc 13
- SPL size (160 KiB): keep Rockchip's vendor driver selection; the next lever is dropping SD boot from SPL
- Rockchip packing runs from a Buildroot hook, outside Rockchip's own build flow
- `-(rootfs)` in mtdparts: fixed sizes are the safe fallback
- boot.img must stay ≤ 4 MiB (`post-image.sh` checks; ~3 MiB now)
