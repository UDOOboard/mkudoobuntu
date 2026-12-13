# UDOO Neo Modern HAL OS Builder (`modern-hal` branch)

Modernized fork of `UDOOboard/mkudoobuntu` targeting **Debian 12 (`bookworm`) `armhf`** (or `trixie` / Ubuntu `jammy`), **mainline U-Boot (`v2025.01`)**, **mainline Linux 6.12 LTS**, and native **`MCIMX6X_M4` Cortex-M4 HAL** development.

## What Changed vs. Upstream `mkudoobuntu`
- **Modern OS & `systemd`:** Replaced Ubuntu 14.04 (`trusty`) + Upstart + dead `repository.udoo.org` with upstream Debian 12 `armhf` (`main contrib non-free non-free-firmware`) and clean `systemd` units.
- **Mainline U-Boot + Linux 6.12 LTS (`include/build-kernel-uboot.sh`):**
  - Compiles U-Boot `udoo_neo_defconfig` (`SPL` @ 1 KiB, `u-boot.img` @ 69 KiB) and Linux 6.12 LTS (`imx_v6_v7_defconfig` + `CONFIG_IMX_REMOTEPROC`, `CONFIG_RPMSG_CHAR`, `CONFIG_RPMSG_TTY`, `CONFIG_DRM_ETNAVIV`, `CONFIG_WL18XX`, `CONFIG_CAN_FLEXCAN`, `CONFIG_VF610_ADC`).
  - Uses standard `extlinux.conf` in a 128 MiB FAT32 `/boot` partition.
  - Caches U-Boot & kernel builds in `build-cache/` so rootfs rebuilds are fast.
- **M4 HAL Loader & Serial Bridge (`/dev/ttyMCC` without MCC kernel driver):**
  - Bundles `/usr/local/bin/udooneo-m4load` (avoids the `SRC_SCR` `m4p_rst` `0x1000` lockup) with passwordless `dialout` access and `udooneo-m4-autostart.service`.
  - Bundles `/usr/local/bin/m4-serial-bridge` + `udooneo-m4-serial.service`: bridges the lock-free shared-memory ring buffer at `0x84700000` (inside `reserved-memory` `m4_ddr@84000000`) to a real Linux PTY at **`/dev/ttyMCC`** — works on Linux 6.12 with `picocom`, `pyserial`, `CNCjs`, and Arduino IDE.
  - Bundles `/opt/udooneo-arduino-shm/install-arduino-shm.sh`: patches `arduino-core-udooneo` (`Serial` → SHM ring buffer via `shm_serial_override.cpp`) and wraps Arduino IDE 1.8.19's `liblistSerialsj.so` so `/dev/ttyMCC` appears in **Tools → Port**.
  - Pre-enables `avahi-daemon` (`udooneo.local`), `NetworkManager`, `ssh`, and serial console (`ttymxc0`).
  - `hal` flavour includes `gcc-arm-none-eabi`, `make`, `cmake`, `gdb-multiarch`, `picocom`.
  - `desktop` flavour adds lightweight Openbox/i3 + `etnaviv` Mesa + `x11vnc` + **Geany** (with M4 `filetypes.c` build rules) + **Code::Blocks** + `netsurf-gtk`.

## Build Instructions

### From macOS (Docker / OrbStack)
```bash
chmod +x build-docker.sh mkudoobuntu.sh
./build-docker.sh hal          # or: minimal | desktop
```

### From Linux Host
```bash
sudo ./mkudoobuntu.sh udoo-neo hal
```

### Options
```bash
NEO_VARIANT=full DISTRO=bookworm ./build-docker.sh desktop
```
- `NEO_VARIANT`: `basic`, `extended` (default), or `full`
- `DISTRO`: `bookworm` (default), `trixie`, or `jammy` (set `MIRROR=http://ports.ubuntu.com/ubuntu-ports` for Ubuntu)

## Flash to microSD (macOS)
```bash
diskutil list
diskutil unmountDisk /dev/diskN
sudo dd if=udooneo-bookworm-hal_*.img of=/dev/rdiskN bs=4m status=progress
diskutil eject /dev/diskN
```
