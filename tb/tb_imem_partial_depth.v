`timescale 1ns / 1ps
module tb_imem_partial_depth;
    reg [31:0] addr = 0;
    wire [31:0] rdata;
    imem #(.WORDS(3), .AW(2)) dut(addr,rdata);
    initial begin
        #1;
        dut.mem[2] = 32'h00100093;
        addr = 8; #1;
        if (rdata !== 32'h00100093) $fatal(1, "last populated word");
        addr = 12; #1;
        if (rdata !== 32'h00000013) $fatal(1, "unused instruction slot must return NOP");
        addr = 24; #1;
        if (rdata !== 32'h00100093) $fatal(1, "high address alias changed");
        $display("PASS instruction memory partial depth");
        $finish;
    end
endmodule
