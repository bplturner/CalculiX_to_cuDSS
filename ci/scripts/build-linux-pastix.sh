#!/bin/bash
# build-linux-pastix.sh — Build CalculiX for Linux with PaStiX (CPU Multi-Threaded)
#
# High-performance CPU build using PaStiX multi-threaded solver.
# Requires:
#   PaStiX4CalculiX → PaRSEC → SCOTCH → HWLOC → OpenBLAS (all with i8)
#
# Usage:
#   CCX_VERSION=2.23 ./scripts/build-linux-pastix.sh
#
# Prerequisites:
#   - build-essential, gfortran, cmake >= 3.21, python3, flex, bison
#   - PaStiX dependency chain (built or pre-installed)

set -euo pipefail

# Load common utilities
source "$(dirname "$0")/common.sh"

log_info "Building CalculiX $CCX_VERSION — Linux PaStiX (CPU) variant"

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

# Detect individual component directories
# OpenBLAS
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

# HWLOC
HWLOC_DIR="$FOUND_PREFIX/PaStiX/hwloc_i8/install"
HWLOC_INC="$HWLOC_DIR/include"
HWLOC_LIB="$HWLOC_DIR/lib"

# SCOTCH
if [ -f "$FOUND_PREFIX/PaStiX/scotch_i8/install/lib/libscotch.a" ]; then
    SCOTCH_INC="$FOUND_PREFIX/PaStiX/scotch_i8/install/include"
    SCOTCH_LIB="$FOUND_PREFIX/PaStiX/scotch_i8/install/lib"
elif [ -f "$FOUND_PREFIX/PaStiX/scotch_i8/lib/libscotch.a" ]; then
    SCOTCH_INC="$FOUND_PREFIX/PaStiX/scotch_i8/include"
    SCOTCH_LIB="$FOUND_PREFIX/PaStiX/scotch_i8/lib"
else
    SCOTCH_INC="$FOUND_PREFIX/PaStiX/scotch_i8/include"
    SCOTCH_LIB="$FOUND_PREFIX/PaStiX/scotch_i8/lib"
fi

# PaRSEC
PARSEC_DIR="$FOUND_PREFIX/PaStiX/parsec_i8/install"
PARSEC_INC="$PARSEC_DIR/include"
PARSEC_LIB="$PARSEC_DIR/lib"

# PaStiX
PASTIX_DIR="$FOUND_PREFIX/PaStiX/PaStiX4CalculiX/install"
PASTIX_INC="$PASTIX_DIR/include"
PASTIX_LIB="$PASTIX_DIR/lib"

check_pastix_deps() {
    local all_ok=true

    for lib in \
        "$OPENBLAS_LIB/libopenblas.a" \
        "$HWLOC_LIB/libhwloc.a" \
        "$SCOTCH_LIB/libscotch.a" \
        "$PASTIX_LIB/libpastix.a"; do
        if [ ! -f "$lib" ]; then
            log_step "Missing: $lib"
            all_ok=false
        fi
    done

    # PaRSEC can be .so or .a
    if [ ! -f "$PARSEC_LIB/libparsec.so" ] && [ ! -f "$PARSEC_LIB/libparsec.a" ]; then
        log_step "Missing: $PARSEC_LIB/libparsec.{so,a}"
        all_ok=false
    fi

    if $all_ok; then
        log_step "All PaStiX CPU dependencies found at $FOUND_PREFIX"
        return 0
    else
        return 1
    fi
}

if ! check_pastix_deps; then
    log_info "PaStiX dependency chain not found"
    log_step "Expected components under: $FOUND_PREFIX"
    log_step "  OpenBLAS: $OPENBLAS_LIB/libopenblas.a"
    log_step "  HWLOC:    $HWLOC_LIB/libhwloc.a"
    log_step "  SCOTCH:   $SCOTCH_LIB/libscotch.a"
    log_step "  PaRSEC:   $PARSEC_LIB/libparsec.so"
    log_step "  PaStiX:   $PASTIX_LIB/libpastix.a"
    exit 1
fi

# =============================================================================
# Step 2: Download CalculiX source
# =============================================================================
download_ccx_source "pastix"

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
log_info "Configuring Makefile for PaStiX CPU"

cp "$CI_ROOT/makefiles/Makefile.linux-pastix" "$SRC_DIR/src/Makefile"

# Detect if libpastix.a needs libcudart for symbols
OPTIONAL_CUDA_LIBS=""
OPTIONAL_CUDA_ARCHIVE=""
if [ -f "$PASTIX_LIB/libpastix_kernels_cuda.a" ]; then
    OPTIONAL_CUDA_ARCHIVE="$PASTIX_LIB/libpastix_kernels_cuda.a"
fi

has_cuda=$(nm "$PASTIX_LIB/libpastix.a" 2>/dev/null | grep "cudaFree" || true)
if [ -n "$has_cuda" ] || [ -n "$OPTIONAL_CUDA_ARCHIVE" ]; then
    for candidate in \
        "${CUDA_HOME:-}/lib64" \
        "${CUDA_HOME:-}/targets/x86_64-linux/lib" \
        "/usr/local/cuda-13.0/lib64" \
        "/usr/local/cuda-13.0/targets/x86_64-linux/lib" \
        "/usr/local/cuda/lib64" \
        "/usr/local/cuda/targets/x86_64-linux/lib" \
        "/usr/lib/x86_64-linux-gnu"; do
        if [ -n "$candidate" ] && { [ -f "$candidate/libcudart.so" ] || [ -f "$candidate/libcudart.so.13" ] || [ -f "$candidate/libcudart.so.12" ]; }; then
            OPTIONAL_CUDA_LIBS="-L $candidate -lcudart -lcublas -lcublasLt"
            log_step "Resolved CUDA support for PaStiX: $candidate"
            break
        fi
    done
    if [ -f "/lib/x86_64-linux-gnu/libnvidia-ml.so.1" ]; then
        OPTIONAL_CUDA_LIBS="$OPTIONAL_CUDA_LIBS /lib/x86_64-linux-gnu/libnvidia-ml.so.1"
    elif [ -f "/usr/lib/x86_64-linux-gnu/libnvidia-ml.so" ]; then
        OPTIONAL_CUDA_LIBS="$OPTIONAL_CUDA_LIBS -L /usr/lib/x86_64-linux-gnu -lnvidia-ml"
    fi
fi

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
sed -i "s#__OPTIONAL_PASTIX_CUDA_ARCHIVE__#$OPTIONAL_CUDA_ARCHIVE#g" "$SRC_DIR/src/Makefile"
sed -i "s#__OPTIONAL_CUDA_LIBS__#$OPTIONAL_CUDA_LIBS#g" "$SRC_DIR/src/Makefile"

# Set version
sed -i "s|VERSION ?= .*|VERSION ?= $CCX_VERSION|" "$SRC_DIR/src/Makefile"

# =============================================================================
# Step 5: Build
# =============================================================================
log_info "Compiling CalculiX with PaStiX CPU"

cd "$SRC_DIR/src"
make -j"$NUM_CORES" "ccx_${CCX_VERSION}_pastix"

BINARY="$SRC_DIR/src/ccx_${CCX_VERSION}_pastix"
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
package_binary "$BINARY" "pastix" "linux-x86_64"

log_info "Done! Output in $OUTPUT_DIR"
