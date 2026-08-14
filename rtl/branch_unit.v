`timescale 1ns / 1ps
//======================================================================
// branch_unit.v -- conditional branch comparator (EX stage)
//
// Operates on the *forwarded* operands, so a branch can consume a
// result produced by either of the two immediately preceding
// instructions without stalling.
//======================================================================
`include "cascade_defs.vh"

module branch_unit (
    input  wire [2:0]  funct3,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg         take
);

    wire signed [31:0] a_s = a;
    wire signed [31:0] b_s = b;

    wire eq  = (a == b);
    wire lt  = (a_s < b_s);
    wire ltu = (a   < b  );

    always @(*) begin
        case (funct3)
            `F3_BEQ : take =  eq;
            `F3_BNE : take = !eq;
            `F3_BLT : take =  lt;
            `F3_BGE : take = !lt;
            `F3_BLTU: take =  ltu;
            `F3_BGEU: take = !ltu;
            default : take = 1'b0;
        endcase
    end

endmodule
