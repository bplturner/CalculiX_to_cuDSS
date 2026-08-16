# Building CalculiX with NVIDIA cuDSS on Windows 10 / 11

This guide provides instructions for compiling CalculiX CrunchiX with NVIDIA cuDSS GPU Acceleration on Windows 64-bit systems.

---

## 1. Prerequisites

1. **NVIDIA CUDA Toolkit**:
   * Download and install CUDA Toolkit 12.x or 13.x for Windows from [NVIDIA CUDA Downloads](https://developer.nvidia.com/cuda-downloads).
   * Ensure `CUDA_PATH` environment variable is set (e.g. `C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.0`).

2. **NVIDIA cuDSS for Windows**:
   * Download the cuDSS Windows zip package from [NVIDIA cuDSS](https://developer.nvidia.com/cudss).
   * Extract to `C:\Program Files\NVIDIA GPU Computing Toolkit\cuDSS` (or set `CUDSS_PATH`).
   * Add `CUDSS_PATH\lib\x64` and `CUDSS_PATH\bin` to your system `PATH`.

3. **Toolchain (MSYS2 MinGW-w64 or Visual Studio MSVC)**:
   * Install [MSYS2](https://www.msys2.org/).
   * Open `MSYS2 MINGW64` terminal and install compilers:
     ```bash
     pacman -Syu
     pacman -S mingw-w64-x86_64-gcc mingw-w64-x86_64-gcc-fortran mingw-w64-x86_64-openblas make diffutils patch python
     ```

---

## 2. Automated Build (Batch Script)

Open Command Prompt or PowerShell with build tools in PATH:
```cmd
cd ci\scripts
build-windows-cudss.bat
```

The script will:
1. Fetch upstream CalculiX 2.23 source archive.
2. Apply `cudss_solver.c` and header integrations.
3. Link against `cudss.lib`, `cudart.lib`, and `cublas.lib`.
4. Output `ccx_2.23_cudss.exe`.

---

## 3. Running on Windows

Ensure `cudss.dll`, `cudart64_*.dll`, and `cublas64_*.dll` are located in your executable directory or in Windows `PATH`.

```cmd
ccx_2.23_cudss.exe <job_name>
```
