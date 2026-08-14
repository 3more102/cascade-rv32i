`timescale 1ns / 1ps
//======================================================================
// imm_gen.v -- immediate extraction and sign extension
//
// Selects the immediate format from the opcode alone, which is all the
// RV32I encoding needs. SYSTEM uses the I-format so that instr[31:20]
// lands in imm[11:0] as the CSR address.
//======================================================================
`include "cascade_defs.vh"

module imm_gen (
    input  wire [31:0] instr,
    output reg  [31:0] imm
);

    wire [6:0] opcode = instr[6:0];

    always @(*) begin
        case (opcode)
            // I-type
            `OP_LOAD, `OP_IMM, `OP_JALR, `OP_SYSTEM, `OP_FENCE:
                imm = {{20{instr[31]}}, instr[31:20]};

            // S-type
            `OP_STORE:
                imm = {{20{instr[31]}}, instr[31:25], instr[11:7]};

            // B-type
            `OP_BRANCH:
                imm = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};

            // U-type
            `OP_LUI, `OP_AUIPC:
                imm = {instr[31:12], 12'b0};

            // J-type
            `OP_JAL:
                imm = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

            default:
                imm = 32'd0;
        endcase
    end

endmodule
