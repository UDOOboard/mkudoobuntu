#!/bin/bash
# Patch any installed UDOO Neo Arduino core to use the shared-memory Serial bridge
# (0x84700000 -> /dev/ttyMCC via m4-serial-bridge) and wrap Arduino 1.8.19 liblistSerialsj.so.

set -euo pipefail

PATCH_DIR="$(cd "$(dirname "$0")" && pwd)"
SHM_HDR="${PATCH_DIR}/m4_shm_serial.h"
SHM_CPP="${PATCH_DIR}/shm_serial_override.cpp"

patched=0
for core_dir in \
  /usr/share/arduino/hardware/UDOO/solox/cores/arduino \
  /opt/arduino-1.8.19/hardware/UDOO/solox/cores/arduino \
  /home/*/.arduino15/packages/UDOO/hardware/solox/*/cores/arduino
do
  if [ -d "$core_dir" ]; then
    echo "Patching UDOO Neo Arduino core: $core_dir"
    cp -f "$SHM_HDR" "$core_dir/m4_shm_serial.h"
    cp -f "$SHM_CPP" "$core_dir/shm_serial_override.cpp"
    patched=$((patched + 1))
  fi
done

if [ "$patched" -eq 0 ]; then
  echo "Note: No UDOO Neo Arduino core directory found yet. Run this script again after installing the UDOO Neo board package."
fi

# Wrap Arduino IDE 1.8.19 liblistSerialsj.so so /dev/ttyMCC appears in Tools -> Port
LIB_SO="/opt/arduino-1.8.19/lib/liblistSerialsj.so"
if [ -f "$LIB_SO" ] && command -v gcc >/dev/null 2>&1; then
  if [ ! -f "${LIB_SO}.orig" ]; then
    cp -a "$LIB_SO" "${LIB_SO}.orig"
  fi
  gcc -shared -fPIC -O2 -Wall -Wextra "${PATCH_DIR}/listserials_wrap.c" -o "$LIB_SO" -ldl
  echo "Installed Arduino IDE 1.8.19 /dev/ttyMCC port wrapper: $LIB_SO"
fi
