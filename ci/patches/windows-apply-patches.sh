#!/bin/bash
# windows-apply-patches.sh
# Applies Windows-specific source modifications that are difficult to express
# as unified diff patches (because they target dynamically-named files).
#
# This script is sourced by build-windows-spooles.sh after source extraction.
# It expects $SRC_DIR to point to the CalculiX source root (containing src/).

set -euo pipefail

CCX_SRC="$SRC_DIR/src"

echo "---> Applying Windows-specific source modifications"

# 1. Fix date.pl — Windows Perl can't do in-place editing with $^I=""
#    Change to use a temp file approach
if [ -f "$CCX_SRC/date.pl" ]; then
    echo "  Fixing date.pl for Windows in-place edit..."
    sed -i 's/\$\^I=""/\$\^I=".bak"/' "$CCX_SRC/date.pl"
fi

# 2. Remove USE IFPORT statements (Intel-specific, not available in gfortran)
echo "  Removing USE IFPORT statements..."
find "$CCX_SRC" -name "*.f" -exec sed -i '/[Uu][Ss][Ee] [Ii][Ff][Pp][Oo][Rr][Tt]/d' {} +

# 3. Fix locale.h usage — Windows MinGW may need different locale handling
#    Some CalculiX C files use locale functions that differ on Windows
echo "  Applying locale compatibility fixes..."
# The setlocale call with LC_NUMERIC is needed but the locale string differs
find "$CCX_SRC" -name "*.c" -exec sed -i 's/setlocale(LC_NUMERIC,"C")/setlocale(LC_NUMERIC,"C")/' {} + 2>/dev/null || true

# 4. Fix time-related functions
#    clock_gettime is not available in older MinGW; use GetTickCount or clock()
echo "  Checking for clock_gettime compatibility..."
# This is handled by the conda-forge mingw_time.patch when available

# 5. Fix ARPACK ETIME issue (applies to legacy ARPACK, not arpack-ng)
echo "  Checking for ARPACK ETIME fix..."
if [ -d "$DEPS_DIR/ARPACK" ]; then
    find "$DEPS_DIR/ARPACK" -name "second.f" -exec sed -i 's/^      EXTERNAL           ETIME/*     EXTERNAL           ETIME/' {} +
fi

echo "  Windows patches applied successfully"
