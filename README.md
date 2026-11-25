# Luckfox Pico Pro/Max minimal Buildroot

BR2_EXTERNAL tree for the Luckfox Pico **Pro** (RV1106G2, 128 MB) and **Max** (RV1106G3, 256 MB): one image for
both, booting from the onboard 256 MB SPI NAND (Winbond W25N02KVZE). Upstream Buildroot 2026.02.3 (LTS), a glibc
toolchain built by Buildroot, kernel 5.10 / U-Boot from `rockchip-linux`. Design and decisions: [PLAN.md](PLAN.md).

Builds, flashes, and boots to init. What's in the image: BusyBox, Ethernet with DHCP, dropbear SSH, a USB-C serial
console (ACM gadget), I2C3, UART4, SD card (ext4/vfat), plus bash, nano, ntp, time. No camera, NPU, video encoder,
audio or display.

## Host requirements

Linux x86_64 with ~10 GB free on a real disk, and the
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
| `uboot.img` | uboot @ 512K (512K) | U-Boot + OP-TEE (FIT) |
| `boot.img` | boot @ 1M (4M) | zImage + DTB + resource (FIT) |
| `rootfs.ubi` | rootfs @ 5M (rest) | UBIFS `rootfs` volume (autoresize, free-space fixup) |
| **`flash.img`** | whole flash @ 0 | all of the above except download.bin, at their offsets, gaps 0xFF |

## Flashing

Two files: `download.bin` (the USB loader, RAM only) and `flash.img` (the whole SPI NAND; `post-image.sh` builds it
from `env.img`'s mtdparts offsets).

**Build machine:** `make flash`. **Another PC:** `make flash-bundle` → `output/luckfox-flash-<rev>.tgz` with
`download.bin`, `flash.img`, `flash.sh`, `FLASHING.txt`, `SHA256SUMS` and the patched `rkdeveloptool`; unpack and
`sudo ./flash.sh` (needs `libusb-1.0-0`; maybe a udev rule for USB vendor `2207`). Maskrom: unplug, hold **BOOT**,
plug USB-C, release.

`flash.sh` verifies `SHA256SUMS`, loads `download.bin`, **erases the whole SPI NAND** via USB opcode `ERASE_LBA`
(`el 0 -1`), writes `flash.img` at sector 0 and resets. It uses the patched `rkdeveloptool` if present, else an
`upgrade_tool` in `PATH`, else stock `rkdeveloptool` (`ef` + a read-back verify). Options (`FLASH_ARGS`): `-n` skip
the erase, `-t` force a tool, `-q` skip the verify, `-p` print the partition plan. By hand:
`rkdeveloptool db download.bin; rkdeveloptool el 0 -1; rkdeveloptool wl 0 flash.img; rkdeveloptool rd`.

## First boot after flashing

Slower than later boots, expected: the loader writes the image's 0xFF pages as programmed, so the image uses
`mkfs.ubifs -F` and the first read-write mount relocates them; UBI attach scans the partition (~220 ms; fastmap is
off); dropbear generates its host keys. Check `dmesg | grep -iE 'ubi|ubifs'` shows no warnings.

## Logging in

- UART2 (`ttyFIQ0`), 115200 8N1, user `root`, no password
- USB-C CDC ACM serial (`/dev/ttyACM0`), same login
- SSH: `ssh root@<eth0 dhcp address>`, no password (dropbear `-B`; **development only**)

## Changing things

| What | Where | Then |
|---|---|---|
| Buildroot options / packages | `make menuconfig` | `make savedefconfig`, `make` |
| Kernel options | `board/luckfox-pico-pro-max/linux.defconfig` | `make linux-dirclean && make` |
| U-Boot options | `board/luckfox-pico-pro-max/uboot.config` | `make uboot-dirclean && make` |
| BusyBox options | `board/luckfox-pico-pro-max/busybox.config` | `make busybox-dirclean && make` |
| Pins / peripherals | `board/luckfox-pico-pro-max/dts/rv1106g-luckfox-pico-pro-max.dts` | `make linux-rebuild && make` |
| Partitions / bootargs | `board/luckfox-pico-pro-max/env.txt` (flash.sh follows it) | `make` |
| Rootfs files | `board/luckfox-pico-pro-max/rootfs-overlay/` | `make` |
| Kernel / U-Boot / rkbin version | tarball URL in the defconfig or `HOST_RKBIN_VERSION`, **and** the matching `.hash` | `make <pkg>-dirclean && make` |

Config changes aren't picked up by `*-rebuild`; use `*-dirclean`. Then re-flash.

## Build notes

| Symptom | Cause | Fix |
|---|---|---|
| `linux-.tar.xz` 404 | stale `output/.config` | wrapper re-applies a newer defconfig |
| U-Boot `-Werror=maybe-uninitialized` | gcc 14 false positive + U-Boot's `-Werror` | `KCFLAGS=-Wno-error`; kernel `# CONFIG_WERROR is not set` |
| `spl/u-boot-spl.bin exceeds file size limit` | extra SPI NAND vendor drivers in SPL (160 KiB SRAM) | keep Rockchip's vendor selection |
| `cp: cannot stat …/host/share/rkbin` | dependency added too late in external.mk | explicit `$(UBOOT_TARGET_CONFIGURE): \| host-rkbin host-xz` |
| kernel `unknown assembler invoked` | Rockchip's Python 2 `gcc-wrapper.py` | deleted in a post-patch hook (with the logo BMPs) |
| `no mtdparts in env.img` | mkenvimage CRC bytes glued on by `strings` | flash.sh skips the CRC and splits on NULs |
| UBI read-only on first write | loader programs 0xFF pages | `mkfs.ubifs -F` |

## Downloads

Everything downloads to `dl/` (`BR2_DL_DIR` is set in the defconfig). It survives deleting `buildroot-*/` and
`output/`, and can be copied between machines. Every download must match a sha256
(`BR2_DOWNLOAD_FORCE_CHECK_HASHES=y`); hashes are in `board/luckfox-pico-pro-max/patches/` (kernel, U-Boot, headers)
and `package/rkbin/rkbin.hash`.
