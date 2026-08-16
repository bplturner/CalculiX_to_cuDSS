#!/usr/bin/env python3
"""
run_benchmarks.py
Runs CalculiX multi-solver performance benchmarks (SPOOLES, PaStiX, Pardiso, cuDSS).
Logs execution wall-clock time, speedup factor, and memory consumption.
"""

import os
import sys
import time
import subprocess
import json
import argparse

def run_solver(binary_path, job_name, cwd, env_vars=None):
    env = os.environ.copy()
    if env_vars:
        env.update(env_vars)
    
    t0 = time.perf_counter()
    res = subprocess.run([binary_path, job_name], cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    t1 = time.perf_counter()
    wall_time = t1 - t0
    
    success = (res.returncode == 0)
    return {
        "success": success,
        "wall_time_s": wall_time,
        "return_code": res.returncode,
        "output_snippet": res.stdout[-500:] if res.stdout else ""
    }

def main():
    parser = argparse.ArgumentParser(description="Run CalculiX solver benchmark suite")
    parser.add_argument("--bin-dir", type=str, default="../binaries/ubuntu-22.04", help="Path to binaries directory")
    parser.add_argument("--threads", type=int, default=8, help="Number of CPU threads for CPU solvers")
    parser.add_argument("--out-json", type=str, default="benchmark_results.json", help="Output JSON results file")
    args = parser.parse_args()

    bin_dir = os.path.abspath(args.bin_dir)
    solvers = {
        "SPOOLES": os.path.join(bin_dir, "ccx_2.23_spooles"),
        "PaStiX": os.path.join(bin_dir, "ccx_2.23_pastix"),
        "Intel Pardiso": os.path.join(bin_dir, "ccx_2.23_pardiso"),
        "NVIDIA cuDSS": os.path.join(bin_dir, "ccx_2.23_cudss"),
    }

    test_model_dir = os.path.abspath("synthetic_stress_conc")
    job_name = "Stress"

    print("=================================================================")
    print(" CalculiX Multi-Solver Benchmark Runner")
    print(f" Target Model: {test_model_dir}/{job_name}.inp")
    print(f" CPU Threads:  {args.threads}")
    print("=================================================================")

    results = {}
    baseline_time = None

    for name, bin_path in solvers.items():
        if not os.path.exists(bin_path):
            print(f"[SKIP] Binary not found for {name}: {bin_path}")
            continue

        print(f"\n[RUNNING] {name}...")
        env = {
            "OMP_NUM_THREADS": str(args.threads),
            "CCX_NPROC_STIFFNESS": str(args.threads),
            "PASTIX_MIXED_PRECISION": "0"
        }
        if name == "NVIDIA cuDSS":
            env["CUDA_VISIBLE_DEVICES"] = "0"

        run_res = run_solver(bin_path, job_name, test_model_dir, env)
        if run_res["success"]:
            wtime = run_res["wall_time_s"]
            if baseline_time is None:
                baseline_time = wtime
            speedup = baseline_time / wtime if wtime > 0 else 1.0
            print(f"  --> {name}: {wtime:.3f} s (Speedup: {speedup:.2f}x)")
            results[name] = {
                "wall_time_s": wtime,
                "speedup": speedup,
                "status": "PASSED"
            }
        else:
            print(f"  --> {name}: FAILED (Return code: {run_res['return_code']})")
            results[name] = {"status": "FAILED", "log": run_res["output_snippet"]}

    with open(args.out_json, "w") as f:
        json.dump(results, f, indent=2)
    print(f"\n[DONE] Saved benchmark results to: {args.out_json}")

if __name__ == "__main__":
    main()
