#!/bin/bash
# Build only what's needed to replace d2d1.dll in /opt/wine-d2d1.
# Engine (basalt) is loaded: ~7 GiB available -> hard cap -j6, nice.
M=/mnt/aosp/Projects/wine-nuendo
cd "$M/winebuild" || exit 1
{
  echo "=== make tools $(date) ==="
  timeout 1200 nice -n 10 make -j6 tools 2>&1 | tail -5
  echo "tools rc=${PIPESTATUS[0]}"
  echo "=== make dlls/d2d1 $(date) ==="
  timeout 1800 nice -n 10 make -j6 -C dlls/d2d1 2>&1 | tail -20
  echo "d2d1 rc=${PIPESTATUS[0]}"
  ls -la dlls/d2d1/d2d1.dll 2>&1
  echo "N1BUILD_DONE"
} > "$M/build_d2d1.log" 2>&1
