#!/bin/bash
# HansolTS | Hardware Stress Test
# Version: 1.0.0 | Build No.: 2026.11.27.001 | Build Date: 2026-11-27
set -o pipefail
BRAND="HansolTS"
VERSION="1.0.0"
BUILD_NO="2026.11.27.001"
BUILD_DATE="2026-11-27"
build_info() {
    echo '============================================================'
    echo "$BRAND | Hardware Stress Test | GPU"
    echo "Version    : $VERSION"
    echo "Build No.  : $BUILD_NO"
    echo "Build Date : $BUILD_DATE"
    echo '============================================================'
}
BASE="$(cd "$(dirname "$0")/.." && pwd)"
STAMP=$(date +%Y%m%d_%H%M%S)
TORCH_IMAGE="${TORCH_IMAGE:-pytorch/pytorch:2.11.0-cuda12.8-cudnn9-runtime}"
DURATION="${1:-1800}"; TARGET_PCT="${2:-95}"; MEM_FRAC="${3:-0.85}"; MAX_TEMP="${4:-85}"
CONTAINER_NAME="rtxpro6000-stress"
mkdir -p "$BASE/logs"
GPU_LOG="$BASE/logs/gpu_monitor_$STAMP.csv"; TEST_LOG="$BASE/logs/gpu_stress_$STAMP.log"
docker info >/dev/null 2>&1 || { echo 'Docker unavailable'; exit 1; }
nvidia-smi -L >/dev/null 2>&1 || { echo 'NVIDIA GPU unavailable'; exit 1; }
if docker container inspect "$CONTAINER_NAME" >/dev/null 2>&1; then echo 'Stress container already exists'; exit 1; fi
nvidia-smi --query-gpu=timestamp,index,uuid,name,temperature.gpu,power.draw,power.limit,utilization.gpu,utilization.memory,memory.used,memory.total,clocks.current.graphics,clocks.current.memory,pstate,fan.speed --format=csv,nounits -l 1 > "$GPU_LOG" 2>&1 &
MON_PID=$!
cleanup() {
    RC=$?; trap - EXIT
    if ! kill -0 "$MON_PID" 2>/dev/null; then echo 'WARNING: GPU monitor exited early' | tee -a "$TEST_LOG"; if [ "$RC" -eq 0 ]; then RC=1; fi; fi
    kill "$MON_PID" 2>/dev/null || true; wait "$MON_PID" 2>/dev/null || true
    { echo "Test end: $(date '+%F %T')"; echo "Test exit code: $RC"; echo "GPU monitor log: $GPU_LOG"; echo "GPU stress log: $TEST_LOG"; build_info; } | tee -a "$TEST_LOG"
    exit "$RC"
}
trap cleanup EXIT
trap 'docker stop -t 2 "$CONTAINER_NAME" >/dev/null 2>&1; exit 130' INT
trap 'docker stop -t 2 "$CONTAINER_NAME" >/dev/null 2>&1; exit 143' TERM
sleep 1
kill -0 "$MON_PID" 2>/dev/null || { echo 'GPU monitoring failed' | tee -a "$TEST_LOG"; exit 1; }
{ build_info; echo "Test start: $(date '+%F %T')"; echo "Duration: $DURATION sec | Target Power: $TARGET_PCT% | VRAM: $MEM_FRAC | Temperature Stop: $MAX_TEMP C"; echo "PyTorch Image: $TORCH_IMAGE"; } | tee -a "$TEST_LOG"
docker run --rm --gpus all --name "$CONTAINER_NAME" --ipc=host -v "$BASE/scripts:/workspace/scripts:ro" "$TORCH_IMAGE" python -u /workspace/scripts/gpu_auto_stress.py --duration "$DURATION" --target-pct "$TARGET_PCT" --mem-frac "$MEM_FRAC" --max-temp "$MAX_TEMP" 2>&1 | tee -a "$TEST_LOG"
exit $?
