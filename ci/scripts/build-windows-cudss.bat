@echo off
REM ==============================================================================
REM build-windows-cudss.bat
REM Builds CalculiX CrunchiX with NVIDIA cuDSS GPU Acceleration on Windows 10/11
REM ==============================================================================

setlocal enabledelayedexpansion

set "CCX_VERSION=2.23"
set "BUILD_ROOT=C:\calculix-build"

echo ============================================================
echo  Building CalculiX %CCX_VERSION% with NVIDIA cuDSS on Windows
echo ============================================================

REM Check CUDA
if "%CUDA_PATH%"=="" (
    echo [ERROR] CUDA_PATH is not set. Please install NVIDIA CUDA Toolkit 12+ or 13+.
    exit /b 1
)

REM Check cuDSS
if "%CUDSS_PATH%"=="" (
    if exist "C:\Program Files\NVIDIA GPU Computing Toolkit\cuDSS" (
        set "CUDSS_PATH=C:\Program Files\NVIDIA GPU Computing Toolkit\cuDSS"
    ) else (
        echo [ERROR] CUDSS_PATH is not set. Please install NVIDIA cuDSS and set CUDSS_PATH.
        exit /b 1
    )
)

echo [INFO] CUDA_PATH: %CUDA_PATH%
echo [INFO] CUDSS_PATH: %CUDSS_PATH%

REM Setup build directory
if not exist "%BUILD_ROOT%" mkdir "%BUILD_ROOT%"
cd /d "%BUILD_ROOT%"

REM Download and unpack CalculiX source if needed
if not exist "CalculiX\ccx_%CCX_VERSION%\src" (
    echo [INFO] Downloading CalculiX %CCX_VERSION% source...
    curl -fSL -o ccx_%CCX_VERSION%.src.tar.bz2 http://www.dhondt.de/ccx_%CCX_VERSION%.src.tar.bz2
    tar -xjf ccx_%CCX_VERSION%.src.tar.bz2
)

cd "CalculiX\ccx_%CCX_VERSION%\src"

REM Copy patches and makefile
copy /y "%~dp0..\patches\cudss_solver.c" .
copy /y "%~dp0..\makefiles\Makefile.windows-cudss" Makefile

REM Apply common source patches
python "%~dp0..\patches\cudss-patch.py" .

REM Build
echo [INFO] Compiling ccx_%CCX_VERSION%_cudss.exe...
make -j%NUMBER_OF_PROCESSORS% VERSION=%CCX_VERSION%

if exist "ccx_%CCX_VERSION%_cudss.exe" (
    echo ============================================================
    echo  SUCCESS: ccx_%CCX_VERSION%_cudss.exe built successfully!
    echo ============================================================
) else (
    echo [ERROR] Build failed.
    exit /b 1
)

endlocal
