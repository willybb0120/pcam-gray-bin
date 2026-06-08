/*
 * footprint_sw.c  — 軟體腳印標點實作(見 footprint_sw.h)
 */
#include "footprint_sw.h"
#include "xil_printf.h"
#include "xil_cache.h"
#include <stdlib.h>
#include <string.h>

/* 取像素前景(讀 R byte 判二值) */
static inline int is_fg(u8 *fb, int x, int y) {
    return fb[y*FPSW_STRIDE + x*FPSW_BPP] >= FPSW_FG_TH;
}
/* 畫一個實心圓點(半徑 r)到 frame buffer */
static void draw_dot(u8 *fb, int cx, int cy, u8 R, u8 G, u8 B, int r) {
    for (int dy = -r; dy <= r; ++dy) {
        for (int dx = -r; dx <= r; ++dx) {
            if (dx*dx + dy*dy > r*r) continue;
            int x = cx+dx, y = cy+dy;
            if (x < 0 || x >= FPSW_W || y < 0 || y >= FPSW_H) continue;
            u8 *p = fb + y*FPSW_STRIDE + x*FPSW_BPP;
            p[0] = R; p[1] = G; p[2] = B;
        }
    }
}

/*
 * BFS flood fill 找 [x_lo,x_hi) 內最大連通塊。
 * label_buf: W*H 個 u8, 0=未訪問/背景, 1=屬於最大塊。
 * 用 label_buf 自身高位當 visited, 兩階段: 先掃所有塊找最大, 再標記最大塊。
 * 為省記憶體, queue 用 int 陣列(座標打包 y*W+x)。
 */
static int find_largest_cc(u8 *fb, int x_lo, int x_hi, u8 *label_buf,
                           int *out_bbox /*minx,miny,maxx,maxy*/) {
    int W = FPSW_W, H = FPSW_H;
    /* visited 用 label_buf: 0=未看, 1=已看 */
    memset(label_buf, 0, (size_t)W*H);

    /* queue: 最壞=整區像素數 */
    int cap = (x_hi - x_lo) * H;
    int *q = (int*)malloc(sizeof(int) * (size_t)cap);
    if (!q) { xil_printf("fpsw: malloc queue failed\r\n"); return 0; }

    int best_area = 0;
    int best_bbox[4] = {0,0,0,0};
    /* 記錄最大塊的種子, 第二遍用來重新標記 */
    int best_seed = -1;

    for (int y = 0; y < H; ++y) {
        for (int x = x_lo; x < x_hi; ++x) {
            int idx = y*W + x;
            if (label_buf[idx]) continue;          /* 已訪問 */
            if (!is_fg(fb, x, y)) { label_buf[idx] = 1; continue; }
            /* 新塊: BFS */
            int head = 0, tail = 0;
            q[tail++] = idx; label_buf[idx] = 1;
            int area = 0, bminx=x, bminy=y, bmaxx=x, bmaxy=y;
            int seed = idx;
            while (head < tail) {
                int cur = q[head++];
                int cy = cur / W, cx = cur % W;
                area++;
                if (cx<bminx)bminx=cx; if(cx>bmaxx)bmaxx=cx;
                if (cy<bminy)bminy=cy; if(cy>bmaxy)bmaxy=cy;
                /* 4-連通鄰居 */
                const int nx[4]={cx-1,cx+1,cx,cx}, ny[4]={cy,cy,cy-1,cy+1};
                for (int k=0;k<4;k++){
                    int ax=nx[k], ay=ny[k];
                    if (ax<x_lo||ax>=x_hi||ay<0||ay>=H) continue;
                    int aidx=ay*W+ax;
                    if (label_buf[aidx]) continue;
                    if (!is_fg(fb,ax,ay)){label_buf[aidx]=1;continue;}
                    label_buf[aidx]=1; q[tail++]=aidx;
                }
            }
            if (area > best_area) {
                best_area = area; best_seed = seed;
                best_bbox[0]=bminx; best_bbox[1]=bminy;
                best_bbox[2]=bmaxx; best_bbox[3]=bmaxy;
            }
        }
    }

    /* 第二遍: 重標記, 只把最大塊設 label=2(其餘=1已是visited) */
    memset(label_buf, 0, (size_t)W*H);
    if (best_seed >= 0 && best_area >= FPSW_MIN_AREA) {
        int head=0, tail=0;
        q[tail++]=best_seed; label_buf[best_seed]=2;
        while (head<tail){
            int cur=q[head++]; int cy=cur/W, cx=cur%W;
            const int nx[4]={cx-1,cx+1,cx,cx}, ny[4]={cy,cy,cy-1,cy+1};
            for(int k=0;k<4;k++){
                int ax=nx[k],ay=ny[k];
                if(ax<x_lo||ax>=x_hi||ay<0||ay>=H)continue;
                int aidx=ay*W+ax;
                if(label_buf[aidx])continue;
                if(!is_fg(fb,ax,ay))continue;
                label_buf[aidx]=2; q[tail++]=aidx;
            }
        }
        out_bbox[0]=best_bbox[0]; out_bbox[1]=best_bbox[1];
        out_bbox[2]=best_bbox[2]; out_bbox[3]=best_bbox[3];
    }
    free(q);
    return (best_area >= FPSW_MIN_AREA) ? best_area : 0;
}

/* 在最大塊(label==2)某列找 min_x/max_x */
static int row_span(u8 *label_buf, int y, int x_lo, int x_hi, int *minx, int *maxx){
    int W=FPSW_W; int lo=-1, hi=-1;
    for (int x=x_lo; x<x_hi; ++x){
        if (label_buf[y*W+x]==2){ if(lo<0)lo=x; hi=x; }
    }
    if (lo<0) return 0;
    *minx=lo; *maxx=hi; return 1;
}

int fpsw_analyze_and_mark(u8 *fb, int x_lo, int x_hi, u8 *label_buf, foot_pts_t *out){
    int W=FPSW_W;
    memset(out, 0, sizeof(*out));
    int bbox[4];
    int area = find_largest_cc(fb, x_lo, x_hi, label_buf, bbox);
    if (!area) return 0;

    int toe_y = bbox[1], heel_y = bbox[3];
    int mn, mx;
    /* 腳尖: toe_y 列中心 */
    if (row_span(label_buf, toe_y, x_lo, x_hi, &mn, &mx)) {
        out->toe_x=(mn+mx)/2; out->toe_y=toe_y;
    }
    if (row_span(label_buf, heel_y, x_lo, x_hi, &mn, &mx)) {
        out->heel_x=(mn+mx)/2; out->heel_y=heel_y;
    }
    out->length = heel_y - toe_y + 1;
    int mid = toe_y + out->length/2;

    /* 前腳掌寬(上半 toe_y~mid) */
    int ffw=0;
    for (int y=toe_y; y<mid; ++y){
        if (row_span(label_buf,y,x_lo,x_hi,&mn,&mx)){
            int w=mx-mn+1;
            if(w>ffw){ffw=w; out->ff_lx=mn; out->ff_rx=mx; out->ff_y=y; out->ff_w=w;}
        }
    }
    /* 腳跟寬(下半 mid~heel_y) */
    int hlw=0;
    for (int y=mid; y<=heel_y; ++y){
        if (row_span(label_buf,y,x_lo,x_hi,&mn,&mx)){
            int w=mx-mn+1;
            if(w>hlw){hlw=w; out->hl_lx=mn; out->hl_rx=mx; out->hl_y=y; out->hl_w=w;}
        }
    }
    out->valid=1;

    /* 標點: 腳尖腳跟=紅, 前掌=綠, 跟=藍 */
    draw_dot(fb, out->toe_x, out->toe_y, 255,0,0, 14);
    draw_dot(fb, out->heel_x, out->heel_y, 255,0,0, 14);
    draw_dot(fb, out->ff_lx, out->ff_y, 0,255,0, 14);
    draw_dot(fb, out->ff_rx, out->ff_y, 0,255,0, 14);
    draw_dot(fb, out->hl_lx, out->hl_y, 0,128,255, 14);
    draw_dot(fb, out->hl_rx, out->hl_y, 0,128,255, 14);
    return 1;
}

void fpsw_run(u8 *fb, u8 *label_buf){
    /* frame buffer 可能在 cache, 先 invalidate 確保讀到 VDMA 寫的最新資料 */
    Xil_DCacheInvalidateRange((UINTPTR)fb, (UINTPTR)FPSW_STRIDE*FPSW_H);

    foot_pts_t L, R;
    int okL = fpsw_analyze_and_mark(fb, 0, FPSW_XMID, label_buf, &L);
    int okR = fpsw_analyze_and_mark(fb, FPSW_XMID, FPSW_W, label_buf, &R);

    xil_printf("=== Footprint (software mark) ===\r\n");
    if (okL) xil_printf("L: len=%d toe(%d,%d) heel(%d,%d) ff_w=%d hl_w=%d\r\n",
                        L.length, L.toe_x,L.toe_y, L.heel_x,L.heel_y, L.ff_w, L.hl_w);
    else     xil_printf("L: no foot\r\n");
    if (okR) xil_printf("R: len=%d toe(%d,%d) heel(%d,%d) ff_w=%d hl_w=%d\r\n",
                        R.length, R.toe_x,R.toe_y, R.heel_x,R.heel_y, R.ff_w, R.hl_w);
    else     xil_printf("R: no foot\r\n");

    /* 把標好點的 frame buffer flush 回 DDR, 讓 VDMA 讀到去顯示 */
    Xil_DCacheFlushRange((UINTPTR)fb, (UINTPTR)FPSW_STRIDE*FPSW_H);
}
