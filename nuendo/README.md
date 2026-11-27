# Nuendo 15 on Linux — full setup with the `d2d1-dcomp-11.0` Wine fork

This directory is the deployment record for running **Steinberg Nuendo 15.0.40**
under **Wine 11.0** on Arch/CachyOS with KWin Wayland, including the three Wine
commits, the WineASIO routing changes and the PipeWire chain that make it usable
for mixing and Dolby Atmos ADM export.

Everything here was developed against the `d2d1-dcomp-11.0` branch of the
[giang17/wine](https://github.com/giang17/wine) fork, published in this
repository as [HyperRamzey/wine](https://github.com/HyperRamzey/wine).

## What was broken, and what fixed it

| Symptom | Fix | Where |
|---|---|---|
| Nuendo painted only half its window and died on `DXGI_ERROR_NOT_FOUND` under KWin's rootless Xwayland | winex11 synthesizes a desktop-sized display mode when Xinerama/RandR report a 0×0 screen and zero outputs; win32u then gets a non-empty display database | Wine commit `df1670a2837` (`dlls/winex11.drv/{display.c,xinerama.c,x11drv.h,x11drv_main.c}`) |
| VSTGUI filmstrip bitmaps taller or wider than 16384 px failed to create (`E_INVALIDARG`), leaving knobs and meters blank | d2d1 bilinearly downscales oversized source bitmaps to the D3D11 texture limit and keeps reporting the original logical size | Wine commit `a374be16eca` (`dlls/d2d1/bitmap.c`) |
| ADM BWF export ran at real-time speed (~10 % CPU total); DSP workers were stranded asleep | ntdll SRWLock shared-release now wakes shared waiters on `u.s` (or an exclusive waiter on `&u.s->owners`), plus an uncontended exclusive CAS fast path | Wine commit `8e4aca1e49f` (`dlls/ntdll/sync.c`) |
| Nuendo reported `0.000 ms` ASIO latency; only rear channels were audible | WineASIO auto-connects to the virtual `G6 Creative MatrixEncoder 7.1` node in 7.1 order and reports hardware range + buffer latency | `wineasio/asio.c` (bundled; built with the fork) |
| Dolby Atmos Renderer rejected the 0 ms / 0-quantum driver | 48 kHz / 512-sample fixed quantum end to end; WineASIO reports 1024 samples (21.333 ms) with the G6 chain | `pipewire/`, `launcher/wine-nuendo` |

The full forensic log — root-cause chain, probes, failed attempts and exact
evidence — is [WINE-NUENDO.md](WINE-NUENDO.md). This README is the reproducible
setup; that file is the field notebook.

## Tested environment

- **OS**: Arch Linux (CachyOS kernel 7.3.6), KWin 6.8.3 on Wayland with
  **rootless Xwayland**.
- **CPU/GPU**: AMD Ryzen 7 5700X3D (8C/16T), NVIDIA RTX 2060-class GPU, 12 GiB VRAM.
- **Audio**: Creative Sound BlasterX G6, PipeWire 48 kHz, virtual
  `G6 Creative MatrixEncoder 7.1` filter chain, JBL 770NC convolver EQ.
- **Application**: Steinberg Nuendo 15.0.40 (64-bit).
- **Wine**: `wine-11.0`, branch `d2d1-dcomp-11.0`; the three fixes are commits
  `df1670a2837`, `a374be16eca` and `8e4aca1e49f` (the `nuendo/` documentation
  commit sits on top).
- **Prefix**: 64-bit (`#arch=win64`), `$HOME/.wine-nuendo`, Wine-Mono for .NET.

The display fix is specific to Xwayland servers that report a zero-sized screen
and no RandR outputs. On a normal X11 session Wine's stock path already works;
the patch is additive and does not change the output there.

## Repository layout

```text
nuendo/
├── README.md                     this guide
├── WINE-NUENDO.md                the detailed field log (root causes, evidence)
├── n1_*.sh                       exact scripts used on the author's machine
├── monprobe.c                    display-device probe (mingw)
├── bitmaptest.cpp                d2d1 large-bitmap functional test (mingw)
├── bitmaptest.exe                prebuilt 64-bit test binary
├── winex11-synthesize-fallback-monitor.patch   extracted display fix
├── upstream-ideas/               source patches + upstream attribution
├── wineasio/                     WineASIO source, prebuilt DLLs, upstream docs
├── pipewire/                     G6 7.1 filter chain, 48 kHz clock, IR, LADSPA
├── launcher/wine-nuendo          daily-driver wrapper
├── evidence/                     logs, screenshots, lock tests, crash summaries
└── *.log                         build/verification logs
```

The `n1_*.sh` scripts are preserved as **run records**: they hard-code
`/mnt/aosp/Projects/wine-nuendo` and `/opt/wine-d2d1` (the logs show some
originally ran from `/mnt/aosp/Projects/Derp/hm_mod/wine-d2d1-monfix`). The
commands in this README are the parameterized versions.

## Prerequisites

Arch/CachyOS package set used here:

```bash
# CachyOS also provides opencl-icd-loader; on plain Arch use ocl-icd (same ICD).
sudo pacman -S --needed base-devel git mingw-w64-gcc \
  wine alsa-lib libpulse gst-plugins-base-libs \
  ocl-icd libgphoto2 vulkan-icd-loader \
  pipewire pipewire-jack wireplumber ladspa \
  wine-mono wine-gecko
```

- `mingw-w64-gcc` brings the x86_64 and i686 crosses
  (`x86_64-w64-mingw32-gcc`, `i686-w64-mingw32-gcc`) needed for both PE
  architectures and for the probes.
- `wine` is installed only to pull the runtime libraries the fork needs; the
  fork itself lives in `/opt/wine-d2d1` and is never the distro `wine`.
- PipeWire must expose the JACK API (`pipewire-jack`); WineASIO is a JACK client.
- Wine-Mono is required by the Steinberg installers; Wine-Gecko by embedded
  browser surfaces. Either install the distro packages or let Wine download them.
- NVIDIA proprietary driver (or another Vulkan/GL driver) with working
  `nvidia-smi`.
- **ntsync** (recommended): `/dev/ntsync` and `/usr/include/linux/ntsync.h`
  present before `./configure`; check `grep HAVE_LINUX_NTSYNC_H include/config.h`
  afterwards. With it, NT synchronisation runs in the kernel and the audio thread
  keeps up at 64 samples / 48 kHz without xruns. Without it Wine falls back to
  the wineserver.
- Nuendo 15 installer and licence from Steinberg (not included here).

## Build the Wine fork

```bash
git clone https://github.com/HyperRamzey/wine.git
cd wine
git checkout d2d1-dcomp-11.0
git merge-base --is-ancestor 8e4aca1e49f HEAD && echo "three fixes present"

./configure --prefix=/opt/wine-d2d1 --disable-tests --enable-archs=i386,x86_64
make -j"$(nproc)"
sudo make install
```

- `--enable-archs=i386,x86_64` is required: it builds the 32-bit PE side with
  the new WoW64 layout while the Unix side stays 64-bit. Without it a host `gcc`
  with `-m32` can leave you with an i386-only configure, and 32-bit hosts or
  plug-ins then load stale `d2d1`/`dcomp`/`dxgi` code.
- `--disable-tests` saves build time; omit it if you want Wine's test suite.
- On a low-memory or engine-loaded machine use `nice -n 10 make -j6`; the author
  built with ~7 GiB free.
- **Build trap**: after switching from an i386-only configure to
  `--enable-archs=i386,x86_64`, every `tools/*.o` is i386 and the 64-bit `widl`
  link fails with `i386 architecture of hash.o incompatible with i386:x86-64
  output`. Fix: `find tools -name '*.o' -delete && make tools/widl/all`
  (`make tools` is a no-op for widl on the generated Makefile).
- `make install` also installs `loader/wine.inf` into
  `/opt/wine-d2d1/share/wine/`; it carries the branch's registry defaults. Do not
  copy DLLs without it.
- Keep DXVK out of this prefix: it replaces `dxgi.dll`/`d3d11.dll` and bypasses
  the fork's composition and present paths.
- Distro alternative: `mklnln/wine-d2d1-dcomp` builds the same branch. Check
  that its build includes the three commits above before relying on it.

Verify:

```bash
git merge-base --is-ancestor 8e4aca1e49f HEAD && echo "three fixes present"
test -f /opt/wine-d2d1/share/wine/wine.inf && echo wine.inf OK
/opt/wine-d2d1/bin/wine --version    # informational; the sha is baked at configure time
```

## Create the prefix

```bash
export WINEPREFIX="$HOME/.wine-nuendo"
export PATH="/opt/wine-d2d1/bin:$PATH"
timeout 900 wineboot -u
```

- First cold boot creates the prefix and takes minutes. Do not interrupt it; a
  half-created prefix makes `wine`/`wineboot` hang with zero output. If that
  happens, run `wineserver -k`, delete the prefix and retry once with the full
  900 s budget.
- Confirm the architecture:

```bash
grep '#arch' "$WINEPREFIX/system.reg"      # #arch=win64
```

- Install Wine-Mono and Wine-Gecko when Wine prompts, or use the distro packages.

### wintrust workaround (required)

```bash
cp /opt/wine-d2d1/lib/wine/x86_64-windows/wintrust.dll \
   "$WINEPREFIX/drive_c/windows/system32/wintrust.dll"
md5sum "$WINEPREFIX/drive_c/windows/system32/wintrust.dll"
# known-good: 21ad72f17be815fb6100dee6ab4c50f8
```

**Do not add a `wintrust` DLL override.** Loading the wine-built DLL as native
fails with `c0000135` and was the original Nuendo crash cause. A fresh prefix
has no `wintrust` mention at all; after Nuendo has run, one
`Trust Providers\Software Publishing` key may appear. That key is harmless —
what must not exist is a `DllOverrides` entry:

```bash
grep -A5 'DllOverrides' "$WINEPREFIX/user.reg" | grep -i wintrust \
  && echo "ERROR: remove the wintrust override" || echo "no override OK"
```

### Keep crash dumps empty

Nuendo's startup wedges forever in its crash-upload loop if any report exists
under:

```text
$WINEPREFIX/drive_c/users/<user>/Documents/Steinberg/CrashDumps/
```

Archive them before every launch. `launcher/wine-nuendo` does this
automatically by moving them to `CrashDumps_Archived/` (reversible).

## Install Nuendo 15

1. Run Steinberg Download Assistant or the downloaded `Setup.exe` in this prefix.
2. Steinberg's bootstrapper hosts PowerShell in-process through
   `System.Management.Automation`, which Wine-Mono does not ship. Without the
   fork's shim the installer logs "Finished Installation", exits 0 and installs
   nothing. Build and install the shim into the prefix's Wine-Mono GAC:

   ```bash
   ../scripts/mono-sma-shim/build.sh
   ../scripts/mono-sma-shim/install.sh --prefix "$WINEPREFIX"
   ../scripts/mono-sma-shim/install.sh --prefix "$WINEPREFIX" --status
   ```

   Full details: `../documentation/steinberg-setup-guide.md` and
   `../scripts/mono-sma-shim/README.md`. A later `wineboot -u` with a newer Wine
   replaces Wine-Mono and the shim; rerun the install (or check `--status`,
   which exits 3 when the shim is missing).
3. Install Nuendo 15 to the default
   `C:\Program Files\Steinberg\Nuendo 15\`.

## WineASIO (G6 7.1 routing + latency fix)

`wineasio/` is a WineASIO tree with the routing and latency changes used here.
Build it against the patched Wine:

```bash
export PATH="/opt/wine-d2d1/bin:$PATH"   # WINECC/WINEBUILD resolve here too
cd wineasio
make clean
make 64 CC=/opt/wine-d2d1/bin/winegcc
```

`CC` overrides compilation; the link uses `WINECC` and the fake module uses
`WINEBUILD`, which resolve from `PATH` — keep `/opt/wine-d2d1/bin` first.

Install the Unix and PE halves into the fork's lib directories:

```bash
W=/opt/wine-d2d1/lib/wine
sudo install -m755 build64/wineasio64.dll.so "$W/x86_64-unix/"
sudo ln -sf wineasio64.dll.so "$W/x86_64-unix/wineasio64.so"
sudo ln -sf wineasio64.dll.so "$W/x86_64-unix/wineasio.dll.so"
sudo ln -sf wineasio64.dll.so "$W/x86_64-unix/wineasio.so"
sudo install -m644 build64/wineasio64.dll "$W/x86_64-windows/"
sudo ln -sf wineasio64.dll "$W/x86_64-windows/wineasio.dll"
```

`n1_build_wineasio.sh` performs the same steps and also copies the result into
`wineasio/prebuilt/`. The bundled prebuilt pair matches the installed files:

```text
2eead97a6392d9dc87e176f253c29672  wineasio64.dll
783e5981e5451fb8455fc0a415e1ce2f  wineasio64.dll.so
```

Register it in the prefix (the launcher does this on first run):

```bash
cp "$W/x86_64-windows/wineasio64.dll" "$WINEPREFIX/drive_c/windows/system32/"
wine regsvr32 /s wineasio64.dll
```

### Registry defaults

```text
[HKEY_CURRENT_USER\Software\Wine\WineASIO]
"Preferred buffersize"=dword:00000200   ; 512 samples = 10.667 ms at 48 kHz
"Fixed buffersize"=dword:00000001
"Autostart server"=dword:00000000       ; PipeWire/JACK is already running
"Connect to hardware"=dword:00000001
"Number of inputs"=dword:00000010       ; 16
"Number of outputs"=dword:00000010      ; 16
```

### Environment

| Variable | Value used here | Effect |
|---|---|---|
| `WINEASIO_AUTO_CONNECT_TARGET` | `G6 Creative MatrixEncoder` | Port-name substring to auto-connect |
| `WINEASIO_PREFERRED_BUFFERSIZE` | `512` | Requested buffer size |
| `WINEASIO_FIXED_BUFFERSIZE` | `on` | Lock the buffer size (already the default) |
| `WINEASIO_NUMBER_INPUTS` / `_OUTPUTS` | `16` / `16` | Port counts |
| `WINEASIO_AUTOSTART_SERVER` | `off` | Do not spawn a private JACK server |
| `WINEASIO_CONNECT_TO_HARDWARE` | `on` | Auto-connect to physical hardware ports when no target matches (latency uses `range.max` regardless) |

The three boolean variables accept only `on`/`off`; `1`/`0` are silently
ignored. The registry DWORDs above still use 1/0.

### What the bundled `asio.c` changes

- `get_jack_output_ports()` reads `WINEASIO_AUTO_CONNECT_TARGET` first and uses
  the matching ports as-is. Otherwise it tries `G6 Creative MatrixEncoder`,
  reorders that node's ports to Steinberg's 7.1 order, and connects there
  instead of to physical ALSA ports. If neither is found, it falls back to the
  physical `JackPortIsPhysical | JackPortIsInput` ports as before.
- `GetLatencies()` reports `(range.max > 0 ? range.max : 0) + buffer_size`.
  With the G6 chain that is 1024 samples **21.333 ms** at 48 kHz; without a
  hardware range it reports 512 samples and never `0.000 ms`.
- Channel map:

| WineASIO port | G6 MatrixEncoder port | Nuendo / SMPTE 7.1 |
|---|---|---|
| `out_1` | `playback_FL` | Front Left |
| `out_2` | `playback_FR` | Front Right |
| `out_3` | `playback_FC` | Center |
| `out_4` | `playback_LFE` | LFE |
| `out_5` | `playback_RL` | Left Surround / Rear Left |
| `out_6` | `playback_RR` | Right Surround / Rear Right |
| `out_7` | `playback_SL` | Side Left |
| `out_8` | `playback_SR` | Side Right |

## PipeWire: G6 MatrixEncoder 7.1 chain

The chain turns the G6 into an 8-channel sink, applies the reverse-engineered
Creative `CMatrixEncoderEfxMod` downmix, a JBL 770NC convolver EQ and a clamp,
then feeds the G6 headphone output at 48 kHz.

Install the two drop-ins (run from the `nuendo/` directory):

```bash
mkdir -p ~/.config/pipewire/pipewire.conf.d \
         ~/.config/pipewire/irs ~/.local/lib/linuxblaster

sed "s|/home/sanjxz|$HOME|g" pipewire/99-g6-ct-downmix.conf \
  > ~/.config/pipewire/pipewire.conf.d/99-g6-ct-downmix.conf
cp pipewire/99-clock-rate.conf \
  ~/.config/pipewire/pipewire.conf.d/

cp pipewire/irs/jbl770nc_mastering_mono_48k.wav ~/.config/pipewire/irs/
install -m755 pipewire/lib/libg6ct_ladspa_f64.so \
  ~/.local/lib/linuxblaster/
```

- `99-clock-rate.conf` sets `default.clock.rate = 48000`. It lives in
  `pipewire.conf.d/`: a user-level `pipewire.conf` **replaces** the stock config
  instead of merging with it, which silently drops `protocol-native` (the known
  way to make `pactl`/`paplay` hang).
- `99-g6-ct-downmix.conf` loads the LADSPA plugin
  `libg6ct_ladspa_f64.so` (`g6ct_matrix_encoder`, `Channel Mask = 1599`) in f64,
  then two f32 convolvers using the mono 48 kHz JBL 770NC IR, then clamp to
  [-1, 1]. The 8-channel node is `g6_ct_downmix` (Audio/Sink); its passive
  stereo playback side is `g6_ct_downmix.output`.
- Set `target.object` in the config to **your** G6 output sink. The author's is
  `alsa_output.pci-0000_08_00.4.pro-output-1` (the headphone jack):

```bash
pactl list short sinks
pw-cli ls Node | grep -i -A2 'g6\|matrix'
```

- The LADSPA binary here is an x86_64 build of the operator's
  [g6me](https://github.com/HyperRamzey/g6me) matrix encoder
  (reverse-engineered from `KSUSBAPO64.dll`). The IR was generated with
  [HyprEQ](https://github.com/HyperRamzey/HyprEQ); the -8.24 dB preamp is baked
  into the file.
- Restart and verify:

```bash
systemctl --user restart pipewire pipewire-pulse wireplumber
pw-cli ls Node | grep -i -A4 g6_ct_downmix
pactl list short sinks | grep -i g6_ct_downmix
pactl list sinks | grep -i -A3 'G6 Creative MatrixEncoder'
pw-link -l | grep -i g6
```

The author's live check reported both `g6_ct_downmix` and
`g6_ct_downmix.output` present.

## Launcher

```bash
mkdir -p ~/.local/bin
install -m755 launcher/wine-nuendo ~/.local/bin/wine-nuendo
# ensure ~/.local/bin is on PATH (this machine adds it from ~/.bashrc)
wine-nuendo --version
wine-nuendo "C:\\Program Files\\Steinberg\\Nuendo 15\\Nuendo15.exe"
```

`wine-nuendo` is the daily driver. It:

1. Defaults `WINEPREFIX` to `$HOME/.wine-nuendo` and puts
   `/opt/wine-d2d1/bin` first on `PATH` (distro Wine and `~/.wine` untouched).
2. Re-detects a live `XAUTHORITY` under `/run/user/$UID/xauth_*` if unset/stale.
3. Exports `PIPEWIRE_LATENCY=512/48000`, `PIPEWIRE_QUANTUM=512/48000`,
   `WINEASIO_PREFERRED_BUFFERSIZE=512`,
   `WINEASIO_FIXED_BUFFERSIZE=on` and
   `WINEASIO_AUTO_CONNECT_TARGET="G6 Creative MatrixEncoder"`.
4. Self-installs WineASIO into the prefix when the DLL or its registration is
   missing, runs `regsvr32 /s wineasio64.dll`, and writes the WineASIO registry
   keys.
5. Moves pending Steinberg crash reports to `CrashDumps_Archived/`.
6. `exec`s `/opt/wine-d2d1/bin/wine "$@"`.

Edit `WINE_OPT` at the top if the fork is installed somewhere else.

## Nuendo settings

- **Studio Setup → Audio System**: ASIO driver **WineASIO**. Fixed buffer 512
  samples at 48 kHz.
- **ASIO Guard**: High. This is the setting that, together with the ntdll
  SRWLock fix, takes ADM BWF export off real-time speed.
- **Dolby Atmos Renderer**: requires a non-zero, fixed quantum (512 samples /
  10.667 ms). With the G6 chain WineASIO reports 1024 samples (21.333 ms)
  end-to-end, which satisfies it; the old 0.000 ms reading is gone.
- Output buses follow the channel map above; the G6 downmix is the last node
  before the headphones.

## Verification

Run these before blaming an application. Each one exercises a fix directly.

### 1. Display devices (`df1670a2837`)

```bash
x86_64-w64-mingw32-gcc -O1 -o monprobe.exe monprobe.c
WINEPREFIX="$HOME/.wine-nuendo" /opt/wine-d2d1/bin/wine monprobe.exe
```

Expected on the fixed fork:

```text
device 0: \\.\DISPLAY1 state=00000005
EnumDisplayDevices count=1
SM_CXSCREEN=1920 SM_CYSCREEN=1080
EnumDisplayMonitors:
monitor rc=(0,0,1920,1080) work=(0,0,1920,1080) primary=1 name=\\.\DISPLAY1
MonitorFromWindow=0x...
```

Before the fix, `count=0`, `SM_CXSCREEN=0`, and `MonitorFromWindow` is NULL.
The display cache debug channel is `+system` (not `+sysparams`); the failure
line is `err:system:Failed to read display config.`

### 2. Large bitmaps (`a374be16eca`)

```bash
x86_64-w64-mingw32-g++ -std=gnu++17 -O1 -o bitmaptest.exe bitmaptest.cpp \
  -ld2d1 -lwindowscodecs -luuid -lole32
WINEPREFIX="$HOME/.wine-nuendo" WINEDEBUG=+d2d \
  /opt/wine-d2d1/bin/wine bitmaptest.exe
```

Expected stdout:

```text
control 1024x64: size=1024.000000x64.000000 pixel=1024x64
oversized 20000x64: hr=0x00000000
oversized: pixel=20000x64
RESULT: OVERSIZED-USABLE, logical size kept
```

Expected stderr to contain exactly one matching line (other fixme/trace lines
are normal):

```text
warn:d2d:... Bitmap 20000x64 exceeds the maximum texture size, downscaling to 16384x52
```

**The `WINEDEBUG=+d2d` is mandatory.** The default debug configuration does not
print `warn:` at all. On a permissive GPU the unpatched DLL also returns `S_OK`
(the driver tiles the texture), so the WARN is the only discriminator. The
verified matrix was: pre-patch backup DLL + `+d2d` → `S_OK`, **0** WARNs;
patched DLL + `+d2d` → `S_OK`, **1** WARN; patched DLL + default env → `S_OK`,
0 WARNs by design.

d2d1 hashes from that run (x86_64):

```text
d3fbc2cea7b851ffed4801f225334809  patched
4346df86fc24fb7fdebfdccfefe03ecf  pre-patch backup
```

Builtins always map from the install directory
(`/opt/wine-d2d1/lib/wine/x86_64-windows/d2d1.dll`); the prefix's `system32`
copy is irrelevant for a builtin. To test another build, swap the DLL in `/opt`
and restore it immediately. A native override of the wine-built DLL fails with
`c0000135`.

### 3. SRWLock barrier (`8e4aca1e49f`)

`evidence/srwlock/` contains both models and runtime tests:

```bash
cd evidence/srwlock
x86_64-w64-mingw32-gcc -O2 -o test_system_srw.exe test_system_srw.c
WINEPREFIX="$HOME/.wine-nuendo" /opt/wine-d2d1/bin/wine test_system_srw.exe
```

Expected: `SUCCESS! 2000 cycles completed with system SRW locks!`

- `test_system_srw.c` — 16 threads, real `AcquireSRWLockShared` /
  `ReleaseSRWLockShared`, alternating double-buffer barrier. This is the
  runtime test; it stalls on an unpatched ntdll.
- `test_steinberg_barrier.c` — the same shape with a 16-bit completion mask,
  10,000 iterations.
- `test_unpatched_srw.c` / `test_patched_srw.c` / `test_contention.c` — user-mode
  models of Wine's algorithm. The unpatched model wakes `&owners` while shared
  waiters sleep on `u.s`, so the workers are stranded; the field log records the
  modeled test freezing at cycle 0 before the fix and completing 2,000 cycles
  after it.

### 4. Nuendo live run

```bash
setsid nohup bash ./n1_nuendo_live_test.sh >/dev/null 2>&1 </dev/null &
```

The script moves pending crash dumps aside, launches Nuendo with the engine
still up, samples GPU memory, captures two screenshots and writes a summary
under `evidence/`. It hard-codes the author's paths
(`EV=/mnt/aosp/Projects/wine-nuendo/evidence`,
`XAUTHORITY=/run/user/1000/xauth_KAINlv`, the live author's Xauthority file);
edit those constants before reusing it. `n1_nuendo_render_test.sh` is the
parked-engine variant used when VRAM is tight (it stops and restarts the local
inference engine).

**Screenshots under rootless Xwayland**: ImageMagick `import` and
`ffmpeg -f x11grab` return black frames, because the X root window is not where
KWin composites the clients. Capture from the Wayland side (for example the
`kwin-mcp` screenshot tool). The PNGs in `evidence/` that are black are kept as
proof of that failure mode, not as UI evidence.

## Troubleshooting

- **Half window / `DXGI_ERROR_NOT_FOUND`**: the chain is Xinerama builds a
  zero-rect monitor → XRandR 1.0 `XRRSizes` reports 0 → `add_modes` never runs →
  win32u rejects sources with no modes → display database empty →
  `EnumDisplayDevices` 0 → `dxgi_get_output_from_window` fails. The fork
  synthesizes a desktop-sized mode from `_NET_DESKTOP_GEOMETRY` (1920×1080
  default) and a whole fallback gpu/source/monitor/mode set. Verify with
  `WINEDEBUG=+system` and `monprobe.exe`.
- **`warn:` lines missing**: default Wine debug config prints `fixme` and `err`
  only. Pass `WINEDEBUG=+d2d` (or `+system`, `+seh`) explicitly.
- **`c0000135` on Nuendo start**: a native `wintrust` override. Remove it; keep
  only the copied builtin DLL in `system32` and the Trust Providers key.
- **Nuendo hangs before its window**: stale reports in `CrashDumps/`. Archive
  them; the launcher does it automatically.
- **0.000 ms ASIO latency / only rear channels**: the G6 filter chain is not
  running, so WineASIO falls back to physical ALSA ports. Check
  `pw-cli ls Node`, `pactl list short sinks`, and that the installed WineASIO is
  the bundled build (`md5sum` above).
- **Orphaned Wine processes**: `WINEPREFIX=... wineserver -k`, then kill the
  remaining `Nuendo15.exe`/`wineserver` processes. Zombies parented to a
  desktop-integration server may be unreapable until that server restarts;
  harmless.
- **DXVK**: do not install it in this prefix. It replaces `dxgi`/`d3d11` and
  skips this branch's composition swapchain and DComp readback.
- **KWin/compositor updates**: the display fix reacts to a zero-sized screen and
  zero RandR outputs. Re-run `monprobe.exe` after a compositor upgrade.
- **Build memory**: with the local inference engine loaded, use
  `nice -n 10 make -j6`; a full `-j$(nproc)` build can OOM. The fork's
  `PATCHES.md` also documents the ntsync, GNU ld `--rosegment` and DXVK details.

## Attribution and licences

- **Wine** is LGPL-2.1-or-later. The fork is
  [giang17/wine](https://github.com/giang17/wine); this deployment's branch is
  `d2d1-dcomp-11.0` in [HyperRamzey/wine](https://github.com/HyperRamzey/wine).
- The large-bitmap port is based on ptfarina's patch and gist:
  <https://gist.github.com/ptfarina/a16294ef910f42e022fbe9b4871d8d1d>.
  The original and ported patches are in `upstream-ideas/`.
- **WineASIO** is LGPL/GPL; see `wineasio/COPYING.LIB` and
  `wineasio/COPYING.GUI`. The G6 routing and latency changes are local to this
  bundle.
- The G6 matrix encoder LADSPA plugin is from the operator's
  [g6me](https://github.com/HyperRamzey/g6me) reverse-engineering project; the
  JBL 770NC IR was generated with
  [HyprEQ](https://github.com/HyperRamzey/HyprEQ).
- Nuendo and the Steinberg installers are proprietary and are **not** included.
  The `.dmp` crash files are excluded from this repository.

## Commit map

| Commit | Subject |
|---|---|
| `df1670a2837` | winex11: display devices on rootless Xwayland servers with no RandR output |
| `a374be16eca` | d2d1: Downscale bitmaps larger than the maximum texture size |
| `8e4aca1e49f` | ntdll: Fix dead wakeup on shared release and add uncontended fast-path in SRW locks |

The display fix is also extracted as
`winex11-synthesize-fallback-monitor.patch`; the bitmap and SRW patches are in
`upstream-ideas/`. The exact run scripts, build logs, screenshots, test sources
and crash summaries used to verify all of the above are under `evidence/` and
the `*.log` files in this directory. The display probe output itself was left
in `/tmp/monprobe/` on the author's machine and is not part of this bundle;
`monprobe.c` reproduces it.

