#!/bin/bash
# build-linux-spooles.sh — Build CalculiX for Linux with SPOOLES + ARPACK
#
# This is the standard portable Linux build. It downloads and builds
# SPOOLES and ARPACK from source, then compiles CalculiX against them
# with OpenBLAS from system packages.
#
# Usage:
#   CCX_VERSION=2.23 ./scripts/build-linux-spooles.sh
#
# Prerequisites (system packages):
#   apt-get install -y build-essential gfortran libopenblas-dev liblapack-dev wget perl cmake git

set -euo pipefail

# Load common utilities
source "$(dirname "$0")/common.sh"

log_info "Building CalculiX $CCX_VERSION — Linux SPOOLES variant"

# =============================================================================
# Step 1: Download CalculiX source
# =============================================================================
download_ccx_source "spooles"

# =============================================================================
# Step 2: Build Dependencies
# =============================================================================
SPOOLES_DIR=$(build_spooles)
ARPACK_BUILD_DIR=$(build_arpack)

log_step "SPOOLES at: $SPOOLES_DIR"
log_step "ARPACK at:  $ARPACK_BUILD_DIR"

# =============================================================================
# Step 3: Apply patches
# =============================================================================
apply_patches "linux"

# Also apply the ifport removal via sed as a safety net
find "$SRC_DIR/src" -name "*.f" -exec sed -i '/[Uu][Ss][Ee] [Ii][Ff][Pp][Oo][Rr][Tt]/d' {} + 2>/dev/null || true

# =============================================================================
# Step 4: Configure Makefile
# =============================================================================
log_info "Configuring Makefile"

cp "$CI_ROOT/makefiles/Makefile.linux-spooles" "$SRC_DIR/src/Makefile"

# Substitute directory paths
sed -i "s|SPOOLES_DIR ?= .*|SPOOLES_DIR = $SPOOLES_DIR|" "$SRC_DIR/src/Makefile"
sed -i "s|ARPACK_DIR  ?= .*|ARPACK_DIR  = $ARPACK_BUILD_DIR|" "$SRC_DIR/src/Makefile"

BLAS_LIBS="-lblas -llapack"
if [ -f "/usr/lib/x86_64-linux-gnu/libopenblas.so" ] || [ -f "/usr/lib/x86_64-linux-gnu/libopenblas.a" ]; then
    BLAS_LIBS="-lopenblas -llapack"
fi
sed -i "s|BLAS_LIBS ?= .*|BLAS_LIBS = $BLAS_LIBS|" "$SRC_DIR/src/Makefile"

# Set version
sed -i "s|VERSION ?= .*|VERSION ?= $CCX_VERSION|" "$SRC_DIR/src/Makefile"

# =============================================================================
# Step 5: Build
# =============================================================================
log_info "Compiling CalculiX"

cd "$SRC_DIR/src"
make -j"$NUM_CORES"

BINARY="$SRC_DIR/src/ccx_${CCX_VERSION}"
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
package_binary "$BINARY" "spooles" "linux-x86_64"

log_info "Done! Output in $OUTPUT_DIR"
