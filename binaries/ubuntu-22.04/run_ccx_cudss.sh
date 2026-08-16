#!/bin/bash
# run_ccx_cudss.sh — Runtime launcher for CalculiX cuDSS GPU Solver on Ubuntu 22.04+
# Automatically detects CUDA and cuDSS library paths and launches CalculiX.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BINARY="${SCRIPT_DIR}/ccx_2.23_cudss"

if [ ! -f "$BINARY" ]; then
    echo "[ERROR] Binary not found: $BINARY"
    exit 1
fi

# Detect cuDSS path (pip package or standard system locations)
CUDSS_LIB_PATHS=(
    "$HOME/.local/lib/python3.10/site-packages/nvidia/cu13/lib"
    "$HOME/.local/lib/python3.12/site-packages/nvidia/cu13/lib"
    "/usr/local/cuda-13.0/lib64"
    "/usr/local/cuda/lib64"
    "/opt/nvidia/cudss/lib64"
    "$SCRIPT_DIR"
)

FOUND_PATH=""
for p in "${CUDSS_LIB_PATHS[@]}"; do
    if [ -f "$p/libcudss.so.0" ] || [ -f "$p/libcudss.so" ]; then
        FOUND_PATH="$p"
        break
    fi
done

if [ -n "$FOUND_PATH" ]; then
    export LD_LIBRARY_PATH="${FOUND_PATH}:${LD_LIBRARY_PATH}"
fi

if [ -z "$CUDA_VISIBLE_DEVICES" ]; then
    export CUDA_VISIBLE_DEVICES=0
fi

echo "============================================================"
echo " CalculiX 2.23 (NVIDIA cuDSS GPU Accelerated Direct Solver)"
echo "============================================================"
echo " Executable: $BINARY"
echo " GPU Device: CUDA_VISIBLE_DEVICES=${CUDA_VISIBLE_DEVICES}"
echo " Job Name:   $1"
echo "============================================================"

exec "$BINARY" "$@"
