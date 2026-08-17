#!/bin/bash
set -euo pipefail

BUILD_ROOT="/tmp/ccx-win-cross"
mkdir -p "$BUILD_ROOT"
cd "$BUILD_ROOT"

echo "=== 1. SPOOLES for Windows ==="
mkdir -p SPOOLES && cd SPOOLES
if [ ! -f spooles.2.2.tgz ]; then
    curl -fSL -o spooles.2.2.tgz "https://www.netlib.org/linalg/spooles/spooles.2.2.tgz" || \
    curl -fSL -o spooles.2.2.tgz "https://web.archive.org/web/20220120000000/http://www.netlib.org/linalg/spooles/spooles.2.2.tgz"
fi
tar -xzf spooles.2.2.tgz

cat > Make.inc << 'EOF'
CC = x86_64-w64-mingw32-gcc
CFLAGS = -O3 -Wall
AR = x86_64-w64-mingw32-ar
ARFLAGS = rv
RANLIB = x86_64-w64-mingw32-ranlib
EOF

# Disable draw.c to avoid X11
if [ -f Tree/src/draw.c ]; then
    sed -i 's/draw(/_draw_disabled(/g' Tree/src/draw.c || true
fi

make -j$(nproc) lib || make lib

cd MT/src
cat > Make.inc << 'EOF'
CC = x86_64-w64-mingw32-gcc
CFLAGS = -O3 -Wall -D_POSIX_C_SOURCE=199506L
AR = x86_64-w64-mingw32-ar
ARFLAGS = rv
RANLIB = x86_64-w64-mingw32-ranlib
EOF
make -j$(nproc) makeLib || make makeLib

cd "$BUILD_ROOT"

echo "=== 2. CalculiX 2.23 Source ==="
mkdir -p CCX && cd CCX
if [ ! -f ccx_2.23.src.tar.bz2 ]; then
    curl -fSL -o ccx_2.23.src.tar.bz2 "http://www.dhondt.de/ccx_2.23.src.tar.bz2"
fi
tar -xjf ccx_2.23.src.tar.bz2
cd "CalculiX/ccx_2.23/src"

# Create ARPACK stubs
cat > arpack_stubs.c << 'EOF'
#include <stdio.h>
#include <stdlib.h>
void feasibledirection() { fprintf(stderr, "Error: feasibledirection requires ARPACK\n"); exit(1); }
void randomfieldmain() { fprintf(stderr, "Error: randomfieldmain requires ARPACK\n"); exit(1); }
void filterbackwardmain() { fprintf(stderr, "Error: filterbackwardmain requires ARPACK\n"); exit(1); }
void filterforwardmain() { fprintf(stderr, "Error: filterforwardmain requires ARPACK\n"); exit(1); }
void arpack() { fprintf(stderr, "Error: arpack requires ARPACK\n"); exit(1); }
void arpackbu() { fprintf(stderr, "Error: arpackbu requires ARPACK\n"); exit(1); }
void arpackcs() { fprintf(stderr, "Error: arpackcs requires ARPACK\n"); exit(1); }
EOF

# Apply windows adjustments
sed -i 's/^[[:space:]]*USE[[:space:]]*IFPORT/! USE IFPORT/I' *.f 2>/dev/null || true
sed -i 's/^[[:space:]]*use[[:space:]]*ifport/! use ifport/I' *.f 2>/dev/null || true
sed -i 's/return;/return 0;/g' readnewmesh.c 2>/dev/null || true
sed -i 's/_set_output_format/\/\/ _set_output_format/g' ccx_2.23.c ccx_2.23step.c 2>/dev/null || true

# Patch CalculiX.h to support Windows/MinGW
sed -i 's/#if ARCH == Linux/#if ARCH == Linux || ARCH == Windows || defined(_WIN32)/' CalculiX.h || true

# Create Windows compatibility header for timing & posix
cat > win_compat.h << 'EOF'
#ifndef WIN_COMPAT_H
#define WIN_COMPAT_H

#if defined(_WIN32) || defined(__WIN32__)
#include <windows.h>
#include <time.h>

#ifndef CLOCK_MONOTONIC
#define CLOCK_MONOTONIC 1
#endif

#ifndef CLOCK_REALTIME
#define CLOCK_REALTIME 0
#endif

static inline int ccx_clock_gettime(int clk_id, struct timespec *tp) {
    FILETIME ft;
    GetSystemTimeAsFileTime(&ft);
    unsigned long long t = ((unsigned long long)ft.dwHighDateTime << 32) | ft.dwLowDateTime;
    tp->tv_sec = (time_t)(t / 10000000ULL);
    tp->tv_nsec = (long)((t % 10000000ULL) * 100);
    return 0;
}
#define clock_gettime ccx_clock_gettime
#endif

#endif
EOF

# Prepend win_compat.h to ccx_2.23.c and ccx_2.23step.c if not already present
if ! grep -q "win_compat.h" ccx_2.23.c; then
    sed -i '1i #include "win_compat.h"' ccx_2.23.c ccx_2.23step.c
fi

echo "=== 3. Creating Makefile for MinGW ==="
cat > Makefile.mingw << EOF
CFLAGS = -Wall -O3 -fopenmp -DARCH=Linux -DMATRIXSTORAGE -DUSE_MT=1 -I. -I$BUILD_ROOT/SPOOLES
FFLAGS = -Wall -O3 -fopenmp -fno-second-underscore

include Makefile.inc

SCCX = ccx_2.23.c

OCCXMAIN = \$(SCCX:.c=.o)
OCCXC = \$(SCCXC:.c=.o)
OCCXF = \$(SCCXF:.f=.o)

all: ccx_2.23_spooles.exe

ccx_2.23_spooles.exe: \$(OCCXMAIN) ccx_2.23.a
	x86_64-w64-mingw32-gfortran \$(FFLAGS) -o \$@ \$(OCCXMAIN) ccx_2.23.a \
	$BUILD_ROOT/SPOOLES/MT/src/spoolesMT.a $BUILD_ROOT/SPOOLES/spooles.a \
	-lpthread -lm -static -static-libgcc -static-libgfortran

ccx_2.23.a: \$(OCCXC) \$(OCCXF) arpack_stubs.o
	x86_64-w64-mingw32-ar rv \$@ \$?
	x86_64-w64-mingw32-ranlib \$@

%.o: %.c
	x86_64-w64-mingw32-gcc \$(CFLAGS) -c \$< -o \$@

%.o: %.f
	x86_64-w64-mingw32-gfortran \$(FFLAGS) -c \$< -o \$@
EOF

echo "=== 4. Compiling and Linking in Parallel ==="
make -f Makefile.mingw -j$(nproc)

file ccx_2.23_spooles.exe
ls -lh ccx_2.23_spooles.exe

OUT_DIR="/simulations/Code/BuildCalculix/CalculiX_to_cuDSS/binaries/windows-x86_64"
mkdir -p "$OUT_DIR"
cp ccx_2.23_spooles.exe "$OUT_DIR/"
cp ccx_2.23_spooles.exe "$OUT_DIR/ccx_2.23.exe"
cd "$OUT_DIR"
sha256sum ccx_2.23_spooles.exe ccx_2.23.exe > SHA256SUMS.txt

echo "=== SUCCESS: Windows Executable Built ==="
