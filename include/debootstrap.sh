#!/bin/bash
# Modern armhf debootstrap stage (Debian 12 bookworm / 13 trixie or Ubuntu 22.04 jammy).

set -euo pipefail

checkroot
umountroot

export LC_ALL=C LANGUAGE=C LANG=C
export DEBIAN_FRONTEND=noninteractive

echo -e "${GREENBOLD}Bootstrapping ${DISTRO} (armhf) from ${MIRROR}...${RST}"

debootstrap \
  --arch=armhf \
  --foreign \
  --components="${COMPONENTS}" \
  --include=ca-certificates,apt-transport-https,gnupg,sudo,systemd-sysv \
  "${DISTRO}" "$ROOTFS" "${MIRROR}"

cp /usr/bin/qemu-arm-static "$ROOTFS/usr/bin/"
chroot "$ROOTFS/" /debootstrap/debootstrap --second-stage

# Configure modern APT sources (no dead udoo.org repos or local apt-cacher)
if [[ "$MIRROR" == *"debian.org"* ]]; then
  cat > "$ROOTFS/etc/apt/sources.list" << EOF
deb ${MIRROR} ${DISTRO} main contrib non-free non-free-firmware
deb ${MIRROR} ${DISTRO}-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security ${DISTRO}-security main contrib non-free non-free-firmware
EOF
else
  cat > "$ROOTFS/etc/apt/sources.list" << EOF
deb ${MIRROR} ${DISTRO} main restricted universe multiverse
deb ${MIRROR} ${DISTRO}-updates main restricted universe multiverse
deb ${MIRROR} ${DISTRO}-security main restricted universe multiverse
EOF
fi

mountroot

# Prevent services from starting inside chroot during package installation
cat > "$ROOTFS/usr/sbin/policy-rc.d" << 'EOF'
#!/bin/sh
exit 101
EOF
chmod +x "$ROOTFS/usr/sbin/policy-rc.d"

# Assemble package list for selected flavour
INSTALL_PKGS=( "${BASE_PACKAGES[@]}" "${BOARD_BASE_PACKAGES[@]}" )
case "$FLAVOUR" in
  hal)     INSTALL_PKGS+=( "${PACKAGES_hal[@]}" ) ;;
  sway)    INSTALL_PKGS+=( "${PACKAGES_sway[@]}" ) ;;
  desktop) INSTALL_PKGS+=( "${PACKAGES_desktop[@]}" ) ;;
  minimal) ;;
esac

echo -e "${GREENBOLD}Installing ${FLAVOUR} packages into ${ROOTFS}...${RST}"
chroot "$ROOTFS/" /bin/bash -c "apt-get update"
chroot "$ROOTFS/" /bin/bash -c "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${INSTALL_PKGS[*]}"

if [ "${#UNWANTED_PACKAGES[@]}" -gt 0 ]; then
  chroot "$ROOTFS/" /bin/bash -c "DEBIAN_FRONTEND=noninteractive apt-get purge -y ${UNWANTED_PACKAGES[*]} 2>/dev/null || true"
fi

chroot "$ROOTFS/" /bin/bash -c "apt-get autoremove -y && apt-get clean"
rm -f "$ROOTFS/usr/sbin/policy-rc.d"
umountroot
