#!/usr/bin/env bash
# =============================================================================
# N1: Nuendo-under-patched-wine render test WITH GPU headroom.
#
# basalt (the engine serving THIS agent session) holds ~11.3 GiB of the 12.2 GiB
# card; a render test with 513 MiB free proves nothing. So this script parks the
# engine, launches Nuendo against a nearly-empty GPU, captures X-root
# screenshots (ImageMagick `import`, display :0 = the rootless Xwayland KWin
# gives wine) + the wine log + nvidia-smi samples, kills Nuendo, restarts the
# engine and waits for /health "loaded": true before writing the status file.
#
# Park/restore logic is verbatim from hm_mod/strata_build.sh (the canonical
# engine handshake on this host): SIGINT the python server, TERM/KILL a lingering
# engine, `sleep infinity | exec basalt` to restart, readiness = loaded && !loading.
# A PARK_DELAY yield (default 45 s) lets the agent turn that launched this script
# finish its in-flight request before the engine goes away -- same reason as
# strata_build.sh §0b ("yield before parking"), which learned it by losing a
# session to "Connection lost mid-response".
#
# Engine restart lives in the EXIT trap: every early exit path brings the engine
# back. Run detached: setsid nohup bash this-script >/dev/null 2>&1 </dev/null &
# =============================================================================
set -u
EV=/mnt/aosp/Projects/wine-nuendo/evidence
RUN=n1_nuendo_$(date +%m%d_%H%M%S)
LOG=$EV/${RUN}_wine.log
STATE=$EV/${RUN}_state.log
STATUS=/tmp/n1_engtest.status
GEOM=${N1_GEOM:-1920x1080}   # desktop size confirmed by probe9 (_NET_DESKTOP_GEOMETRY)
mkdir -p "$EV"
: > "$STATUS"
st() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$STATUS" "$STATE"; }

BASALT_HOME_DIR=${BASALT_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/basalt}
BASALT_APP=$BASALT_HOME_DIR/app
BASALT_SERVER_PAT='serve\.server --engine-bin .*basalt'
BASALT_ENGINE_PAT="$BASALT_APP/bin/basalt --serve"
ENGINE_URL=http://127.0.0.1:8080
DERP_LOGS=/mnt/aosp/Projects/Derp/hm_mod/logs
mkdir -p "$DERP_LOGS"

basalt_server_pids() { pgrep -f "$BASALT_SERVER_PAT" 2>/dev/null || true; }
basalt_engine_pids() { pgrep -f "$BASALT_ENGINE_PAT" 2>/dev/null || true; }
basalt_running() { [ -n "$(basalt_engine_pids)$(basalt_server_pids)" ]; }

engine_ready() {
  local h
  h=$(curl -s --max-time 5 "$ENGINE_URL/health" 2>/dev/null || true)
  if printf '%s' "$h" | grep -q '"loaded"'; then
    printf '%s' "$h" | grep -Eq '"loaded": *(true|"true"|1)' || return 1
    if printf '%s' "$h" | grep -Eq '"loading": *(true|"true"|1)'; then return 1; fi
    return 0
  fi
  curl -s --max-time 5 "$ENGINE_URL/v1/models" 2>/dev/null | grep -q '"value": *"loaded"'
}

PARKED=0
park_engine() {
  local ints p _ e
  ints=$(basalt_server_pids); e=$(basalt_engine_pids)
  [ -z "$ints$e" ] && { st "engine: nothing running to park"; return 0; }
  PARKED=1
  st "engine: parking (SIGINT=[$ints] engine=[$e])"
  for p in $ints; do kill -INT "$p" 2>/dev/null || true; done
  for _ in $(seq 1 60); do
    e=$(pgrep -f "$BASALT_ENGINE_PAT" 2>/dev/null || true)
    [ -n "$e" ] || { st "engine: engine gone"; break; }
    sleep 2
  done
  e=$(pgrep -f "$BASALT_ENGINE_PAT" 2>/dev/null || true)
  if [ -n "$e" ]; then
    st "engine: still up after SIGINT ([$e]); TERM"
    for p in $e; do kill -TERM "$p" 2>/dev/null || true; done
    for _ in $(seq 1 30); do
      e=$(pgrep -f "$BASALT_ENGINE_PAT" 2>/dev/null || true)
      [ -n "$e" ] || { st "engine: engine gone"; break; }
      sleep 2
    done
  fi
  e=$(pgrep -f "$BASALT_ENGINE_PAT" 2>/dev/null || true)
  if [ -n "$e" ]; then
    st "engine: ignored TERM; KILL ([$e])"
    for p in $e; do kill -KILL "$p" 2>/dev/null || true; done
    sleep 3
  fi
  for p in $ints; do kill -KILL "$p" 2>/dev/null || true; done
}

start_engine() {
  if basalt_running; then st "engine: basalt already running, nothing to start"; return 0; fi
  if ! command -v basalt >/dev/null 2>&1; then st "WARN: basalt not on PATH -- start by hand"; return 1; fi
  setsid bash -c 'sleep infinity | exec basalt' >>"$DERP_LOGS/basalt_runtime.log" 2>&1 < /dev/null &
  st "engine: starting basalt (session pid $!); waiting for model load"
  for _ in $(seq 1 240); do
    if basalt_running && engine_ready; then
      st "engine: model loaded and answering on $ENGINE_URL"
      return 0
    fi
    sleep 5
  done
  st "WARN: no loaded model within 20 min -- start by hand: basalt"
  return 1
}

finish() {
  local rc=$?
  rm -f /tmp/n1_engtest.running
  st "script exiting (rc=$rc); engine handoff"
  [ "$PARKED" = 1 ] || { st "engine was never parked; nothing to restart"; st "N1TEST_DONE rc=$rc engine=untouched"; return 0; }
  start_engine && st "N1TEST_DONE rc=$rc engine=ready" || st "N1TEST_DONE rc=$rc engine=NOT-READY"
}
trap finish EXIT

# --- preflight ---------------------------------------------------------------
if pgrep -f 'strata_build[.]sh' >/dev/null 2>&1; then
  st "refusing: a strata_build supervisor is mid-handshake"; exit 3
fi
[ -f /tmp/n1_engtest.running ] && { st "refusing: another n1 test in flight"; exit 3; }
# A pending crash report from an earlier run makes Nuendo's startup hang in its
# crash-upload loop forever (observed 2026-11-23 11:10: endless
# NtQueryAttributesFile on "...was-sent-to-steinberg-logging-server.dmp").
# Move ALL crash reports aside to the evidence dir first -- reversible, nothing
# under the prefix is deleted.
CD=$HOME/.wine-nuendo/drive_c/users/sanjxz/Documents/Steinberg/CrashDumps
if [ -d "$CD" ] && [ -n "$(ls -A "$CD" 2>/dev/null)" ]; then
  mkdir -p "$EV/${RUN}-crashdumps"
  mv "$CD"/* "$EV/${RUN}-crashdumps/" 2>/dev/null \
    && st "crashdumps moved aside to $EV/${RUN}-crashdumps" \
    || st "WARN: crashdump move failed (startup may hang on the upload loop)"
fi
: > /tmp/n1_engtest.running
# NOTE: do NOT add a second `trap ... EXIT` below this point -- it overwrites
# finish(), and the 2026-11-23 11:09 run ended with no N1TEST_DONE line and no
# engine handoff for exactly that reason. finish() removes the lockfile itself.

# yield so the launching agent turn's in-flight request lands before the park
pd=${N1_PARK_DELAY:-45}
case $pd in ('' | *[!0-9]*) pd=0 ;; esac
[ "$pd" -gt 0 ] && { st "yield ${pd}s before parking (launching request must land)"; sleep "$pd"; }

park_engine
st "gpu after park: $(timeout 15 nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader 2>&1)"

# --- launch Nuendo fresh -------------------------------------------------------
pkill -f 'wineserve[r]' 2>/dev/null || true
pkill -f 'wine64[.]exe|wineserver64' 2>/dev/null || true
sleep 2
export WINEPREFIX=$HOME/.wine-nuendo DISPLAY=:0 XAUTHORITY=/run/user/1000/xauth_KAINlv
export WINEDEBUG=warn+all,+seh
wineserver -k 2>/dev/null || true; sleep 1
setsid nohup /opt/wine-d2d1/bin/wine "C:\\Program Files\\Steinberg\\Nuendo 15\\Nuendo15.exe" \
  > "$LOG" 2>&1 < /dev/null &
st "nuendo launched (wine pid $!); log $LOG"

deadline=$((SECONDS + 150))
alive=0
while [ $SECONDS -lt $deadline ]; do
  if pgrep -f 'Nuend[o]15[.]exe' >/dev/null 2>&1; then alive=1; st "nuendo process alive at t+$((SECONDS))"; break; fi
  grep -q 'c0000135\|c0000005\|0000007b' "$LOG" 2>/dev/null && { st "nuendo died early (status in log)"; break; }
  sleep 3
done
[ "$alive" = 1 ] || st "WARNING: no Nuendo15 process seen within 150 s"

# let the UI fully paint, then sample GPU + screenshots
sleep 100
st "gpu while nuendo up: $(timeout 15 nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader 2>&1)"
shot() {
  local f=$1
  # ImageMagick 7 `import` died with "missing an image filename" under this
  # Xwayland on 2026-11-23; ffmpeg x11grab is the reliable root-window capture.
  timeout 25 ffmpeg -hide_banner -loglevel error -f x11grab -video_size "$GEOM" \
    -i "${DISPLAY:-:0}+0,0" -frames:v 1 -y "$f" 2>>"$STATE" \
    && st "screenshot $f" || st "screenshot FAILED for $f"
}
shot "$EV/${RUN}_shot1.png"
# force a repaint: click inside the X root is unsafe (may hit other apps); a second
# frame 30 s apart shows whether rendering is stable or the half-window glitch.
sleep 30
shot "$EV/${RUN}_shot2.png"
# window-geometry dump only if a tool exists (2026-11-23 run: xwininfo not
# installed -- "No such file or directory"; the screenshots + wine log are the
# mapping evidence in that case)
if command -v xwininfo >/dev/null 2>&1; then
  timeout 15 xwininfo -display :0 -root -tree > "$EV/${RUN}_xwininfo.txt" 2>&1 \
    && st "xwininfo captured" || st "xwininfo failed"
else
  st "xwininfo not installed; skipped (screenshots are the window evidence)"
fi

# --- teardown ------------------------------------------------------------------
wineserver -k 2>/dev/null || true
pkill -f 'Nuend[o]15[.]exe' 2>/dev/null || true
pkill -f 'wineserve[r]' 2>/dev/null || true
sleep 3
st "nuendo killed; gpu after teardown: $(timeout 15 nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader 2>&1)"

# --- log winery ----------------------------------------------------------------
{
  echo "=== N1 nuendo render-test log summary ($RUN) ==="
  echo "--- dxgi/d3d/d2d/dcomp warns:"
  grep -iE "dxgi|d3d|d2d|dcomp" "$LOG" | tail -30
  echo "--- wintrust/loader failures:"
  grep -iE "wintrust|import_dll|c0000135" "$LOG" | tail -10
  echo "--- monitor/device lines:"
  grep -iE "monitor|display device" "$LOG" | tail -10
  echo "--- last 25 lines:"
  tail -25 "$LOG"
} > "$EV/${RUN}_summary.txt" 2>&1
st "summary written: $EV/${RUN}_summary.txt"

exit 0
