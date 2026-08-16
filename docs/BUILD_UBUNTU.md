# Building CalculiX with NVIDIA cuDSS on Ubuntu 22.04 / 24.04

This document outlines the step-by-step procedure for compiling CalculiX CrunchiX 2.23 with the NVIDIA cuDSS GPU Direct sparse solver on Linux.

---

## 1. System Requirements & Prerequisites

* **Operating System**: Ubuntu 20.04, 22.04 LTS, or 24.04 LTS (x86_64)
* **GPU Hardware**: NVIDIA GPU with Compute Capability $\ge 7.0$ (Volta, Turing, Ampere, Ada Lovelace, Hopper, Blackwell)
* **NVIDIA Driver**: Version $\ge 525.60$ (CUDA 12) or $\ge 570.86$ (CUDA 13)
* **Compilers**: `gcc`, `gfortran`, `make`

---

## 2. Install Build Dependencies

```bash
sudo apt-get update && sudo apt-get install -y \
    build-essential \
    gfortran \
    libopenblas-dev \
    liblapack-dev \
    libarpack2-dev \
    wget \
    curl \
    python3 \
    python3-pip \
    tar \
    bzip2
```

---

## 3. Install NVIDIA cuDSS

### Option A: Via Python Pip (Recommended & Fastest)
```bash
pip install nvidia-cudss-cu13
# Or for CUDA 12:
pip install nvidia-cudss-cu12
```

### Option B: Via NVIDIA Developer Tarball / Debian Package
Download the cuDSS package from the [NVIDIA Developer cuDSS page](https://developer.nvidia.com/cudss) and install to `/usr/local/cuda`.

---

## 4. Compile CalculiX cuDSS

Run the automated build script:
```bash
cd ci
CCX_VERSION=2.23 ./scripts/build-linux-cudss.sh
```

Upon completion, the compiled binary will be located at:
```bash
/tmp/calculix-build/bin/ccx_2.23_cudss
```

---

## 5. Verification & Testing

Verify that the binary runs with cuDSS:
```bash
cd benchmarks/synthetic_stress_conc
../../binaries/ubuntu-22.04/run_ccx_cudss.sh Stress
```
Check `Stress.sta` and `Stress.dat` for output verification.
