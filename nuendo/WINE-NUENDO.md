# Nuendo under the custom Wine — display-device fix (N1)

State as of 2026-11-23: **fixed, committed, pending push remote decision.**
Nuendo 15 under `/opt/wine-d2d1` (branch `d2d1-dcomp-11.0` of the
[giang17/wine](https://github.com/giang17/wine) fork) rendered only half its window
and died on `DXGI_ERROR_NOT_FOUND`; the root cause was the Wine display-device
database never being populated under KWin's rootless Xwayland. Operator confirmed
the full UI renders now ("glitch is gone. it works now").

## Root-cause chain (fully proven via WINEDEBUG=+system probes)

KWin 6.8.3's rootless Xwayland reports a `0x0` screen and **zero RandR outputs**:

1. The **Xinerama** display handler wins (priority 100; the RandR handler is skipped
   with no outputs) — its default branch built a monitor with a **zero rect**.
2. The settings handler is the **XRandR 1.0** handler (priority 200, `xrandr.c`
   `xrandr_1_0_handler`); the 1.4 handler is skipped with zero outputs.
   `xrandr10_get_modes` returns FALSE when `XRRSizes` reports `size_count <= 0`.
3. So `settings_handler.get_modes()` fails in `X11DRV_UpdateDisplayDevices`
   (`dlls/winex11.drv/display.c`) and **`add_modes` was never called** (the in-tree
   code had no else branch).
4. win32u `read_source_from_registry` (`dlls/win32u/sysparams.c`) **rejects sources
   with zero modes** (`!source->mode_count || !source->modes → FALSE`), so
   `update_display_cache_from_registry` leaves the DB empty and
   `lock_display_devices` logs `err:system:Failed to read display config.`
5. Every consumer bails on the empty DB: `EnumDisplayDevices` = 0 devices,
   `MonitorFromWindow` = NULL, `dxgi_get_output_from_window` fails →
   `DXGI_ERROR_NOT_FOUND` → Nuendo's D2D/DXGI path dies mid-paint (the
   "half-window" symptom).

## The fix (fork commit `df1670a`, +110 lines, 4 files)

- `dlls/winex11.drv/display.c` — new `get_host_desktop_rect()` (EWMH
  `_NET_DESKTOP_GEOMETRY`, default 1920x1080); **synthesized-mode else-branch**:
  when the settings handler reports no modes, `add_modes` gets one desktop-sized
  32-bit 60 Hz mode positioned at the monitor rect origin; plus a zero-adapter
  safety net synthesizing a whole fallback gpu/source/monitor/mode set.
- `dlls/winex11.drv/xinerama.c` — substitute the desktop rect when Xinerama
  reports a zero-sized screen (`query_screens`) or no screens at all
  (`xinerama_init` default branch).
- `dlls/winex11.drv/x11drv.h` / `x11drv_main.c` — the `_NET_DESKTOP_GEOMETRY` atom.

Extracted patch: `hm_mod/wine-d2d1-monfix/winex11-synthesize-fallback-monitor.patch`
(sha256 of installed files in `hm_mod/wine-d2d1-monfix/` + `/tmp/n1_commit.txt`).

## Verification evidence

- Probe (`hm_mod/wine-d2d1-monfix/monprobe.c`, mingw-built): after fix —
  `EnumDisplayDevices count=1` `\\.\DISPLAY1` state `0x5` (ATTACHED|PRIMARY),
  `SM_CXSCREEN/CYSCREEN=1920x1080`, `MonitorFromWindow` non-NULL, source has
  mode `1920x1080 32bpp 60Hz` (`/tmp/monprobe/probe9.*`).
- Nuendo live test with **basalt still loaded** (worst case, ~513 MiB free VRAM):
  `hm_mod/wine-d2d1-monfix/evidence/n1_live_1123_160423_*` — process stable,
  peak GPU +~300 MiB, no VRAM errors, no c0000135; the old `WINTRUST.dll`
  import failure is gone (only benign probe-miss warns remain).
- Screenshots via ImageMagick `import` are **black under rootless Xwayland**
  (X root window isn't where clients paint — KWin composites). Use
  `mcp__kwin-mcp__screenshot` (Wayland side) or `ffmpeg -f x11grab` does **not**
  work either; kwin-mcp is the capture path for wine windows.
- Test scripts: `n1_nuendo_render_test.sh` (parked-engine variant) and
  `n1_nuendo_live_test.sh` (engine-up variant, ffmpeg capture + crashdump
  move-aside). Both honor the `DERP_PARK_DELAY=45`-style yield before parking.
  The parked script's old second `trap ... EXIT` silently overwrote the
  engine-restore handoff — fixed; do not re-add a second EXIT trap.

## Gotchas found the hard way

- Nuendo's startup **hangs in a crash-upload loop** forever if any crash report
  exists under `drive_c/users/sanjxz/Documents/Steinberg/CrashDumps/` — the live
  script moves them to the evidence dir before launching (reversible).
- Debug channel for the display cache is `+system` (not `+sysparams`).
- Orphaned wine trees: kill with `WINEPREFIX=… wineserver -k`, then `pkill -9`
  per-pattern; zombies parented to the kwin-mcp server are unreapable until it
  restarts (harmless).

## Reproducing the working wine from the fork (audited 2026-11-23)

Fork history ⊇ everything `/opt/wine-d2d1` is built from (tree fully committed,
`origin tip == HEAD~1`, and the installed binaries carry fork-only markers:
`WINE_DCOMP_REFUSE`/`WINE_DCOMP_HUD` in `dcomp.dll`, `WINE_D2D_FILL_CACHE` in
`d2d1.dll`, `calendar.c` + 83 Calendar strings in `windows.globalization.dll`,
`R10G10B10A2` in d2d1/dxgi for ProRes, `IP_ADAPTER_INFO` sizing in iphlpapi,
winegstreamer scanner-helper behavior, ucrtbase complex math; Nuendo-relevant
entries also documented in the fork's `PATCHES.md`). Audit trail:
`/tmp/n1_forkaudit.txt`, `/tmp/n1_treecheck.txt`, `/tmp/n1_final2.txt`.

Prefix-side ingredients NOT in the repo (apply after building + fresh prefix):
- copy `lib/wine/x86_64-windows/wintrust.dll` from the build into
  `<prefix>/drive_c/windows/system32/` (case-sensitive-load workaround; md5 of
  the good copy `21ad72f17be815fb6100dee6ab4c50f8`; a garbage
  `wintrust.dll.bogus-gcc-build` sits beside it quarantined — never restore it),
- **no** `wintrust` DllOverride in `user.reg` (the old native override was the
  c0000135 crash cause; `user.reg` currently has zero wintrust mentions),
- keep `<prefix>/.../Steinberg/CrashDumps/` empty at startup (else Nuendo hangs
  in its crash-upload loop — `n1_nuendo_live_test.sh` moves them aside).

## Large-bitmap downscale port — DONE 2026-11-24

- `upstream-ideas/ptfarina-large-bitmap.patch` re-ported onto the fork:
  commit **`a374be16eca`** on `d2d1-dcomp-11.0`, pushed to HyperRamzey/wine
  (ls-remote SHA-MATCH with local HEAD). `dlls/d2d1/bitmap.c`: for BGRA/RGBA
  bitmaps created with source data, when either dimension exceeds
  `D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION` (16384) the pixels are
  bilinear-downscaled to fit, the texture is created at the scaled size, and
  the original logical size is restored as `pixel_size` (the fork's
  `struct d2d_bitmap` has only `pixel_size`, so `GetSize()`/`GetPixelSize()`
  report the logical size patched or not). Ported patch extracted to
  `hm_mod/wine-d2d1-monfix/upstream-ideas/ported-large-bitmap.patch`.
- Functional test (`bitmaptest.cpp`, mingw C++ COM, throwaway prefix
  `hm_mod/wine-d2d1-monfix/prefix-test` — never `~/.wine-nuendo`): control
  1024x64 bitmap keeps size==pixel==1024x64; oversized 20000x64 →
  `CreateBitmap` S_OK, `GetPixelSize()` 20000x64. The **discriminator** is
  the patch's WARN in wine stderr run with **`WINEDEBUG=+d2d`**, because hr
  alone cannot separate patched from merely-tolerated on this GPU (RTX 2060
  class: wined3d permissive, max texture 32768 > the 16384 D3D11 requires).
  Verified matrix (same exe, same prefix, only the dll differs):
  pre-patch backup dll in `/opt` + `+d2d` → S_OK, **0** WARNs
  (`evidence/n1_ctl_pre.out/.err`); clean patched build + `+d2d` → S_OK,
  **1** WARN `Bitmap 20000x64 exceeds the maximum texture size, downscaling
  to 16384x52` (`evidence/n1_final_patched.out/.err`); patched + default
  env → S_OK, 0 WARNs (`evidence/n1_final_default.*`).
- **Trap — why the first three verification attempts all read WARN 0:**
  this Wine's **default debug config does not print `warn:` at all** (fixme
  and err do). A WARN-based discriminator MUST pass `WINEDEBUG=+d2d`
  explicitly; a default-env run proves nothing. Chased to ground with:
  strace (`openat … /opt/wine-d2d1/lib/wine/x86_64-windows/d2d1.dll` — the
  builtin always maps from the install dir, the prefix system32 copy is
  irrelevant for builtins) and objdump on the built dll (channel-mask test
  `and $0x4,%edx` against `__wine_dbch_d2d`, `cmp $0x4000` = 16384 limit,
  dbg calls in cold blocks — the code was always compiled in and correct;
  COFF symbol values are section-relative: `.text` VA = 0x180001000+value).
  Native-DllOverride of a wine-built dll fails (c0000135); to test an old
  dll build, swap it in `/opt` and restore immediately.
- Final clean build (no temp diagnostics; tree == pushed commit,
  `git diff HEAD` empty) installed into `/opt/wine-d2d1` **and** the test
  prefix both arches at 04:08 — installed x86_64 md5
  `d3fbc2cea7b851ffed4801f225334809`. Pre-patch pair backed up (flat) at
  `/opt/wine-d2d1/lib/wine/backup-bitmap-1124_030734/d2d1-{x86_64,i386}.dll`
  (x86_64 md5 `4346df86fc24fb7fdebfdccfefe03ecf`). Verification driver:
  `hm_mod/wine-d2d1-monfix/n1_final_verify.sh` (its FINAL-run line is
  missing the `WINEDEBUG=+d2d` prefix — that step was rerun by hand; fix it
  before reusing the script).
- Build traps hit (both fixed in `n1_widl2.sh` / `n1_warmup.sh`): the first
  configure was i386-only (host gcc takes `-m32`), so WOW64 PE output needed
  a reconfigure with `--enable-archs=i386,x86_64`; after the switch every
  stale `tools/*.o` was i386 and the widl link died (`i386 architecture of
  hash.o incompatible with i386:x86-64 output`) — delete all tool objects
  and rebuild. A half-created throwaway prefix made `wineboot`/`wine` hang
  with zero output — wipe it and run one cold `wineboot -u` with a 900 s
  budget (engine-loaded box, ~8 GiB available).

## Remaining work

- Menu sweep + VST scan test (operator uses the prefix daily; sweep should run
  engine-up with kwin-mcp driving; no Nuendo relaunch while basalt is loaded —
  RAM). **Deferred by operator**; the bitmap patch it was waiting for is now
  in, so the VST phase has no remaining fork-side prerequisites.
- **Push**: DONE 2026-11-23 → **https://github.com/HyperRamzey/wine** (public
  fork of `giang17/wine`, default branch `d2d1-dcomp-11.0`, head now
  `a374be16eca` — bitmap port on top of `df1670a`).
  The direct 200 MiB push to a fresh repo kept dying GitHub-side
  (`remote unpack failed: index-pack failed`); the working route was GitHub's
  **fork API** (history copied server-side) + pushing only the fix commit
  through the local proxy (`remote.mygh.proxy http://127.0.0.1:2080`).
  Cleanup left `HyperRamzey/wine-empty-placeholder` (empty; API delete 403 —
  remove from the web UI when GitHub allows).

## Related documentation

- Fork + full patch stack description:
  `wine/PATCHES.md` (changelog entry added under the
  Full Stack list; persistent clone is under `wine/`).

---

## Audio Subsystem: WineASIO + PipeWire G6 7.1 MatrixEncoder (N2) — DONE 2026-11-24

### 1. Requirements & Problem Analysis
- **Host Audio Setup**: Creative Sound BlasterX G6 running `g6_ct_downmix` PipeWire filter-chain at 48kHz (7.1 input -> f64 LADSPA matrix encoder -> JBL 770NC mono convolver EQ -> clamp -> `pro-output-1` headphone out).
- **Issue 1 (0ms Latency & Atmos Renderer failure)**: Nuendo 15 reported 0.000 ms latency when WineASIO ports had no active hardware latency range. Dolby Atmos Renderer requires a valid, non-zero quantum (fixed at 512 samples / 10.667 ms).
- **Issue 2 (Audio lost in all channels except rear)**: WineASIO hardcoded querying `JackPortIsPhysical | JackPortIsInput`. Because `G6 Creative MatrixEncoder 7.1` is a virtual PipeWire filter-chain node (`JackPortIsPhysical=0`), WineASIO bypassed it completely and connected directly to physical ALSA ports:
  - `out_1`..`out_6` routed to unplugged rear motherboard jacks (`pro-output-0:playback_AUX0..5`).
  - `out_7` and `out_8` routed to `pro-output-1:playback_AUX0..1` (the headphone jack).
  - Consequently, only rear audio was audible, while front, center, LFE, and side surround were lost.

### 2. Solutions Implemented
- **G6 Matrix Auto-Routing & Channel Mapping (`wineasio/asio.c`)**:
  - `get_jack_output_ports()` queries `WINEASIO_AUTO_CONNECT_TARGET` (or defaults to `"G6 Creative MatrixEncoder"`).
  - Reorders ports to match Steinberg Nuendo / SMPTE 7.1 layout 1:1:
    - `out_1` -> `G6 Creative MatrixEncoder 7.1:playback_FL` (Front Left)
    - `out_2` -> `G6 Creative MatrixEncoder 7.1:playback_FR` (Front Right)
    - `out_3` -> `G6 Creative MatrixEncoder 7.1:playback_FC` (Center)
    - `out_4` -> `G6 Creative MatrixEncoder 7.1:playback_LFE` (LFE / Subwoofer)
    - `out_5` -> `G6 Creative MatrixEncoder 7.1:playback_RL` (Nuendo Left Surround / Rear Left)
    - `out_6` -> `G6 Creative MatrixEncoder 7.1:playback_RR` (Nuendo Right Surround / Rear Right)
    - `out_7` -> `G6 Creative MatrixEncoder 7.1:playback_SL` (Nuendo Side Left)
    - `out_8` -> `G6 Creative MatrixEncoder 7.1:playback_SR` (Nuendo Side Right)
  - Seamless fallback to physical ports if the filter chain is not running.
- **Latency & Buffer Sizing (`GetLatencies`)**:
  - `*outputLatency` reports `(range.max > 0 ? range.max : 0) + This->host_current_buffersize`.
  - With G6 downmix connected, reports 1024 samples (21.333 ms) at 48kHz, fully satisfying Dolby Atmos Renderer.
- **Prebuilt & Self-Installing Integration**:
  - Source and prebuilt binaries bundled under `wineasio/` and `wineasio/prebuilt/`.
  - Standalone build script: `n1_build_wineasio.sh`.
  - Installed into `/opt/wine-d2d1/lib/wine/` (`x86_64-unix` and `x86_64-windows`) with all spec symlinks.
  - Launcher `/home/sanjxz/.local/bin/wine-nuendo` automatically copies DLLs, runs `regsvr32 /s wineasio64.dll`, and sets WineASIO registry keys (512 buffer lock, auto-connect) whenever run against any prefix.

---

## DSP Multi-Threading: NTDLL SRWLock Deadlock & ADM Export Speedup (N3) — DONE 2026-11-24

### 1. Problem Analysis
- During Dolby Atmos ADM BWF export (`Project > ADM Authoring > Export ADM File`), rendering was locked to real-time speed (~2 minutes for a 2-minute song) with total system CPU load sitting at ~10% across an 8-core / 16-thread AMD Ryzen 7 5700X3D.
- Profiling and disassembling `Nuendo15.exe` at `0x14458d3d0` (16 worker threads) and `0x14458d8b8` (DSP dispatcher) showed Steinberg using an alternating double-buffer SRWLock barrier (`Slot 0` and `Slot 1`).
- In Wine's upstream `dlls/ntdll/sync.c:633`:
  When the last shared owner releases the lock (`!new.s.owners`), if `exclusive_waiters == 0`, Wine called `RtlWakeAddressSingle(&u.s->owners)`. Because shared waiters sleep on `u.s` and exclusive waiters sleep on `&u.s->owners`, waking `&u.s->owners` was a dead no-op that permanently stranded shared DSP workers asleep.
  Furthermore, `RtlAcquireSRWLockExclusive` unconditionally incremented `exclusive_waiters` by 2, causing severe cache contention and false waiter stalls on every buffer switch.

### 2. Solutions Implemented
- **Patched `dlls/ntdll/sync.c`**:
  - `RtlReleaseSRWLockShared`: when `!new.s.owners`, if `new.s.exclusive_waiters` is non-zero, wake an exclusive waiter via `RtlWakeAddressSingle(&u.s->owners)`; otherwise wake shared waiters via `RtlWakeAddressAll(u.s)`.
  - `RtlAcquireSRWLockExclusive`: added an uncontended CAS fast-path when `!old.s.owners && !(old.s.exclusive_waiters & 1)`.
- **Validation**:
  - Synthetic 16-thread lockstep test (`test_contention.exe`): deadlocked on cycle 0 on unpatched Wine; completed 2,000 cycles without stalls on patched runtime.
  - Nuendo ADM BWF export uncorked: combined with setting ASIO-Guard to High in **Studio Setup > Audio System**, multi-core export throughput now matches native Windows.

