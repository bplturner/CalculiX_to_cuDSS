#!/bin/bash
# build-linux-cudss.sh — Build CalculiX for Linux with NVIDIA cuDSS GPU Solver
#
# GPU-accelerated build using NVIDIA cuDSS sparse solver.
#
# Usage:
#   CCX_VERSION=2.23 ./scripts/build-linux-cudss.sh
#
# Prerequisites:
#   - NVIDIA CUDA Toolkit & cuDSS library
#   - Intel MKL
#   - build-essential, gfortran, python3

set -euo pipefail

# Load common utilities
source "$(dirname "$0")/common.sh"

log_info "Building CalculiX $CCX_VERSION — Linux cuDSS GPU variant"

# =============================================================================
# Step 1: Detect Dependencies (CUDA, cuDSS, MKL)
# =============================================================================

# cuDSS Detection
CUDSS_INCLUDE="${CUDSS_INCLUDE:-/home/exx/.local/lib/python3.10/site-packages/nvidia/cu13/include}"
CUDSS_LIB_DIR="${CUDSS_LIB_DIR:-/home/exx/.local/lib/python3.10/site-packages/nvidia/cu13/lib}"

if [ ! -f "$CUDSS_INCLUDE/cudss.h" ]; then
    found_inc=$(find /home/exx/.local /usr/local /opt -name "cudss.h" -type f 2>/dev/null | head -1 || true)
    if [ -n "$found_inc" ]; then
        CUDSS_INCLUDE=$(dirname "$found_inc")
        CUDSS_LIB_DIR=$(dirname $(find /home/exx/.local /usr/local /opt -name "libcudss.so*" -type f 2>/dev/null | head -1 || echo "$CUDSS_INCLUDE"))
    fi
fi

# CUDA Detection
if command -v nvcc &> /dev/null; then
    CUDA_HOME="$(cd "$(dirname "$(which nvcc)")/.." && pwd)"
else
    CUDA_HOME="/usr/local/cuda-13.0"
fi
CUDA_INCLUDE="${CUDA_INCLUDE:-$CUDA_HOME/include}"
CUDA_LIB_DIR="${CUDA_LIB_DIR:-$CUDA_HOME/lib64}"

# MKL Detection
MKL_ROOT="${MKL_ROOT:-/opt/intel/oneapi/mkl/2025.1}"
if [ ! -d "$MKL_ROOT/include" ]; then
    for candidate in "/opt/intel/oneapi/mkl/latest" "/opt/intel/mkl" "$HOME/intel/oneapi/mkl/latest"; do
        if [ -d "$candidate/include" ]; then
            MKL_ROOT="$candidate"
            break
        fi
    done
fi
MKL_INCLUDE="$MKL_ROOT/include"
MKL_LIB_DIR="$MKL_ROOT/lib"
if [ ! -d "$MKL_LIB_DIR" ] && [ -d "$MKL_ROOT/lib/intel64" ]; then
    MKL_LIB_DIR="$MKL_ROOT/lib/intel64"
fi

log_step "cuDSS Include: $CUDSS_INCLUDE"
log_step "cuDSS Lib:     $CUDSS_LIB_DIR"
log_step "CUDA Include:  $CUDA_INCLUDE"
log_step "CUDA Lib:      $CUDA_LIB_DIR"
log_step "MKL Include:   $MKL_INCLUDE"
log_step "MKL Lib:       $MKL_LIB_DIR"

# Verify required header and libs
if [ ! -f "$CUDSS_INCLUDE/cudss.h" ]; then
    log_error "cuDSS header missing at $CUDSS_INCLUDE/cudss.h"
    exit 1
fi

# =============================================================================
# Step 2: Download CalculiX Source
# =============================================================================
download_ccx_source "cudss"

# =============================================================================
# Step 3: Apply Patches & Copy Solver Code
# =============================================================================
apply_patches "linux"

# Remove ifport references
find "$SRC_DIR/src" -name "*.f" -exec sed -i '/[Uu][Ss][Ee] [Ii][Ff][Pp][Oo][Rr][Tt]/d' {} + 2>/dev/null || true

# Apply cuDSS source patch
log_info "Applying cuDSS source patch to CalculiX $CCX_VERSION..."
python3 "$CI_ROOT/patches/cudss-patch.py" "$SRC_DIR/src"

# Copy cuDSS solver implementation
CUDSS_SOLVER_SRC=""
if [ -f "$CI_ROOT/patches/cudss_solver.c" ]; then
    CUDSS_SOLVER_SRC="$CI_ROOT/patches/cudss_solver.c"
elif [ -f "$CI_ROOT/../cudss_solver.c" ]; then
    CUDSS_SOLVER_SRC="$CI_ROOT/../cudss_solver.c"
elif [ -f "$(dirname "$CI_ROOT")/cudss_solver.c" ]; then
    CUDSS_SOLVER_SRC="$(dirname "$CI_ROOT")/cudss_solver.c"
fi

if [ -n "$CUDSS_SOLVER_SRC" ] && [ -f "$CUDSS_SOLVER_SRC" ]; then
    cp "$CUDSS_SOLVER_SRC" "$SRC_DIR/src/cudss_solver.c"
    log_step "Copied cudss_solver.c into source directory"
else
    log_error "cudss_solver.c not found"
    exit 1
fi

# Create ARPACK stubs
create_arpack_stubs "$SRC_DIR/src"
log_step "Created arpack_stubs.c"

# =============================================================================
# Step 4: Configure Makefile
# =============================================================================
log_info "Configuring Makefile for cuDSS"

cp "$CI_ROOT/makefiles/Makefile.linux-cudss" "$SRC_DIR/src/Makefile"

# Substitute paths
sed -i "s#CUDSS_INCLUDE ?= .*#CUDSS_INCLUDE = $CUDSS_INCLUDE#" "$SRC_DIR/src/Makefile"
sed -i "s#CUDSS_LIB_DIR ?= .*#CUDSS_LIB_DIR = $CUDSS_LIB_DIR#" "$SRC_DIR/src/Makefile"
sed -i "s#CUDA_INCLUDE  ?= .*#CUDA_INCLUDE = $CUDA_INCLUDE#" "$SRC_DIR/src/Makefile"
sed -i "s#CUDA_LIB_DIR  ?= .*#CUDA_LIB_DIR = $CUDA_LIB_DIR#" "$SRC_DIR/src/Makefile"
sed -i "s#MKL_INCLUDE   ?= .*#MKL_INCLUDE = $MKL_INCLUDE#" "$SRC_DIR/src/Makefile"
sed -i "s#MKL_LIB_DIR   ?= .*#MKL_LIB_DIR = $MKL_LIB_DIR#" "$SRC_DIR/src/Makefile"

sed -i "s|VERSION ?= .*|VERSION ?= $CCX_VERSION|" "$SRC_DIR/src/Makefile"

# =============================================================================
# Step 5: Build
# =============================================================================
log_info "Compiling CalculiX with cuDSS"

cd "$SRC_DIR/src"
make -j"$NUM_CORES" "ccx_${CCX_VERSION}_cudss"

BINARY="$SRC_DIR/src/ccx_${CCX_VERSION}_cudss"
if [ ! -f "$BINARY" ]; then
    log_error "Build failed — binary not found at $BINARY"
    exit 1
fi

log_info "Build successful: $BINARY"

# =============================================================================
# Step 6: Smoke Test
# =============================================================================
smoke_test "$BINARY"

# =============================================================================
# Step 7: Package
# =============================================================================
package_binary "$BINARY" "cudss" "linux-x86_64"

log_info "Done! Output in $OUTPUT_DIR"
