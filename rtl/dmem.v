`timescale 1ns / 1ps
//======================================================================
// dmem.v -- data memory, byte-enabled, asynchronous read
//
// Read is combinational so load data is available inside MEM; write is
// synchronous with per-byte enables so sb/sh/sw share one port.
// Write data must already be rotated into the correct byte lane by the
// caller (see the store aligner in cascade_core).
//======================================================================
module dmem #(
    parameter integer WORDS    = 1024,
    parameter integer AW       = 10,          // enough index bits to address WORDS
    parameter         INIT_HEX = ""
) (
    input  wire        clk,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    input  wire [3:0]  wstrb,
    input  wire        we,
    output wire [31:0] rdata
);

    reg [31:0] mem [0:WORDS-1];
    integer    i;

    initial begin
        for (i = 0; i < WORDS; i = i + 1)
            mem[i] = 32'd0;
        if (INIT_HEX != "")
            $readmemh(INIT_HEX, mem);
    end

    wire [AW-1:0] widx = addr[AW+1:2];

    // Upper address bits still alias; holes within the index range do not.
    wire in_range = {1'b0, widx} < WORDS;

    always @(posedge clk) begin
        if (we && in_range) begin
            if (wstrb[0]) mem[widx][ 7: 0] <= wdata[ 7: 0];
            if (wstrb[1]) mem[widx][15: 8] <= wdata[15: 8];
            if (wstrb[2]) mem[widx][23:16] <= wdata[23:16];
            if (wstrb[3]) mem[widx][31:24] <= wdata[31:24];
        end
    end

    assign rdata = in_range ? mem[widx] : 32'd0;

endmodule
