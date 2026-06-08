/*
 * footprint_sw.h
 *
 * 軟體腳印標點(在凍結的 DDR frame buffer 上分析+標點)。
 * 演算法(已用 Python 在實機凍結圖驗證):
 *   1. 左右腳用中線 X_MID 分開, 各自取「最大連通塊」濾掉雜訊(如邊緣白邊/角落雜訊)
 *   2. 腳尖=最上列中心, 腳跟=最下列中心 → 全長
 *   3. 全長中點分上下半: 上半最大列寬=前腳掌寬, 下半最大列寬=腳跟寬
 *   4. 把 6 個點位(腳尖腳跟紅/前掌綠/跟藍)直接畫進 frame buffer → HDMI 顯示
 *
 * frame buffer 格式: 每像素 3 byte (R,G,B), 二值白=(255,255,255) 黑=(0,0,0)
 */

#ifndef FOOTPRINT_SW_H_
#define FOOTPRINT_SW_H_

#include "xil_types.h"

#ifdef __cplusplus
extern "C" {
#endif

#define FPSW_W       1920
#define FPSW_H       1080
#define FPSW_XMID    960
#define FPSW_BPP     3            /* bytes per pixel */
#define FPSW_STRIDE  (FPSW_W*FPSW_BPP)
#define FPSW_FG_TH   128          /* 前景門檻(Y>=此值=白) */
#define FPSW_MIN_AREA 2000        /* 連通塊小於此面積視為雜訊(不當腳) */

typedef struct {
    int toe_x, toe_y;
    int heel_x, heel_y;
    int length;
    int ff_lx, ff_rx, ff_y, ff_w;   /* 前腳掌最寬: 左右x, 該列y, 寬 */
    int hl_lx, hl_rx, hl_y, hl_w;   /* 腳跟最寬 */
    int valid;
} foot_pts_t;

/*
 * 分析一隻腳並標點。
 *   fb        : frame buffer DDR 位址
 *   x_lo,x_hi : 該腳的 x 範圍(左腳 0~959, 右腳 960~1919)
 *   label_buf : 暫用 label 緩衝(至少 W*H 個 u8, 由呼叫者提供 DDR 空間)
 *   out       : 輸出點位
 * 回傳 1=成功標點, 0=該區無有效腳印
 */
int fpsw_analyze_and_mark(u8 *fb, int x_lo, int x_hi, u8 *label_buf, foot_pts_t *out);

/* 對整張畫面(左右腳)分析+標點, 並印 UART */
void fpsw_run(u8 *fb, u8 *label_buf);

#ifdef __cplusplus
}
#endif

#endif /* FOOTPRINT_SW_H_ */
