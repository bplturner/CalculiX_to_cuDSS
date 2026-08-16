# CalculiX GPU Acceleration with NVIDIA cuDSS

[![CalculiX Version](https://img.shields.io/badge/CalculiX-2.23-blue.svg)](http://www.calculix.de/)
[![NVIDIA cuDSS](https://img.shields.io/badge/NVIDIA%20cuDSS-0.8.0-76B900.svg)](https://developer.nvidia.com/cudss)
[![CUDA Toolkit](https://img.shields.io/badge/CUDA-12%20%7C%2013-green.svg)](https://developer.nvidia.com/cuda-toolkit)
[![License: GPL v2](https://img.shields.io/badge/License-GPL%20v2-yellow.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Linux%20%7C%20Windows-lightgrey.svg)]()

A high-performance GPU-accelerated direct sparse linear equation solver for **[CalculiX CrunchiX](http://www.calculix.de/) (FEA)** powered by **[NVIDIA cuDSS](https://developer.nvidia.com/cudss)**.

---

## ⚡ Highlights & Benchmarks

* **Massive GPU Acceleration**: **19.19× Speedup** over single-threaded reference SPOOLES solver on multi-step non-linear thermo-mechanical analysis.
* **1 GPU = 128 AMD EPYC CPU Cores**: A single **NVIDIA L40S 48GB GPU** ($21.01\text{ s}$) matches and exceeds the throughput of **128 physical AMD EPYC 9754 CPU cores** ($21.20\text{ s}$) running Intel MKL PARDISO, with **zero multi-socket NUMA bus bottlenecking**.
* **Massive Scale**: Solves up to **8.41 Million DOFs** on a single 48GB GPU using only **22.6 GB VRAM** (vs. **126.8 GB Host RAM** on CPU).
* **Automated Multi-Platform CI/CD**: Pre-built binaries for **Ubuntu 22.04+ (x86_64)** and build pipelines for **Windows (x86_64)**.

---

## 📊 Performance Benchmarks

### Multi-Solver Core Scaling vs NVIDIA cuDSS (45-Step Coupled FEA)

![Multi-Solver Core Scaling vs NVIDIA cuDSS](docs/images/vessel_grouped_barchart.png)

### Solver Scaling & Memory Consumption Summary

| Solver Backend | Hardware Configuration | 8-Core Time | Peak Scaled Time | Peak Speedup vs 1-Core Baseline | Host RAM / VRAM |
| :--- | :--- | :---: | :---: | :---: | :---: |
| **SPOOLES MT** | CPU (OpenBLAS / Pthreads) | $154.4\text{ s}$ | $128.5\text{ s}$ *(Saturates at 32c)* | **$3.14\times$** | $3.8\text{ GB}$ RAM |
| **PaStiX 6.2.3** | CPU (Multi-Threaded) | $110.4\text{ s}$ | $77.1\text{ s}$ *(Saturates at 64c)* | **$5.23\times$** | $5.2\text{ GB}$ RAM |
| **Intel MKL PARDISO** | CPU (oneAPI MKL ILP64) | $55.1\text{ s}$ | $21.2\text{ s}$ *(Saturates at 64-128c)* | **$19.02\times$** | $4.6\text{ GB}$ RAM |
| **NVIDIA cuDSS 0.8.0** | **1x NVIDIA L40S 48GB GPU** | **N/A** | **$21.01\text{ s}$** | **$19.19\times$** | **$3.1\text{ GB}$ VRAM** |

---

## 🚀 Quick Start (Pre-built Binaries)

### Linux (Ubuntu 22.04+)

1. **Download Pre-built Binaries**:
   ```bash
   cd binaries/ubuntu-22.04
   sha256sum -c SHA256SUMS.txt
   ```

2. **Install NVIDIA cuDSS Runtime**:
   ```bash
   pip install nvidia-cudss-cu13
   # OR download cuDSS from NVIDIA Developer Zone
   ```

3. **Run CalculiX with cuDSS**:
   ```bash
   ./run_ccx_cudss.sh <job_name>
   ```

---

## 🛠️ Building from Source

### Ubuntu 22.04 / 24.04 (Linux)

See detailed instructions in [docs/BUILD_UBUNTU.md](docs/BUILD_UBUNTU.md).

```bash
# 1. Install dependencies
sudo apt-get update && sudo apt-get install -y build-essential gfortran libopenblas-dev liblapack-dev

# 2. Install cuDSS and CUDA Toolkit
pip install nvidia-cudss-cu13

# 3. Build CalculiX cuDSS
cd ci
CCX_VERSION=2.23 ./scripts/build-linux-cudss.sh
```

### Windows 10 / 11 (x86_64)

See detailed instructions in [docs/BUILD_WINDOWS.md](docs/BUILD_WINDOWS.md).

```cmd
:: Open MSYS2 MINGW64 or Developer Command Prompt
cd ci\scripts
build-windows-cudss.bat
```

---

## 📁 Repository Structure

```
CalculiX_to_cuDSS/
├── .github/workflows/        # Automated CI/CD build & release workflows
├── binaries/
│   ├── ubuntu-22.04/         # Pre-built Ubuntu 22.04 binaries (cuDSS, Pardiso, PaStiX, SPOOLES)
│   └── windows-x86_64/       # Windows packaging documentation & binaries
├── benchmarks/               # Synthetic benchmarks and scaling test generators
│   ├── synthetic_stress_conc/
│   ├── generate_continuum_cube.py
│   └── run_benchmarks.py
├── ci/                       # Automated build scripts, Makefiles, and source patches
│   ├── makefiles/
│   ├── patches/              # cudss_solver.c implementation and CalculiX patches
│   └── scripts/
├── docs/                     # Comprehensive architecture and build guides
│   ├── ARCHITECTURE.md
│   ├── BUILD_UBUNTU.md
│   ├── BUILD_WINDOWS.md
│   ├── BENCHMARKS.md
│   └── images/
├── LICENSE                   # GNU General Public License v2.0
└── README.md
```

---

## 🔬 Technical Architecture

CalculiX passes the global sparse stiffness matrix in compressed sparse column / coordinate format to `cudss_solver.c`. The cuDSS solver performs:
1. **Direct GPU Memory Allocation**: Copies non-zero matrix values and sparsity pattern directly to device memory via CUDA streams.
2. **Reordering & Symbolic Analysis**: Executes `cudssMatrixFormat` analysis on GPU tensor cores.
3. **Cholesky / $LDL^T$ Factorization**: Accelerates numeric factorization utilizing high-throughput GPU batched matrix multiplication (GEMM).
4. **Iterative GPU Solution**: Solves displacement vectors $K \cdot u = F$ and transfers solutions back to host memory asynchronously.

For full technical specifications, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

---

## 📜 License & Credits

* **CalculiX** is authored by Guido Dhondt and Klaus Wittig ([GPL v2.0](LICENSE)).
* **cuDSS Solver Integration** is provided under GPL v2.0 / Apache 2.0.
* **NVIDIA cuDSS** is proprietary software copyrighted by NVIDIA Corporation.
