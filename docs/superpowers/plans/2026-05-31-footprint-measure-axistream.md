# 腳印三長度量測 IP (AXI-Stream) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 從頭開發 `AXI_FootprintMeasure` AXI-Stream IP，單遍串流量測每隻腳的足長/前腳掌最寬/腳跟最寬（共 6 值），給 ANN 當輸入。

**Architecture:** 純 AXI-Stream，接在 `AXI_RGBToGray` 之後，像素原樣透傳（不破壞 HDMI）。內部二值化 → 階段A 串流中記錄每列左右腳邊緣（存 BRAM）→ 階段B frame 結束後掃描求三長度 → AXI-Lite 讀出。不碰 DDR、不當 AXI master（避開舊版合成爆炸）。

**Tech Stack:** Verilog-2001、iverilog 12.0（門1模擬）、Python 3.12（黃金參考）、Vivado 2025.2（上板）。

**對應 Spec：** `docs/superpowers/specs/2026-05-31-footprint-measure-axistream-design.md`

**Branch：** `feat/footprint-ip-redesign`（已建立，基於乾淨版 0bfb240）

---

## 關鍵事實（已查證）

- **參考資料**：`~/workspace/projects/footprint/input_files/input_IMG0001~0098.txt`，640×480，每行一個 0/1 像素，**row-major**（第 1 行=(x=0,y=0)，列內逐 x 遞增）。已驗證：第一個 1 在第 43703 行 = row 68，對上黃金 `Left_Toe y=68`。
- **黃金座標**：`~/workspace/projects/footprint/output_files/output_IMG00NN.txt`，12 點/張。
- **左右腳分界**：固定中線 x=320（640 寬），已抽 5 張驗證 Left x<320 / Right x≥320 全符合。
- **工具**：iverilog 12.0、python3 3.12 已就緒。

---

## File Structure

| 檔案 | 動作 | 責任 |
|------|------|------|
| `sim/footprint/input_files/` | Create | 複製參考 640×480 腳印圖（驗證輸入） |
| `sim/footprint/golden/` | Create | 複製參考 12 點黃金座標 |
| `scripts/footprint_golden.py` | Create | Python 黃金參考：算 6 個三長度 → CSV |
| `sim/footprint/golden_lengths.csv` | Generate | Python 算出的每張圖 6 長度（RTL 比對基準） |
| `src/footprint_measure_core.v` | Create | 核心演算法（串流記錄邊緣 + 掃描求三長度），與 AXI 無關，易測 |
| `sim/tb_footprint_measure_core.v` | Create | core 的 iverilog testbench（餵真實圖、比對 CSV） |
| `src/AXI_FootprintMeasure.v` | Create | AXI-Stream + AXI-Lite 外殼，包住 core，像素透傳 |
| `sim/tb_AXI_FootprintMeasure.v` | Create | 外殼 testbench（驗證透傳 + AXI-Lite 讀結果） |

> **分層理由**：core 不含 AXI 協定，純資料進出，最易寫 testbench 與除錯（參考專案 footprint-mark 也是這樣分）；AXI 外殼只負責協定轉換與透傳。

---

## 演算法精確定義（core 與 Python 必須完全一致）

輸入：逐像素 `pixel`(0/1)、`valid`、`sof`(frame起始)、座標由內部計數。

**階段 A（串流中，每個 valid 像素）：**
```
若 sof: 重置所有狀態, col=0, row=0
foot = (col < X_MID) ? LEFT : RIGHT
若 pixel==1:
    if col < row_min_x[foot][row]: row_min_x[foot][row] = col
    if col > row_max_x[foot][row]: row_max_x[foot][row] = col
    if row < first_row[foot]: first_row[foot] = row
    if row > last_row[foot]:  last_row[foot]  = row
col++; 若 col==W: col=0, row++
```
- `row_min_x` 初始化為 W（哨兵：比任何 col 大）、`row_max_x` 初始化為 0
- `first_row` 初始化為 H（哨兵）、`last_row` 初始化為 0
- 某列無前景 ⇔ `row_min_x[row] > row_max_x[row]`（min 仍是 W、max 仍是 0）

**階段 B（frame 結束後，對每隻腳獨立）：**
```
若 first_row > last_row: 該腳無前景 → 三長度全 0
否則:
    foot_len = last_row - first_row + 1
    mid_row  = first_row + foot_len/2        // 整數除法
    forefoot_w = 0; heel_w = 0
    for r in [first_row, last_row]:
        若該列有前景 (row_min_x[r] <= row_max_x[r]):
            w = row_max_x[r] - row_min_x[r] + 1
            if r < mid_row:  forefoot_w = max(forefoot_w, w)   // 趾側(上半)
            else:            heel_w     = max(heel_w, w)        // 跟側(下半)
```

> **mid_row 邊界**：`r < mid_row` 歸前腳掌，`r >= mid_row` 歸腳跟。Python 與 RTL 都用此界，確保位元一致。

---

## Task 1：建立驗證資料 + Python 黃金參考

**Files:**
- Create: `sim/footprint/input_files/`（複製）
- Create: `sim/footprint/golden/`（複製）
- Create: `scripts/footprint_golden.py`
- Generate: `sim/footprint/golden_lengths.csv`

- [ ] **Step 1.1：複製參考資料到本專案**

Run:
```bash
cd /mnt/c/workspace-win/pcam-gray-bin
mkdir -p sim/footprint/input_files sim/footprint/golden
cp ~/workspace/projects/footprint/input_files/input_IMG00*.txt sim/footprint/input_files/
cp ~/workspace/projects/footprint/output_files/output_IMG00*.txt sim/footprint/golden/
ls sim/footprint/input_files/ | wc -l   # 期望 98
ls sim/footprint/golden/ | wc -l        # 期望 98
```
Expected: 兩個都印 98

- [ ] **Step 1.2：寫 Python 黃金參考 scripts/footprint_golden.py**

```python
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
```

- [ ] **Step 1.3：執行產生 golden_lengths.csv**

Run:
```bash
cd /mnt/c/workspace-win/pcam-gray-bin
python3 scripts/footprint_golden.py sim/footprint/input_files sim/footprint/golden_lengths.csv 640 480 320
head -3 sim/footprint/golden_lengths.csv
```
Expected: 印出 98 張結果，CSV 有表頭 + 98 行，數值合理（如 L_len 約 300+、寬約 100+）

- [ ] **Step 1.4：合理性交叉檢查（對 IMG0001 用黃金座標換算比對）**

IMG0001 黃金座標：Left_Toe y=68, Left_Heel y=374 → 換算 foot_len≈374-68+1=307。
Run:
```bash
grep "^IMG0001," sim/footprint/golden_lengths.csv
```
Expected: L_len 與 307 接近（極值法 vs 解剖點，差幾 px 屬正常，差太多要查演算法）

- [ ] **Step 1.5：Commit**

```bash
cd /mnt/c/workspace-win/pcam-gray-bin
git add scripts/footprint_golden.py sim/footprint/input_files/ sim/footprint/golden/ sim/footprint/golden_lengths.csv
git commit -m "sim: add footprint test images + Python golden reference (3 lengths)"
```

---

## Task 2：core RTL 骨架 + 介面（語法可編譯）

**Files:**
- Create: `src/footprint_measure_core.v`

- [ ] **Step 2.1：寫 core 模組介面與宣告（tied-off，可編譯）**

```verilog
`timescale 1ns / 1ps
// 腳印三長度量測核心(無 AXI)。逐像素串流進, frame 結束後輸出 6 長度。
module footprint_measure_core #(
    parameter IMG_WIDTH  = 640,
    parameter IMG_HEIGHT = 480,
    parameter X_MID      = 320
)(
    input  wire        clk,
    input  wire        rst_n,
    // 串流輸入
    input  wire        i_pixel,    // 0/1 前景(腳印=1)
    input  wire        i_valid,
    input  wire        i_sof,      // frame 第一像素該拍拉高
    input  wire        i_eof,      // frame 最後像素該拍拉高(末列末像素)
    // 輸出(o_done 拉高後有效, 持續保持)
    output reg         o_done,
    output reg [15:0]  o_left_len,
    output reg [15:0]  o_left_ff,
    output reg [15:0]  o_left_hl,
    output reg [15:0]  o_right_len,
    output reg [15:0]  o_right_ff,
    output reg [15:0]  o_right_hl
);
    // 座標寬度: 1280 需 11 bit
    localparam CW = 11;
    localparam RW = 11;

    // 邊緣記憶: [foot][row]. foot 0=左 1=右
    reg [CW-1:0] row_min_x [0:1][0:IMG_HEIGHT-1];
    reg [CW-1:0] row_max_x [0:1][0:IMG_HEIGHT-1];
    reg [RW-1:0] first_row [0:1];
    reg [RW-1:0] last_row  [0:1];

    reg [CW-1:0] col;
    reg [RW-1:0] row;

    // 後續 Task 填入邏輯
    integer i, j;
    always @(posedge clk) begin
        if (!rst_n) begin
            o_done <= 1'b0;
            o_left_len<=0; o_left_ff<=0; o_left_hl<=0;
            o_right_len<=0; o_right_ff<=0; o_right_hl<=0;
        end
    end
endmodule
```

- [ ] **Step 2.2：語法檢查**

Run:
```bash
cd /mnt/c/workspace-win/pcam-gray-bin
iverilog -g2012 -o /tmp/core_syntax.out src/footprint_measure_core.v 2>&1
echo "EXIT=$?"
```
Expected: EXIT=0（可能有 unused 警告，無 error 即可）

- [ ] **Step 2.3：Commit**

```bash
git add src/footprint_measure_core.v
git commit -m "feat: footprint_measure_core skeleton (interface + declarations)"
```

---

## Task 3：core 階段A — 串流記錄每列邊緣（FSM）

**Files:**
- Modify: `src/footprint_measure_core.v`

- [ ] **Step 3.1：加入 FSM 狀態與階段A邏輯**

把 Step 2.1 的 `always` 區塊替換成完整 FSM。狀態：`S_CLEAR`(清陣列) → `S_RECV`(收像素記邊緣) → `S_SCAN`(掃描求長度) → `S_DONE`。

在模組內 `localparam CW...` 之後、`always` 之前加入：
```verilog
    localparam S_CLEAR = 3'd0, S_RECV = 3'd1, S_SCAN = 3'd2, S_DONE = 3'd3;
    reg [2:0]  state;
    reg [RW-1:0] clr_idx;   // 清除用索引
    reg [RW-1:0] scan_idx;  // 掃描用索引
    // 掃描階段暫存(每腳)
    reg [RW-1:0] s_first, s_last, s_mid;
    reg [15:0]   s_ff, s_hl, s_len;
    reg          s_foot;    // 0=左 1=右, 掃描哪隻腳
    localparam INF_X = {CW{1'b1}};  // 哨兵: 全1 = 最大
```

替換 `always`：
```verilog
    always @(posedge clk) begin
        if (!rst_n) begin
            state   <= S_CLEAR;
            clr_idx <= 0;
            col <= 0; row <= 0;
            o_done <= 1'b0;
            o_left_len<=0; o_left_ff<=0; o_left_hl<=0;
            o_right_len<=0; o_right_ff<=0; o_right_hl<=0;
            first_row[0]<=IMG_HEIGHT; first_row[1]<=IMG_HEIGHT;
            last_row[0]<=0; last_row[1]<=0;
        end else begin
            case (state)
            // 逐拍清空 row_min_x/max_x(兩腳同一拍清)
            S_CLEAR: begin
                row_min_x[0][clr_idx] <= INF_X; row_max_x[0][clr_idx] <= 0;
                row_min_x[1][clr_idx] <= INF_X; row_max_x[1][clr_idx] <= 0;
                if (clr_idx == IMG_HEIGHT-1) begin
                    clr_idx <= 0; state <= S_RECV;
                    col <= 0; row <= 0;
                    first_row[0]<=IMG_HEIGHT; first_row[1]<=IMG_HEIGHT;
                    last_row[0]<=0; last_row[1]<=0;
                    o_done <= 1'b0;
                end else clr_idx <= clr_idx + 1;
            end
            // 收像素, 記每列邊緣
            S_RECV: begin
                if (i_valid) begin
                    if (i_pixel) begin
                        if (col < X_MID) begin // 左腳
                            if (col < row_min_x[0][row]) row_min_x[0][row] <= col;
                            if (col > row_max_x[0][row]) row_max_x[0][row] <= col;
                            if (row < first_row[0]) first_row[0] <= row;
                            if (row > last_row[0])  last_row[0]  <= row;
                        end else begin          // 右腳
                            if (col < row_min_x[1][row]) row_min_x[1][row] <= col;
                            if (col > row_max_x[1][row]) row_max_x[1][row] <= col;
                            if (row < first_row[1]) first_row[1] <= row;
                            if (row > last_row[1])  last_row[1]  <= row;
                        end
                    end
                    // 推進座標
                    if (col == IMG_WIDTH-1) begin
                        col <= 0; row <= row + 1;
                    end else col <= col + 1;
                    // frame 結束 → 進掃描(先掃左腳)
                    if (i_eof) begin
                        state <= S_SCAN; scan_idx <= 0; s_foot <= 1'b0;
                        s_ff <= 0; s_hl <= 0;
                    end
                end
            end
            default: ; // S_SCAN/S_DONE 在 Task 4
            endcase
        end
    end
```

- [ ] **Step 3.2：語法檢查**

Run:
```bash
iverilog -g2012 -o /tmp/core_syntax.out src/footprint_measure_core.v 2>&1
echo "EXIT=$?"
```
Expected: EXIT=0（無 error）

- [ ] **Step 3.3：Commit**

```bash
git add src/footprint_measure_core.v
git commit -m "feat(core): stage A - per-row edge recording FSM"
```

---

## Task 4：core 階段B — 掃描求三長度

**Files:**
- Modify: `src/footprint_measure_core.v`

- [ ] **Step 4.1：把 `default: ;` 替換為 S_SCAN / S_DONE 邏輯**

S_SCAN 每拍處理一列：先決定該腳 first/last/mid（在 scan_idx==0 那拍鎖定），逐列累加 max 寬，掃完一腳換另一腳，兩腳掃完寫輸出。

把 Step 3.1 always 的 `default: ;` 那行替換成：
```verilog
            S_SCAN: begin
                // 進入新腳第一拍: 計算 first/last/mid/len
                if (scan_idx == 0) begin
                    if (first_row[s_foot] > last_row[s_foot]) begin
                        // 無前景: 長度全0, 直接結束此腳
                        s_len <= 0; s_ff <= 0; s_hl <= 0;
                        s_first <= 1; s_last <= 0; s_mid <= 0; // 使迴圈立即結束
                    end else begin
                        s_first <= first_row[s_foot];
                        s_last  <= last_row[s_foot];
                        s_len   <= last_row[s_foot] - first_row[s_foot] + 1;
                        s_mid   <= first_row[s_foot] +
                                   ((last_row[s_foot]-first_row[s_foot]+1) >> 1);
                        s_ff <= 0; s_hl <= 0;
                    end
                    scan_idx <= (first_row[s_foot] > last_row[s_foot]) ?
                                IMG_HEIGHT[RW-1:0] : first_row[s_foot];
                end else begin
                    // 處理 scan_idx 這一列
                    if (row_min_x[s_foot][scan_idx] <= row_max_x[s_foot][scan_idx]) begin
                        // 該列有前景, 算寬
                        if (scan_idx < s_mid) begin
                            if ((row_max_x[s_foot][scan_idx]-row_min_x[s_foot][scan_idx]+1) > s_ff)
                                s_ff <= row_max_x[s_foot][scan_idx]-row_min_x[s_foot][scan_idx]+1;
                        end else begin
                            if ((row_max_x[s_foot][scan_idx]-row_min_x[s_foot][scan_idx]+1) > s_hl)
                                s_hl <= row_max_x[s_foot][scan_idx]-row_min_x[s_foot][scan_idx]+1;
                        end
                    end
                    // 掃到 last → 此腳完成
                    if (scan_idx >= s_last) begin
                        if (s_foot == 1'b0) begin
                            // 左腳結果鎖定, 換右腳
                            o_left_len <= s_len; o_left_ff <= s_ff; o_left_hl <= s_hl;
                            s_foot <= 1'b1; scan_idx <= 0;
                        end else begin
                            o_right_len <= s_len; o_right_ff <= s_ff; o_right_hl <= s_hl;
                            state <= S_DONE;
                        end
                    end else scan_idx <= scan_idx + 1;
                end
            end
            S_DONE: begin
                o_done <= 1'b1;
                // 保持, 直到 rst 或下個 sof(由外殼控制 rst)
            end
```

> **注意 scan_idx==0 哨兵問題**：scan_idx 從 0 進入，但第 0 列可能就是前景列。為避免漏掉，scan_idx==0 那拍只做初始化、不處理列；下一拍從 `s_first` 開始（Step 中已用 `scan_idx <= first_row` 跳過）。若 first_row==0，需確保第 0 列也被掃到 — 見 Step 4.2 測試驗證；若漏掉，改用獨立 `loaded` flag 而非 scan_idx==0 判斷。

- [ ] **Step 4.2：語法檢查**

Run:
```bash
iverilog -g2012 -o /tmp/core_syntax.out src/footprint_measure_core.v 2>&1
echo "EXIT=$?"
```
Expected: EXIT=0

- [ ] **Step 4.3：Commit**

```bash
git add src/footprint_measure_core.v
git commit -m "feat(core): stage B - scan for 3 lengths per foot"
```

---

## Task 5：core testbench — 單張圖驗證

**Files:**
- Create: `sim/tb_footprint_measure_core.v`

- [ ] **Step 5.1：寫 testbench（餵 IMG0001，印出 6 長度）**

```verilog
`timescale 1ns / 1ps
module tb_footprint_measure_core;
    localparam W=640, H=480;
    reg clk=0, rst_n=0;
    reg i_pixel, i_valid, i_sof, i_eof;
    wire o_done;
    wire [15:0] o_left_len,o_left_ff,o_left_hl,o_right_len,o_right_ff,o_right_hl;

    footprint_measure_core #(.IMG_WIDTH(W),.IMG_HEIGHT(H),.X_MID(320)) dut (
        .clk(clk),.rst_n(rst_n),
        .i_pixel(i_pixel),.i_valid(i_valid),.i_sof(i_sof),.i_eof(i_eof),
        .o_done(o_done),
        .o_left_len(o_left_len),.o_left_ff(o_left_ff),.o_left_hl(o_left_hl),
        .o_right_len(o_right_len),.o_right_ff(o_right_ff),.o_right_hl(o_right_hl)
    );

    always #5 clk = ~clk;

    reg [0:0] img [0:W*H-1];
    integer idx;
    initial begin
        $readmemb("sim/footprint/input_files/input_IMG0001.txt", img);
        // reset
        i_pixel=0; i_valid=0; i_sof=0; i_eof=0;
        @(posedge clk); rst_n=0; @(posedge clk); rst_n=1;
        // 等 S_CLEAR 完成(H 拍)
        repeat (H+2) @(posedge clk);
        // 串流送像素
        for (idx=0; idx<W*H; idx=idx+1) begin
            @(posedge clk);
            i_valid <= 1;
            i_pixel <= img[idx];
            i_sof   <= (idx==0);
            i_eof   <= (idx==W*H-1);
        end
        @(posedge clk); i_valid<=0; i_sof<=0; i_eof<=0;
        // 等掃描完成
        wait (o_done==1);
        @(posedge clk);
        $display("IMG0001 RTL: L=(%0d,%0d,%0d) R=(%0d,%0d,%0d)",
                 o_left_len,o_left_ff,o_left_hl,o_right_len,o_right_ff,o_right_hl);
        $finish;
    end

    initial begin #20000000 $display("TIMEOUT"); $finish; end
endmodule
```

- [ ] **Step 5.2：編譯並執行**

Run:
```bash
cd /mnt/c/workspace-win/pcam-gray-bin
iverilog -g2012 -o sim/sim_fpcore sim/tb_footprint_measure_core.v src/footprint_measure_core.v 2>&1
vvp sim/sim_fpcore 2>&1 | grep -v "warning"
```
Expected: 印出一行 `IMG0001 RTL: L=(...) R=(...)`，無 TIMEOUT

- [ ] **Step 5.3：與 Python 黃金比對 IMG0001**

Run:
```bash
echo "Python golden:"; grep "^IMG0001," sim/footprint/golden_lengths.csv
echo "RTL above ↑ 應完全一致(順序 L_len,L_ff,L_hl,R_len,R_ff,R_hl)"
```
Expected: RTL 的 6 數值 = CSV 的 6 數值（L_len,L_ff,L_hl,R_len,R_ff,R_hl）。
若不一致 → 用 Step 4.1 註記的 scan_idx==0 哨兵問題除錯（最可能漏掃 first_row 那列或邊界差1）。

- [ ] **Step 5.4：Commit**

```bash
git add sim/tb_footprint_measure_core.v
git commit -m "sim(core): single-image testbench, IMG0001 matches Python golden"
```

---

## Task 6：core 批次驗證 — 多張圖全 PASS（門 1）

**Files:**
- Create: `sim/tb_footprint_measure_core_batch.v`
- Create: `scripts/check_footprint_rtl.py`

- [ ] **Step 6.1：寫批次 testbench（用 plusarg 指定圖檔，印 CSV 格式）**

```verilog
`timescale 1ns / 1ps
module tb_footprint_measure_core_batch;
    localparam W=640, H=480;
    reg clk=0, rst_n=0;
    reg i_pixel, i_valid, i_sof, i_eof;
    wire o_done;
    wire [15:0] o_left_len,o_left_ff,o_left_hl,o_right_len,o_right_ff,o_right_hl;
    footprint_measure_core #(.IMG_WIDTH(W),.IMG_HEIGHT(H),.X_MID(320)) dut (
        .clk(clk),.rst_n(rst_n),
        .i_pixel(i_pixel),.i_valid(i_valid),.i_sof(i_sof),.i_eof(i_eof),
        .o_done(o_done),
        .o_left_len(o_left_len),.o_left_ff(o_left_ff),.o_left_hl(o_left_hl),
        .o_right_len(o_right_len),.o_right_ff(o_right_ff),.o_right_hl(o_right_hl)
    );
    always #5 clk=~clk;
    reg [0:0] img [0:W*H-1];
    reg [1023:0] fname;
    integer idx;
    initial begin
        if (!$value$plusargs("img=%s", fname)) begin
            $display("ERROR: need +img="); $finish;
        end
        $readmemb(fname, img);
        i_pixel=0;i_valid=0;i_sof=0;i_eof=0;
        @(posedge clk); rst_n=0; @(posedge clk); rst_n=1;
        repeat (H+2) @(posedge clk);
        for (idx=0; idx<W*H; idx=idx+1) begin
            @(posedge clk);
            i_valid<=1; i_pixel<=img[idx];
            i_sof<=(idx==0); i_eof<=(idx==W*H-1);
        end
        @(posedge clk); i_valid<=0; i_sof<=0; i_eof<=0;
        wait (o_done==1); @(posedge clk);
        // 印純數值供 python 解析
        $display("RESULT,%0d,%0d,%0d,%0d,%0d,%0d",
                 o_left_len,o_left_ff,o_left_hl,o_right_len,o_right_ff,o_right_hl);
        $finish;
    end
    initial begin #20000000 $display("TIMEOUT"); $finish; end
endmodule
```

- [ ] **Step 6.2：寫比對腳本 scripts/check_footprint_rtl.py**

```python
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
    npass=0
    for name in names:
        img = os.path.join(IMGD, f"input_{name}.txt")
        out = subprocess.run(["vvp", SIMV, f"+img={img}"],
                             capture_output=True, text=True).stdout
        line = [l for l in out.splitlines() if l.startswith("RESULT,")]
        if not line:
            print(f"{name}: NO RESULT (TIMEOUT?)"); continue
        got = list(map(int, line[0].split(",")[1:]))
        exp = golden[name]
        ok = got==exp
        npass += ok
        print(f"{name}: {'PASS' if ok else 'FAIL'} got={got} exp={exp}")
    print(f"\n{npass}/{len(names)} PASS")
    sys.exit(0 if npass==len(names) else 1)

if __name__=="__main__":
    main()
```

- [ ] **Step 6.3：編譯批次 sim**

Run:
```bash
cd /mnt/c/workspace-win/pcam-gray-bin
iverilog -g2012 -o sim/sim_fpcore_batch sim/tb_footprint_measure_core_batch.v src/footprint_measure_core.v 2>&1
echo "EXIT=$?"
```
Expected: EXIT=0

- [ ] **Step 6.4：跑 10 張驗證**

Run:
```bash
python3 scripts/check_footprint_rtl.py 10
```
Expected: `10/10 PASS`。若有 FAIL，看 got vs exp 差異除錯 core。

- [ ] **Step 6.5：跑全 98 張（門 1 完整驗證）**

Run:
```bash
python3 scripts/check_footprint_rtl.py 98
```
Expected: `98/98 PASS`（或接受少數因資料異常的 FAIL，需逐一確認原因）

- [ ] **Step 6.6：Commit**

```bash
git add sim/tb_footprint_measure_core_batch.v scripts/check_footprint_rtl.py
git commit -m "sim(core): batch verify 98 real footprint images vs golden (gate 1)"
```

---

## Task 7：AXI-Stream + AXI-Lite 外殼

**Files:**
- Create: `src/AXI_FootprintMeasure.v`

- [ ] **Step 7.1：寫外殼（像素透傳 + 從 video stream 抽 sof/eof 餵 core + AXI-Lite 讀結果）**

```verilog
`timescale 1ns / 1ps
// AXI-Stream 外殼: 像素原樣透傳, 旁路餵給 core; AXI-Lite 讀 6 長度+done。
module AXI_FootprintMeasure #(
    parameter IMG_WIDTH  = 640,
    parameter IMG_HEIGHT = 480,
    parameter X_MID      = 320,
    parameter [7:0] THRESHOLD = 8'd128
)(
    input  wire        StreamClk,
    input  wire        sStreamReset_n,
    // Slave AXI-S(來自 RGBToGray, tdata={Y,Y,Y})
    output wire        s_axis_video_tready,
    input  wire [23:0] s_axis_video_tdata,
    input  wire        s_axis_video_tvalid,
    input  wire        s_axis_video_tuser,   // SOF
    input  wire        s_axis_video_tlast,   // EOL
    // Master AXI-S(透傳給下游)
    input  wire        m_axis_video_tready,
    output reg  [23:0] m_axis_video_tdata,
    output reg         m_axis_video_tvalid,
    output reg         m_axis_video_tuser,
    output reg         m_axis_video_tlast,
    // AXI-Lite
    input  wire        AxiLiteClk,
    input  wire        aAxiLiteReset_n,
    input  wire [4:0]  s_axi_araddr,
    input  wire        s_axi_arvalid,
    output wire        s_axi_arready,
    output reg  [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready
);
    // 透傳(仿 RGBToGray)
    assign s_axis_video_tready = m_axis_video_tready;
    always @(posedge StreamClk) begin
        if (!sStreamReset_n) begin
            m_axis_video_tdata<=0; m_axis_video_tvalid<=0;
            m_axis_video_tuser<=0; m_axis_video_tlast<=0;
        end else if (m_axis_video_tready) begin
            m_axis_video_tdata  <= s_axis_video_tdata;
            m_axis_video_tvalid <= s_axis_video_tvalid;
            m_axis_video_tuser  <= s_axis_video_tuser;
            m_axis_video_tlast  <= s_axis_video_tlast;
        end
    end

    // 內部二值化 + 像素接收條件
    wire pix_accept = s_axis_video_tvalid && s_axis_video_tready;
    wire [7:0] Y = s_axis_video_tdata[7:0];
    wire fg = (Y >= THRESHOLD);

    // 由 tuser/tlast + 計數產生 core 的 sof/eof
    // sof = tuser 拉高的像素; eof = 最後一列(row==H-1)的最後像素(tlast)
    reg [10:0] row_cnt;
    always @(posedge StreamClk) begin
        if (!sStreamReset_n) row_cnt <= 0;
        else if (pix_accept) begin
            if (s_axis_video_tuser) row_cnt <= 0;
            else if (s_axis_video_tlast) row_cnt <= row_cnt + 1;
        end
    end
    wire core_sof = pix_accept && s_axis_video_tuser;
    wire core_eof = pix_accept && s_axis_video_tlast && (row_cnt == IMG_HEIGHT-1);

    // core 實例(sof 當 reset 用: 每 frame 重新開始)
    wire core_rst_n = sStreamReset_n;
    wire        c_done;
    wire [15:0] c_ll,c_lf,c_lh,c_rl,c_rf,c_rh;
    footprint_measure_core #(.IMG_WIDTH(IMG_WIDTH),.IMG_HEIGHT(IMG_HEIGHT),.X_MID(X_MID)) u_core (
        .clk(StreamClk), .rst_n(core_rst_n),
        .i_pixel(fg), .i_valid(pix_accept),
        .i_sof(core_sof), .i_eof(core_eof),
        .o_done(c_done),
        .o_left_len(c_ll),.o_left_ff(c_lf),.o_left_hl(c_lh),
        .o_right_len(c_rl),.o_right_ff(c_rf),.o_right_hl(c_rh)
    );

    // 結果跨時脈(StreamClk → AxiLiteClk): done 上緣鎖存, 簡單雙拍同步
    reg done_meta, done_sync;
    reg [15:0] r_ll,r_lf,r_lh,r_rl,r_rf,r_rh;
    always @(posedge StreamClk) begin
        if (c_done) begin
            r_ll<=c_ll; r_lf<=c_lf; r_lh<=c_lh;
            r_rl<=c_rl; r_rf<=c_rf; r_rh<=c_rh;
        end
    end
    always @(posedge AxiLiteClk) begin
        done_meta <= c_done; done_sync <= done_meta;
    end

    // AXI-Lite 讀(只讀)
    assign s_axi_arready = !s_axi_rvalid;
    assign s_axi_rresp   = 2'b00;
    always @(posedge AxiLiteClk) begin
        if (!aAxiLiteReset_n) begin
            s_axi_rdata<=0; s_axi_rvalid<=0;
        end else begin
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid<=0;
            if (s_axi_arvalid && s_axi_arready) begin
                case (s_axi_araddr[4:2])
                    3'd0: s_axi_rdata <= {31'd0, done_sync};
                    3'd1: s_axi_rdata <= {16'd0, r_ll};
                    3'd2: s_axi_rdata <= {16'd0, r_lf};
                    3'd3: s_axi_rdata <= {16'd0, r_lh};
                    3'd4: s_axi_rdata <= {16'd0, r_rl};
                    3'd5: s_axi_rdata <= {16'd0, r_rf};
                    3'd6: s_axi_rdata <= {16'd0, r_rh};
                    default: s_axi_rdata <= 32'd0;
                endcase
                s_axi_rvalid <= 1;
            end
        end
    end
endmodule
```

> **注意**：core 內部用 `i_sof` 嗎？目前 core 靠 rst_n 清陣列、靠 i_eof 觸發掃描，沒用 i_sof。外殼仍接 core_sof 但 core 可忽略；若要支援連續多 frame（不靠 reset），需在 core 加「i_sof → 回 S_CLEAR」邏輯。本版單張驗證以 reset 起始即可，多 frame 連續處理列為 Task 9 待辦。

- [ ] **Step 7.2：語法檢查**

Run:
```bash
iverilog -g2012 -o /tmp/wrap_syntax.out src/AXI_FootprintMeasure.v src/footprint_measure_core.v 2>&1
echo "EXIT=$?"
```
Expected: EXIT=0

- [ ] **Step 7.3：Commit**

```bash
git add src/AXI_FootprintMeasure.v
git commit -m "feat: AXI_FootprintMeasure wrapper (passthrough + AXI-Lite readout)"
```

---

## Task 8：外殼 testbench — 透傳 + AXI-Lite 讀值

**Files:**
- Create: `sim/tb_AXI_FootprintMeasure.v`

- [ ] **Step 8.1：寫 testbench（餵 IMG0001 經 AXI-S，驗透傳 + 讀 AXI-Lite 6 值）**

```verilog
`timescale 1ns / 1ps
module tb_AXI_FootprintMeasure;
    localparam W=640, H=480;
    reg clk=0, rst_n=0;
    // AXI-S slave 驅動
    reg [23:0] s_tdata; reg s_tvalid, s_tuser, s_tlast;
    wire s_tready;
    // AXI-S master 接收
    wire [23:0] m_tdata; wire m_tvalid, m_tuser, m_tlast;
    reg  m_tready;
    // AXI-Lite
    reg [4:0] araddr; reg arvalid; wire arready;
    wire [31:0] rdata; wire [1:0] rresp; wire rvalid; reg rready;

    AXI_FootprintMeasure #(.IMG_WIDTH(W),.IMG_HEIGHT(H),.X_MID(320),.THRESHOLD(8'd128)) dut (
        .StreamClk(clk), .sStreamReset_n(rst_n),
        .s_axis_video_tready(s_tready), .s_axis_video_tdata(s_tdata),
        .s_axis_video_tvalid(s_tvalid), .s_axis_video_tuser(s_tuser), .s_axis_video_tlast(s_tlast),
        .m_axis_video_tready(m_tready), .m_axis_video_tdata(m_tdata),
        .m_axis_video_tvalid(m_tvalid), .m_axis_video_tuser(m_tuser), .m_axis_video_tlast(m_tlast),
        .AxiLiteClk(clk), .aAxiLiteReset_n(rst_n),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );
    always #5 clk=~clk;

    reg [0:0] img [0:W*H-1];
    integer idx;
    reg [15:0] vals [0:5];

    task axi_read(input [4:0] addr, output [31:0] data);
        begin
            @(posedge clk); araddr<=addr; arvalid<=1; rready<=1;
            wait (rvalid==1); data=rdata;
            @(posedge clk); arvalid<=0; rready<=0;
        end
    endtask

    integer passthrough_ok; reg [31:0] tmp;
    initial begin
        $readmemb("sim/footprint/input_files/input_IMG0001.txt", img);
        s_tvalid=0; s_tuser=0; s_tlast=0; s_tdata=0; m_tready=1;
        araddr=0; arvalid=0; rready=0; passthrough_ok=1;
        @(posedge clk); rst_n=0; @(posedge clk); rst_n=1;
        // 串流(tuser=每frame首像素, tlast=每列末像素)
        for (idx=0; idx<W*H; idx=idx+1) begin
            @(posedge clk);
            s_tvalid<=1;
            s_tdata <= img[idx] ? 24'hFFFFFF : 24'h000000;
            s_tuser <= (idx==0);
            s_tlast <= ((idx % W)==(W-1));
        end
        @(posedge clk); s_tvalid<=0; s_tuser<=0; s_tlast<=0;
        // 等 done
        repeat (H+10) @(posedge clk);
        axi_read(5'h00, tmp);
        $display("STATUS done=%0d", tmp[0]);
        axi_read(5'h04, tmp); vals[0]=tmp[15:0];
        axi_read(5'h08, tmp); vals[1]=tmp[15:0];
        axi_read(5'h0C, tmp); vals[2]=tmp[15:0];
        axi_read(5'h10, tmp); vals[3]=tmp[15:0];
        axi_read(5'h14, tmp); vals[4]=tmp[15:0];
        axi_read(5'h18, tmp); vals[5]=tmp[15:0];
        $display("RESULT,%0d,%0d,%0d,%0d,%0d,%0d",
                 vals[0],vals[1],vals[2],vals[3],vals[4],vals[5]);
        $finish;
    end
    initial begin #30000000 $display("TIMEOUT"); $finish; end
endmodule
```

- [ ] **Step 8.2：編譯執行**

Run:
```bash
cd /mnt/c/workspace-win/pcam-gray-bin
iverilog -g2012 -o sim/sim_fpwrap sim/tb_AXI_FootprintMeasure.v src/AXI_FootprintMeasure.v src/footprint_measure_core.v 2>&1
vvp sim/sim_fpwrap 2>&1 | grep -E "STATUS|RESULT|TIMEOUT"
```
Expected: `STATUS done=1` 且 `RESULT,...` 6 值 = IMG0001 的 golden

- [ ] **Step 8.3：與 golden 比對**

Run:
```bash
grep "^IMG0001," sim/footprint/golden_lengths.csv
```
Expected: 外殼 RESULT 的 6 值 = CSV 的 6 值（外殼正確包住 core）

- [ ] **Step 8.4：Commit**

```bash
git add sim/tb_AXI_FootprintMeasure.v
git commit -m "sim: AXI wrapper testbench, AXI-Lite readout matches golden"
```

---

## Task 9：（門1完成後）參數化 1280×720 煙霧測試

**Files:**
- Modify: 無（用 plusarg/參數覆寫驗證可編譯與基本運作）

- [ ] **Step 9.1：用 1280×720 參數編譯 core（確認放大解析度可合成前可編譯）**

建立臨時 testbench wrapper 或直接改 tb 參數確認 H-deep 陣列在 720 下仍可編譯。
Run:
```bash
cd /mnt/c/workspace-win/pcam-gray-bin
iverilog -g2012 -Pfootprint_measure_core.IMG_WIDTH=1280 \
  -Pfootprint_measure_core.IMG_HEIGHT=720 \
  -Pfootprint_measure_core.X_MID=640 \
  -o /tmp/core1280.out src/footprint_measure_core.v sim/tb_footprint_measure_core.v 2>&1 | grep -i error
echo "EXIT=$?(無 error 行=OK)"
```
Expected: 無 error（注意：tb 的 $readmemb 仍讀 640 圖，此步只驗編譯，不驗結果）

> 實際 1280×720 功能驗證需等真正的 PCAM 腳印圖；本版門1以 640×480 真實圖為準。

- [ ] **Step 9.2：記錄結論**

無需 commit（純編譯驗證）。若要 commit，附在 Task 10 報告。

---

## Task 10：同步到 Vivado IP 目錄 + 階段二準備

> ⚠️ 此 Task 在門1（Task 6 全 PASS）後執行。涉及 Vivado GUI 的步驟標 [USER GUI]。

- [ ] **Step 10.1：cp RTL 到 Vivado IP 目錄（依 CLAUDE.md 規則 3）**

新 IP 尚未在 Vivado 打包，此步先把 RTL 放到 src/ 即可（打包在階段二 GUI 做）。確認 src/ 有兩個檔：
Run:
```bash
ls -la src/AXI_FootprintMeasure.v src/footprint_measure_core.v
```
Expected: 兩檔都在

- [ ] **Step 10.2：寫門1完成報告**

報告內容：core 98 張 PASS 結果、外殼驗證結果、資源預估、與 spec 對照、下一步（Vivado 打包 IP → 加進 BD → 合成）。

- [ ] **Step 10.3：[USER GUI] Vivado 打包 IP + 加進 Block Design**

在 Vivado：
1. Tools → Create and Package New IP → 選 `src/AXI_FootprintMeasure.v`
2. 設 AXI-Stream slave/master + AXI-Lite 介面
3. 加進 BD：接在 AXI_RGBToGray 之後，AXI-Lite 接 GP0
4. Generate Bitstream，檢查 Timing WNS ≥ 0（D-PHY domain 例外）
5. 回報合成資源使用量（對比舊版是否真的省）

- [ ] **Step 10.4：[門 3] 板上驗證**

UART 讀出 6 個長度，與電腦上 Python golden 對同一張圖比對。通過後告知使用者「板上驗證通過，請確認是否可以合併」，**等待回覆**（CLAUDE.md 規則 4）。

---

## Self-Review

**1. Spec 覆蓋：**
- [x] AXI-Stream 接 RGBToGray 後、像素透傳 → Task 7
- [x] 內部二值化 fg=(Y>=THRESHOLD) → Task 7 Step 7.1
- [x] 固定中線 X_MID 分左右腳 → Task 3
- [x] 階段A 每列邊緣記錄(BRAM) → Task 3
- [x] 階段B 上下半掃描求三長度 → Task 4
- [x] 6 個 AXI-Lite 輸出 → Task 7
- [x] 參數化 640→1280 → Task 2(parameter) + Task 9
- [x] Python 黃金參考 + 98 張真實圖驗證 → Task 1, 6
- [x] 位元級比對 → Task 6

**2. Placeholder 掃描：** 無 TBD/TODO；每個 code step 有完整 code；指令有 expected output。

**3. 型別一致性：**
- core 介面 `i_pixel/i_valid/i_sof/i_eof` + `o_left_len...o_right_hl` 在 Task 2/5/6/7 一致
- 外殼埠名 `s_axis_video_*` / `s_axi_araddr[4:2]` 在 Task 7/8 一致
- AXI-Lite offset (0x00 STATUS, 0x04~0x18 六值) 在 Task 7/8 一致

**4. 已知風險（執行時注意）：**
- Task 4 的 scan_idx==0 哨兵問題：若 IMG0001 比對 first_row==0 那列漏掃，改用獨立 loaded flag（Step 4.1 已註記）
- 換算黃金 vs 極值法定義差異：以 Python golden 為主驗證基準（Step 1.4 只做合理性檢查）
- 多 frame 連續處理：本版靠 reset 起始單張，連續 frame 需 core 加 i_sof→S_CLEAR（Task 7 已註記，列未來工作）

---

## Execution Handoff

Plan saved at `docs/superpowers/plans/2026-05-31-footprint-measure-axistream.md`.
