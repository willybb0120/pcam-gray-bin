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
        $display("RESULT,%0d,%0d,%0d,%0d,%0d,%0d",
                 o_left_len,o_left_ff,o_left_hl,o_right_len,o_right_ff,o_right_hl);
        $finish;
    end
    initial begin #20000000 $display("TIMEOUT"); $finish; end
endmodule
