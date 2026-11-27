#!/usr/bin/env bash
# =============================================================================
# n1_capture_render_threads.sh
# Samples thread activity and backtraces from Nuendo 15 during ADM export.
# =============================================================================
set -u

OUT_DIR="/mnt/aosp/Projects/wine-nuendo/evidence/debug_capture_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$OUT_DIR"

echo "=== Searching for Nuendo15.exe ==="
PID=""
for i in $(seq 1 60); do
    PID=$(pgrep -f 'Nuend[o]15[.]exe' | head -1 || true)
    if [ -n "$PID" ]; then
        echo "Found Nuendo15.exe PID: $PID"
        break
    fi
    echo "Waiting for Nuendo15.exe to launch... ($i/60)"
    sleep 2
done

if [ -z "$PID" ]; then
    echo "Error: Nuendo15.exe process not found within timeout."
    exit 1
fi

echo "=== Monitoring Nuendo PID $PID ==="
echo "Output directory: $OUT_DIR"

# 1. Capture thread CPU load (who is actually burning the 10% CPU?)
echo "Capturing per-thread CPU utilization..."
top -H -b -n 3 -d 0.5 -p "$PID" > "$OUT_DIR/top_threads.txt" 2>&1 &
TOP_PID=$!

# 2. Kernel wait channels
echo "Capturing kernel wchan for all threads..."
(
    for t in /proc/"$PID"/task/*; do
        tid=$(basename "$t")
        comm=$(cat "$t/comm" 2>/dev/null || true)
        wchan=$(cat "$t/wchan" 2>/dev/null || true)
        echo "TID $tid ($comm): $wchan"
    done
) > "$OUT_DIR/wchan_threads.txt"

# 3. Sample Linux call stacks with gdb (fast sample)
echo "Sampling native thread backtraces with gdb..."
sudo gdb --batch \
    -ex "set pagination off" \
    -ex "thread apply all bt 15" \
    -ex "quit" \
    -p "$PID" > "$OUT_DIR/gdb_all_threads.txt" 2>&1 || true

# 4. Sample Windows DLL call stacks with winedbg
echo "Sampling Windows thread backtraces with winedbg..."
WINEPREFIX="$HOME/.wine-nuendo" /opt/wine-d2d1/bin/wine winedbg --command "info threads; bt all; quit" "$PID" > "$OUT_DIR/winedbg_all_threads.txt" 2>&1 || true

wait "$TOP_PID" 2>/dev/null || true

echo "=== Capture complete! ==="
echo "Files created in $OUT_DIR:"
ls -lh "$OUT_DIR"
