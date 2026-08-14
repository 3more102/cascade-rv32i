`timescale 1ns / 1ps
//======================================================================
// imem.v -- instruction memory (asynchronous read)
//
// Combinational read so that a fetch completes inside the IF stage and
// the IF/ID register captures the instruction directly. On FPGA this
// infers distributed memory (MLAB on Cyclone V, LUTRAM on 7-series),
// which is why the FPGA demo keeps its program small. A block-RAM
// variant would need a registered read and an extra fetch stage.
//
// INIT_HEX is a $readmemh image of word-aligned instructions.
//======================================================================
module imem #(
    parameter integer WORDS    = 1024,
    parameter integer AW       = 10,          // log2(WORDS)
    parameter         INIT_HEX = ""
) (
    input  wire [31:0] addr,
    output wire [31:0] rdata
);

    reg [31:0] mem [0:WORDS-1];
    integer    i;

    initial begin
        for (i = 0; i < WORDS; i = i + 1)
            mem[i] = 32'h0000_0013;           // fill with NOP
        if (INIT_HEX != "")
            $readmemh(INIT_HEX, mem);
    end

    assign rdata = mem[addr[AW+1:2]];

endmodule
