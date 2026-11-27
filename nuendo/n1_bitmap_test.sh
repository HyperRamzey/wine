#!/bin/bash
# Functional test for the d2d1 large-bitmap downscale patch.
#   phase=before : run against the currently installed (pre-patch) d2d1.dll
#   phase=after  : run after the patched dll was installed
# Uses a THROWAWAY prefix (prefix-test), never ~/.wine-nuendo.
M=/mnt/aosp/Projects/wine-nuendo
PHASE=${1:-before}
STAMP=$(date +%m%d_%H%M%S)
OUT="$M/evidence/n1_bitmap_${PHASE}_${STAMP}"
mkdir -p "$M/evidence"
{
  echo "phase=$PHASE start=$(date -Is)"
  echo "=== compile (mingw) ==="
  cd "$M" || exit 1
  timeout 120 x86_64-w64-mingw32-g++ -std=gnu++17 -O1 -o bitmaptest.exe bitmaptest.cpp -ld2d1 -lwindowscodecs -luuid -lole32
  echo "compile rc=$?"
  [ -x bitmaptest.exe ] || { echo "COMPILE-FAIL"; echo N1BITMAP_DONE rc=2 > "$M/evidence/n1_bitmap_${PHASE}_latest"; exit 2; }

  export WINEPREFIX="$M/prefix-test"
  echo "=== wineboot (throwaway prefix) ==="
  timeout 600 /opt/wine-d2d1/bin/wineboot -u > /dev/null 2>&1
  echo "wineboot rc=$?"

  echo "=== run bitmaptest ==="
  timeout 300 /opt/wine-d2d1/bin/wine "$M/bitmaptest.exe" > "$OUT.out" 2> "$OUT.log"
  rc=$?
  echo "wine rc=$rc"
  echo "--- stdout ---"; cat "$OUT.out"
  echo "--- warn/err lines from log ---"
  grep -E 'warn|err' "$OUT.log" | head -15
  echo "--- patch WARN present? ---"
  grep -c 'exceeds the maximum texture size, downscaling' "$OUT.log"
  echo "verdict rc=$rc"
  timeout 30 wineserver -k > /dev/null 2>&1
  echo "N1BITMAP_DONE phase=$PHASE rc=$rc $(date -Is)" > "$M/evidence/n1_bitmap_${PHASE}_latest"
} > "$OUT.summary" 2>&1
echo "$OUT.summary" > "$M/evidence/n1_bitmap_${PHASE}_summary_path"
