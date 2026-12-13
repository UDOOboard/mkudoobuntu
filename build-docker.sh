#!/bin/bash
# Build a modern UDOO Neo HAL SD card image from macOS (or Linux) using Docker / OrbStack.
# Usage: ./build-docker.sh [minimal|hal|sway|desktop|reimage]

set -euo pipefail

FLAVOUR="${1:-sway}"
NEO_VARIANT="${NEO_VARIANT:-extended}"
DISTRO="${DISTRO:-bookworm}"
IMAGE="debian:bookworm"

if ! command -v docker >/dev/null 2>&1; then
  echo "ERROR: docker not found. Install OrbStack (brew install --cask orbstack) or Docker Desktop." >&2
  exit 1
fi

# Docker Desktop / OrbStack on macOS already include armhf binfmt_misc natively.
# Only run tonistiigi/binfmt on bare Linux hosts where qemu-arm isn't registered yet.
if [ "$(uname -s)" = "Linux" ] && [ ! -f /proc/sys/fs/binfmt_misc/qemu-arm ]; then
  echo "Registering ARM (armhf) binfmt_misc..."
  docker run --rm --privileged tonistiigi/binfmt --install arm >/dev/null
fi

echo "Building UDOO Neo (${NEO_VARIANT}) ${DISTRO} ${FLAVOUR} image inside ${IMAGE}..."
# Use a native Linux ext4 Docker volume for kernel/U-Boot sources and rootfs
# (avoids macOS case-insensitive APFS filename collisions and is ~10x faster).
docker run --rm --privileged \
  -v "$(pwd):/work" \
  -v "udooneo-hal-build:/build" \
  -w /work \
  -e DISTRO="$DISTRO" \
  -e NEO_VARIANT="$NEO_VARIANT" \
  -e RELEASE="${RELEASE:-}" \
  -e CACHE_DIR="/build/cache" \
  -e ROOTFS="/build/rootfs-udoo-neo" \
  "$IMAGE" \
  ./mkudoobuntu.sh udoo-neo "${@:-$FLAVOUR}"
