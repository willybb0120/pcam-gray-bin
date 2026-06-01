`timescale 1ns / 1ps
module tb_AXI_FootprintMeasure;
    localparam W=640, H=480;
    reg clk=0, rst_n=0;
    reg [23:0] s_tdata; reg s_tvalid, s_tuser, s_tlast;
    wire s_tready;
    wire [23:0] m_tdata; wire m_tvalid, m_tuser, m_tlast;
    reg  m_tready;
    reg [4:0] araddr; reg arvalid; wire arready;
    wire [31:0] rdata; wire [1:0] rresp; wire rvalid; reg rready;
    wire awready, wready, bvalid; wire [1:0] bresp;

    AXI_FootprintMeasure #(.IMG_WIDTH(W),.IMG_HEIGHT(H),.X_MID(320),.THRESHOLD(8'd128)) dut (
        .StreamClk(clk), .sStreamReset_n(rst_n),
        .s_axis_video_tready(s_tready), .s_axis_video_tdata(s_tdata),
        .s_axis_video_tvalid(s_tvalid), .s_axis_video_tuser(s_tuser), .s_axis_video_tlast(s_tlast),
        .m_axis_video_tready(m_tready), .m_axis_video_tdata(m_tdata),
        .m_axis_video_tvalid(m_tvalid), .m_axis_video_tuser(m_tuser), .m_axis_video_tlast(m_tlast),
        .AxiLiteClk(clk), .aAxiLiteReset_n(rst_n),
        // 寫通道未使用(tie-off)
        .s_axi_awaddr(5'd0), .s_axi_awvalid(1'b0), .s_axi_awready(awready),
        .s_axi_wdata(32'd0), .s_axi_wstrb(4'd0), .s_axi_wvalid(1'b0), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(1'b1),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );
    always #5 clk=~clk;

    reg [0:0] img [0:W*H-1];
    integer idx;
    reg [15:0] vals [0:5];
    reg [31:0] tmp;
    integer ptcount;
    reg done_flag;

    task axi_read(input [4:0] addr);
        begin
            @(posedge clk); araddr<=addr; arvalid<=1; rready<=1;
            wait (rvalid==1); tmp=rdata;
            @(posedge clk); arvalid<=0; rready<=0;
        end
    endtask

    // 透傳檢查: 計數透傳出的 valid 像素數
    always @(posedge clk) begin
        if (rst_n && m_tvalid) ptcount = ptcount + 1;
    end

    initial begin
        $readmemb("sim/footprint/input_files/input_IMG0001.txt", img);
        s_tvalid=0; s_tuser=0; s_tlast=0; s_tdata=0; m_tready=1;
        araddr=0; arvalid=0; rready=0; ptcount=0; done_flag=0;
        @(posedge clk); rst_n=0; @(posedge clk); rst_n=1;
        repeat (H+5) @(posedge clk);   // 等 core S_CLEAR 完成
        for (idx=0; idx<W*H; idx=idx+1) begin
            @(posedge clk);
            s_tvalid<=1;
            s_tdata <= img[idx] ? 24'hFFFFFF : 24'h000000;
            s_tuser <= (idx==0);
            s_tlast <= ((idx % W)==(W-1));
        end
        @(posedge clk); s_tvalid<=0; s_tuser<=0; s_tlast<=0;
        // 輪詢 STATUS.done 直到結果有效(掃描兩腳各~480列, 需約 1000+ cycle)
        tmp=0;
        while (tmp[0]==1'b0) axi_read(5'h00);
        $display("STATUS done=%0d", tmp[0]);
        axi_read(5'h04); vals[0]=tmp[15:0];
        axi_read(5'h08); vals[1]=tmp[15:0];
        axi_read(5'h0C); vals[2]=tmp[15:0];
        axi_read(5'h10); vals[3]=tmp[15:0];
        axi_read(5'h14); vals[4]=tmp[15:0];
        axi_read(5'h18); vals[5]=tmp[15:0];
        $display("RESULT,%0d,%0d,%0d,%0d,%0d,%0d",
                 vals[0],vals[1],vals[2],vals[3],vals[4],vals[5]);
        $display("PASSTHROUGH pixels=%0d (expect %0d)", ptcount, W*H);
        done_flag=1;
        $finish;
    end
    // watchdog: 本機 $finish 不跨 initial 中止, 用 done_flag 守衛避免假 TIMEOUT
    initial begin #40000000 if (!done_flag) $display("TIMEOUT"); $finish; end
endmodule
