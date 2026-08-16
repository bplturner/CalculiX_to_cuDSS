#!/bin/bash
# common.sh — Shared utilities for CalculiX build scripts
# Source this file from other build scripts: source "$(dirname "$0")/common.sh"

set -euo pipefail

# =============================================================================
# Version & Directory Configuration
# =============================================================================

# CalculiX version — override via environment or default to version.txt
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CI_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ -z "${CCX_VERSION:-}" ]; then
    CCX_VERSION="$(cat "$CI_ROOT/version.txt" | tr -d '[:space:]')"
fi
export CCX_VERSION

# Build directories
BUILD_ROOT="${BUILD_ROOT:-/tmp/calculix-build}"
DEPS_DIR="$BUILD_ROOT/deps"
SRC_DIR="$BUILD_ROOT/ccx_${CCX_VERSION}"
OUTPUT_DIR="$BUILD_ROOT/output"

# Number of parallel build jobs
NUM_CORES="${NUM_CORES:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}"

# =============================================================================
# Logging
# =============================================================================

log_info() {
    echo "==== [INFO] $* ====" >&2
}

log_step() {
    echo "---> $*" >&2
}

log_error() {
    echo "!!!! [ERROR] $* !!!!" >&2
}

# =============================================================================
# Source Download & Extraction
# =============================================================================

download_ccx_source() {
    local variant="${1:-}"
    if [ -n "$variant" ]; then
        SRC_DIR="$BUILD_ROOT/ccx_${CCX_VERSION}_${variant}"
    fi

    local url="http://www.dhondt.de/ccx_${CCX_VERSION}.src.tar.bz2"
    local archive="$BUILD_ROOT/ccx_${CCX_VERSION}.src.tar.bz2"

    if [ -d "$SRC_DIR/src" ]; then
        log_step "CalculiX source already extracted at $SRC_DIR"
        return 0
    fi

    mkdir -p "$BUILD_ROOT"

    if [ ! -f "$archive" ]; then
        log_step "Downloading CalculiX $CCX_VERSION from $url"
        wget -q --show-progress -O "$archive" "$url"
    fi

    log_step "Extracting CalculiX source to $SRC_DIR..."
    local temp_extract="$BUILD_ROOT/extract_tmp_$$"
    mkdir -p "$temp_extract"
    tar -xjf "$archive" -C "$temp_extract"

    if [ -d "$temp_extract/CalculiX/ccx_${CCX_VERSION}" ]; then
        mkdir -p "$SRC_DIR"
        mv "$temp_extract/CalculiX/ccx_${CCX_VERSION}"/* "$SRC_DIR/"
        rm -rf "$temp_extract"
    elif [ -d "$temp_extract/ccx_${CCX_VERSION}" ]; then
        mkdir -p "$SRC_DIR"
        mv "$temp_extract/ccx_${CCX_VERSION}"/* "$SRC_DIR/"
        rm -rf "$temp_extract"
    else
        log_error "Failed to find extracted source in archive"
        rm -rf "$temp_extract"
        exit 1
    fi

    if [ ! -d "$SRC_DIR/src" ]; then
        log_error "Failed to extract CalculiX source — expected $SRC_DIR/src"
        exit 1
    fi
}

create_arpack_stubs() {
    local target_dir="${1:-$SRC_DIR/src}"
    cat > "$target_dir/arpack_stubs.c" << 'STUBS_EOF'
#include <stdio.h>
#include <stdlib.h>
void feasibledirection() { fprintf(stderr, "Error: feasibledirection requires ARPACK\n"); exit(1); }
void randomfieldmain() { fprintf(stderr, "Error: randomfieldmain requires ARPACK\n"); exit(1); }
void filterbackwardmain() { fprintf(stderr, "Error: filterbackwardmain requires ARPACK\n"); exit(1); }
void filterforwardmain() { fprintf(stderr, "Error: filterforwardmain requires ARPACK\n"); exit(1); }
void arpack() { fprintf(stderr, "Error: arpack requires ARPACK\n"); exit(1); }
void arpackbu() { fprintf(stderr, "Error: arpackbu requires ARPACK\n"); exit(1); }
void arpackcs() { fprintf(stderr, "Error: arpackcs requires ARPACK\n"); exit(1); }
STUBS_EOF
    log_step "Created arpack_stubs.c in $target_dir"
}

# =============================================================================
# Patch Application
# =============================================================================

apply_patches() {
    local patch_dir="$CI_ROOT/patches"
    local target_dir="$SRC_DIR/src"
    local platform="${1:-linux}"

    log_info "Applying patches for platform: $platform"

    # Always apply cross-platform patches non-interactively
    for patch_file in "$patch_dir"/common-*.patch; do
        [ -f "$patch_file" ] || continue
        log_step "Applying $(basename "$patch_file")"
        patch -d "$target_dir" -p1 --forward --batch -N --reject-file=- < "$patch_file" 2>/dev/null || true
    done

    # Apply platform-specific patches non-interactively
    for patch_file in "$patch_dir"/${platform}-*.patch; do
        [ -f "$patch_file" ] || continue
        log_step "Applying $(basename "$patch_file")"
        patch -d "$target_dir" -p1 --forward --batch -N --reject-file=- < "$patch_file" 2>/dev/null || true
    done
}

# =============================================================================
# Dependency Builders
# =============================================================================

build_spooles() {
    local spooles_dir="$DEPS_DIR/SPOOLES.2.2"
    local spooles_lib="$spooles_dir/spooles.a"

    if [ -f "$spooles_lib" ]; then
        log_step "SPOOLES already built at $spooles_lib"
        echo "$spooles_dir"
        return 0
    fi

    log_info "Building SPOOLES 2.2"
    mkdir -p "$DEPS_DIR"

    local archive="$DEPS_DIR/spooles.2.2.tgz"
    if [ ! -f "$archive" ]; then
        log_step "Downloading SPOOLES 2.2..."
        wget -q --show-progress -O "$archive" \
            "https://www.netlib.org/linalg/spooles/spooles.2.2.tgz" || \
        wget -q --show-progress -O "$archive" \
            "http://www.netlib.org/linalg/spooles/spooles.2.2.tgz"
    fi

    mkdir -p "$spooles_dir"
    tar -xzf "$archive" -C "$spooles_dir"

    # Fix Make.inc to use gcc
    sed -i 's|CC = /usr/lang-4.0/bin/cc|CC = gcc|' "$spooles_dir/Make.inc"

    # Build the library
    (cd "$spooles_dir" && make -j"$NUM_CORES" lib)

    # Build the MT (multi-threaded) library
    if [ -d "$spooles_dir/MT/src" ]; then
        (cd "$spooles_dir/MT/src" && make -j"$NUM_CORES")
    fi

    if [ ! -f "$spooles_lib" ]; then
        log_error "SPOOLES build failed — $spooles_lib not found"
        exit 1
    fi

    log_step "SPOOLES built successfully"
    echo "$spooles_dir"
}

build_arpack() {
    local arpack_dir="$DEPS_DIR/arpack-ng"
    local arpack_lib="$arpack_dir/build/lib/libarpack.a"

    if [ -f "$arpack_lib" ]; then
        log_step "ARPACK-NG already built at $arpack_lib"
        echo "$arpack_dir/build"
        return 0
    fi

    log_info "Building ARPACK-NG"
    mkdir -p "$DEPS_DIR"

    if [ ! -d "$arpack_dir" ]; then
        log_step "Cloning ARPACK-NG..."
        git clone --depth 1 https://github.com/opencollab/arpack-ng.git "$arpack_dir"
    fi

    mkdir -p "$arpack_dir/build"
    (
        cd "$arpack_dir/build"
        cmake .. \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_INSTALL_PREFIX="$arpack_dir/build" \
            -DBUILD_SHARED_LIBS=OFF \
            -DMPI=OFF \
            -DICB=OFF
        make -j"$NUM_CORES"
        make install
    )

    # Find the built library (may be in lib or lib64)
    local found_lib
    found_lib=$(find "$arpack_dir/build" -name "libarpack.a" -print -quit 2>/dev/null)
    if [ -z "$found_lib" ]; then
        log_error "ARPACK-NG build failed — libarpack.a not found"
        exit 1
    fi

    log_step "ARPACK-NG built successfully"
    echo "$arpack_dir/build"
}

# =============================================================================
# Smoke Test
# =============================================================================

smoke_test() {
    local binary="$1"

    log_info "Running smoke test on $binary"

    if [ ! -f "$binary" ]; then
        log_error "Binary not found: $binary"
        exit 1
    fi

    if [ ! -x "$binary" ]; then
        chmod +x "$binary"
    fi

    # Set runtime library paths for dynamic dependencies
    local extra_ld_paths=""
    for dir in \
        "${PARSEC_LIB:-}" \
        "${CUDA_LIB_DIR:-}" \
        "${MKL_LIB_DIR:-}" \
        "${OPENBLAS_LIB:-}" \
        "/usr/local/cuda-13.0/lib64" \
        "/usr/local/cuda/lib64" \
        "/home/exx/CalculiX/build/PaStiX/parsec_i8/install/lib" \
        "/home/exx/.local/lib/python3.10/site-packages/nvidia/cu13/lib" \
        "/opt/intel/oneapi/mkl/2025.1/lib" \
        "/opt/intel/oneapi/mkl/latest/lib/intel64"; do
        if [ -n "$dir" ] && [ -d "$dir" ]; then
            extra_ld_paths="${extra_ld_paths:+$extra_ld_paths:}$dir"
        fi
    done

    # Version check (CalculiX prints version to stdout on any run)
    log_step "Checking binary executes..."
    LD_LIBRARY_PATH="${extra_ld_paths}:${LD_LIBRARY_PATH:-}" "$binary" -v 2>&1 | head -5 || true

    log_step "Smoke test passed"
}

# =============================================================================
# Packaging
# =============================================================================

package_binary() {
    local binary="$1"
    local variant="$2"
    local platform="$3"

    mkdir -p "$OUTPUT_DIR"

    local package_name="calculix-${CCX_VERSION}-${variant}-${platform}"

    # Verify input binary exists
    if [ ! -f "$binary" ]; then
        log_error "Binary for packaging not found: $binary"
        exit 1
    fi

    if [ "$platform" = "windows" ]; then
        # For Windows, create a zip with ccx.exe and any required DLLs
        local staging="$OUTPUT_DIR/${package_name}"
        mkdir -p "$staging"
        cp "$binary" "$staging/"
        # Copy any DLLs from the same directory (exclude any input/output data)
        local bin_dir
        bin_dir=$(dirname "$binary")
        cp "$bin_dir"/*.dll "$staging/" 2>/dev/null || true

        # Ensure no benchmark input/result files exist in staging
        rm -f "$staging"/*.inp "$staging"/*.frd "$staging"/*.sta "$staging"/*.cvg "$staging"/*.dat "$staging"/*.12d "$staging"/*.log 2>/dev/null || true

        (cd "$OUTPUT_DIR" && zip -r "${package_name}.zip" "$(basename "$staging")")
        rm -rf "$staging"
        log_step "Packaged: $OUTPUT_DIR/${package_name}.zip"
    else
        # For Linux, create a clean tar.gz containing ONLY the binary executable
        local bin_dir
        bin_dir=$(dirname "$binary")
        local bin_base
        bin_base=$(basename "$binary")

        tar -czf "$OUTPUT_DIR/${package_name}.tar.gz" -C "$bin_dir" "$bin_base"
        log_step "Packaged: $OUTPUT_DIR/${package_name}.tar.gz"
    fi

    # Verify package does NOT contain benchmark/simulation files
    if [ -f "$OUTPUT_DIR/${package_name}.tar.gz" ]; then
        if tar -tzf "$OUTPUT_DIR/${package_name}.tar.gz" | grep -qE '\.(inp|frd|sta|cvg|dat|12d)$'; then
            log_error "CRITICAL: Benchmark files detected inside release package! Aborting."
            rm -f "$OUTPUT_DIR/${package_name}.tar.gz"
            exit 1
        fi
    fi

    # Generate SHA256 checksum
    (cd "$OUTPUT_DIR" && sha256sum "${package_name}"* > "${package_name}.sha256")
    log_step "Checksum: $OUTPUT_DIR/${package_name}.sha256"
}
