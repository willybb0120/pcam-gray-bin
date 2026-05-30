#!/usr/bin/env python3
"""腳印三長度黃金參考。
讀 640x480 row-major 0/1 影像(每行一像素), 算每隻腳的
foot_len / forefoot_w / heel_w, 輸出 CSV。
演算法與 RTL core 必須位元一致(見 plan「演算法精確定義」)。

Usage: python3 footprint_golden.py <input_dir> <out_csv> [W] [H] [X_MID]
"""
import sys, os, glob, re

def measure(pixels, W, H, X_MID):
    # 每腳每列 min/max x; 哨兵 min=W, max=-1
    INF = W
    rmin = [[INF]*H, [INF]*H]   # [foot][row]
    rmax = [[-1]*H, [-1]*H]
    first = [H, H]
    last  = [-1, -1]
    idx = 0
    for row in range(H):
        for col in range(W):
            p = pixels[idx]; idx += 1
            if p:
                f = 0 if col < X_MID else 1
                if col < rmin[f][row]: rmin[f][row] = col
                if col > rmax[f][row]: rmax[f][row] = col
                if row < first[f]: first[f] = row
                if row > last[f]:  last[f]  = row
    out = []
    for f in range(2):
        if first[f] > last[f]:
            out += [0, 0, 0]; continue
        foot_len = last[f] - first[f] + 1
        mid = first[f] + foot_len // 2
        ff = 0; hl = 0
        for r in range(first[f], last[f]+1):
            if rmin[f][r] <= rmax[f][r]:
                w = rmax[f][r] - rmin[f][r] + 1
                if r < mid: ff = max(ff, w)
                else:       hl = max(hl, w)
        out += [foot_len, ff, hl]
    return out  # [L_len,L_ff,L_hl, R_len,R_ff,R_hl]

def load(path):
    with open(path) as fh:
        return [1 if ln.strip()=='1' else 0 for ln in fh if ln.strip() in ('0','1')]

def main():
    in_dir, out_csv = sys.argv[1], sys.argv[2]
    W = int(sys.argv[3]) if len(sys.argv)>3 else 640
    H = int(sys.argv[4]) if len(sys.argv)>4 else 480
    XM = int(sys.argv[5]) if len(sys.argv)>5 else W//2
    rows = []
    for path in sorted(glob.glob(os.path.join(in_dir, "input_IMG*.txt"))):
        name = re.search(r'(IMG\d+)', os.path.basename(path)).group(1)
        px = load(path)
        assert len(px)==W*H, f"{name}: {len(px)} != {W*H}"
        L_len,L_ff,L_hl,R_len,R_ff,R_hl = measure(px, W, H, XM)
        rows.append((name,L_len,L_ff,L_hl,R_len,R_ff,R_hl))
        print(f"{name}: L=({L_len},{L_ff},{L_hl}) R=({R_len},{R_ff},{R_hl})")
    with open(out_csv,'w') as fh:
        fh.write("Image,L_len,L_ff,L_hl,R_len,R_ff,R_hl\n")
        for r in rows:
            fh.write(",".join(map(str,r))+"\n")
    print(f"\nWrote {out_csv}: {len(rows)} images")

if __name__=="__main__":
    main()
