`timescale 1ns / 1ps
// AXI-Stream 外殼: 像素原樣透傳, 旁路餵給 core; AXI-Lite 讀 6 長度+done。
// 接在 AXI_RGBToGray 之後, tdata={Y,Y,Y}, 內部二值化後送 core。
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
    // AXI-Lite(完整 5 通道; 結果為唯讀, 寫通道僅握手不改狀態)
    input  wire        AxiLiteClk,
    input  wire        aAxiLiteReset_n,
    // 寫位址通道
    input  wire [4:0]  s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output wire        s_axi_awready,
    // 寫資料通道
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output wire        s_axi_wready,
    // 寫回應通道
    output wire [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,
    // 讀位址通道
    input  wire [4:0]  s_axi_araddr,
    input  wire        s_axi_arvalid,
    output wire        s_axi_arready,
    // 讀資料通道
    output reg  [31:0] s_axi_rdata,
    output wire [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready
);
    // ---- 像素透傳(仿 RGBToGray) ----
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

    // ---- 內部二值化 + 像素接收 ----
    wire pix_accept = s_axis_video_tvalid && s_axis_video_tready;
    wire [7:0] Y  = s_axis_video_tdata[7:0];
    wire       fg = (Y >= THRESHOLD);

    // 由 tuser/tlast + row 計數產生 core 的 sof/eof
    reg [10:0] row_cnt;
    always @(posedge StreamClk) begin
        if (!sStreamReset_n) row_cnt <= 0;
        else if (pix_accept) begin
            if (s_axis_video_tuser) row_cnt <= 0;
            else if (s_axis_video_tlast) row_cnt <= row_cnt + 1'b1;
        end
    end
    wire core_sof = pix_accept && s_axis_video_tuser;
    wire core_eof = pix_accept && s_axis_video_tlast && (row_cnt == IMG_HEIGHT-1);

    // ---- core 實例 ----
    wire        c_done;
    wire [15:0] c_ll,c_lf,c_lh,c_rl,c_rf,c_rh;
    footprint_measure_core #(.IMG_WIDTH(IMG_WIDTH),.IMG_HEIGHT(IMG_HEIGHT),.X_MID(X_MID)) u_core (
        .clk(StreamClk), .rst_n(sStreamReset_n),
        .i_pixel(fg), .i_valid(pix_accept),
        .i_sof(core_sof), .i_eof(core_eof),
        .o_done(c_done),
        .o_left_len(c_ll),.o_left_ff(c_lf),.o_left_hl(c_lh),
        .o_right_len(c_rl),.o_right_ff(c_rf),.o_right_hl(c_rh)
    );

    // ---- 結果鎖存(StreamClk) ----
    reg [15:0] r_ll,r_lf,r_lh,r_rl,r_rf,r_rh;
    always @(posedge StreamClk) begin
        if (c_done) begin
            r_ll<=c_ll; r_lf<=c_lf; r_lh<=c_lh;
            r_rl<=c_rl; r_rf<=c_rf; r_rh<=c_rh;
        end
    end
    // done 跨時脈雙拍同步(StreamClk → AxiLiteClk)
    reg done_meta, done_sync;
    always @(posedge AxiLiteClk) begin
        if (!aAxiLiteReset_n) begin done_meta<=0; done_sync<=0; end
        else begin done_meta <= c_done; done_sync <= done_meta; end
    end

    // ---- AXI-Lite 寫(僅握手, 無可寫暫存器; 讓 Vivado 推斷完整 S_AXI) ----
    reg aw_hold, w_hold;
    assign s_axi_awready = !aw_hold;
    assign s_axi_wready  = !w_hold;
    assign s_axi_bresp   = 2'b00;
    wire aw_acc = s_axi_awvalid && s_axi_awready;
    wire w_acc  = s_axi_wvalid  && s_axi_wready;
    always @(posedge AxiLiteClk) begin
        if (!aAxiLiteReset_n) begin
            aw_hold<=0; w_hold<=0; s_axi_bvalid<=0;
        end else begin
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid<=0;
            if (aw_acc) aw_hold<=1;
            if (w_acc)  w_hold<=1;
            // AW 與 W 都到齊 → 回 B(不寫任何狀態, 結果暫存器為唯讀)
            if (!s_axi_bvalid && (aw_hold||aw_acc) && (w_hold||w_acc)) begin
                aw_hold<=0; w_hold<=0; s_axi_bvalid<=1;
            end
        end
    end

    // ---- AXI-Lite 讀 ----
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
                s_axi_rvalid <= 1'b1;
            end
        end
    end
endmodule
