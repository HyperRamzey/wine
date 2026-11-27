#!/bin/bash
# Rebuild d2d1 with the DIAG WARN, install to /opt + test prefix, run
# bitmaptest, capture. One cycle to find why the downscale branch doesn't fire.
M=/mnt/aosp/Projects/wine-nuendo
cd "$M/winebuild" || exit 1
{
  echo "=== build $(date -Is) ==="
  timeout 1200 nice -n 10 make -j6 -C dlls/d2d1 2>&1 | tail -4
  echo "build rc=${PIPESTATUS[0]}"
  echo "=== install $(date -Is) ==="
  sudo cp -f dlls/d2d1/x86_64-windows/d2d1.dll /opt/wine-d2d1/lib/wine/x86_64-windows/d2d1.dll
  sudo cp -f dlls/d2d1/i386-windows/d2d1.dll /opt/wine-d2d1/lib/wine/i386-windows/d2d1.dll
  cp -f dlls/d2d1/x86_64-windows/d2d1.dll "$M/prefix-test/drive_c/windows/system32/d2d1.dll"
  cp -f dlls/d2d1/i386-windows/d2d1.dll "$M/prefix-test/drive_c/windows/syswow64/d2d1.dll"
  echo "=== run $(date -Is) ==="
  export WINEPREFIX="$M/prefix-test"
  timeout 300 /opt/wine-d2d1/bin/wine "$M/bitmaptest.exe" > "$M/evidence/diag.out" 2> "$M/evidence/diag.err"
  echo "wine rc=$?"
  cat "$M/evidence/diag.out"
  echo "--- DIAG lines ---"
  grep -c 'DIAG bitmap' "$M/evidence/diag.err"
  grep 'DIAG bitmap\|exceeds the maximum' "$M/evidence/diag.err" | head
  timeout 20 wineserver -k 2>/dev/null
  echo N1DIAG_DONE
} > "$M/diag.log" 2>&1
