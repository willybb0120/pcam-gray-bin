`timescale 1ns / 1ps
// 腳印三長度量測核心(無 AXI)。逐像素串流進, frame 結束後輸出 6 長度。
//
// BRAM 友善設計(取代舊版分散式陣列, 解決 LUT 97% 資源爆炸):
//   左右腳各一塊 BRAM(mem_l / mem_r), 深度 = IMG_HEIGHT, word = {min[10:0],max[10:0]}。
//   階段A(S_RECV): 同列像素連續進, 用 cur_min/max 暫存器累積當前列邊緣;
//     列尾(col==W-1)那拍「同時」寫左右兩塊 BRAM(各單埠單寫), 不停像素流, 無 RMW。
//   階段B(S_SCAN): 循序讀對應腳 BRAM(同步讀 pipeline 對齊), 上半最大列寬=前腳掌, 下半=腳跟。
module footprint_measure_core #(
    parameter IMG_WIDTH  = 1920,
    parameter IMG_HEIGHT = 1080,
    parameter X_MID      = 960
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        i_pixel,
    input  wire        i_valid,
    input  wire        i_sof,
    input  wire        i_eof,
    output reg         o_done,
    output reg [15:0]  o_left_len,
    output reg [15:0]  o_left_ff,
    output reg [15:0]  o_left_hl,
    output reg [15:0]  o_right_len,
    output reg [15:0]  o_right_ff,
    output reg [15:0]  o_right_hl
);
    localparam CW = 11;
    localparam AW = 11;                    // 1080 < 2048
    localparam INF_X = {CW{1'b1}};

    // ---- 兩塊 BRAM: word = {min[21:11], max[10:0]} ----
    // (* ram_style = "block" *) 強制推斷成 Block RAM(避免退回分散式暫存器)
    (* ram_style = "block" *) reg [2*CW-1:0] mem_l [0:IMG_HEIGHT-1];
    (* ram_style = "block" *) reg [2*CW-1:0] mem_r [0:IMG_HEIGHT-1];
    reg [AW-1:0]   waddr;
    reg [2*CW-1:0] wdata_l, wdata_r;
    reg            we;
    reg [AW-1:0]   raddr;
    reg [2*CW-1:0] rdata_l, rdata_r;
    always @(posedge clk) begin
        if (we) begin mem_l[waddr] <= wdata_l; mem_r[waddr] <= wdata_r; end
        rdata_l <= mem_l[raddr];
        rdata_r <= mem_r[raddr];
    end

    reg [CW-1:0] first_row [0:1];
    reg [CW-1:0] last_row  [0:1];

    reg [CW-1:0] col, row;
    reg          armed;
    reg [CW-1:0] cl_min, cl_max, cr_min, cr_max;

    localparam S_CLEAR=3'd0, S_RECV=3'd1, S_LOAD=3'd2, S_SCAN=3'd3, S_DONE=3'd4;
    reg [2:0]    state;
    reg [AW-1:0] clr_idx;

    reg          s_foot;
    reg [CW-1:0] scan_idx, s_last, s_mid;
    reg [15:0]   s_ff, s_hl, s_len;
    reg [2:0]    rvalid_pipe;
    reg [CW-1:0] scan_idx_d1;
    reg          scan_last_d1;

    // 掃描讀: 依 s_foot 選 BRAM
    wire [2*CW-1:0] rdata = s_foot ? rdata_r : rdata_l;
    wire [CW-1:0] rd_min = rdata[2*CW-1:CW];
    wire [CW-1:0] rd_max = rdata[CW-1:0];
    wire          rd_has = (rd_min <= rd_max);
    wire [15:0]   rd_w   = rd_has ? (rd_max - rd_min + 1'b1) : 16'd0;
    wire          in_ff  = (scan_idx_d1 < s_mid);

    // 列尾合併「本拍像素」後的當前列最終值(組合)
    wire is_left_px  = i_pixel && (col < X_MID);
    wire is_right_px = i_pixel && (col >= X_MID);
    wire [CW-1:0] fl_min = is_left_px  && (col < cl_min) ? col : cl_min;
    wire [CW-1:0] fl_max = is_left_px  && (col > cl_max) ? col : cl_max;
    wire [CW-1:0] fr_min = is_right_px && (col < cr_min) ? col : cr_min;
    wire [CW-1:0] fr_max = is_right_px && (col > cr_max) ? col : cr_max;

    always @(posedge clk) begin
        if (!rst_n) begin
            state<=S_CLEAR; clr_idx<=0;
            col<=0; row<=0; armed<=0; o_done<=0;
            o_left_len<=0; o_left_ff<=0; o_left_hl<=0;
            o_right_len<=0; o_right_ff<=0; o_right_hl<=0;
            first_row[0]<=IMG_HEIGHT; first_row[1]<=IMG_HEIGHT;
            last_row[0]<=0; last_row[1]<=0;
            cl_min<=INF_X; cl_max<=0; cr_min<=INF_X; cr_max<=0;
            we<=0; waddr<=0; wdata_l<=0; wdata_r<=0; raddr<=0; rvalid_pipe<=0;
        end else begin
            we <= 1'b0;
            case (state)

            S_CLEAR: begin
                we<=1'b1; waddr<=clr_idx;
                wdata_l<={INF_X,{CW{1'b0}}}; wdata_r<={INF_X,{CW{1'b0}}};
                if (clr_idx==IMG_HEIGHT-1) begin
                    clr_idx<=0; state<=S_RECV;
                    col<=0; row<=0; armed<=0; o_done<=0;
                    first_row[0]<=IMG_HEIGHT; first_row[1]<=IMG_HEIGHT;
                    last_row[0]<=0; last_row[1]<=0;
                    cl_min<=INF_X; cl_max<=0; cr_min<=INF_X; cr_max<=0;
                end else clr_idx<=clr_idx+1'b1;
            end

            S_RECV: begin
                if (i_valid && (armed || i_sof)) begin
                    if (i_sof) begin
                        col<=0; row<=0; armed<=1'b1;
                        cl_min<=INF_X; cl_max<=0; cr_min<=INF_X; cr_max<=0;
                    end
                    if (i_pixel) begin
                        if (col < X_MID) begin
                            if (col < cl_min) cl_min <= col;
                            if (col > cl_max) cl_max <= col;
                            if (row < first_row[0]) first_row[0] <= row;
                            if (row > last_row[0])  last_row[0]  <= row;
                        end else begin
                            if (col < cr_min) cr_min <= col;
                            if (col > cr_max) cr_max <= col;
                            if (row < first_row[1]) first_row[1] <= row;
                            if (row > last_row[1])  last_row[1]  <= row;
                        end
                    end
                    if (col == IMG_WIDTH-1) begin
                        // 列尾: 同拍寫左右 BRAM(用組合的 final 值, 含本拍像素)
                        we      <= 1'b1;
                        waddr   <= row[AW-1:0];
                        wdata_l <= {fl_min, fl_max};
                        wdata_r <= {fr_min, fr_max};
                        // 重置當前列暫存
                        cl_min<=INF_X; cl_max<=0; cr_min<=INF_X; cr_max<=0;
                        col<=0;
                        if (i_eof) begin
                            state<=S_LOAD; s_foot<=1'b0;
                        end else row<=row+1'b1;
                    end else col<=col+1'b1;
                end
            end

            S_LOAD: begin
                if (first_row[s_foot] > last_row[s_foot]) begin
                    if (s_foot==1'b0) begin
                        o_left_len<=0; o_left_ff<=0; o_left_hl<=0; s_foot<=1'b1;
                    end else begin
                        o_right_len<=0; o_right_ff<=0; o_right_hl<=0; state<=S_DONE;
                    end
                end else begin
                    s_last <= last_row[s_foot];
                    s_len  <= last_row[s_foot]-first_row[s_foot]+1'b1;
                    s_mid  <= first_row[s_foot] +
                              ((last_row[s_foot]-first_row[s_foot]+1'b1)>>1);
                    s_ff<=0; s_hl<=0;
                    scan_idx <= first_row[s_foot];
                    raddr    <= first_row[s_foot];
                    rvalid_pipe<=3'b000;
                    state<=S_SCAN;
                end
            end

            S_SCAN: begin
                if (scan_idx < s_last) raddr <= scan_idx + 1'b1;
                scan_idx_d1  <= scan_idx;
                scan_last_d1 <= (scan_idx >= s_last);
                rvalid_pipe  <= {rvalid_pipe[1:0], 1'b1};

                if (rvalid_pipe[0]) begin
                    if (rd_has) begin
                        if (in_ff) begin if (rd_w>s_ff) s_ff<=rd_w; end
                        else       begin if (rd_w>s_hl) s_hl<=rd_w; end
                    end
                end

                if (rvalid_pipe[0] && scan_last_d1) begin
                    if (s_foot==1'b0) begin
                        o_left_len<=s_len; o_left_ff<=s_ff; o_left_hl<=s_hl;
                        s_foot<=1'b1; state<=S_LOAD;
                    end else begin
                        o_right_len<=s_len; o_right_ff<=s_ff; o_right_hl<=s_hl;
                        state<=S_DONE;
                    end
                end else if (scan_idx < s_last) scan_idx<=scan_idx+1'b1;
            end

            S_DONE: begin
                o_done<=1'b1; state<=S_CLEAR; clr_idx<=0;
            end

            default: state<=S_CLEAR;
            endcase
        end
    end
endmodule
