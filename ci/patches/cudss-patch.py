#!/usr/bin/env python3
"""
cudss-patch.py — Precisely patch CalculiX 2.23 source files for cuDSS support.
Accepts target source directory as sys.argv[1] or SRC_DIR env var.
"""
import sys
import os

if len(sys.argv) > 1:
    SRC_DIR = sys.argv[1]
else:
    SRC_DIR = os.environ.get("SRC_DIR", ".")

if not os.path.isdir(SRC_DIR):
    print(f"Error: Source directory '{SRC_DIR}' does not exist", file=sys.stderr)
    sys.exit(1)

def patch_file(filepath, patches, label):
    with open(filepath, 'r') as f:
        content = f.read()
    applied = 0
    for i, (search, replace) in enumerate(patches):
        if search in content:
            content = content.replace(search, replace, 1)
            applied += 1
            print(f"  Patch {i+1}: OK")
        else:
            print(f"  Patch {i+1}: NOT FOUND")
            print(f"    Looking for: {repr(search[:80])}")
    with open(filepath, 'w') as f:
        f.write(content)
    print(f"  {label}: {applied}/{len(patches)} patches applied")
    return applied

# =============================================================================
# 1. ini_cal.c — add CUDSS before SGI
# =============================================================================
print(f"=== Patching ini_cal.c in {SRC_DIR} ===")
patch_file(os.path.join(SRC_DIR, "ini_cal.c"), [(
    "#if defined(SGI)\n  *isolver=4;\n#elif defined(PASTIX)",
    "#if defined(CUDSS)\n  *isolver=9;\n#elif defined(SGI)\n  *isolver=4;\n#elif defined(PASTIX)"
)], "ini_cal.c")

# =============================================================================
# 2. linstatic.c — add cuDSS after each PASTIX block
# =============================================================================
print("\n=== Patching linstatic.c ===")

pA_search = """      else if(*isolver==8){
#ifdef PASTIX
\tpastix_factor_main(ad,au,adb,aub,&sigma,icol,irow,neq,nzs,
\t\t\t   &symmetryflag,&inputformat,jq,&nzs[2]);
#else
\tprintf(\" *ERROR in linstatic: the PASTIX library is not linked\\n\\n\");
\tFORTRAN(stop,());
#endif
      }"""

pA_replace = pA_search + """
      else if(*isolver==9){
#ifdef CUDSS
\tcudss_factor(ad,au,adb,aub,&sigma,b,icol,irow,neq,nzs,
\t\t     &symmetryflag,&inputformat,jq,&nzs[2]);
#else
\tprintf(\" *ERROR in linstatic: the CUDSS library is not linked\\n\\n\");
\tFORTRAN(stop,());
#endif
      }"""

pB_search = """\telse if(*isolver==8){
#ifdef PASTIX
\t  pastix_solve(b,neq,&symmetryflag,&nrhs);
#endif
\t\t      
\t}"""

pB_replace = pB_search + """
\telse if(*isolver==9){
#ifdef CUDSS
\t  cudss_solve(b,neq,&symmetryflag,&inputformat,&nrhs);
#endif
\t}"""

pC_search = """      else if(*isolver==8){
#ifdef PASTIX
#endif
      }
    }"""

pC_replace = """      else if(*isolver==8){
#ifdef PASTIX
#endif
      }
      else if(*isolver==9){
#ifdef CUDSS
\tcudss_cleanup(&neq[0],&symmetryflag);
#endif
      }
    }"""

pD_search = """    else if(*isolver==8){
#ifdef PASTIX
      pastix_main(ad,au,adb,aub,&sigma,b,icol,irow,neq,nzs,
\t\t  &symmetryflag,&inputformat,jq,&nzs[2],&nrhs);
#else
      printf(\" *ERROR in linstatic: the PASTIX library is not linked\\n\\n\");
      FORTRAN(stop,());
#endif
    }"""

pD_replace = pD_search + """
    else if(*isolver==9){
#ifdef CUDSS
      cudss_main(ad,au,adb,aub,&sigma,b,icol,irow,neq,nzs,
\t\t &symmetryflag,&inputformat,jq,&nzs[2],&nrhs);
#else
      printf(\" *ERROR in linstatic: the CUDSS library is not linked\\n\\n\");
      FORTRAN(stop,());
#endif
    }"""

patch_file(os.path.join(SRC_DIR, "linstatic.c"), 
           [(pA_search, pA_replace), (pB_search, pB_replace), 
            (pC_search, pC_replace), (pD_search, pD_replace)],
           "linstatic.c")

# =============================================================================
# 3. nonlingeo.c — add cuDSS after each PASTIX block
# =============================================================================
print("\n=== Patching nonlingeo.c ===")
npath = os.path.join(SRC_DIR, "nonlingeo.c")
with open(npath) as f:
    lines = f.readlines()

block_lines = [i for i, l in enumerate(lines) if 'isolver==8' in l]

with open(npath) as f:
    content = f.read()

applied = 0
for block_start in block_lines:
    i = block_start
    depth = 0
    block_end = i
    found_endif = False
    
    while i < len(lines):
        line = lines[i].rstrip('\n')
        if '#ifdef' in line or '#if ' in line:
            depth += 1
        if '#endif' in line:
            depth -= 1
            if depth <= 0:
                found_endif = True
        if found_endif and (line.strip().startswith('}') or line.strip() == '}'):
            block_end = i
            break
        i += 1
    
    block_text = ''.join(lines[block_start:block_end+1])
    
    if 'pastix_factor_main' in block_text and 'pastix_solve' in block_text:
        call_type = "factor+solve"
    elif 'pastix_factor_main' in block_text:
        call_type = "factor"
    elif 'pastix_main' in block_text:
        if 'neq[1]' in block_text:
            call_type = "main_dual"
        else:
            call_type = "main"
    elif 'pastix_solve' in block_text:
        call_type = "solve"
    elif 'pastix_cleanup' in block_text:
        call_type = "cleanup"
    else:
        call_type = "empty"
    
    lead = lines[block_start][:len(lines[block_start]) - len(lines[block_start].lstrip())]
    
    if call_type == "factor":
        cudss_block = f"""{lead}else if(*isolver==9){{\n#ifdef CUDSS\n{lead}\tcudss_factor(adb,aub,adb,aub,&sigma,b,icol,irow,&neq[0],&nzs[0],\n{lead}\t\t     &symmetryflag,&inputformat,jq,&nzs[2]);\n#else\n{lead}\tprintf(\" *ERROR in nonlingeo: the CUDSS library is not linked\\n\\n\");\n{lead}\tFORTRAN(stop,());\n#endif\n{lead}}}\n"""
    elif call_type == "main":
        cudss_block = f"""{lead}else if(*isolver==9){{\n#ifdef CUDSS\n{lead}cudss_main(ad,au,adb,aub,&sigma,b,icol,irow,&neq[0],&nzs[0],\n{lead}\t\t &symmetryflag,&inputformat,jq,&nzs[2],&nrhs);\n#else\n{lead}printf(\" *ERROR in nonlingeo: the CUDSS library is not linked\\n\\n\");\n{lead}FORTRAN(stop,());\n#endif\n{lead}}}\n"""
    elif call_type == "main_dual":
        cudss_block = f"""{lead}else if(*isolver==9){{\n#ifdef CUDSS\n{lead}\tif(symmetryflag==0){{\n{lead}\t    cudss_main(ad,au,adb,aub,&sigma,b,icol,irow,&neq[0],&nzs[0],\n{lead}\t\t   &symmetryflag,&inputformat,jq,&nzs[2],&nrhs);\n{lead}\t}}else{{\n{lead}\t    cudss_main(ad,au,adb,aub,&sigma,b,icol,irow,&neq[1],&nzs[1],\n{lead}\t\t   &symmetryflag,&inputformat,jq,&nzs[2],&nrhs);\n{lead}\t}}\n#else\n{lead}\tprintf(\" *ERROR in nonlingeo: the CUDSS library is not linked\\n\\n\");\n{lead}\tFORTRAN(stop,());\n#endif\n{lead}}}\n"""
    elif call_type == "solve":
        cudss_block = f"""{lead}else if(*isolver==9){{\n#ifdef CUDSS\n{lead}\tcudss_solve(b,&neq[0],&symmetryflag,&inputformat,&nrhs);\n#endif\n{lead}}}\n"""
    elif call_type == "cleanup":
        cudss_block = f"""{lead}else if(*isolver==9){{\n#ifdef CUDSS\n{lead}\tcudss_cleanup(&neq[0],&symmetryflag);\n#endif\n{lead}}}\n"""
    elif call_type == "factor+solve":
        cudss_block = f"""{lead}else if(*isolver==9){{\n#ifdef CUDSS\n{lead}\tcudss_factor(adb,aub,adb,aub,&sigma,b,icol,irow,&neq[0],&nzs[0],\n{lead}\t\t     &symmetryflag,&inputformat,jq,&nzs[2]);\n{lead}\tcudss_solve(b,&neq[0],&symmetryflag,&inputformat,&nrhs);\n#else\n{lead}\tprintf(\" *ERROR in nonlingeo: the CUDSS library is not linked\\n\\n\");\n{lead}\tFORTRAN(stop,());\n#endif\n{lead}}}\n"""
    elif call_type == "empty":
        cudss_block = f"""{lead}else if(*isolver==9){{\n#ifdef CUDSS\n{lead}\tcudss_cleanup(&neq[0],&symmetryflag);\n#endif\n{lead}}}\n"""
    else:
        continue
    
    if block_text in content:
        content = content.replace(block_text, block_text + cudss_block, 1)
        applied += 1

with open(npath, 'w') as f:
    f.write(content)

print(f"  nonlingeo.c: {applied} cuDSS blocks inserted")
print("\n=== Verification ===")
for fname in ["ini_cal.c", "linstatic.c", "nonlingeo.c"]:
    fpath = os.path.join(SRC_DIR, fname)
    with open(fpath) as f:
        c = f.read()
    cudss_count = c.count("CUDSS")
    isolver9_count = c.count("isolver==9")
    print(f"  {fname}: {cudss_count} CUDSS refs, {isolver9_count} isolver==9 blocks")
