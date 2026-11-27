#!/bin/bash
# Install the freshly built (patched) d2d1.dll into /opt/wine-d2d1, backing up
# the pre-patch pair first. Run ONLY after the before-test confirmed the
# installed dll is the pre-patch one.
M=/mnt/aosp/Projects/wine-nuendo
B="$M/winebuild"
D=/opt/wine-d2d1
STAMP=$(date +%m%d_%H%M%S)
BK="$D/lib/wine/backup-bitmap-$STAMP"
{
  set -e
  ls -la "$B/dlls/d2d1/x86_64-windows/d2d1.dll" "$B/dlls/d2d1/i386-windows/d2d1.dll"
  sudo mkdir -p "$BK"
  sudo cp -a "$D/lib/wine/x86_64-windows/d2d1.dll" "$BK/d2d1-x86_64.dll"
  sudo cp -a "$D/lib/wine/i386-windows/d2d1.dll"   "$BK/d2d1-i386.dll"
  sudo cp -f "$B/dlls/d2d1/x86_64-windows/d2d1.dll" "$D/lib/wine/x86_64-windows/d2d1.dll"
  sudo cp -f "$B/dlls/d2d1/i386-windows/d2d1.dll"   "$D/lib/wine/i386-windows/d2d1.dll"
  echo "--- installed ---"
  ls -la "$D/lib/wine/x86_64-windows/d2d1.dll" "$D/lib/wine/i386-windows/d2d1.dll"
  echo "backup at $BK"
  echo N1INSTALL_DONE
} > "$M/install_dll.log" 2>&1
