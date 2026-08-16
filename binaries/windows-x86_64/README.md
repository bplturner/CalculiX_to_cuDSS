# Windows Binaries (x86_64)

This folder is reserved for Windows 64-bit pre-compiled executables (`ccx_2.23_cudss.exe`, `ccx_2.23_spooles.exe`).

## Building Native Windows Binaries

To build native Windows binaries on Windows 10/11:
1. Ensure **CUDA Toolkit 12/13** and **cuDSS for Windows** are installed.
2. Open MSYS2 MinGW64 or Command Prompt.
3. Run:
   ```cmd
   cd ci\scripts
   build-windows-cudss.bat
   ```
4. Copy the resulting `ccx_2.23_cudss.exe` and `cudss.dll` into this directory.
