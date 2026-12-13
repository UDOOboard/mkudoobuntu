#!/bin/bash
# Modern systemd configuration for UDOO Neo HAL OS image.

set -euo pipefail

checkroot
mountroot

package_installed() {
  chroot "$ROOTFS/" dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "install ok installed"
}

echo -e "${GREENBOLD}Configuring modern systemd system for ${BOARD} (${FLAVOUR})...${RST}"

# Default UTF-8 locale (C.UTF-8 is built into glibc, avoids locale warnings in foot/mc/apt/ssh)
cat > "$ROOTFS/etc/default/locale" << 'EOF'
LANG=C.UTF-8
LC_ALL=C.UTF-8
EOF
install -d -m 755 "$ROOTFS/etc/profile.d"
cat > "$ROOTFS/etc/profile.d/locale.sh" << 'EOF'
export LANG=C.UTF-8
export LC_ALL=C.UTF-8
EOF

# Hostname & /etc/hosts
echo "$HOSTNAME" > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" << EOF
127.0.0.1	localhost
127.0.1.1	${HOSTNAME}
::1		localhost ip6-localhost ip6-loopback
EOF

# Modern /etc/fstab (FAT32 /boot on p1, ext4 / on p2; mainline i.MX6SX usdhc2 = mmcblk1)
cat > "$ROOTFS/etc/fstab" << 'EOF'
/dev/mmcblk1p2  /      ext4  defaults,noatime  0  1
/dev/mmcblk1p1  /boot  vfat  defaults          0  2
EOF

# Users & passwords
chroot "$ROOTFS/" /bin/bash -c "echo root:${ROOTPWD} | chpasswd"
if ! chroot "$ROOTFS/" id -u "$USERNAMEPWD" >/dev/null 2>&1; then
  chroot "$ROOTFS/" useradd -U -m -s /bin/bash -G sudo,dialout,video,render,input,audio,adm,plugdev,netdev "$USERNAMEPWD"
else
  chroot "$ROOTFS/" usermod -aG sudo,dialout,video,render,input,audio,adm,plugdev,netdev "$USERNAMEPWD" || true
fi
chroot "$ROOTFS/" /bin/bash -c "echo ${USERNAMEPWD}:${USERNAMEPWD} | chpasswd"

# Enable core systemd services (SSH, NetworkManager, Avahi mDNS udooneo.local, serial console, USB OTG, first-boot resize)
chroot "$ROOTFS/" systemctl enable ssh.service || true
chroot "$ROOTFS/" systemctl enable NetworkManager.service || true
chroot "$ROOTFS/" systemctl enable avahi-daemon.service || true
chroot "$ROOTFS/" systemctl enable serial-getty@ttymxc0.service || true
chroot "$ROOTFS/" systemctl enable systemd-timesyncd.service || true
chroot "$ROOTFS/" systemctl disable bluetooth.service networking.service NetworkManager-wait-online.service 2>/dev/null || true

# First-boot SD card rootfs auto-expand
install -m 644 patches/systemd/udooneo-resize-rootfs.service "$ROOTFS/etc/systemd/system/udooneo-resize-rootfs.service"
chroot "$ROOTFS/" systemctl enable udooneo-resize-rootfs.service || true

# USB OTG Ethernet gadget (192.168.7.2 on usb0)
install -d -m 755 "$ROOTFS/etc/NetworkManager/conf.d"
cat > "$ROOTFS/etc/NetworkManager/conf.d/10-unmanaged-usb0.conf" << 'EOF'
[keyfile]
unmanaged-devices=interface-name:usb0
EOF
install -m 644 patches/systemd/udooneo-usb-otg.service "$ROOTFS/etc/systemd/system/udooneo-usb-otg.service"
chroot "$ROOTFS/" systemctl enable udooneo-usb-otg.service || true

# Install battle-tested M4 bare-metal/HAL loader (no m4p_rst 0x1000 lockup)
install -m 755 patches/udooneo-m4load "$ROOTFS/usr/local/bin/udooneo-m4load"
cat > "$ROOTFS/usr/bin/udooneo-m4uploader" << 'EOF'
#!/bin/sh
exec sudo /usr/local/bin/udooneo-m4load "$@"
EOF
chmod 755 "$ROOTFS/usr/bin/udooneo-m4uploader"
install -d -m 775 "$ROOTFS/var/opt/m4"
chroot "$ROOTFS/" chown root:dialout /var/opt/m4

# Allow dialout users (udooer / Geany / Code::Blocks) to flash M4 without password prompt
cat > "$ROOTFS/etc/sudoers.d/udooneo-m4load" << 'EOF'
%dialout ALL=(root) NOPASSWD: /usr/local/bin/udooneo-m4load
EOF
chmod 0440 "$ROOTFS/etc/sudoers.d/udooneo-m4load"

# M4 firmware autostart service
install -m 644 patches/systemd/udooneo-m4-autostart.service "$ROOTFS/etc/systemd/system/udooneo-m4-autostart.service"
chroot "$ROOTFS/" systemctl enable udooneo-m4-autostart.service || true

# Build and install lock-free M4 shared-memory serial PTY bridge (/dev/ttyMCC)
echo -e "${GREENBOLD}Building m4-serial-bridge (/dev/ttyMCC PTY daemon)...${RST}"
if command -v arm-linux-gnueabihf-gcc >/dev/null 2>&1; then
  arm-linux-gnueabihf-gcc -O2 -Wall -Wextra patches/m4-serial/m4-serial-bridge.c \
    -o "$ROOTFS/usr/local/bin/m4-serial-bridge" -lutil
else
  cp patches/m4-serial/m4-serial-bridge.c "$ROOTFS/tmp/m4-serial-bridge.c"
  chroot "$ROOTFS/" gcc -O2 -Wall -Wextra /tmp/m4-serial-bridge.c -o /usr/local/bin/m4-serial-bridge -lutil
  rm -f "$ROOTFS/tmp/m4-serial-bridge.c"
fi
chmod 755 "$ROOTFS/usr/local/bin/m4-serial-bridge"
install -m 644 patches/systemd/udooneo-m4-serial.service "$ROOTFS/etc/systemd/system/udooneo-m4-serial.service"
chroot "$ROOTFS/" systemctl enable udooneo-m4-serial.service || true

# Bundle Arduino IDE Serial-over-SHM patch & liblistSerialsj.so /dev/ttyMCC wrapper
install -d -m 755 "$ROOTFS/opt/udooneo-arduino-shm"
install -m 644 patches/arduino-shm/m4_shm_serial.h "$ROOTFS/opt/udooneo-arduino-shm/"
install -m 644 patches/arduino-shm/shm_serial_override.cpp "$ROOTFS/opt/udooneo-arduino-shm/"
install -m 644 patches/arduino-shm/listserials_wrap.c "$ROOTFS/opt/udooneo-arduino-shm/"
install -m 755 patches/arduino-shm/install-arduino-shm.sh "$ROOTFS/opt/udooneo-arduino-shm/"

# Install kernel modules compiled by include/build-kernel-uboot.sh
if [ -d "${KERNEL_OUT:-}/modules/lib/modules" ]; then
  echo -e "${GREENBOLD}Installing Linux kernel modules...${RST}"
  cp -a "$KERNEL_OUT/modules/lib/modules" "$ROOTFS/lib/"
fi

# Desktop & on-device IDE configuration
if package_installed "sway"; then
  echo -e "${GREENBOLD}Configuring Wayland Sway desktop (GLES 2.0 etnaviv)...${RST}"
  install -m 755 patches/sway/start-sway "$ROOTFS/usr/local/bin/start-sway"
  install -m 755 patches/sway/status.sh "$ROOTFS/usr/local/bin/sway-status"
  install -d -m 755 "$ROOTFS/home/$USERNAMEPWD/.config/sway"
  install -m 644 patches/sway/config "$ROOTFS/home/$USERNAMEPWD/.config/sway/config"
  chroot "$ROOTFS/" systemctl enable seatd.service || true
  if ! grep -q "start-sway" "$ROOTFS/home/$USERNAMEPWD/.profile" 2>/dev/null; then
    cat >> "$ROOTFS/home/$USERNAMEPWD/.profile" << 'EOF'

# Auto-start Sway on HDMI tty1 login (drops to bash if Sway exits)
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty)" = "/dev/tty1" ]; then
  /usr/local/bin/start-sway 2>&1 | tee /tmp/sway.log
fi
EOF
  fi
  install -d -m 755 "$ROOTFS/etc/systemd/system/getty@tty1.service.d"
  cat > "$ROOTFS/etc/systemd/system/getty@tty1.service.d/autologin.conf" << EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin ${USERNAMEPWD} --noclear %I \$TERM
EOF
  chroot "$ROOTFS/" chown -R "${USERNAMEPWD}:${USERNAMEPWD}" "/home/${USERNAMEPWD}/.config" "/home/${USERNAMEPWD}/.profile"
fi

if package_installed "x11vnc"; then
  chroot "$ROOTFS/" x11vnc -storepasswd "$USERNAMEPWD" /etc/x11vnc.pass
  install -m 644 patches/systemd/udooneo-x11vnc.service "$ROOTFS/etc/systemd/system/udooneo-x11vnc.service"
  chroot "$ROOTFS/" systemctl enable udooneo-x11vnc.service || true
fi

if package_installed "geany"; then
  install -d -m 755 "$ROOTFS/home/$USERNAMEPWD/.config/geany/filedefs"
  cat > "$ROOTFS/home/$USERNAMEPWD/.config/geany/filedefs/filetypes.c" << 'EOF'
[build-menu]
FT_00_LB=_Compile (M4)
FT_00_CM=make build
FT_00_WD=%d
FT_01_LB=_Build (M4)
FT_01_CM=make build
FT_01_WD=%d
FT_02_LB=_Clean
FT_02_CM=make clean
FT_02_WD=%d
EX_00_LB=_Upload to M4
EX_00_CM=make upload
EX_00_WD=%d
EOF
  chroot "$ROOTFS/" chown -R "${USERNAMEPWD}:${USERNAMEPWD}" "/home/${USERNAMEPWD}/.config"
fi

if package_installed "mc"; then
  install -d -m 755 "$ROOTFS/usr/share/applications"
  cat > "$ROOTFS/usr/share/applications/mc-foot.desktop" << 'EOF'
[Desktop Entry]
Name=Midnight Commander
Comment=Dual-pane file manager
Exec=foot -e mc
Icon=system-file-manager
Terminal=false
Type=Application
Categories=System;FileManager;
EOF
fi

# Bake Arduino IDE 1.8.19 (linuxarm) + /dev/ttyMCC port wrapper for desktop/sway flavours
if [ "$FLAVOUR" = "sway" ] || [ "$FLAVOUR" = "desktop" ]; then
  ARDUINO_TAR="${CACHE_DIR:-/tmp}/arduino-1.8.19-linuxarm.tar.xz"
  if [ ! -f "$ARDUINO_TAR" ]; then
    echo -e "${GREENBOLD}Downloading Arduino IDE 1.8.19 (linuxarm)...${RST}"
    wget -q -O "$ARDUINO_TAR" "https://downloads.arduino.cc/arduino-1.8.19-linuxarm.tar.xz"
  fi
  if [ ! -d "$ROOTFS/opt/arduino-1.8.19" ]; then
    echo -e "${GREENBOLD}Installing Arduino IDE 1.8.19 into /opt/arduino-1.8.19...${RST}"
    tar -xf "$ARDUINO_TAR" -C "$ROOTFS/opt/"
  fi
  ln -sf /opt/arduino-1.8.19/arduino "$ROOTFS/usr/local/bin/arduino"
  install -d -m 755 "$ROOTFS/usr/share/applications"
  cat > "$ROOTFS/usr/share/applications/arduino.desktop" << 'EOF'
[Desktop Entry]
Name=Arduino IDE
Comment=Arduino IDE 1.8.19 (UDOO Neo /dev/ttyMCC)
Exec=/opt/arduino-1.8.19/arduino %F
Icon=/opt/arduino-1.8.19/lib/arduino_icon.ico
Terminal=false
Type=Application
Categories=Development;IDE;Electronics;
EOF
  LIB_SO="$ROOTFS/opt/arduino-1.8.19/lib/liblistSerialsj.so"
  if [ -f "$LIB_SO" ] && command -v arm-linux-gnueabihf-gcc >/dev/null 2>&1; then
    [ -f "${LIB_SO}.orig" ] || cp -a "$LIB_SO" "${LIB_SO}.orig"
    arm-linux-gnueabihf-gcc -shared -fPIC -O2 -Wall -Wextra patches/arduino-shm/listserials_wrap.c -o "$LIB_SO" -ldl
  fi
fi

# Login banner
cat > "$ROOTFS/etc/issue" << EOF
UDOO Neo Modern HAL (${DISTRO} armhf, Linux ${KERNEL_BRANCH})
Default login: ${USERNAMEPWD}:${USERNAMEPWD}  |  mDNS: http://${HOSTNAME}.local

EOF

umountroot
