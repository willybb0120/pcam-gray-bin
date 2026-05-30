# 腳印三長度量測 IP — AXI-Stream 設計

> 狀態：設計已核准，待寫實作計畫
> 定位：從頭重新開發硬體 IP，取代先前合成爆掉的 AXI_Footprint
> Branch：`feat/footprint-ip-redesign`

---

## 問題陳述

先前 `AXI_Footprint` 走「AXI master 從 DDR 多遍讀取 + 多點偵測」路線，**Vivado 合成失敗（資源爆掉）**。實際需求其實只要每隻腳的三個長度當 ANN 輸入，不需要那套複雜的多點座標偵測。

- 真正需求：**每腳輸出 足長 / 前腳掌最寬 / 腳跟最寬**（共 6 個值）→ ANN 輸入
- 失敗主因：DDR + AXI master + 多 pass + 多點演算法 → 資源過高
- 機會：用 AXI-Stream 單遍串流，資源量級降到接近參考專案 footprint-mark 的省法

---

## 解決方案概述

新 IP `AXI_FootprintMeasure`，純 **AXI-Stream**，接在 `AXI_RGBToGray` 之後，邊串流邊量測：

```
... → AXI_RGBToGray → AXI_FootprintMeasure → (原樣透傳) → 下游/VDMA → HDMI
                              │
                              └─ AXI-Lite 讀出 6 個長度 + done
```

- **像素原樣透傳**：不破壞 HDMI 顯示，分析走旁路
- **不碰 DDR、不當 AXI master**：根本避開舊版爆炸主因
- **單次串流兩階段**：串流中記錄每列邊緣 → frame 結束後掃描求三長度

---

## 詳細設計

### 介面

| 群組 | 訊號 | 說明 |
|------|------|------|
| 時脈/重置 | `StreamClk`, `sStreamReset_n` | 與現有 IP 一致 |
| Slave AXI-S | `s_axis_video_tdata[23:0]`, `tvalid`, `tready`, `tuser`, `tlast` | 來自 RGBToGray，`tdata={Y,Y,Y}` |
| Master AXI-S | `m_axis_video_*` | 原樣透傳給下游 |
| AXI-Lite | `AxiLiteClk`, `aAxiLiteReset_n`, 標準讀寫埠 | 讀結果、設參數 |

- `tuser` = SOF（frame 起始），`tlast` = EOL（每列結束）
- 透傳邏輯仿 `AXI_RGBToGray`：1-cycle pipeline，`tready` 背壓往上透傳

### 參數化（關鍵）

| 參數 | 預設 | 說明 |
|------|------|------|
| `IMG_WIDTH` | 640 | 影像寬（驗證用 640，上板改 1280） |
| `IMG_HEIGHT` | 480 | 影像高（驗證用 480，上板改 720） |
| `THRESHOLD` | 128 | 內部二值化門檻 |
| `X_MID` | IMG_WIDTH/2 | 左右腳分界中線 |

> **驗證策略**：先用 640×480（你現有 98 張真實腳印圖 + 黃金座標）跑通演算法，上板時只改 `IMG_WIDTH=1280, IMG_HEIGHT=720` 即可符合 PCAM。

### 影像與極性

| 項目 | 值 |
|------|-----|
| 解析度 | 參數化（驗證 640×480 → 上板 1280×720） |
| 中線 | `x < X_MID` = 左腳、`x >= X_MID` = 右腳 |
| 二值化 | IP 內部 `fg = (Y >= THRESHOLD)` |
| 前景極性 | 腳印 = 亮（fg=1） |

### 座標計數

- 串流中用 `col_cnt`(0..W-1) / `row_cnt`(0..H-1) 追蹤位置
- `tuser` 拉高該拍 = frame 第一像素，重置計數與所有暫存
- `col_cnt` 由 `tvalid` 推進，到 W-1 歸零並 `row_cnt+1`

### 階段 A — 串流中記錄每列邊緣

對每一列 `y`，左右腳各自記錄：

| 暫存（×左右腳） | 大小 | 說明 |
|------|------|------|
| `row_min_x[H]` | H × 11 bit | 該列最左前景 x |
| `row_max_x[H]` | H × 11 bit | 該列最右前景 x |
| `first_row` / `last_row` | 10 bit | 該腳出現前景的第一/最後列 |

- 每像素 fg=1 時：更新對應腳、對應列的 min/max x，並更新該腳 first/last_row
- 左右腳以 `col_cnt < X_MID` 區分；x 一律存**絕對座標**
- `row_min_x`/`row_max_x` 用 BRAM（H-deep）

### 階段 B — frame 結束後掃描求三長度

frame 結束（`tlast && row_cnt==H-1`，或下一個 `tuser`）後，逐列掃描各腳：

```
foot_len    = last_row - first_row + 1
mid_row     = first_row + foot_len/2
forefoot_w  = max over rows[first_row .. mid_row] of (max_x - min_x + 1)   // 趾側
heel_w      = max over rows[mid_row  .. last_row] of (max_x - min_x + 1)   // 跟側
```

- 上半段（趾側）最大列寬 = 前腳掌最寬
- 下半段（跟側）最大列寬 = 腳跟最寬
- 只統計有前景的列（min_x <= max_x）

### 輸出（AXI-Lite 暫存器）

| Offset | 暫存器 | 說明 |
|--------|--------|------|
| 0x00 | STATUS | bit0=done（frame 完成、結果有效） |
| 0x04 | LEFT_FOOT_LEN | 左腳足長 (px) |
| 0x08 | LEFT_FOREFOOT_W | 左腳前腳掌最寬 (px) |
| 0x0C | LEFT_HEEL_W | 左腳腳跟最寬 (px) |
| 0x10 | RIGHT_FOOT_LEN | 右腳足長 (px) |
| 0x14 | RIGHT_FOREFOOT_W | 右腳前腳掌最寬 (px) |
| 0x18 | RIGHT_HEEL_W | 右腳腳跟最寬 (px) |

- 單位先用像素 (px)，像素→mm 校正本版不做
- done 採「處理完一個 frame 即更新並持續可讀」語意

---

## 資源預估

| 資源 | 預估 | 說明 |
|------|------|------|
| BRAM | ~2–4 BRAM18 | H-deep × 11bit × (min/max) × 左右腳 |
| LUT/FF | 數百 | 比較器 + 計數器 + 掃描 FSM |
| DSP | 0 | 無乘法 |

- 量級接近 footprint-mark 省法，遠低於舊版（舊版 LUT/FF 數千 + AXI master）

---

## 驗證策略（CLAUDE.md 門 1）

### 資料來源（直接用你的參考專案）

| 來源 | 內容 |
|------|------|
| `~/workspace/projects/footprint/input_files/input_IMG00NN.txt` | **98 張** 640×480 真實腳印圖，已二值化 0/1，逐像素一行 |
| `~/workspace/projects/footprint/output_files/output_IMG00NN.txt` | 對應 12 點黃金座標（左右腳各 6 點） |

複製到本專案 `sim/footprint/input_files/` 與 `sim/footprint/golden/`。

### 黃金三長度（從現有座標推算，交叉驗證）

黃金座標可直接換算成本 IP 的三長度，作為**第二來源**比對：

```
foot_len   ≈ Heel_Y - Toe_Y
forefoot_w ≈ Forefoot_R_X - Forefoot_L_X
heel_w     ≈ Last3_R_X - Last3_L_X
```

> 註：定義可能與本 IP 的「列寬最大值」略有差異（黃金點是特定解剖點，IP 取極值），故主驗證用下方 Python 黃金參考，此換算作合理性交叉檢查。

### 驗證流程

1. **Python 黃金參考**：用完全相同演算法（同 THRESHOLD、同中線、同上下半規則）讀圖算出 6 個長度 → CSV
2. **iverilog testbench**：`$readmemb` 餵 640×480 圖，模擬 AXI-S 串流（含 tuser/tlast），跑完讀 6 個結果
3. **位元級比對**：RTL 結果必須與 Python 黃金參考**完全一致**
4. **多張圖**：至少 10~20 張各自 PASS（理想全 98 張）
5. 通過後才進 Vivado（門 1 → 門 2）

> 論文嚴謹性：報告 RTL vs Python 誤差（應為 0 px），並用換算黃金做合理性檢查。

---

## 範圍外（本版不做）

- 像素 → mm 校正
- 動態左右腳分界（本版固定中線 X_MID）
- 足弓/凹點/趾尖等其他點位
- HDMI 疊標記點（像素已透傳，疊標另開）
- AXI master / DDR 路線（明確放棄）

---

## 待確認（實作時解決）

- `THRESHOLD`：參考圖已是 0/1，灰階圖以 128 起步，實 PCAM 圖再調
- 邊緣寬度位元寬：1280 寬需 11 bit（640 需 10 bit，統一用 11 bit）
- frame 結束判定：`tlast` + `row_cnt==H-1` 或下一個 `tuser`
- 換算黃金與 IP 極值定義差異：先觀察誤差再決定是否調演算法
