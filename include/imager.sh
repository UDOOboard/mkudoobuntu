#!/bin/bash
# Assemble bootable SD card image for UDOO Neo with mainline U-Boot (SPL + u-boot.img),
# FAT32 /boot (zImage + DTBs + extlinux.conf), and ext4 rootfs.

set -euo pipefail

checkroot
umountroot

SDCARD_MNT="/tmp/sdcard"
umount -lf "$SDCARD_MNT/boot" 2>/dev/null || true
umount -lf "$SDCARD_MNT" 2>/dev/null || true

# Calculate image size: rootfs + 136 MiB boot/offset + 40% headroom (min 1536 MiB)
ROOT_MB="$(du -sm "$ROOTFS" | awk '{print $1}')"
SDSIZE=$(( ROOT_MB * 140 / 100 + 384 ))
[ "$SDSIZE" -lt 1536 ] && SDSIZE=1536

OUTPUT="udooneo-${DISTRO}-${FLAVOUR}"
if [ -n "${RELEASE:-}" ]; then
  OUTPUT+="_$(echo "$RELEASE" | tr '[:upper:] ' '[:lower:]-').img"
else
  OUTPUT+="_$(date +%Y%m%d-%H%M).img"
fi

echo -e "${GREENBOLD}Creating ${SDSIZE} MiB image: ${OUTPUT}...${RST}"
dd if=/dev/zero of="$OUTPUT" bs=1M count="$SDSIZE" status=progress

# Partition: 8 MiB reserved for SPL/u-boot.img, 128 MiB FAT32 /boot, rest ext4 /
parted -s "$OUTPUT" mklabel msdos
parted -s "$OUTPUT" mkpart primary fat32 8MiB 136MiB
parted -s "$OUTPUT" mkpart primary ext4 136MiB 100%
parted -s "$OUTPUT" set 1 boot on

# Write mainline U-Boot SPL (1 KiB) and u-boot.img (69 KiB)
if [ -f "${UBOOT_OUT:-}/SPL" ] && [ -f "${UBOOT_OUT:-}/u-boot.img" ]; then
  echo -e "${GREENBOLD}Writing mainline U-Boot (SPL @ 1 KiB, u-boot.img @ 69 KiB)...${RST}"
  dd if="$UBOOT_OUT/SPL" of="$OUTPUT" bs=1K seek=1 conv=notrunc status=none
  dd if="$UBOOT_OUT/u-boot.img" of="$OUTPUT" bs=1K seek=69 conv=notrunc status=none
else
  error "Mainline U-Boot SPL / u-boot.img not found in ${UBOOT_OUT:-<unset>}"
fi

# Use offset loop devices (works inside Docker without udev /dev/loopXpY nodes)
BOOT_OFF=$((8 * 1024 * 1024))
BOOT_LEN=$((128 * 1024 * 1024))
ROOT_OFF=$((136 * 1024 * 1024))

LOOP_BOOT="$(losetup -o "$BOOT_OFF" --sizelimit "$BOOT_LEN" -f --show "$OUTPUT")"
LOOP_ROOT="$(losetup -o "$ROOT_OFF" -f --show "$OUTPUT")"
cleanup_loop() {
  sync
  umount -lf "$SDCARD_MNT/boot" 2>/dev/null || true
  umount -lf "$SDCARD_MNT" 2>/dev/null || true
  losetup -d "$LOOP_BOOT" 2>/dev/null || true
  losetup -d "$LOOP_ROOT" 2>/dev/null || true
}
trap cleanup_loop EXIT

mkfs.vfat -F 32 -n BOOT "$LOOP_BOOT" >/dev/null
mkfs.ext4 -q -m 1 -L rootfs "$LOOP_ROOT"

mkdir -p "$SDCARD_MNT"
mount "$LOOP_ROOT" "$SDCARD_MNT"
mkdir -p "$SDCARD_MNT/boot"
mount "$LOOP_BOOT" "$SDCARD_MNT/boot"

echo -e "${GREENBOLD}Copying root filesystem to image...${RST}"
rsync -aH --exclude='/run/*' --exclude='/tmp/*' --exclude='/usr/bin/qemu-arm-static' "$ROOTFS/" "$SDCARD_MNT/"
chmod 1777 "$SDCARD_MNT/tmp"
df -h "$SDCARD_MNT"

# Install kernel, DTBs, and extlinux.conf into FAT32 /boot
[ -f "${KERNEL_OUT:-}/zImage" ] || error "Mainline Linux zImage not found in ${KERNEL_OUT:-<unset>}"
cp "$KERNEL_OUT/zImage" "$SDCARD_MNT/boot/"
cp "$KERNEL_OUT"/dtbs/imx6sx-udoo-neo-*.dtb "$SDCARD_MNT/boot/"
mkdir -p "$SDCARD_MNT/boot/extlinux"
cat > "$SDCARD_MNT/boot/extlinux/extlinux.conf" << EOF
DEFAULT linux
LABEL linux
  KERNEL /zImage
  FDT /imx6sx-udoo-neo-${NEO_VARIANT}.dtb
  APPEND console=ttymxc0,115200 console=tty1 root=/dev/mmcblk1p2 rootwait rw cpufreq.off=1 clk_ignore_unused video=HDMI-A-1:1920x1080@60
EOF

cleanup_loop
trap - EXIT

echo -e "${GREENBOLD}Build complete: ${OUTPUT}${RST}"
