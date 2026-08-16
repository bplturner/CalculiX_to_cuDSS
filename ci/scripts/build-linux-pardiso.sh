#!/bin/bash
# build-linux-pardiso.sh — Build CalculiX for Linux with Intel MKL PARDISO
#
# High-performance CPU build using Intel's PARDISO solver via MKL.
# Requires Intel MKL to be pre-installed on the build machine.
#
# Usage:
#   CCX_VERSION=2.23 MKL_ROOT=/opt/intel/oneapi/mkl/latest ./scripts/build-linux-pardiso.sh
#
# Prerequisites:
#   - Intel oneAPI MKL (or standalone MKL)
#   - build-essential, gfortran

set -euo pipefail

# Load common utilities
source "$(dirname "$0")/common.sh"

log_info "Building CalculiX $CCX_VERSION — Linux PARDISO variant"

# =============================================================================
# Step 1: Locate MKL
# =============================================================================
MKL_ROOT="${MKL_ROOT:-/opt/intel/oneapi/mkl/latest}"
MKL_INCLUDE="$MKL_ROOT/include"
MKL_LIB_DIR="$MKL_ROOT/lib/intel64"

if [ ! -d "$MKL_INCLUDE" ]; then
    # Try alternate paths
    for candidate in \
        "/opt/intel/mkl" \
        "/usr/local/intel/mkl" \
        "/opt/intel/oneapi/mkl/latest" \
        "$HOME/intel/oneapi/mkl/latest"; do
        if [ -d "$candidate/include" ]; then
            MKL_ROOT="$candidate"
            MKL_INCLUDE="$MKL_ROOT/include"
            MKL_LIB_DIR="$MKL_ROOT/lib/intel64"
            break
        fi
    done
fi

if [ ! -f "$MKL_LIB_DIR/libmkl_core.a" ]; then
    log_error "Intel MKL not found. Set MKL_ROOT to the MKL installation directory."
    log_error "Searched: $MKL_LIB_DIR/libmkl_core.a"
    exit 1
fi

log_step "MKL found at: $MKL_ROOT"
log_step "MKL include:  $MKL_INCLUDE"
log_step "MKL lib:      $MKL_LIB_DIR"

# =============================================================================
# Step 2: Download CalculiX source
# =============================================================================
download_ccx_source "pardiso"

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
log_info "Configuring Makefile for PARDISO"

cp "$CI_ROOT/makefiles/Makefile.linux-pardiso" "$SRC_DIR/src/Makefile"

# Substitute placeholders
sed -i "s#__MKL_INCLUDE__#$MKL_INCLUDE#g" "$SRC_DIR/src/Makefile"
sed -i "s#__MKL_LIB_DIR__#$MKL_LIB_DIR#g" "$SRC_DIR/src/Makefile"

# Set version
sed -i "s|VERSION ?= .*|VERSION ?= $CCX_VERSION|" "$SRC_DIR/src/Makefile"

# =============================================================================
# Step 5: Build
# =============================================================================
log_info "Compiling CalculiX with PARDISO"

cd "$SRC_DIR/src"
make -j"$NUM_CORES" "ccx_${CCX_VERSION}_pardiso"

BINARY="$SRC_DIR/src/ccx_${CCX_VERSION}_pardiso"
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
package_binary "$BINARY" "pardiso" "linux-x86_64"

log_info "Done! Output in $OUTPUT_DIR"
