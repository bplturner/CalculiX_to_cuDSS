#!/bin/bash
# build-linux-pastix-cuda.sh — Build CalculiX for Linux with PaStiX + CUDA
#
# GPU-accelerated build. This is the most complex variant, requiring:
#   PaStiX4CalculiX → PaRSEC → SCOTCH → HWLOC → OpenBLAS (all with i8)
#
# The dependency chain is expensive to build (~30 min), so this script
# checks for pre-built dependencies and skips rebuilding them.
#
# Usage:
#   CCX_VERSION=2.23 GPU_ARCH=sm_90 ./scripts/build-linux-pastix-cuda.sh
#
# Prerequisites:
#   - NVIDIA CUDA Toolkit (nvcc in PATH)
#   - build-essential, gfortran, cmake >= 3.21, python3, flex, bison
#   - PaStiX dependency chain (built by this script or pre-installed)

set -euo pipefail

# Load common utilities
source "$(dirname "$0")/common.sh"

log_info "Building CalculiX $CCX_VERSION — Linux PaStiX+CUDA variant"

# =============================================================================
# Configuration
# =============================================================================

# GPU architecture (must match your hardware)
GPU_ARCH="${GPU_ARCH:-sm_90}"
log_step "GPU Architecture: $GPU_ARCH"

# CUDA detection
if command -v nvcc &> /dev/null; then
    CUDA_HOME="$(cd "$(dirname "$(which nvcc)")/.." && pwd)"
elif [ -d "/usr/local/cuda-13.0" ]; then
    CUDA_HOME="/usr/local/cuda-13.0"
elif [ -d "/usr/local/cuda" ]; then
    CUDA_HOME="/usr/local/cuda"
else
    log_error "CUDA Toolkit not found. Please install CUDA."
    exit 1
fi
log_step "CUDA Toolkit: $CUDA_HOME"

# Find CUDA lib directory
CUDA_LIB_DIR=""
for candidate in \
    "$CUDA_HOME/lib64" \
    "$CUDA_HOME/targets/x86_64-linux/lib" \
    "/usr/local/cuda-13.0/lib64" \
    "/usr/local/cuda/lib64"; do
    if [ -d "$candidate" ] && [ -f "$candidate/libcudart.so" -o -f "$candidate/libcudart.so.13" -o -f "$candidate/libcudart.so.12" ]; then
        CUDA_LIB_DIR="$candidate"
        break
    fi
done

if [ -z "$CUDA_LIB_DIR" ]; then
    CUDA_LIB_DIR="$CUDA_HOME/lib64"
fi

# =============================================================================
# Step 1: Detect PaStiX Dependency Chain
# =============================================================================

INSTALL_PREFIX="${INSTALL_PREFIX:-}"

# Candidate locations for PaStiX stack
CANDIDATE_PREFIXES=(
    ${INSTALL_PREFIX:+"$INSTALL_PREFIX"}
    "/home/exx/CalculiX/build"
    "/usr/local"
    "/opt/calculix"
    "$BUILD_ROOT"
)

FOUND_PREFIX=""
for prefix in "${CANDIDATE_PREFIXES[@]}"; do
    if [ -f "$prefix/OpenBLAS_i8/install/lib/libopenblas.a" ] || [ -f "$prefix/OpenBLAS_i8/lib/libopenblas.a" ] || [ -f "$prefix/PaStiX/hwloc_i8/install/lib/libhwloc.a" ]; then
        FOUND_PREFIX="$prefix"
        break
    fi
done

if [ -z "$FOUND_PREFIX" ]; then
    FOUND_PREFIX="/usr/local"
fi

# Detect component directories
if [ -f "$FOUND_PREFIX/OpenBLAS_i8/install/lib/libopenblas.a" ]; then
    OPENBLAS_INC="$FOUND_PREFIX/OpenBLAS_i8/install/include"
    OPENBLAS_LIB="$FOUND_PREFIX/OpenBLAS_i8/install/lib"
elif [ -f "$FOUND_PREFIX/OpenBLAS_i8/lib/libopenblas.a" ]; then
    OPENBLAS_INC="$FOUND_PREFIX/OpenBLAS_i8/include"
    OPENBLAS_LIB="$FOUND_PREFIX/OpenBLAS_i8/lib"
else
    OPENBLAS_INC="$FOUND_PREFIX/include"
    OPENBLAS_LIB="$FOUND_PREFIX/lib"
fi

HWLOC_DIR="$FOUND_PREFIX/PaStiX/hwloc_i8/install"
HWLOC_INC="$HWLOC_DIR/include"
HWLOC_LIB="$HWLOC_DIR/lib"

if [ -f "$FOUND_PREFIX/PaStiX/scotch_i8/install/lib/libscotch.a" ]; then
    SCOTCH_INC="$FOUND_PREFIX/PaStiX/scotch_i8/install/include"
    SCOTCH_LIB="$FOUND_PREFIX/PaStiX/scotch_i8/install/lib"
else
    SCOTCH_INC="$FOUND_PREFIX/PaStiX/scotch_i8/include"
    SCOTCH_LIB="$FOUND_PREFIX/PaStiX/scotch_i8/lib"
fi

PARSEC_DIR="$FOUND_PREFIX/PaStiX/parsec_i8/install"
PARSEC_INC="$PARSEC_DIR/include"
PARSEC_LIB="$PARSEC_DIR/lib"

PASTIX_DIR="$FOUND_PREFIX/PaStiX/PaStiX4CalculiX/install"
PASTIX_INC="$PASTIX_DIR/include"
PASTIX_LIB="$PASTIX_DIR/lib"

check_pastix_deps() {
    local all_ok=true

    for lib in \
        "$OPENBLAS_LIB/libopenblas.a" \
        "$HWLOC_LIB/libhwloc.a" \
        "$SCOTCH_LIB/libscotch.a" \
        "$PASTIX_LIB/libpastix.a" \
        "$PASTIX_LIB/libpastix_kernels_cuda.a"; do
        if [ ! -f "$lib" ]; then
            log_step "Missing: $lib"
            all_ok=false
        fi
    done

    if [ ! -f "$PARSEC_LIB/libparsec.so" ] && [ ! -f "$PARSEC_LIB/libparsec.a" ]; then
        log_step "Missing: $PARSEC_LIB/libparsec.{so,a}"
        all_ok=false
    fi

    if $all_ok; then
        log_step "All PaStiX+CUDA dependencies found at $FOUND_PREFIX"
        return 0
    else
        return 1
    fi
}

if ! check_pastix_deps; then
    log_info "PaStiX+CUDA dependency chain not found"
    log_step "Expected components under: $FOUND_PREFIX"
    log_step "  OpenBLAS: $OPENBLAS_LIB/libopenblas.a"
    log_step "  HWLOC:    $HWLOC_LIB/libhwloc.a"
    log_step "  SCOTCH:   $SCOTCH_LIB/libscotch.a"
    log_step "  PaRSEC:   $PARSEC_LIB/libparsec.so"
    log_step "  PaStiX:   $PASTIX_LIB/libpastix.a"
    log_step "  CUDA lib: $PASTIX_LIB/libpastix_kernels_cuda.a"
    exit 1
fi

# =============================================================================
# Step 2: Download CalculiX source
# =============================================================================
download_ccx_source "pastix_cuda"

# =============================================================================
# Step 3: Apply patches & Create Stubs
# =============================================================================
apply_patches "linux"

# Remove ifport references
find "$SRC_DIR/src" -name "*.f" -exec sed -i '/[Uu][Ss][Ee] [Ii][Ff][Pp][Oo][Rr][Tt]/d' {} + 2>/dev/null || true

# Create ARPACK stubs
create_arpack_stubs "$SRC_DIR/src"

# =============================================================================
# Step 4: Configure Makefile
# =============================================================================
log_info "Configuring Makefile for PaStiX+CUDA"

cp "$CI_ROOT/makefiles/Makefile.linux-pastix-cuda" "$SRC_DIR/src/Makefile"

# Substitute all placeholders
sed -i "s#__PASTIX_INCLUDE__#$PASTIX_INC#g"       "$SRC_DIR/src/Makefile"
sed -i "s#__PARSEC_INCLUDE__#$PARSEC_INC#g"       "$SRC_DIR/src/Makefile"
sed -i "s#__HWLOC_INCLUDE__#$HWLOC_INC#g"         "$SRC_DIR/src/Makefile"
sed -i "s#__SCOTCH_INCLUDE__#$SCOTCH_INC#g"       "$SRC_DIR/src/Makefile"
sed -i "s#__OPENBLAS_INCLUDE__#$OPENBLAS_INC#g"   "$SRC_DIR/src/Makefile"

sed -i "s#__PASTIX_LIB_DIR__#$PASTIX_LIB#g"       "$SRC_DIR/src/Makefile"
sed -i "s#__PARSEC_LIB_DIR__#$PARSEC_LIB#g"       "$SRC_DIR/src/Makefile"
sed -i "s#__HWLOC_LIB_DIR__#$HWLOC_LIB#g"         "$SRC_DIR/src/Makefile"
sed -i "s#__SCOTCH_LIB_DIR__#$SCOTCH_LIB#g"       "$SRC_DIR/src/Makefile"
sed -i "s#__OPENBLAS_LIB_DIR__#$OPENBLAS_LIB#g"   "$SRC_DIR/src/Makefile"
sed -i "s#__CUDA_LIB_DIR__#$CUDA_LIB_DIR#g"       "$SRC_DIR/src/Makefile"

# Set version
sed -i "s|VERSION ?= .*|VERSION ?= $CCX_VERSION|" "$SRC_DIR/src/Makefile"

# =============================================================================
# Step 5: Build
# =============================================================================
log_info "Compiling CalculiX with PaStiX+CUDA"

cd "$SRC_DIR/src"
make -j"$NUM_CORES" "ccx_${CCX_VERSION}_pastix_cuda"

BINARY="$SRC_DIR/src/ccx_${CCX_VERSION}_pastix_cuda"
if [ ! -f "$BINARY" ]; then
    log_error "Build failed — binary not found at $BINARY"
    exit 1
fi

log_info "Build successful: $BINARY"

# =============================================================================
# Step 6: Smoke test
# =============================================================================
smoke_test "$BINARY"

# =============================================================================
# Step 7: Package
# =============================================================================
package_binary "$BINARY" "pastix-cuda" "linux-x86_64"

log_info "Done! Output in $OUTPUT_DIR"
