#!/bin/bash
# Re-configure for WOW64 (i386 + x86_64 PE via mingw crosses) — the first
# configure defaulted to i386-only because host gcc has -m32.
M=/mnt/aosp/Projects/wine-nuendo
cd "$M/winebuild" || exit 1
{
  echo "=== reconfigure $(date -Is) ==="
  timeout 900 "$M/wine/configure" --prefix=/opt/wine-d2d1-build --disable-tests \
      --enable-archs=i386,x86_64 2>&1 | tail -5
  echo "configure rc=${PIPESTATUS[0]}"
  echo "=== make dlls/d2d1 both arches $(date -Is) ==="
  timeout 1800 nice -n 10 make -j6 -C dlls/d2d1 2>&1 | tail -6
  echo "d2d1 rc=${PIPESTATUS[0]}"
  ls -la dlls/d2d1/x86_64-windows/d2d1.dll dlls/d2d1/i386-windows/d2d1.dll 2>&1
  echo "N1RECONF_DONE"
} > "$M/reconf.log" 2>&1
