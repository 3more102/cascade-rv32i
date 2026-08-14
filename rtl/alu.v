`timescale 1ns / 1ps
//======================================================================
// alu.v -- RV32I arithmetic / logic unit
//
// Purely combinational. Shift amount is taken from b[4:0] as the ISA
// requires, so the same unit serves both register and immediate shifts.
//======================================================================
`include "cascade_defs.vh"

module alu (
    input  wire [3:0]  op,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg  [31:0] y
);

    wire signed [31:0] a_s = a;
    wire signed [31:0] b_s = b;
    wire        [4:0]  sh  = b[4:0];

    always @(*) begin
        case (op)
            `ALU_ADD : y = a + b;
            `ALU_SUB : y = a - b;
            `ALU_SLL : y = a << sh;
            `ALU_SLT : y = (a_s < b_s) ? 32'd1 : 32'd0;
            `ALU_SLTU: y = (a   < b  ) ? 32'd1 : 32'd0;
            `ALU_XOR : y = a ^ b;
            `ALU_SRL : y = a >> sh;
            `ALU_SRA : y = a_s >>> sh;
            `ALU_OR  : y = a | b;
            `ALU_AND : y = a & b;
            default  : y = a + b;
        endcase
    end

endmodule
