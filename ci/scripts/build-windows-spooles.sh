#!/bin/bash
# build-windows-spooles.sh — Build CalculiX for Windows via MSYS2/MinGW
#
# This script runs inside an MSYS2 MinGW64 shell on a Windows machine.
# It uses pacman-installed dependencies where possible and builds the
# rest from source.
#
# Usage (from MSYS2 MinGW64 terminal):
#   CCX_VERSION=2.23 ./scripts/build-windows-spooles.sh
#
# Prerequisites:
#   - MSYS2 installed (https://www.msys2.org/)
#   - Run from the "MSYS2 MINGW64" terminal (not MSYS2 MSYS)
#
# The GitHub Actions workflow handles launching this script inside
# the correct MSYS2 shell via msys2/setup-msys2 action.

set -euo pipefail

# Load common utilities
source "$(dirname "$0")/common.sh"

log_info "Building CalculiX $CCX_VERSION — Windows SPOOLES variant"

# =============================================================================
# Step 1: Install MSYS2 Dependencies
# =============================================================================
log_info "Installing MSYS2 packages"

# Detect the MSYS2 environment prefix (MINGW64, UCRT64, etc.)
MSYS_PREFIX="${MINGW_PACKAGE_PREFIX:-mingw-w64-x86_64}"

pacman -S --noconfirm --needed \
    "${MSYS_PREFIX}-gcc" \
    "${MSYS_PREFIX}-gcc-fortran" \
    "${MSYS_PREFIX}-openblas" \
    "${MSYS_PREFIX}-arpack" \
    "${MSYS_PREFIX}-spooles" \
    "${MSYS_PREFIX}-pkgconf" \
    make \
    perl \
    wget \
    tar \
    zip

log_step "MSYS2 packages installed"

# =============================================================================
# Step 2: Download CalculiX source
# =============================================================================
download_ccx_source

# =============================================================================
# Step 3: Apply Windows patches
# =============================================================================
apply_patches "windows"

# Run the Windows-specific sed-based patches
if [ -f "$CI_ROOT/patches/windows-apply-patches.sh" ]; then
    source "$CI_ROOT/patches/windows-apply-patches.sh"
fi

# Remove ifport references (gfortran doesn't have this Intel module)
find "$SRC_DIR/src" -name "*.f" -exec sed -i '/[Uu][Ss][Ee] [Ii][Ff][Pp][Oo][Rr][Tt]/d' {} + 2>/dev/null || true

# =============================================================================
# Step 4: Configure Makefile
# =============================================================================
log_info "Configuring Makefile for Windows"

cp "$CI_ROOT/makefiles/Makefile.windows-spooles" "$SRC_DIR/src/Makefile"

# Detect MSYS2-installed library paths
SPOOLES_INCLUDE=$(pkg-config --variable=includedir spooles 2>/dev/null || echo "${MINGW_PREFIX}/include/spooles")
SPOOLES_LIBDIR=$(pkg-config --variable=libdir spooles 2>/dev/null || echo "${MINGW_PREFIX}/lib")

# Update Makefile with actual paths
sed -i "s|SPOOLES_DIR ?= .*|SPOOLES_DIR ?= $SPOOLES_INCLUDE|" "$SRC_DIR/src/Makefile"
sed -i "s|ARPACK_DIR  ?= .*|ARPACK_DIR  ?= ${MINGW_PREFIX}|" "$SRC_DIR/src/Makefile"
sed -i "s|VERSION ?= .*|VERSION ?= $CCX_VERSION|" "$SRC_DIR/src/Makefile"

# Update the SPOOLES library path in the Makefile
sed -i "s|\$(SPOOLES_DIR)/../lib/libspooles.a|$SPOOLES_LIBDIR/libspooles.a|" "$SRC_DIR/src/Makefile"

# =============================================================================
# Step 5: Build
# =============================================================================
log_info "Compiling CalculiX for Windows"

cd "$SRC_DIR/src"
make -j"$NUM_CORES" "ccx_${CCX_VERSION}.exe"

BINARY="$SRC_DIR/src/ccx_${CCX_VERSION}.exe"
if [ ! -f "$BINARY" ]; then
    log_error "Build failed — binary not found at $BINARY"
    exit 1
fi

log_info "Build successful: $BINARY"

# =============================================================================
# Step 6: Collect DLL dependencies
# =============================================================================
log_info "Collecting DLL dependencies"

STAGING_DIR="$BUILD_ROOT/windows-package"
mkdir -p "$STAGING_DIR"
cp "$BINARY" "$STAGING_DIR/ccx.exe"

# Use ldd to find required DLLs from MinGW
ldd "$BINARY" | grep -i "$MINGW_PREFIX" | awk '{print $3}' | while read -r dll; do
    if [ -f "$dll" ]; then
        log_step "Bundling: $(basename "$dll")"
        cp "$dll" "$STAGING_DIR/"
    fi
done

# =============================================================================
# Step 7: Smoke test
# =============================================================================
log_step "Running basic execution test..."
"$STAGING_DIR/ccx.exe" -v 2>&1 | head -5 || true

# =============================================================================
# Step 8: Package
# =============================================================================
log_info "Packaging Windows release"

mkdir -p "$OUTPUT_DIR"
PACKAGE_NAME="calculix-${CCX_VERSION}-spooles-windows-x86_64"
(cd "$BUILD_ROOT" && zip -r "$OUTPUT_DIR/${PACKAGE_NAME}.zip" "windows-package/")
(cd "$OUTPUT_DIR" && sha256sum "${PACKAGE_NAME}.zip" > "${PACKAGE_NAME}.sha256")

log_step "Packaged: $OUTPUT_DIR/${PACKAGE_NAME}.zip"
log_info "Done! Output in $OUTPUT_DIR"
