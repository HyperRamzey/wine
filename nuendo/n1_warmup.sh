#!/bin/bash
# Recreate the throwaway test prefix from scratch (previous attempts left it
# half-created; wine then produced zero output) and warm it once, un-rushed.
M=/mnt/aosp/Projects/wine-nuendo
export WINEPREFIX="$M/prefix-test"
{
  echo "=== memory ==="; free -m | head -3
  echo "=== wipe prefix $(date -Is) ==="
  timeout 30 /opt/wine-d2d1/bin/wineserver -k 2>/dev/null
  rm -rf "$M/prefix-test"
  echo "=== wineboot -u cold $(date -Is) ==="
  timeout 900 /opt/wine-d2d1/bin/wineboot -u 2>&1 | tail -20
  echo "wineboot rc=${PIPESTATUS[0]}"
  ls "$M/prefix-test/drive_c/windows/system32/kernel32.dll" 2>&1
  echo "N1WARM_DONE"
} > "$M/warmup.log" 2>&1
