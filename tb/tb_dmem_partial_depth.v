`timescale 1ns / 1ps
module tb_dmem_partial_depth;
    reg clk = 0, we = 0;
    reg [31:0] addr = 0, wdata = 32'hfedcba98;
    reg [3:0] wstrb = 4'b0101;
    wire [31:0] rdata;
    dmem #(.WORDS(3), .AW(2)) dut(clk,addr,wdata,wstrb,we,rdata);
    always #5 clk = ~clk;
    initial begin
        addr = 8; we = 1;
        @(negedge clk); we = 0; #1;
        if (rdata !== 32'h00dc0098) $fatal(1, "valid byte lanes");
        addr = 12; #1;
        if (rdata !== 0) $fatal(1, "unused slot must read as zero");
        we = 1;
        @(negedge clk); we = 0; #1;
        if (rdata !== 0) $fatal(1, "unused slot ignores writes");
        addr = 8; #1;
        if (rdata !== 32'h00dc0098) $fatal(1, "valid slot must remain intact");
        addr = 24; #1;
        if (rdata !== 32'h00dc0098) $fatal(1, "documented high address alias");
        $display("PASS dmem partial depth");
        $finish;
    end
endmodule
