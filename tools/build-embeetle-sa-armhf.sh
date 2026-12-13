#!/bin/bash
# Cross-compile Embeetle/llvm (clang + lld + libs) and Embeetle/sa (libsource_analyzer.so)
# for Debian 12 (bookworm) armhf (UDOO Neo Cortex-A9).
# Runs inside debian:bookworm Docker container with volume /eb mounted.

set -euo pipefail

EB="${EB:-/eb}"
NPROC="${NPROC:-4}"
mkdir -p "$EB"
cd "$EB"

echo "=== 1. Installing cross-build dependencies (armhf multiarch) ==="
dpkg --add-architecture armhf
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  git cmake ninja-build build-essential python3 rsync p7zip-full \
  gcc-arm-linux-gnueabihf g++-arm-linux-gnueabihf \
  zlib1g-dev:armhf libtinfo-dev:armhf

echo "=== 2. Cloning Embeetle/llvm and Embeetle/sa (shallow) ==="
if [ ! -d "$EB/llvm/.git" ]; then
  git clone --depth=1 https://github.com/Embeetle/llvm.git "$EB/llvm"
fi
if [ ! -d "$EB/sa/.git" ]; then
  git clone --depth=1 https://github.com/Embeetle/sa.git "$EB/sa"
fi

echo "=== 3. Building native host llvm-tblgen & clang-tblgen ==="
if [ ! -x "$EB/bld-native/bin/clang-tblgen" ]; then
  cmake -Wno-dev -S "$EB/llvm/llvm" -B "$EB/bld-native" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DLLVM_ENABLE_PROJECTS="clang" \
    -DLLVM_TARGETS_TO_BUILD="ARM" \
    -DCMAKE_CXX_FLAGS="-include cstdint" \
    -DCMAKE_C_FLAGS="-include stdint.h"
  ninja -C "$EB/bld-native" -j"$NPROC" llvm-tblgen clang-tblgen
fi

echo "=== 4. Cross-compiling Embeetle/llvm (clang + lld + libs) for armhf ==="
cat > "$EB/armhf-toolchain.cmake" << 'EOF'
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR arm)
set(CMAKE_C_COMPILER arm-linux-gnueabihf-gcc)
set(CMAKE_CXX_COMPILER arm-linux-gnueabihf-g++)
set(CMAKE_FIND_ROOT_PATH /usr/arm-linux-gnueabihf /usr/lib/arm-linux-gnueabihf)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
EOF

if [ ! -f "$EB/bld-llvm-armhf/build.ninja" ]; then
  cmake -Wno-dev -S "$EB/llvm/llvm" -B "$EB/bld-llvm-armhf" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$EB/armhf-toolchain.cmake" \
    -DCMAKE_BUILD_TYPE=Release \
    -DLLVM_ENABLE_PROJECTS="clang;lld" \
    -DLLVM_TARGETS_TO_BUILD="ARM" \
    -DLLVM_HOST_TRIPLE="arm-linux-gnueabihf" \
    -DLLVM_DEFAULT_TARGET_TRIPLE="arm-none-eabi" \
    -DLLVM_TABLEGEN="$EB/bld-native/bin/llvm-tblgen" \
    -DCLANG_TABLEGEN="$EB/bld-native/bin/clang-tblgen" \
    -DLLVM_ENABLE_ZSTD=OFF \
    -DLLVM_ENABLE_TERMINFO=OFF \
    -DLLVM_INCLUDE_TESTS=OFF \
    -DLLVM_INCLUDE_BENCHMARKS=OFF \
    -DLLVM_INCLUDE_EXAMPLES=OFF \
    -DCMAKE_CXX_FLAGS="-include cstdint -march=armv7-a -mfpu=neon -mfloat-abi=hard" \
    -DCMAKE_C_FLAGS="-include stdint.h -march=armv7-a -mfpu=neon -mfloat-abi=hard"
fi

ninja -C "$EB/bld-llvm-armhf" -j"$NPROC" clang lld

echo "=== 5. Cross-compiling Embeetle/sa (libsource_analyzer.so) for armhf ==="
mkdir -p "$EB/bld-sa-armhf"
cd "$EB/bld-sa-armhf"
make -f "$EB/sa/Makefile" -j"$NPROC" \
  CC=arm-linux-gnueabihf-gcc \
  CXX=arm-linux-gnueabihf-g++ \
  ARCH=armv7l \
  COMMON_FLAGS="-O3 -W -Wextra -Wall -fPIC" \
  LLVM_SRC="$EB/llvm" \
  LLVM_BLD="$EB/bld-llvm-armhf" \
  CLANG_LDLIBS="-lpthread -lz" \
  sys

echo "=== 6. Packaging sys-linux-armv7l.tar.gz ==="
mkdir -p /out
tar czf /out/embeetle-sa-linux-armv7l.tar.gz -C "$EB/bld-sa-armhf" sys-linux-armv7l
ls -lh /out/embeetle-sa-linux-armv7l.tar.gz
echo "EMBEETLE_SA_ARMHF_BUILD_DONE"
