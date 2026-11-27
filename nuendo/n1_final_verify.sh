#!/bin/bash
# Final honest verification of the large-bitmap port:
#  1) rebuild d2d1 clean (DIAG removed; tree == pushed a374be16eca)
#  2) CONTROL: install PRE-PATCH backup into /opt, run test with WINEDEBUG=+d2d
#     -> expect oversized S_OK but ZERO "exceeds" WARNs (permissive GPU tolerates)
#  3) install CLEAN PATCHED into /opt + prefix, run again
#     -> expect exactly ONE "exceeds ... downscaling to 16384x52" WARN
M=/mnt/aosp/Projects/wine-nuendo
BK=/opt/wine-d2d1/lib/wine/backup-bitmap-1124_030734
E="$M/evidence"
cd "$M/winebuild" || exit 1
{
  echo "=== rebuild clean $(date -Is) ==="
  timeout 1200 nice -n 10 make -j6 -C dlls/d2d1 2>&1 | tail -3
  echo "build rc=${PIPESTATUS[0]}"
  strings -a dlls/d2d1/x86_64-windows/d2d1.dll | grep -ac 'DIAG bitmap' || echo "DIAG gone: 0"
  strings -a dlls/d2d1/x86_64-windows/d2d1.dll | grep -ac 'exceeds the maximum'

  echo "=== CONTROL run (pre-patch dll in /opt) $(date -Is) ==="
  sudo cp -f "$BK/d2d1-x86_64.dll" /opt/wine-d2d1/lib/wine/x86_64-windows/d2d1.dll
  sudo cp -f "$BK/d2d1-i386.dll"  /opt/wine-d2d1/lib/wine/i386-windows/d2d1.dll
  md5sum /opt/wine-d2d1/lib/wine/x86_64-windows/d2d1.dll
  export WINEPREFIX="$M/prefix-test"
  timeout 300 /opt/wine-d2d1/bin/wine "$M/bitmaptest.exe" > "$E/n1_ctl_pre.out" 2> "$E/n1_ctl_pre.err"
  echo "wine rc=$?"
  cat "$E/n1_ctl_pre.out"
  echo "exceeds-WARN count (expect 0): $(grep -ac 'exceeds the maximum' "$E/n1_ctl_pre.err" || true)"

  echo "=== install clean patched $(date -Is) ==="
  sudo cp -f dlls/d2d1/x86_64-windows/d2d1.dll /opt/wine-d2d1/lib/wine/x86_64-windows/d2d1.dll
  sudo cp -f dlls/d2d1/i386-windows/d2d1.dll  /opt/wine-d2d1/lib/wine/i386-windows/d2d1.dll
  cp -f dlls/d2d1/x86_64-windows/d2d1.dll "$M/prefix-test/drive_c/windows/system32/d2d1.dll"
  cp -f dlls/d2d1/i386-windows/d2d1.dll  "$M/prefix-test/drive_c/windows/syswow64/d2d1.dll"
  md5sum /opt/wine-d2d1/lib/wine/x86_64-windows/d2d1.dll \
         "$M/prefix-test/drive_c/windows/system32/d2d1.dll"

  echo "=== FINAL run (patched dll, WINEDEBUG=+d2d) $(date -Is) ==="
  timeout 300 /opt/wine-d2d1/bin/wine "$M/bitmaptest.exe" > "$E/n1_final_patched.out" 2> "$E/n1_final_patched.err"
  echo "wine rc=$?"
  cat "$E/n1_final_patched.out"
  echo "exceeds-WARN count (expect 1): $(grep -ac 'exceeds the maximum' "$E/n1_final_patched.err" || true)"
  grep -a 'exceeds the maximum' "$E/n1_final_patched.err" | head -2

  echo "=== default-env run (no WINEDEBUG; warn off by default) $(date -Is) ==="
  timeout 300 /opt/wine-d2d1/bin/wine "$M/bitmaptest.exe" > "$E/n1_final_default.out" 2> "$E/n1_final_default.err"
  echo "wine rc=$?"
  cat "$E/n1_final_default.out"
  echo "exceeds-WARN count (expect 0 by design): $(grep -ac 'exceeds the maximum' "$E/n1_final_default.err" || true)"

  timeout 20 wineserver -k 2>/dev/null
  echo N1FINAL_DONE
} > "$M/final-verify.log" 2>&1
