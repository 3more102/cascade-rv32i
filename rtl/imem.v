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
    parameter integer AW       = 10,          // enough index bits for WORDS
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

    // Retain upper address aliases, but return the fill NOP for index holes.
    wire [AW-1:0] word_index = addr[AW+1:2];
    assign rdata = ({1'b0, word_index} < WORDS) ? mem[word_index] : 32'h0000_0013;

endmodule
