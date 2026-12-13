#!/bin/bash
# Build Python 3.12.9 + PyQt6 + PyQt6-QScintilla + Embeetle Python deps for Debian 12 armhf.
# Runs inside: docker run --rm --platform linux/arm/v7 debian:bookworm

set -euo pipefail

PYVER="${PYVER:-3.12.9}"
PREFIX="/opt/python3.12"
WORKDIR="/pybuild"
NPROC="${NPROC:-4}"

mkdir -p "$WORKDIR" /out
cd "$WORKDIR"

echo "=== 1. Installing build deps + Debian 12 Qt6 / QScintilla dev headers ==="
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  build-essential wget curl ca-certificates pkg-config \
  libssl-dev zlib1g-dev libbz2-dev libreadline-dev libsqlite3-dev \
  libncursesw5-dev xz-utils libffi-dev liblzma-dev uuid-dev libgdbm-dev \
  qt6-base-dev qt6-base-dev-tools libqt6svg6-dev qt6-svg-dev \
  libqscintilla2-qt6-dev qmake6 libgl-dev libopengl-dev 2>/dev/null || \
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  build-essential wget curl ca-certificates pkg-config \
  libssl-dev zlib1g-dev libbz2-dev libreadline-dev libsqlite3-dev \
  libncursesw5-dev xz-utils libffi-dev liblzma-dev uuid-dev libgdbm-dev \
  qt6-base-dev qt6-base-dev-tools qt6-svg-dev \
  libqscintilla2-qt6-dev qmake6 libgl-dev libopengl-dev

echo "=== 2. Building Python ${PYVER} into ${PREFIX} ==="
if [ ! -x "$PREFIX/bin/python3.12" ]; then
  if [ ! -f "$WORKDIR/Python-${PYVER}.tar.xz" ]; then
    wget -q "https://www.python.org/ftp/python/${PYVER}/Python-${PYVER}.tar.xz" -O "$WORKDIR/Python-${PYVER}.tar.xz"
  fi
  if [ ! -d "$WORKDIR/Python-${PYVER}" ]; then
    tar -xf "$WORKDIR/Python-${PYVER}.tar.xz" -C "$WORKDIR"
  fi
  cd "$WORKDIR/Python-${PYVER}"
  ./configure \
    --prefix="$PREFIX" \
    --enable-shared \
    LDFLAGS="-Wl,-rpath,$PREFIX/lib"
  make -j"$NPROC"
  make install
fi

export PATH="$PREFIX/bin:$PATH"
python3.12 --version

echo "=== 3. Installing SIP + PyQt-builder + PyQt6 + PyQt6-QScintilla (against Debian 12 Qt 6.4.2) ==="
python3.12 -m pip install --upgrade pip wheel setuptools sip PyQt-builder

# Build PyQt6-sip
python3.12 -m pip install --no-cache-dir "PyQt6-sip>=13.4,<14"

# Build PyQt6 matching Debian 12 Qt 6.4.2
if ! python3.12 -c "import PyQt6.QtWidgets, PyQt6.QtSvg" 2>/dev/null; then
  python3.12 -m pip install --no-cache-dir --no-build-isolation --no-binary PyQt6 \
    -C "--confirm-license=" \
    -C "--qmake=/usr/bin/qmake6" \
    -C "--jobs=$NPROC" \
    "PyQt6==6.4.2"
fi

# Build PyQt6-QScintilla matching Debian 12 libqscintilla2-qt6-15 (2.13.3)
if ! python3.12 -c "import PyQt6.Qsci" 2>/dev/null; then
  python3.12 -m pip install --no-cache-dir --no-build-isolation --no-binary PyQt6-QScintilla \
    -C "--qmake=/usr/bin/qmake6" \
    -C "--jobs=$NPROC" \
    "PyQt6-QScintilla==2.13.3"
fi

echo "=== 4. Installing remaining Embeetle Python requirements ==="
python3.12 -m pip install --no-cache-dir \
  "astyle-py>=1.0.5" \
  "certifi>=2024.0.0" \
  "chardet>=5.2.0" \
  "colorama>=0.4.6" \
  "feedparser>=6.0.11" \
  "hypothesis>=6.100.0" \
  "lowbar>=2.2.1" \
  "markdown>=3.6" \
  "packaging>=24.0" \
  "pydantic==1.10.17" \
  "pyelftools>=0.31" \
  "pygments>=2.17.0" \
  "pyserial>=3.5" \
  "pyte>=0.8.2" \
  "regex>=2024.0.0" \
  "requests>=2.31.0" \
  "watchdog>=4.0.0" \
  "xmltodict>=0.13.0" \
  "Jinja2>=3.1.4" \
  "ptyprocess>=0.7.0"

echo "=== 5. Verifying imports in Python 3.12 ==="
python3.12 -c "import sys, PyQt6.QtWidgets, PyQt6.Qsci, PyQt6.QtSvg, serial, elftools, watchdog, pydantic; print('PY312_OK:', sys.version)"

echo "=== 6. Packaging /opt/python3.12 -> /out/embeetle-py312-armhf.tar.gz ==="
tar czf /out/embeetle-py312-armhf.tar.gz -C /opt python3.12
ls -lh /out/embeetle-py312-armhf.tar.gz
echo "EMBEETLE_PY312_ARMHF_DONE"
