#!/bin/bash
M=/mnt/aosp/Projects/wine-nuendo
cd "$M/winebuild" || exit 1
{
  echo "=== make tools $(date -Is) ==="
  timeout 1200 nice -n 10 make -j6 tools 2>&1
  echo "tools rc=${PIPESTATUS[0]}"
  echo "=== make dlls/d2d1 $(date -Is) ==="
  timeout 1800 nice -n 10 make -j6 -C dlls/d2d1 2>&1 | tail -8
  echo "d2d1 rc=${PIPESTATUS[0]}"
  ls -la dlls/d2d1/x86_64-windows/d2d1.dll dlls/d2d1/i386-windows/d2d1.dll 2>&1
  echo "N1WIDL_DONE"
} > "$M/widl.log" 2>&1
