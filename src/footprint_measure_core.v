`timescale 1ns / 1ps
// 腳印三長度量測核心(無 AXI)。逐像素串流進, frame 結束後輸出 6 長度。
// 階段A(S_RECV): 每列記錄左右腳各自最左/最右前景 x + first/last row
// 階段B(S_SCAN_LOAD/ROW): 逐列掃描, 上半最大列寬=前腳掌, 下半=腳跟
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
    input  wire        i_sof,      // frame 第一像素該拍拉高(本版可不依賴)
    input  wire        i_eof,      // frame 最後像素該拍拉高
    // 輸出(o_done 拉高後有效, 持續保持)
    output reg         o_done,
    output reg [15:0]  o_left_len,
    output reg [15:0]  o_left_ff,
    output reg [15:0]  o_left_hl,
    output reg [15:0]  o_right_len,
    output reg [15:0]  o_right_ff,
    output reg [15:0]  o_right_hl
);
    localparam CW = 11;  // col 寬: 1280 需 11 bit
    localparam RW = 11;  // row 寬

    // 邊緣記憶: [foot][row]. foot 0=左 1=右
    reg [CW-1:0] row_min_x [0:1][0:IMG_HEIGHT-1];
    reg [CW-1:0] row_max_x [0:1][0:IMG_HEIGHT-1];
    reg [RW-1:0] first_row [0:1];
    reg [RW-1:0] last_row  [0:1];

    reg [CW-1:0] col;
    reg [RW-1:0] row;

    localparam S_CLEAR=3'd0, S_RECV=3'd1, S_SCAN_LOAD=3'd2, S_SCAN_ROW=3'd3, S_DONE=3'd4;
    reg [2:0]  state;
    reg [RW-1:0] clr_idx;
    reg [RW-1:0] scan_idx;
    reg [RW-1:0] s_last, s_mid;
    reg [15:0]   s_ff, s_hl, s_len;
    reg          s_foot;   // 0=左 1=右
    reg          armed;    // 已對齊 frame(看到 i_sof 後拉高)

    localparam INF_X = {CW{1'b1}};  // 哨兵: 最大值

    // 掃描階段組合邏輯(避免最後一列漏算的 hazard)
    wire [CW-1:0] cur_min = row_min_x[s_foot][scan_idx];
    wire [CW-1:0] cur_max = row_max_x[s_foot][scan_idx];
    wire          cur_has = (cur_min <= cur_max);
    wire [15:0]   cur_w   = cur_has ? (cur_max - cur_min + 1'b1) : 16'd0;
    wire [15:0]   nxt_ff  = (scan_idx <  s_mid && cur_w > s_ff) ? cur_w : s_ff;
    wire [15:0]   nxt_hl  = (scan_idx >= s_mid && cur_w > s_hl) ? cur_w : s_hl;

    always @(posedge clk) begin
        if (!rst_n) begin
            state   <= S_CLEAR;
            clr_idx <= 0;
            col <= 0; row <= 0;
            armed <= 1'b0;
            o_done <= 1'b0;
            o_left_len<=0; o_left_ff<=0; o_left_hl<=0;
            o_right_len<=0; o_right_ff<=0; o_right_hl<=0;
            first_row[0]<=IMG_HEIGHT; first_row[1]<=IMG_HEIGHT;
            last_row[0]<=0; last_row[1]<=0;
        end else begin
            case (state)
            // 逐拍清空 row_min_x/max_x(兩腳同拍清)
            S_CLEAR: begin
                row_min_x[0][clr_idx] <= INF_X; row_max_x[0][clr_idx] <= 0;
                row_min_x[1][clr_idx] <= INF_X; row_max_x[1][clr_idx] <= 0;
                if (clr_idx == IMG_HEIGHT-1) begin
                    clr_idx <= 0; state <= S_RECV;
                    col <= 0; row <= 0; armed <= 1'b0;
                    first_row[0]<=IMG_HEIGHT; first_row[1]<=IMG_HEIGHT;
                    last_row[0]<=0; last_row[1]<=0;
                    o_done <= 1'b0;
                end else clr_idx <= clr_idx + 1'b1;
            end

            // 收像素, 記每列邊緣。armed 前等 i_sof 對齊 frame 起始
            S_RECV: begin
                if (i_valid && (armed || i_sof)) begin
                    // i_sof 那拍: 此像素視為 (col=0,row=0)
                    if (i_sof) begin
                        col <= 0; row <= 0; armed <= 1'b1;
                    end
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
                        col <= 0; row <= row + 1'b1;
                    end else col <= col + 1'b1;
                    // frame 結束 → 掃描(先左腳)
                    if (i_eof) begin
                        state <= S_SCAN_LOAD; s_foot <= 1'b0;
                    end
                end
            end

            // 載入該腳 first/last/mid/len
            S_SCAN_LOAD: begin
                if (first_row[s_foot] > last_row[s_foot]) begin
                    // 無前景: 三長度全 0
                    if (s_foot == 1'b0) begin
                        o_left_len<=0; o_left_ff<=0; o_left_hl<=0;
                        s_foot <= 1'b1;  // 換右腳, 留在 S_SCAN_LOAD
                    end else begin
                        o_right_len<=0; o_right_ff<=0; o_right_hl<=0;
                        state <= S_DONE;
                    end
                end else begin
                    s_last <= last_row[s_foot];
                    s_len  <= last_row[s_foot] - first_row[s_foot] + 1'b1;
                    s_mid  <= first_row[s_foot] +
                              ((last_row[s_foot] - first_row[s_foot] + 1'b1) >> 1);
                    s_ff <= 0; s_hl <= 0;
                    scan_idx <= first_row[s_foot];
                    state <= S_SCAN_ROW;
                end
            end

            // 逐列掃描(用 nxt_ff/nxt_hl 含本列貢獻)
            S_SCAN_ROW: begin
                s_ff <= nxt_ff;
                s_hl <= nxt_hl;
                if (scan_idx >= s_last) begin
                    if (s_foot == 1'b0) begin
                        o_left_len <= s_len; o_left_ff <= nxt_ff; o_left_hl <= nxt_hl;
                        s_foot <= 1'b1; state <= S_SCAN_LOAD;
                    end else begin
                        o_right_len <= s_len; o_right_ff <= nxt_ff; o_right_hl <= nxt_hl;
                        state <= S_DONE;
                    end
                end else scan_idx <= scan_idx + 1'b1;
            end

            S_DONE: begin
                o_done <= 1'b1;  // 保持直到 rst
            end

            default: state <= S_CLEAR;
            endcase
        end
    end
endmodule
