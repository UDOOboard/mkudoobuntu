#!/bin/bash
# Build mainline U-Boot (SPL + u-boot.img) and Linux kernel (zImage + DTBs + modules)
# for UDOO Neo (NXP i.MX 6SoloX). Outputs are cached in build-cache/.

set -euo pipefail

CACHE_DIR="${CACHE_DIR:-$(pwd)/build-cache}"
UBOOT_OUT="$CACHE_DIR/uboot-$BOARD-$UBOOT_BRANCH"
KERNEL_OUT="$CACHE_DIR/kernel-$BOARD-$KERNEL_BRANCH"
CROSS_COMPILE="${CROSS_COMPILE:-arm-linux-gnueabihf-}"
NPROC="${NPROC:-$(nproc)}"

mkdir -p "$CACHE_DIR"

build_uboot() {
  if [ -f "$UBOOT_OUT/SPL" ] && [ -f "$UBOOT_OUT/u-boot.img" ] && [ "${REBUILD_UBOOT:-0}" != "1" ]; then
    echo -e "${GREENBOLD}Using cached U-Boot ($UBOOT_BRANCH) in $UBOOT_OUT${RST}"
    return 0
  fi

  echo -e "${GREENBOLD}Building mainline U-Boot ($UBOOT_BRANCH) for udoo_neo_defconfig...${RST}"
  local src="$CACHE_DIR/u-boot-src"
  if [ ! -d "$src/.git" ]; then
    git clone --depth=1 --branch "$UBOOT_BRANCH" https://source.denx.de/u-boot/u-boot.git "$src"
  fi

  make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" mrproper
  make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" udoo_neo_defconfig
  make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" -j"$NPROC"

  mkdir -p "$UBOOT_OUT"
  cp "$src/SPL" "$src/u-boot.img" "$UBOOT_OUT/"
}

build_kernel() {
  if [ -f "$KERNEL_OUT/zImage" ] && [ -d "$KERNEL_OUT/dtbs" ] && [ -d "$KERNEL_OUT/modules" ] && [ "${REBUILD_KERNEL:-0}" != "1" ]; then
    echo -e "${GREENBOLD}Using cached Linux kernel ($KERNEL_BRANCH) in $KERNEL_OUT${RST}"
    return 0
  fi

  echo -e "${GREENBOLD}Building mainline Linux kernel ($KERNEL_BRANCH) for i.MX 6SoloX UDOO Neo...${RST}"
  local src="$CACHE_DIR/linux-src"
  if [ ! -d "$src/.git" ]; then
    git clone --depth=1 --branch "$KERNEL_BRANCH" https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git "$src"
  fi

  make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" imx_v6_v7_defconfig

  # Ensure modern UDOO Neo HAL, remoteproc/RPMsg, GPU (etnaviv), Wi-Fi (WL18xx), and CAN are enabled
  "$src/scripts/config" --file "$src/.config" \
    --enable CONFIG_REMOTEPROC \
    --enable CONFIG_IMX_REMOTEPROC \
    --enable CONFIG_RPMSG_CHAR \
    --enable CONFIG_RPMSG_TTY \
    --enable CONFIG_DRM_ETNAVIV \
    --module CONFIG_WL18XX \
    --module CONFIG_WLCORE_SDIO \
    --module CONFIG_CAN_FLEXCAN \
    --enable CONFIG_VF610_ADC \
    --enable CONFIG_DEVMEM

  make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" olddefconfig

  # Ensure M4 DDR (0x84000000, 8 MiB) & trace flags (0xBFF00000, 1 MiB) are reserved in DTB
  local dtsi
  dtsi="$(find "$src/arch/arm/boot/dts" -name "imx6sx-udoo-neo.dtsi" | head -n 1)"
  if [ -n "$dtsi" ] && ! grep -q "m4_ddr@84000000" "$dtsi"; then
    cat >> "$dtsi" << 'DTSEOF'

/ {
	reserved-memory {
		#address-cells = <1>;
		#size-cells = <1>;
		ranges;

		m4_ddr: m4_ddr@84000000 {
			no-map;
			reg = <0x84000000 0x00800000>;
		};

		m4_trace: m4_trace@bff00000 {
			no-map;
			reg = <0xbff00000 0x00100000>;
		};
	};

	imx6sx-cm4 {
		compatible = "fsl,imx6sx-cm4";
		clocks = <&clks IMX6SX_CLK_M4>;
		syscon = <&src>;
		memory-region = <&m4_ddr>, <&m4_trace>;
	};
};

/* Fix mainline imx6sx.dtsi bug: lcdif1 GIC_SPI 5 is level-high (like imx6ul/imx7s),
 * not edge-rising; edge-rising freezes mxsfb vblank IRQs on DRM page-flips. */
&lcdif1 {
	interrupts = <GIC_SPI 5 IRQ_TYPE_LEVEL_HIGH>;
};
DTSEOF
  fi

  make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" -j"$NPROC" zImage dtbs modules

  rm -rf "$KERNEL_OUT"
  mkdir -p "$KERNEL_OUT/dtbs" "$KERNEL_OUT/modules"
  cp "$src/arch/arm/boot/zImage" "$KERNEL_OUT/zImage"

  # Mainline 6.x puts i.MX6 DTBs under nxp/imx/
  find "$src/arch/arm/boot/dts" -name "imx6sx-udoo-neo-*.dtb" -exec cp {} "$KERNEL_OUT/dtbs/" \;
  make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" INSTALL_MOD_PATH="$KERNEL_OUT/modules" modules_install
}

if [ "$BOARD" = "udoo-neo" ]; then
  build_uboot
  build_kernel
fi
