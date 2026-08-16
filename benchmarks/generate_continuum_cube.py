#!/usr/bin/env python3
"""
generate_continuum_cube.py
Generates parametric 3D hexahedral solid mesh input decks (.inp) for CalculiX benchmark testing.
Supports customizable mesh resolutions (e.g. 20x20x20 to 140x140x140) to evaluate linear solver scaling.
"""

import sys
import os
import argparse

def generate_cube(nx=20, ny=20, nz=20, length=100.0, output_prefix="cube_bench"):
    os.makedirs(output_prefix, exist_ok=True)
    inp_path = os.path.join(output_prefix, f"{output_prefix}.inp")
    
    dx = length / nx
    dy = length / ny
    dz = length / nz

    total_nodes = (nx + 1) * (ny + 1) * (nz + 1)
    total_elements = nx * ny * nz
    total_dofs = total_nodes * 3

    print(f"Generating 3D Solid Mesh: {nx}x{ny}x{nz}")
    print(f"  Nodes:    {total_nodes:,}")
    print(f"  Elements: {total_elements:,} (C3D8)")
    print(f"  DOFs:     {total_dofs:,}")

    def node_id(i, j, k):
        return 1 + i + j * (nx + 1) + k * (nx + 1) * (ny + 1)

    with open(inp_path, "w") as f:
        f.write(f"** CalculiX Parametric 3D Solid Benchmark: {nx}x{ny}x{nz}\n")
        f.write(f"** Total Nodes: {total_nodes} | Total Elements: {total_elements} | DOFs: {total_dofs}\n")
        f.write("*HEADING\n")
        f.write("Parametric 3D Solid Tensile Benchmark\n")
        
        # Nodes
        f.write("*NODE\n")
        for k in range(nz + 1):
            z = k * dz
            for j in range(ny + 1):
                y = j * dy
                for i in range(nx + 1):
                    x = i * dx
                    nid = node_id(i, j, k)
                    f.write(f"{nid}, {x:.4f}, {y:.4f}, {z:.4f}\n")

        # Elements (C3D8)
        f.write("*ELEMENT, TYPE=C3D8, ELSET=EALL\n")
        eid = 1
        for k in range(nz):
            for j in range(ny):
                for i in range(nx):
                    n1 = node_id(i, j, k)
                    n2 = node_id(i + 1, j, k)
                    n3 = node_id(i + 1, j + 1, k)
                    n4 = node_id(i, j + 1, k)
                    n5 = node_id(i, j, k + 1)
                    n6 = node_id(i + 1, j, k + 1)
                    n7 = node_id(i + 1, j + 1, k + 1)
                    n8 = node_id(i, j + 1, k + 1)
                    f.write(f"{eid}, {n1}, {n2}, {n3}, {n4}, {n5}, {n6}, {n7}, {n8}\n")
                    eid += 1

        # Node sets for BC and Loading
        f.write("*NSET, NSET=NFIX\n")
        fix_nodes = [node_id(0, j, k) for k in range(nz + 1) for j in range(ny + 1)]
        for chunk in [fix_nodes[i:i+10] for i in range(0, len(fix_nodes), 10)]:
            f.write(", ".join(map(str, chunk)) + "\n")

        f.write("*NSET, NSET=NLOAD\n")
        load_nodes = [node_id(nx, j, k) for k in range(nz + 1) for j in range(ny + 1)]
        for chunk in [load_nodes[i:i+10] for i in range(0, len(load_nodes), 10)]:
            f.write(", ".join(map(str, chunk)) + "\n")

        # Material properties
        f.write("*MATERIAL, NAME=STEEL\n")
        f.write("*ELASTIC\n")
        f.write("210000.0, 0.3\n")
        f.write("*SOLID SECTION, ELSET=EALL, MATERIAL=STEEL\n")

        # Step 1: Static Loading
        f.write("*STEP\n")
        f.write("*STATIC\n")
        f.write("*BOUNDARY\n")
        f.write("NFIX, 1, 3, 0.0\n")
        f.write("*CLOAD\n")
        f.write("NLOAD, 1, 100.0\n")
        f.write("*NODE FILE\n")
        f.write("U\n")
        f.write("*EL FILE\n")
        f.write("S, E\n")
        f.write("*END STEP\n")

    print(f"Successfully generated: {inp_path}")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Generate parametric CalculiX 3D cube mesh")
    parser.add_argument("--size", type=int, default=20, help="Grid size per dimension (default: 20)")
    parser.add_argument("--out", type=str, default="cube_bench", help="Output directory prefix")
    args = parser.parse_args()
    generate_cube(nx=args.size, ny=args.size, nz=args.size, output_prefix=args.out)
