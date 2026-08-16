/*     CalculiX - High-Performance cuDSS GPU Direct Sparse Solver Interface     */
/*     Optimized for Peak GPU Direct Acceleration & Zero-Overhead Refactorization */

#ifdef CUDSS

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <omp.h>
#include "CalculiX.h"

#include <cuda_runtime.h>
#include <cudss.h>

/* ============================================================
 * Persistent Global State
 * ============================================================ */
static cudssHandle_t cudss_handle = NULL;
static cudssConfig_t cudss_config = NULL;
static cudssData_t   cudss_data   = NULL;
static cudssMatrix_t cudss_matA   = NULL;
static cudssMatrix_t cudss_matX   = NULL;
static cudssMatrix_t cudss_matB   = NULL;
static cudaStream_t  cudss_stream = NULL;

/* Persistent GPU device buffers */
static int64_t *d_rowPtr   = NULL;
static int64_t *d_colIdx   = NULL;
static double  *d_values   = NULL;
static double  *d_x        = NULL;
static double  *d_b        = NULL;

/* Persistent pinned host buffers */
static double  *h_values_pinned = NULL;
static double  *h_b_pinned      = NULL;
static double  *h_x_pinned      = NULL;

/* Persistent topology mapping */
static int64_t *csr_src_map = NULL; /* > 0: au[src-1], <= 0: ad[-src] */
static int64_t  cached_n       = 0;
static int64_t  cached_nzs     = 0;
static int64_t  cached_nnz     = 0;
static int      cached_sym     = -1;
static int64_t  cached_nrhs    = 0;
static int      analysis_done  = 0;
static int      initialized    = 0;

/* Macro to check cuDSS status */
#define CUDSS_CHECK(call) do { \
    cudssStatus_t _status = (call); \
    if (_status != CUDSS_STATUS_SUCCESS) { \
        fprintf(stderr, "cuDSS error %d at %s:%d\n", (int)_status, __FILE__, __LINE__); \
        exit(1); \
    } \
} while(0)

/* Macro to check CUDA status */
#define CUDA_CHECK(call) do { \
    cudaError_t _err = (call); \
    if (_err != cudaSuccess) { \
        fprintf(stderr, "CUDA error: %s at %s:%d\n", cudaGetErrorString(_err), __FILE__, __LINE__); \
        exit(1); \
    } \
} while(0)


/* ============================================================
 * Internal cleanup helper (only on resize or program exit)
 * ============================================================ */
static void free_solver_resources(void) {
    if (cudss_matX) { cudssMatrixDestroy(cudss_matX); cudss_matX = NULL; }
    if (cudss_matB) { cudssMatrixDestroy(cudss_matB); cudss_matB = NULL; }
    if (cudss_matA) { cudssMatrixDestroy(cudss_matA); cudss_matA = NULL; }
    if (cudss_data) { cudssDataDestroy(cudss_handle, cudss_data); cudss_data = NULL; }

    if (d_rowPtr) { cudaFree(d_rowPtr); d_rowPtr = NULL; }
    if (d_colIdx) { cudaFree(d_colIdx); d_colIdx = NULL; }
    if (d_values) { cudaFree(d_values); d_values = NULL; }
    if (d_x)      { cudaFree(d_x);      d_x = NULL; }
    if (d_b)      { cudaFree(d_b);      d_b = NULL; }

    if (h_values_pinned) { cudaFreeHost(h_values_pinned); h_values_pinned = NULL; }
    if (h_b_pinned)      { cudaFreeHost(h_b_pinned);      h_b_pinned = NULL; }
    if (h_x_pinned)      { cudaFreeHost(h_x_pinned);      h_x_pinned = NULL; }

    if (csr_src_map) { free(csr_src_map); csr_src_map = NULL; }

    cached_n = 0;
    cached_nzs = 0;
    cached_nnz = 0;
    cached_sym = -1;
    cached_nrhs = 0;
    analysis_done = 0;
}


/* ============================================================
 * cudss_factor: High-Performance GPU Factorization
 * ============================================================ */
void cudss_factor(double *ad, double *au, double *adb, double *aub,
                  double *sigma, double *b, ITG *icol, ITG *irow,
                  ITG *neq, ITG *nzs, ITG *symmetryflag, ITG *inputformat,
                  ITG *jq, ITG *nzs3) {
    
    int64_t n = (int64_t)(*neq);
    int64_t nzs_val = (int64_t)(*nzs);
    int sym = (int)(*symmetryflag);
    double sig = sigma ? *sigma : 0.0;
    int need_analysis = 0;
    int64_t nnz_total = 0;
    int64_t i, j, k, l;

    if (n <= 0) return;

    /* ---- 1. Initialize cuDSS context once ---- */
    if (!initialized) {
        CUDSS_CHECK(cudssCreate(&cudss_handle));
        CUDSS_CHECK(cudssConfigCreate(&cudss_config));
        CUDA_CHECK(cudaStreamCreateWithFlags(&cudss_stream, cudaStreamNonBlocking));
        CUDSS_CHECK(cudssSetStream(cudss_handle, cudss_stream));

        /* Set optimal configuration parameters */
        int pivot_type = CUDSS_PIVOT_NONE;
        CUDSS_CHECK(cudssConfigSet(cudss_config, CUDSS_CONFIG_PIVOT_TYPE, &pivot_type, sizeof(int)));
        
        int reorder_alg = CUDSS_REORDERING_ALG_NESTED_DISSECTION;
        CUDSS_CHECK(cudssConfigSet(cudss_config, CUDSS_CONFIG_REORDERING_ALG, &reorder_alg, sizeof(int)));

        int fact_alg = CUDSS_FACTORIZATION_ALG_DEFAULT;
        CUDSS_CHECK(cudssConfigSet(cudss_config, CUDSS_CONFIG_FACTORIZATION_ALG, &fact_alg, sizeof(int)));

        initialized = 1;
    }

    /* ---- 2. Check if topology changed ---- */
    if (!analysis_done || n != cached_n || nzs_val != cached_nzs || sym != cached_sym) {
        need_analysis = 1;
        if (analysis_done) {
            free_solver_resources();
        }
    }

    /* ---- 3. Topology Setup & Symbolic Analysis (Run ONCE per mesh) ---- */
    if (need_analysis) {
        CUDSS_CHECK(cudssDataCreate(cudss_handle, &cudss_data));

        if (sym == 0) {
            /* ----------------------------------------------------
             * SYMMETRIC POSITIVE DEFINITE (Upper-Triangle CSR)
             * CalculiX stores upper-triangle column entries in au/irow.
             * In symmetric mode: total nnz = n + nzs.
             * ---------------------------------------------------- */
            nnz_total = n + nzs_val;

            int64_t *h_rowPtr = (int64_t *)malloc((n + 1) * sizeof(int64_t));
            int64_t *h_colIdx = (int64_t *)malloc(nnz_total * sizeof(int64_t));
            csr_src_map       = (int64_t *)malloc(nnz_total * sizeof(int64_t));

            /* Build Upper-Triangle CSR row pointers & column indices */
            k = nnz_total;
            l = nzs_val;
            h_rowPtr[n] = nnz_total;

            for (i = n - 1; i >= 0; --i) {
                int64_t num_sub = (int64_t)icol[i];
                for (j = 0; j < num_sub; ++j) {
                    --k;
                    --l;
                    h_colIdx[k] = (int64_t)(irow[l] - 1);
                    csr_src_map[k] = l + 1; /* 1-based index into au */
                }
                --k;
                h_colIdx[k] = i;       /* diagonal entry */
                csr_src_map[k] = -i;   /* non-positive indicates ad[i] */
                h_rowPtr[i] = k;
            }

            /* Sort column indices in each row (small rows, fast insertion sort) */
            for (i = 0; i < n; i++) {
                int64_t rs = h_rowPtr[i];
                int64_t re = h_rowPtr[i + 1];
                for (int64_t a = rs + 1; a < re; a++) {
                    int64_t tmpCol = h_colIdx[a];
                    int64_t tmpSrc = csr_src_map[a];
                    int64_t b_idx = a - 1;
                    while (b_idx >= rs && h_colIdx[b_idx] > tmpCol) {
                        h_colIdx[b_idx + 1] = h_colIdx[b_idx];
                        csr_src_map[b_idx + 1] = csr_src_map[b_idx];
                        b_idx--;
                    }
                    h_colIdx[b_idx + 1] = tmpCol;
                    csr_src_map[b_idx + 1] = tmpSrc;
                }
            }

            /* Allocate persistent pinned host & GPU device memory */
            CUDA_CHECK(cudaMallocHost((void**)&h_values_pinned, nnz_total * sizeof(double)));
            CUDA_CHECK(cudaMalloc((void**)&d_rowPtr, (n + 1) * sizeof(int64_t)));
            CUDA_CHECK(cudaMalloc((void**)&d_colIdx, nnz_total * sizeof(int64_t)));
            CUDA_CHECK(cudaMalloc((void**)&d_values, nnz_total * sizeof(double)));

            CUDA_CHECK(cudaMemcpyAsync(d_rowPtr, h_rowPtr, (n + 1) * sizeof(int64_t), cudaMemcpyHostToDevice, cudss_stream));
            CUDA_CHECK(cudaMemcpyAsync(d_colIdx, h_colIdx, nnz_total * sizeof(int64_t), cudaMemcpyHostToDevice, cudss_stream));

            free(h_rowPtr);
            free(h_colIdx);

            /* Create cuDSS Matrix (SPD Upper Triangle) */
            CUDSS_CHECK(cudssMatrixCreateCsr(
                &cudss_matA,
                n, n, nnz_total,
                d_rowPtr, NULL,
                d_colIdx, d_values,
                CUDA_R_64I, CUDA_R_64I, CUDA_R_64F,
                CUDSS_MTYPE_SPD,
                CUDSS_MVIEW_UPPER,
                CUDSS_BASE_ZERO
            ));

        } else {
            /* ----------------------------------------------------
             * UNSYMMETRIC / GENERAL MATRIX (Full CSR)
             * ---------------------------------------------------- */
            nnz_total = n + 2 * nzs_val;

            int64_t *h_rowPtr = (int64_t *)calloc(n + 1, sizeof(int64_t));
            for (i = 0; i < n; i++) h_rowPtr[i + 1] = 1;
            for (int64_t col = 0; col < n; col++) {
                ITG start = jq[col] - 1;
                ITG end   = jq[col + 1] - 1;
                for (k = start; k < end; k++) {
                    int64_t row = irow[k] - 1;
                    h_rowPtr[row + 1]++;
                    h_rowPtr[col + 1]++;
                }
            }
            for (i = 0; i < n; i++) h_rowPtr[i + 1] += h_rowPtr[i];
            nnz_total = h_rowPtr[n];

            int64_t *h_colIdx = (int64_t *)malloc(nnz_total * sizeof(int64_t));
            csr_src_map       = (int64_t *)malloc(nnz_total * sizeof(int64_t));
            int64_t *rowCnt   = (int64_t *)calloc(n, sizeof(int64_t));

            for (i = 0; i < n; i++) {
                int64_t pos = h_rowPtr[i] + rowCnt[i]++;
                h_colIdx[pos] = i;
                csr_src_map[pos] = -i;
            }
            for (int64_t col = 0; col < n; col++) {
                ITG start = jq[col] - 1;
                ITG end   = jq[col + 1] - 1;
                for (k = start; k < end; k++) {
                    int64_t row = irow[k] - 1;
                    int64_t pos_u = h_rowPtr[row] + rowCnt[row]++;
                    h_colIdx[pos_u] = col;
                    csr_src_map[pos_u] = k + 1; /* upper */

                    int64_t pos_l = h_rowPtr[col] + rowCnt[col]++;
                    h_colIdx[pos_l] = row;
                    csr_src_map[pos_l] = -(k + 1 + n); /* lower */
                }
            }
            free(rowCnt);

            /* Sort rows */
            for (i = 0; i < n; i++) {
                int64_t rs = h_rowPtr[i];
                int64_t re = h_rowPtr[i + 1];
                for (int64_t a = rs + 1; a < re; a++) {
                    int64_t tmpCol = h_colIdx[a];
                    int64_t tmpSrc = csr_src_map[a];
                    int64_t b_idx = a - 1;
                    while (b_idx >= rs && h_colIdx[b_idx] > tmpCol) {
                        h_colIdx[b_idx + 1] = h_colIdx[b_idx];
                        csr_src_map[b_idx + 1] = csr_src_map[b_idx];
                        b_idx--;
                    }
                    h_colIdx[b_idx + 1] = tmpCol;
                    csr_src_map[b_idx + 1] = tmpSrc;
                }
            }

            CUDA_CHECK(cudaMallocHost((void**)&h_values_pinned, nnz_total * sizeof(double)));
            CUDA_CHECK(cudaMalloc((void**)&d_rowPtr, (n + 1) * sizeof(int64_t)));
            CUDA_CHECK(cudaMalloc((void**)&d_colIdx, nnz_total * sizeof(int64_t)));
            CUDA_CHECK(cudaMalloc((void**)&d_values, nnz_total * sizeof(double)));

            CUDA_CHECK(cudaMemcpyAsync(d_rowPtr, h_rowPtr, (n + 1) * sizeof(int64_t), cudaMemcpyHostToDevice, cudss_stream));
            CUDA_CHECK(cudaMemcpyAsync(d_colIdx, h_colIdx, nnz_total * sizeof(int64_t), cudaMemcpyHostToDevice, cudss_stream));

            free(h_rowPtr);
            free(h_colIdx);

            CUDSS_CHECK(cudssMatrixCreateCsr(
                &cudss_matA,
                n, n, nnz_total,
                d_rowPtr, NULL,
                d_colIdx, d_values,
                CUDA_R_64I, CUDA_R_64I, CUDA_R_64F,
                CUDSS_MTYPE_GENERAL,
                CUDSS_MVIEW_FULL,
                CUDSS_BASE_ZERO
            ));
        }

        /* Create persistent RHS & solution device vectors */
        CUDA_CHECK(cudaMalloc((void**)&d_x, n * sizeof(double)));
        CUDA_CHECK(cudaMalloc((void**)&d_b, n * sizeof(double)));
        CUDA_CHECK(cudaMallocHost((void**)&h_b_pinned, n * sizeof(double)));
        CUDA_CHECK(cudaMallocHost((void**)&h_x_pinned, n * sizeof(double)));

        CUDSS_CHECK(cudssMatrixCreateDn(&cudss_matX, n, 1, n, d_x, CUDA_R_64F, CUDSS_LAYOUT_COL_MAJOR));
        CUDSS_CHECK(cudssMatrixCreateDn(&cudss_matB, n, 1, n, d_b, CUDA_R_64F, CUDSS_LAYOUT_COL_MAJOR));

        /* Execute Phase 1: Symbolic Analysis (Cached for all future iterations) */
        CUDSS_CHECK(cudssExecute(cudss_handle, CUDSS_PHASE_ANALYSIS, cudss_config, cudss_data, cudss_matA, cudss_matX, cudss_matB));

        cached_n = n;
        cached_nzs = nzs_val;
        cached_nnz = nnz_total;
        cached_sym = sym;
        cached_nrhs = 1;
        analysis_done = 1;
    } else {
        nnz_total = cached_nnz;
    }

    /* ---- 4. Ultra-Fast Parallel Direct Value Gathering (Zero CPU Sorting) ---- */
    if (sym == 0) {
        if (sig == 0.0) {
            #pragma omp parallel for schedule(static)
            for (int64_t idx = 0; idx < nnz_total; idx++) {
                int64_t src = csr_src_map[idx];
                if (src <= 0) {
                    h_values_pinned[idx] = ad[-src];
                } else {
                    h_values_pinned[idx] = au[src - 1];
                }
            }
        } else {
            #pragma omp parallel for schedule(static)
            for (int64_t idx = 0; idx < nnz_total; idx++) {
                int64_t src = csr_src_map[idx];
                if (src <= 0) {
                    double diag_sub = adb ? (sig * adb[-src]) : sig;
                    h_values_pinned[idx] = ad[-src] - diag_sub;
                } else {
                    double off_sub = aub ? (sig * aub[src - 1]) : 0.0;
                    h_values_pinned[idx] = au[src - 1] - off_sub;
                }
            }
        }
    } else {
        #pragma omp parallel for schedule(static)
        for (int64_t idx = 0; idx < nnz_total; idx++) {
            int64_t src = csr_src_map[idx];
            if (src <= 0 && src > -n) {
                h_values_pinned[idx] = ad[-src] - sig;
            } else if (src > 0) {
                h_values_pinned[idx] = au[src - 1];
            } else {
                int64_t l_idx = -src - 1 - n;
                h_values_pinned[idx] = (aub && l_idx >= 0) ? aub[l_idx] : au[l_idx];
            }
        }
    }

    /* ---- 5. Fast Asynchronous Transfer & Numerical Factorization ---- */
    CUDA_CHECK(cudaMemcpyAsync(d_values, h_values_pinned, nnz_total * sizeof(double), cudaMemcpyHostToDevice, cudss_stream));

    /* Phase 2: Numerical Factorization on GPU */
    CUDSS_CHECK(cudssExecute(cudss_handle, CUDSS_PHASE_FACTORIZATION, cudss_config, cudss_data, cudss_matA, cudss_matX, cudss_matB));

    static int print_timing = -1;
    if (print_timing == -1) print_timing = (getenv("CUDSS_TIMING") != NULL);
    if (print_timing) {
        CUDA_CHECK(cudaStreamSynchronize(cudss_stream));
        static int f_count = 0;
        printf(" [cuDSS] Factorization #%d complete (N=%lld, NNZ=%lld, Analysis=%s)\n",
               ++f_count, (long long)n, (long long)nnz_total, need_analysis ? "NEW" : "CACHED");
    }
}


/* ============================================================
 * cudss_solve: High-Speed Forward/Backward Substitution
 * ============================================================ */
void cudss_solve(double *b, ITG *neq, ITG *symmetryflag, ITG *inputformat,
                 ITG *nrhs_in) {
    
    int64_t n = (int64_t)(*neq);
    int64_t nrhs = nrhs_in ? (int64_t)(*nrhs_in) : 1;

    if (n <= 0 || !analysis_done) return;

    /* Handle multi-RHS reallocation if nrhs changes */
    if (nrhs != cached_nrhs) {
        if (cudss_matX) { cudssMatrixDestroy(cudss_matX); cudss_matX = NULL; }
        if (cudss_matB) { cudssMatrixDestroy(cudss_matB); cudss_matB = NULL; }
        if (d_x) { cudaFree(d_x); d_x = NULL; }
        if (d_b) { cudaFree(d_b); d_b = NULL; }
        if (h_x_pinned) { cudaFreeHost(h_x_pinned); h_x_pinned = NULL; }
        if (h_b_pinned) { cudaFreeHost(h_b_pinned); h_b_pinned = NULL; }

        CUDA_CHECK(cudaMalloc((void**)&d_x, n * nrhs * sizeof(double)));
        CUDA_CHECK(cudaMalloc((void**)&d_b, n * nrhs * sizeof(double)));
        CUDA_CHECK(cudaMallocHost((void**)&h_x_pinned, n * nrhs * sizeof(double)));
        CUDA_CHECK(cudaMallocHost((void**)&h_b_pinned, n * nrhs * sizeof(double)));

        CUDSS_CHECK(cudssMatrixCreateDn(&cudss_matX, n, nrhs, n, d_x, CUDA_R_64F, CUDSS_LAYOUT_COL_MAJOR));
        CUDSS_CHECK(cudssMatrixCreateDn(&cudss_matB, n, nrhs, n, d_b, CUDA_R_64F, CUDSS_LAYOUT_COL_MAJOR));
        cached_nrhs = nrhs;
    }

    /* Asynchronous Host-to-Device transfer of RHS */
    memcpy(h_b_pinned, b, n * nrhs * sizeof(double));
    CUDA_CHECK(cudaMemcpyAsync(d_b, h_b_pinned, n * nrhs * sizeof(double), cudaMemcpyHostToDevice, cudss_stream));

    /* Phase 3: Solve (Forward/Backward substitution) */
    CUDSS_CHECK(cudssExecute(cudss_handle, CUDSS_PHASE_SOLVE, cudss_config, cudss_data, cudss_matA, cudss_matX, cudss_matB));

    /* Asynchronous Device-to-Host transfer of solution */
    CUDA_CHECK(cudaMemcpyAsync(h_x_pinned, d_x, n * nrhs * sizeof(double), cudaMemcpyDeviceToHost, cudss_stream));
    CUDA_CHECK(cudaStreamSynchronize(cudss_stream));

    /* Copy solution back into in-place array b */
    memcpy(b, h_x_pinned, n * nrhs * sizeof(double));
}


/* ============================================================
 * cudss_cleanup: Explicit destruction of GPU memory & cuDSS context
 * ============================================================ */
void cudss_cleanup(ITG *neq, ITG *symmetryflag) {
    if (initialized) {
        CUDA_CHECK(cudaStreamSynchronize(cudss_stream));
        free_solver_resources();
        if (cudss_config) { cudssConfigDestroy(cudss_config); cudss_config = NULL; }
        if (cudss_handle) { cudssDestroy(cudss_handle); cudss_handle = NULL; }
        if (cudss_stream) { cudaStreamDestroy(cudss_stream); cudss_stream = NULL; }
        initialized = 0;
    }
}


/* ============================================================
 * cudss_main: Factor + Solve (Persistent state preserved)
 * ============================================================ */
void cudss_main(double *ad, double *au, double *adb, double *aub,
                double *sigma, double *b, ITG *icol, ITG *irow,
                ITG *neq, ITG *nzs, ITG *symmetryflag, ITG *inputformat,
                ITG *jq, ITG *nzs3, ITG *nrhs) {
    
    ITG nrhs_val = nrhs ? *nrhs : 1;
    
    /* 1. Factor (uses cached symbolic analysis if topology is unchanged) */
    cudss_factor(ad, au, adb, aub, sigma, b, icol, irow, neq, nzs,
                 symmetryflag, inputformat, jq, nzs3);
    
    /* 2. Solve */
    cudss_solve(b, neq, symmetryflag, inputformat, &nrhs_val);

    /* NOTE: We do NOT call cudss_cleanup() here!
     * State is kept cached for subsequent Newton-Raphson iterations. */
}


/* ============================================================
 * Fortran-callable wrappers
 * ============================================================ */
void cudss_factor_(double *ad, double *au, double *adb, double *aub,
                   double *sigma, double *b, ITG *icol, ITG *irow,
                   ITG *neq, ITG *nzs, ITG *symmetryflag, ITG *inputformat,
                   ITG *jq, ITG *nzs3) {
    cudss_factor(ad, au, adb, aub, sigma, b, icol, irow, neq, nzs,
                 symmetryflag, inputformat, jq, nzs3);
}

void cudss_solve_(double *b, ITG *neq, ITG *symmetryflag, ITG *inputformat,
                  ITG *nrhs) {
    cudss_solve(b, neq, symmetryflag, inputformat, nrhs);
}

void cudss_cleanup_(ITG *neq, ITG *symmetryflag) {
    cudss_cleanup(neq, symmetryflag);
}

void cudss_main_(double *ad, double *au, double *adb, double *aub,
                 double *sigma, double *b, ITG *icol, ITG *irow,
                 ITG *neq, ITG *nzs, ITG *symmetryflag, ITG *inputformat,
                 ITG *jq, ITG *nzs3, ITG *nrhs) {
    cudss_main(ad, au, adb, aub, sigma, b, icol, irow, neq, nzs,
               symmetryflag, inputformat, jq, nzs3, nrhs);
}

#else /* !CUDSS */

#include <stdio.h>
#include <stdlib.h>
typedef long long ITG;

void cudss_factor() { fprintf(stderr, "cuDSS not compiled in\n"); exit(1); }
void cudss_solve()  { fprintf(stderr, "cuDSS not compiled in\n"); exit(1); }
void cudss_cleanup(){ fprintf(stderr, "cuDSS not compiled in\n"); exit(1); }
void cudss_main()   { fprintf(stderr, "cuDSS not compiled in\n"); exit(1); }

#endif /* CUDSS */
