/*
 * AXI_FootprintMeasure.h
 *
 * 讀取 AXI_FootprintMeasure IP 的三長度量測結果(每隻腳: 足長/前腳掌寬/腳跟寬)。
 * IP 為 AXI-Stream 旁路量測: 影像流過時自動算好, 軟體只需讀 AXI-Lite 暫存器。
 *
 * 暫存器映射(對照 src/AXI_FootprintMeasure.v 的 s_axi_araddr[4:2] case):
 *   0x00 STATUS         bit0 = done(一個 frame 處理完, 結果有效)
 *   0x04 LEFT_FOOT_LEN  左腳足長 (px)
 *   0x08 LEFT_FOREFOOT  左腳前腳掌最寬 (px)
 *   0x0C LEFT_HEEL      左腳腳跟最寬 (px)
 *   0x10 RIGHT_FOOT_LEN 右腳足長 (px)
 *   0x14 RIGHT_FOREFOOT 右腳前腳掌最寬 (px)
 *   0x18 RIGHT_HEEL     右腳腳跟最寬 (px)
 *
 * 量測前提: footprint 接在 ImageModeSelect 之後, 需切到灰階/二值模式,
 *           IP 內部以 THRESHOLD 二值化後標點。原始 RGB 模式量測無意義。
 */

#ifndef AXI_FOOTPRINT_MEASURE_H_
#define AXI_FOOTPRINT_MEASURE_H_

#include "xil_io.h"

/* 暫存器 offset (bytes) */
#define FPM_REG_STATUS         0x00
#define FPM_REG_LEFT_FOOT_LEN  0x04
#define FPM_REG_LEFT_FOREFOOT  0x08
#define FPM_REG_LEFT_HEEL      0x0C
#define FPM_REG_RIGHT_FOOT_LEN 0x10
#define FPM_REG_RIGHT_FOREFOOT 0x14
#define FPM_REG_RIGHT_HEEL     0x18

/* STATUS bit */
#define FPM_STATUS_DONE_MASK   0x1U

/* 一組量測結果 */
typedef struct {
    u32 left_len;
    u32 left_forefoot;
    u32 left_heel;
    u32 right_len;
    u32 right_forefoot;
    u32 right_heel;
    u32 done;
} fpm_result_t;

/* 讀 STATUS.done */
static inline int fpm_is_done(UINTPTR base)
{
    return (Xil_In32(base + FPM_REG_STATUS) & FPM_STATUS_DONE_MASK) != 0;
}

/* 讀全部 6 個量測值 + done 旗標 */
static inline void fpm_read(UINTPTR base, fpm_result_t* r)
{
    r->done           = Xil_In32(base + FPM_REG_STATUS) & FPM_STATUS_DONE_MASK;
    r->left_len       = Xil_In32(base + FPM_REG_LEFT_FOOT_LEN);
    r->left_forefoot  = Xil_In32(base + FPM_REG_LEFT_FOREFOOT);
    r->left_heel      = Xil_In32(base + FPM_REG_LEFT_HEEL);
    r->right_len      = Xil_In32(base + FPM_REG_RIGHT_FOOT_LEN);
    r->right_forefoot = Xil_In32(base + FPM_REG_RIGHT_FOREFOOT);
    r->right_heel     = Xil_In32(base + FPM_REG_RIGHT_HEEL);
}

/* 印出量測結果到 UART */
static inline void fpm_print(const fpm_result_t* r)
{
    xil_printf("=== Footprint Measurement (px) ===\r\n");
    xil_printf("  done = %d\r\n", (int)r->done);
    xil_printf("  Left  : len=%4u  forefoot=%4u  heel=%4u\r\n",
               (unsigned)r->left_len, (unsigned)r->left_forefoot, (unsigned)r->left_heel);
    xil_printf("  Right : len=%4u  forefoot=%4u  heel=%4u\r\n",
               (unsigned)r->right_len, (unsigned)r->right_forefoot, (unsigned)r->right_heel);
}

#endif /* AXI_FOOTPRINT_MEASURE_H_ */
