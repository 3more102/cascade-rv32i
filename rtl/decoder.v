`timescale 1ns / 1ps
//======================================================================
// decoder.v -- RV32I + Zicsr instruction decoder (ID stage)
//
// Flat, purely combinational control decode. Every control signal the
// downstream stages need is produced here and then carried in the
// pipeline registers; no stage ever re-decodes the instruction.
//
// `use_rs1` / `use_rs2` drive the load-use interlock. `rs2_at_ex`
// distinguishes operands that must be ready in EX from a store's data
// operand, which is not consumed until MEM -- see hazard_unit.v.
//======================================================================
`include "cascade_defs.vh"

module decoder (
    input  wire [31:0] instr,

    output reg         rf_we,
    output reg  [3:0]  alu_op,
    output reg  [1:0]  alu_a_sel,
    output reg         alu_b_imm,
    output reg         mem_re,
    output reg         mem_we,
    output reg  [2:0]  wb_sel,
    output reg         branch,
    output reg         jal,
    output reg         jalr,
    output reg  [1:0]  csr_op,
    output reg         csr_uimm,
    output reg         use_rs1,
    output reg         use_rs2,
    output reg         rs2_at_ex,
    output reg         halt,
    output reg         illegal
);

    wire [6:0] opcode = instr[6:0];
    wire [2:0] funct3 = instr[14:12];
    wire [6:0] funct7 = instr[31:25];
    wire       bit30  = instr[30];

    // ALU op for OP-IMM / OP shared funct3 encoding.
    // For register-register ops bit30 selects SUB and SRA; for the
    // immediate forms only SRAI may set it.
    reg [3:0] arith_op;
    always @(*) begin
        case (funct3)
            3'b000: arith_op = `ALU_ADD;
            3'b001: arith_op = `ALU_SLL;
            3'b010: arith_op = `ALU_SLT;
            3'b011: arith_op = `ALU_SLTU;
            3'b100: arith_op = `ALU_XOR;
            3'b101: arith_op = `ALU_SRL;
            3'b110: arith_op = `ALU_OR;
            3'b111: arith_op = `ALU_AND;
        endcase
    end

    always @(*) begin
        // safe defaults: an unrecognised encoding retires as a NOP and
        // raises `illegal` so the testbench can catch decode holes.
        rf_we     = 1'b0;
        alu_op    = `ALU_ADD;
        alu_a_sel = `A_RS1;
        alu_b_imm = 1'b0;
        mem_re    = 1'b0;
        mem_we    = 1'b0;
        wb_sel    = `WB_ALU;
        branch    = 1'b0;
        jal       = 1'b0;
        jalr      = 1'b0;
        csr_op    = `CSR_NONE;
        csr_uimm  = 1'b0;
        use_rs1   = 1'b0;
        use_rs2   = 1'b0;
        rs2_at_ex = 1'b0;
        halt      = 1'b0;
        illegal   = 1'b0;

        case (opcode)
            `OP_LUI: begin
                rf_we     = 1'b1;
                alu_a_sel = `A_ZERO;
                alu_b_imm = 1'b1;
                alu_op    = `ALU_ADD;
            end

            `OP_AUIPC: begin
                rf_we     = 1'b1;
                alu_a_sel = `A_PC;
                alu_b_imm = 1'b1;
                alu_op    = `ALU_ADD;
            end

            `OP_JAL: begin
                rf_we  = 1'b1;
                wb_sel = `WB_PC4;
                jal    = 1'b1;
            end

            `OP_JALR: begin
                if (funct3 == 3'b000) begin
                    rf_we   = 1'b1;
                    wb_sel  = `WB_PC4;
                    jalr    = 1'b1;
                    use_rs1 = 1'b1;
                end else begin
                    illegal = 1'b1;
                end
            end

            `OP_BRANCH: begin
                case (funct3)
                    `F3_BEQ, `F3_BNE, `F3_BLT,
                    `F3_BGE, `F3_BLTU, `F3_BGEU: begin
                        branch    = 1'b1;
                        use_rs1   = 1'b1;
                        use_rs2   = 1'b1;
                        rs2_at_ex = 1'b1;
                    end
                    default: illegal = 1'b1;
                endcase
            end

            `OP_LOAD: begin
                case (funct3)
                    `F3_LB, `F3_LH, `F3_LW, `F3_LBU, `F3_LHU: begin
                        rf_we     = 1'b1;
                        mem_re    = 1'b1;
                        wb_sel    = `WB_MEM;
                        alu_b_imm = 1'b1;
                        alu_op    = `ALU_ADD;
                        use_rs1   = 1'b1;
                    end
                    default: illegal = 1'b1;
                endcase
            end

            `OP_STORE: begin
                case (funct3)
                    3'b000, 3'b001, 3'b010: begin
                        mem_we    = 1'b1;
                        alu_b_imm = 1'b1;
                        alu_op    = `ALU_ADD;
                        use_rs1   = 1'b1;
                        use_rs2   = 1'b1;
                        rs2_at_ex = 1'b0;   // store data is consumed in MEM
                    end
                    default: illegal = 1'b1;
                endcase
            end

            `OP_IMM: begin
                // shift-immediates must have a clean funct7
                if (((funct3 == 3'b001) && (funct7 != 7'b0000000)) ||
                    ((funct3 == 3'b101) && (funct7 != 7'b0000000) &&
                                           (funct7 != 7'b0100000))) begin
                    illegal = 1'b1;
                end else begin
                    rf_we     = 1'b1;
                    alu_b_imm = 1'b1;
                    use_rs1   = 1'b1;
                    alu_op    = ((funct3 == 3'b101) && bit30) ? `ALU_SRA : arith_op;
                end
            end

            `OP_REG: begin
                if (funct7 == `F7_MULDIV) begin
                    // RV32M: all eight funct3 encodings are defined.
                    // The result comes from the multi-cycle unit, so
                    // wb_sel steers past the ALU entirely.
                    rf_we     = 1'b1;
                    wb_sel    = `WB_MD;
                    use_rs1   = 1'b1;
                    use_rs2   = 1'b1;
                    rs2_at_ex = 1'b1;
                end else if ((funct7 != 7'b0000000) && (funct7 != 7'b0100000)) begin
                    illegal = 1'b1;
                end else if ((funct7 == 7'b0100000) &&
                             (funct3 != 3'b000) && (funct3 != 3'b101)) begin
                    illegal = 1'b1;
                end else begin
                    rf_we     = 1'b1;
                    use_rs1   = 1'b1;
                    use_rs2   = 1'b1;
                    rs2_at_ex = 1'b1;
                    if (bit30 && (funct3 == 3'b000))      alu_op = `ALU_SUB;
                    else if (bit30 && (funct3 == 3'b101)) alu_op = `ALU_SRA;
                    else                                  alu_op = arith_op;
                end
            end

            `OP_FENCE: begin
                // FENCE / FENCE.I retire as NOPs: single hart, no caches.
                if (funct3 != 3'b000 && funct3 != 3'b001) illegal = 1'b1;
            end

            `OP_SYSTEM: begin
                case (funct3)
                    3'b000: begin
                        // ECALL / EBREAK -- both stop the machine.
                        if ((instr[31:20] == 12'h000) || (instr[31:20] == 12'h001))
                            halt = 1'b1;
                        else
                            illegal = 1'b1;
                    end
                    3'b001, 3'b010, 3'b011: begin       // csrrw / csrrs / csrrc
                        rf_we   = 1'b1;
                        wb_sel  = `WB_CSR;
                        csr_op  = (funct3 == 3'b001) ? `CSR_RW :
                                  (funct3 == 3'b010) ? `CSR_RS : `CSR_RC;
                        use_rs1 = 1'b1;
                    end
                    3'b101, 3'b110, 3'b111: begin       // csrrwi / csrrsi / csrrci
                        rf_we    = 1'b1;
                        wb_sel   = `WB_CSR;
                        csr_op   = (funct3 == 3'b101) ? `CSR_RW :
                                   (funct3 == 3'b110) ? `CSR_RS : `CSR_RC;
                        csr_uimm = 1'b1;
                    end
                    default: illegal = 1'b1;
                endcase
            end

            default: illegal = 1'b1;
        endcase
    end

endmodule
