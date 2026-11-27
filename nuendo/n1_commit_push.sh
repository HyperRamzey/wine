#!/bin/bash
# Commit the d2d1 large-bitmap port + PATCHES.md and push to the public fork
# (operator-approved for N1). Token extracted via git credential fill into a
# variable only — never printed. Push goes through the local proxy.
M=/mnt/aosp/Projects/wine-nuendo
cd "$M/wine" || exit 1
{
  git add dlls/d2d1/bitmap.c PATCHES.md
  git -c user.name='Sanjxz' -c user.email='36453187+HyperRamzey@users.noreply.github.com' \
    commit -m "d2d1: Downscale bitmaps larger than the maximum texture size.

Direct2D lets drivers tile bitmaps beyond D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION,
but wine creates a single texture, so oversized bitmaps (VSTGUI filmstrips)
fail to be created. For BGRA/RGBA data provided at creation, bilinearly
downscale the pixels to fit the texture limit and keep reporting the original
logical size from the bitmap.

Based on a patch by ptfarina."
  echo "commit rc=$?"
  git log -1 --format='%H %s'
  git diff HEAD^ HEAD --stat
  # ported patch file for our records
  git format-patch -1 HEAD -o "$M/upstream-ideas" --start-number=100 >/dev/null && \
    mv "$M"/upstream-ideas/0100-*.patch "$M/upstream-ideas/ported-large-bitmap.patch" 2>/dev/null
  ls -la "$M/upstream-ideas/ported-large-bitmap.patch"
  TOKEN=$(printf 'protocol=https\nhost=github.com\n\n' | timeout 20 git credential fill | sed -n 's/^password=//p')
  if [ -z "$TOKEN" ]; then echo "NO-TOKEN"; echo N1PUSH_DONE; exit 1; fi
  URL="https://x-access-token:${TOKEN}@github.com/HyperRamzey/wine.git"
  timeout 300 git -c http.proxy=http://127.0.0.1:2080 push "$URL" HEAD:d2d1-dcomp-11.0 2>&1 | sed "s/${TOKEN}/***REDACTED***/g"
  echo "push rc=${PIPESTATUS[0]}"
  timeout 60 git -c http.proxy=http://127.0.0.1:2080 ls-remote "$URL" refs/heads/d2d1-dcomp-11.0 2>&1 | sed "s/${TOKEN}/***REDACTED***/g"
  echo "local HEAD: $(git rev-parse HEAD)"
  unset TOKEN URL
  echo N1PUSH_DONE
} > "$M/commit-push.log" 2>&1
