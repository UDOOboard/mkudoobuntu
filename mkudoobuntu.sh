#!/bin/bash
# Modern UDOO Neo HAL Filesystem & SD Image Builder
# Based on UDOOboard/mkudoobuntu, modernized for Debian 12/13 (or Ubuntu 22.04) armhf
# + mainline U-Boot + Linux 6.12 LTS + native MCIMX6X_M4 HAL development.

set -euo pipefail

HOST_PACKAGES=(
  debootstrap
  qemu-user-static
  binfmt-support
  rsync
  parted
  dosfstools
  e2fsprogs
  git
  make
  bc
  bison
  flex
  kmod
  cpio
  xz-utils
  python3
  libssl-dev
  libgnutls28-dev
  uuid-dev
  device-tree-compiler
  u-boot-tools
  gcc-arm-linux-gnueabihf
)

BASE_PACKAGES=(
  systemd-sysv
  sudo
  openssh-server
  network-manager
  wpasupplicant
  iw
  wireless-regdb
  avahi-daemon
  libnss-mdns
  bluez
  alsa-utils
  bash-completion
  curl
  wget
  nano
  vim
  tmux
  htop
  usbutils
  dosfstools
  unzip
  ca-certificates
  locales
)

usage() {
  cat << 'EOF'
Modern UDOO Neo HAL Image Builder (mkudoobuntu modern-hal)

Build a fresh bootable SD card image:
    sudo ./mkudoobuntu.sh udoo-neo <flavour>

Flavours:
    minimal   Headless Debian 12 armhf + mainline 6.12 LTS + SSH + Wi-Fi + Avahi + udooneo-m4load
    hal       minimal + arm-none-eabi-gcc M4 bare-metal HAL toolchain + gdb-multiarch + cmake
    sway      hal + native Wayland (GLES 2.0 etnaviv) Sway tiling desktop + foot + wofi + Geany
    desktop   hal + lightweight X11/Openbox/i3 + etnaviv GPU + Geany + Code::Blocks + x11vnc

Optional environment overrides:
    DISTRO=bookworm|trixie|jammy   (default: bookworm)
    NEO_VARIANT=basic|extended|full (default: extended)
    KERNEL_BRANCH=linux-6.12.y     (default: linux-6.12.y)
    UBOOT_BRANCH=v2025.01          (default: v2025.01)
    RELEASE="hal-1.0"              (optional output filename tag)

Operations on an existing rootfs:
    sudo ./mkudoobuntu.sh udoo-neo shell
    sudo ./mkudoobuntu.sh udoo-neo reimage
    sudo ./mkudoobuntu.sh udoo-neo install <pkg...>
    sudo ./mkudoobuntu.sh udoo-neo remove <pkg...>
    sudo ./mkudoobuntu.sh udoo-neo list
EOF
}

GREEN="\e[32m"
RED="\e[31m"
BOLD="\e[1m"
RST="\e[0m"
GREENBOLD="${GREEN}${BOLD}"

error() {
  local E_TEXT="${1:-}"
  local E_CODE="${2:-1}"
  [ -n "$E_TEXT" ] && echo -e "$E_TEXT" >&2
  exit "$E_CODE"
}

ok() {
  echo "${1:-Success!!}"
  exit 0
}

usageerror() {
  usage
  error "${RED}${BOLD}${1}${RST}" "${2:-1}"
}

checkroot() {
  if [ "$(id -u)" -ne 0 ]; then
    error "You're not root! Run with: sudo $0 $*"
  fi
}

check_host_packages() {
  local missing=()
  for pkg in "${HOST_PACKAGES[@]}"; do
    if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed"; then
      missing+=( "$pkg" )
    fi
  done

  if [ "${#missing[@]}" -gt 0 ]; then
    checkroot
    echo -e "${GREENBOLD}Installing missing host packages: ${missing[*]}${RST}"
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}"
  fi
}

mountroot() {
  if [ -z "${ROOTFS:-}" ] || [ "$ROOTFS" = "/" ]; then
    error "ROOTFS variable not defined."
  fi

  checkroot
  for i in proc sys dev dev/pts; do
    [ -d "$ROOTFS/$i" ] || error "Rootfs not present/populated ($ROOTFS/$i)"
    mountpoint -q "$ROOTFS/$i" && umount -lf "$ROOTFS/$i"
  done
  mount -t proc chproc "$ROOTFS/proc"
  mount -t sysfs chsys "$ROOTFS/sys"
  mount -t devtmpfs chdev "$ROOTFS/dev" || mount --bind /dev "$ROOTFS/dev"
  mount -t devpts chpts "$ROOTFS/dev/pts"
}

umountroot() {
  checkroot
  for i in dev/pts dev proc sys; do
    if [ -d "$ROOTFS/$i" ] && mountpoint -q "$ROOTFS/$i"; then
      umount -lf "$ROOTFS/$i" || error "Cannot unmount \"$i\""
    fi
  done
}

chrootshell() {
  mountroot
  chroot "$ROOTFS/" /bin/bash
  umountroot
}

installdeb() {
  [ "$#" -gt 0 ] || error "Specify packages to install"
  mountroot
  chroot "$ROOTFS/" /bin/bash -c "apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y $* && apt-get clean"
  umountroot
}

removedeb() {
  [ "$#" -gt 0 ] || error "Specify packages to uninstall"
  mountroot
  chroot "$ROOTFS/" /bin/bash -c "DEBIAN_FRONTEND=noninteractive apt-get remove -y $*"
  umountroot
}

listdeb() {
  mountroot
  chroot "$ROOTFS/" dpkg -l "$@"
  umountroot
}

build_full() {
  local flavour="$1"
  local valid=false
  for f in "${FLAVOURS[@]}"; do
    [ "$f" = "$flavour" ] && valid=true
  done
  $valid || usageerror "Invalid flavour: $flavour! Valid flavours for $BOARD: ${FLAVOURS[*]}"

  FLAVOUR="$flavour"
  check_host_packages

  if [ -d "$ROOTFS" ]; then
    umountroot
    echo -n "Deleting old root filesystem $ROOTFS/ in 3 seconds... "
    sleep 3
    rm -rf "$ROOTFS"
    echo -e "${GREENBOLD}done!${RST}"
  fi

  source include/build-kernel-uboot.sh
  source include/debootstrap.sh
  source include/configure.sh
  source include/imager.sh
}

## START
if [ "$#" -lt 1 ]; then
  usage
  exit 1
fi

case "$1" in
  -h|--help|help|usage)
    usage
    exit 0
    ;;
esac

[ "$#" -ge 2 ] || usageerror "Missing flavour or operation."

BOARD="$1"
[ -e "boards/$BOARD/board.conf" ] || usageerror "Cannot find \"$BOARD\" board definition."
source "boards/$BOARD/board.conf"
ROOTFS="${ROOTFS:-rootfs-$BOARD}"
shift

case "$1" in
  install) shift; installdeb "$@"; ok ;;
  remove)  shift; removedeb "$@"; ok ;;
  list)    shift; listdeb "$@"; ok ;;
  kernel)  checkroot; check_host_packages; source include/build-kernel-uboot.sh; ok ;;
  debootstrap) checkroot; check_host_packages; FLAVOUR="${2:-hal}"; source include/debootstrap.sh; ok ;;
  reimage) checkroot; check_host_packages; FLAVOUR="${2:-hal}"; CACHE_DIR="${CACHE_DIR:-$(pwd)/build-cache}"; UBOOT_OUT="$CACHE_DIR/uboot-$BOARD-$UBOOT_BRANCH"; KERNEL_OUT="$CACHE_DIR/kernel-$BOARD-$KERNEL_BRANCH"; source include/configure.sh; source include/imager.sh; ok ;;
  shell)   chrootshell; ok ;;
  *)       checkroot; build_full "$1"; ok ;;
esac
