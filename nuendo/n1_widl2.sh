#!/bin/bash
# Fix the mixed-arch tools tree: the first configure was i386-only, so every
# tools/*.o is i386; after reconfiguring --enable-archs=i386,x86_64 the widl
# link (x86-64 output) chokes on hash.o. Delete all tool objects, rebuild.
M=/mnt/aosp/Projects/wine-nuendo
cd "$M/winebuild" || exit 1
{
  echo "=== clean tools objects $(date -Is) ==="
  find tools -name '*.o' -print -delete | tail -3
  echo "=== make tools $(date -Is) ==="
  timeout 1800 nice -n 10 make -j6 tools 2>&1 | tail -15
  echo "tools rc=${PIPESTATUS[0]}"
  file tools/widl/widl 2>&1
  echo "=== make dlls/d2d1 $(date -Is) ==="
  timeout 2400 nice -n 10 make -j6 -C dlls/d2d1 2>&1 | tail -20
  echo "d2d1 rc=${PIPESTATUS[0]}"
  ls -la dlls/d2d1/x86_64-windows/d2d1.dll dlls/d2d1/i386-windows/d2d1.dll 2>&1
  echo "N1WIDL2_DONE"
} > "$M/widl2.log" 2>&1
