#!/usr/bin/env bash
# =============================================================================
# N1 LIVE test: Nuendo under patched wine WITH THE ENGINE UP (no parking).
#
# Goal: answer the two open questions the parked 11:09 run could not --
#   (1) does the full Nuendo UI render (half-window glitch gone), and
#   (2) does it fit in the ~513 MiB VRAM that is free while basalt is loaded
#       (if yes, the interactive menu/VST sweep can run engine-up, no handshake
#        needed; if no, re-run n1_nuendo_render_test.sh parked and document it).
#
# Differences vs the parked script: no park/restore (engine untouched), Nuendo
# is LEFT RUNNING after capture so the agent can continue with an interactive
# kwin-mcp sweep on the same instance, and the stale crash reports from the
# pre-fix runs are moved aside first (the 11:09 run wedged its startup in the
# "was-sent-to-steinberg-logging-server" upload loop over them).
#
# Screenshots use ffmpeg x11grab (ImageMagick 7 `import` misparses its args on
# this Xwayland; xwininfo is not installed).
# Run detached: setsid nohup bash this.sh >/dev/null 2>&1 </dev/null &
# =============================================================================
set -u
EV=/mnt/aosp/Projects/wine-nuendo/evidence
RUN=n1_live_$(date +%m%d_%H%M%S)
LOG=$EV/${RUN}_wine.log
STATE=$EV/${RUN}_state.log
STATUS=/tmp/n1_live.status
GEOM=${N1_GEOM:-1920x1080}
mkdir -p "$EV"
: > "$STATUS"
st() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$STATUS" "$STATE"; }

[ -f /tmp/n1_livetest.running ] && { st "refusing: another live test in flight"; exit 3; }
: > /tmp/n1_livetest.running
trap 'rm -f /tmp/n1_livetest.running' EXIT

# --- move stale crash reports aside (reversible) ------------------------------
CD=$HOME/.wine-nuendo/drive_c/users/sanjxz/Documents/Steinberg/CrashDumps
if [ -d "$CD" ] && [ -n "$(ls -A "$CD" 2>/dev/null)" ]; then
  mkdir -p "$EV/${RUN}-crashdumps"
  mv "$CD"/* "$EV/${RUN}-crashdumps/" 2>/dev/null \
    && st "crashdumps moved aside" || st "WARN: crashdump move failed"
else
  st "crashdumps: nothing pending"
fi

# --- launch --------------------------------------------------------------------
export WINEPREFIX=$HOME/.wine-nuendo DISPLAY=:0 XAUTHORITY=/run/user/1000/xauth_KAINlv
export WINEDEBUG=warn+all,+seh
setsid nohup /opt/wine-d2d1/bin/wine "C:\\Program Files\\Steinberg\\Nuendo 15\\Nuendo15.exe" \
  > "$LOG" 2>&1 < /dev/null &
st "nuendo launched (wine pid $!); log $LOG; engine left running"
st "gpu at launch: $(timeout 15 nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader 2>&1)"

deadline=$((SECONDS + 180))
alive=0
while [ $SECONDS -lt $deadline ]; do
  if pgrep -f 'Nuend[o]15[.]exe' >/dev/null 2>&1; then alive=1; st "nuendo process alive at t+$SECONDS"; break; fi
  grep -q 'c0000135\|c0000005\|0000007b' "$LOG" 2>/dev/null && { st "nuendo died early (status in log)"; break; }
  sleep 3
done
[ "$alive" = 1 ] || st "WARNING: no Nuendo15 process within 180 s"

# full UI paint time (DAW + VST scan starts); sample GPU during it
for i in 1 2 3 4 5; do
  sleep 20
  st "gpu t+$((i*20))s-paint: $(timeout 15 nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader 2>&1)"
done

shot() {
  timeout 25 ffmpeg -hide_banner -loglevel error -f x11grab -video_size "$GEOM" \
    -i "${DISPLAY}+0,0" -frames:v 1 -y "$1" 2>>"$STATE" \
    && st "screenshot $1" || st "screenshot FAILED for $1"
}
shot "$EV/${RUN}_shot1.png"
sleep 30
shot "$EV/${RUN}_shot2.png"

st "gpu steady-state: $(timeout 15 nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader 2>&1)"
st "nuendo still up: $(pgrep -f 'Nuend[o]15[.]exe' >/dev/null 2>&1 && echo yes || echo NO)"

{
  echo "=== N1 nuendo LIVE test ($RUN, engine up) ==="
  echo "--- fatal loader/status lines:"
  grep -iE "import_dll|c0000135|c0000005|0000007b" "$LOG" | tail -10
  echo "--- dxgi/d3d/d2d/dcomp warns:"
  grep -iE "dxgi|d3d|d2d|dcomp" "$LOG" | tail -30
  echo "--- out-of-memory / vram errors:"
  grep -iE "out of memory|D3DERR_OUTOFVIDEOMEMORY|DXGI_ERROR_[a-z]+|E_OUTOFMEMORY" "$LOG" | tail -10
  echo "--- crash/upload loop markers:"
  grep -icE "was-sent-to-steinberg|CrashDumps" "$LOG"
  echo "--- last 20 lines:"
  tail -20 "$LOG"
} > "$EV/${RUN}_summary.txt" 2>&1

st "summary: $EV/${RUN}_summary.txt"
st "N1LIVE_DONE rc=0 (Nuendo LEFT RUNNING for interactive sweep)"
exit 0
