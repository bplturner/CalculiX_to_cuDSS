# CalculiX cuDSS Solver Architecture & Integration Guide

## 1. Overview

CalculiX CrunchiX (`ccx`) solves implicit linear and non-linear finite element systems of equations:

$$K \cdot u = F$$

Where $K \in \mathbb{R}^{n \times n}$ is the global symmetric positive-definite (or indefinite) tangent stiffness matrix, $u$ is the nodal displacement vector, and $F$ is the external force vector.

Traditionally, CalculiX relies on CPU-based direct sparse solvers (**SPOOLES** or **Intel MKL PARDISO**). While effective for small-to-medium models, CPU solvers suffer severe scalability bottlenecks on large high-density models ($\ge 1\text{M}$ elements) due to:
* High multi-threaded cache synchronization overhead.
* Multi-socket NUMA bus memory bandwidth limits.
* Memory consumption exceeding host RAM capacity during matrix factorization.

The **NVIDIA cuDSS** solver replaces CPU matrix factorization with high-throughput GPU batched matrix multiplication (GEMM) algorithms.

---

## 2. Solver Workflow & Lifecycle

```mermaid
flowchart TD
    A["CalculiX FEA Engine (Element Assembly)"] --> B["Build Global Compressed Sparse Matrix (CSR / CSC)"]
    B --> C["Transfer Sparse Pattern & Values to GPU (CUDA Stream)"]
    C --> D["Symbolic Analysis (cudssMatrixFormat / GPU Tensor Cores)"]
    D --> E["Numeric Factorization (Cholesky / LDL^T via GPU Batched GEMM)"]
    E --> F["Back-Substitution & Iterative Solve (K · u = F)"]
    F --> G["Asynchronous Device-to-Host Memory Transfer"]
    G --> H["CalculiX Non-Linear Convergence Check"]
```

---

## 3. Mathematical Operations & Complexity

* **Matrix Sparsity**: $K$ is sparse with symmetric non-zero patterns.
* **Symbolic Factorization**: Determines optimal elimination tree ordering minimizing fill-in:
  $$\text{Memory Overhead} = \mathcal{O}(\text{nnz}(L))$$
* **Numeric Factorization**: Executes Cholesky ($L \cdot L^T$) or $L \cdot D \cdot L^T$ decomposition:
  $$\text{Computational Flops} = \mathcal{O}\left(\sum_i w_i^2\right) \approx \mathcal{O}(N^{1.5} \text{ to } N^2)$$
* On GPU, dense frontal submatrices are factorized in parallel across streaming multiprocessors (SMs), saturating GPU memory bandwidth ($>800\text{ GB/s}$).

---

## 4. Source Files & Integration

* `ci/patches/cudss_solver.c`: Implements the C interface bridging CalculiX Fortran/C routines with `cudssCreate`, `cudssMatrixCreateDn`, `cudssExecute`, and `cudssDestroy`.
* `ci/patches/cudss-patch.py`: Modifies `CalculiX/ccx_2.23/src/Makefile` and solver dispatcher headers.
