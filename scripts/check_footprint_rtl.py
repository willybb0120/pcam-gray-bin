#!/usr/bin/env python3
"""跑 N 張圖過 RTL, 與 golden_lengths.csv 比對, 報 PASS/FAIL。
Usage: python3 check_footprint_rtl.py <n_images>
"""
import sys, subprocess, csv, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIMV = os.path.join(ROOT, "sim/sim_fpcore_batch")
CSV  = os.path.join(ROOT, "sim/footprint/golden_lengths.csv")
IMGD = os.path.join(ROOT, "sim/footprint/input_files")

def main():
    n = int(sys.argv[1]) if len(sys.argv)>1 else 10
    golden = {}
    with open(CSV) as fh:
        for r in csv.DictReader(fh):
            golden[r["Image"]] = [int(r[k]) for k in
                ("L_len","L_ff","L_hl","R_len","R_ff","R_hl")]
    names = sorted(golden.keys())[:n]
    npass=0; fails=[]
    for name in names:
        img = os.path.join(IMGD, f"input_{name}.txt")
        out = subprocess.run(["vvp", SIMV, f"+img={img}"],
                             capture_output=True, text=True).stdout
        line = [l for l in out.splitlines() if l.startswith("RESULT,")]
        if not line:
            print(f"{name}: NO RESULT (TIMEOUT?)"); fails.append(name); continue
        got = list(map(int, line[0].split(",")[1:]))
        exp = golden[name]
        ok = got==exp
        npass += ok
        if not ok:
            fails.append(name)
            print(f"{name}: FAIL got={got} exp={exp}")
    print(f"\n{npass}/{len(names)} PASS")
    if fails: print("FAILS:", fails)
    sys.exit(0 if npass==len(names) else 1)

if __name__=="__main__":
    main()
