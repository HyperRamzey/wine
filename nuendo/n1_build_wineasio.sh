#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WINEASIO_DIR="$DIR/wineasio"
WINE_OPT="/opt/wine-d2d1"

echo "=== Building WineASIO (64-bit) against $WINE_OPT ==="
cd "$WINEASIO_DIR"
make clean
make 64 CC="$WINE_OPT/bin/winegcc"

echo "=== Installing WineASIO into $WINE_OPT and /usr/lib/wine ==="
sudo install -m 755 build64/wineasio64.dll.so "$WINE_OPT/lib/wine/x86_64-unix/wineasio64.dll.so"
sudo ln -sf wineasio64.dll.so "$WINE_OPT/lib/wine/x86_64-unix/wineasio64.so"
sudo ln -sf wineasio64.dll.so "$WINE_OPT/lib/wine/x86_64-unix/wineasio.dll.so"
sudo ln -sf wineasio64.dll.so "$WINE_OPT/lib/wine/x86_64-unix/wineasio.so"
sudo install -m 644 build64/wineasio64.dll "$WINE_OPT/lib/wine/x86_64-windows/wineasio64.dll"
sudo ln -sf wineasio64.dll "$WINE_OPT/lib/wine/x86_64-windows/wineasio.dll"

sudo install -m 755 build64/wineasio64.dll.so /usr/lib/wine/x86_64-unix/wineasio64.dll.so 2>/dev/null || true
sudo ln -sf wineasio64.dll.so /usr/lib/wine/x86_64-unix/wineasio64.so 2>/dev/null || true
sudo ln -sf wineasio64.dll.so /usr/lib/wine/x86_64-unix/wineasio.dll.so 2>/dev/null || true
sudo ln -sf wineasio64.dll.so /usr/lib/wine/x86_64-unix/wineasio.so 2>/dev/null || true
sudo install -m 644 build64/wineasio64.dll /usr/lib/wine/x86_64-windows/wineasio64.dll 2>/dev/null || true
sudo ln -sf wineasio64.dll /usr/lib/wine/x86_64-windows/wineasio.dll 2>/dev/null || true

# Update prebuilt copy
cp -f build64/wineasio64.dll.so "$WINEASIO_DIR/prebuilt/"
cp -f build64/wineasio64.dll "$WINEASIO_DIR/prebuilt/"

echo "=== Done! WineASIO installed successfully ==="
