//======================================================================
// cascade_defs.vh -- shared encodings for the Cascade RV32IM core
//======================================================================
`ifndef CASCADE_DEFS_VH
`define CASCADE_DEFS_VH

// ---------------- RV32I major opcodes ----------------
`define OP_LUI      7'b0110111
`define OP_AUIPC    7'b0010111
`define OP_JAL      7'b1101111
`define OP_JALR     7'b1100111
`define OP_BRANCH   7'b1100011
`define OP_LOAD     7'b0000011
`define OP_STORE    7'b0100011
`define OP_IMM      7'b0010011
`define OP_REG      7'b0110011
`define OP_FENCE    7'b0001111
`define OP_SYSTEM   7'b1110011

// ---------------- ALU operations ----------------
`define ALU_ADD     4'd0
`define ALU_SUB     4'd1
`define ALU_SLL     4'd2
`define ALU_SLT     4'd3
`define ALU_SLTU    4'd4
`define ALU_XOR     4'd5
`define ALU_SRL     4'd6
`define ALU_SRA     4'd7
`define ALU_OR      4'd8
`define ALU_AND     4'd9

// ---------------- ALU operand A select ----------------
`define A_RS1       2'd0
`define A_PC        2'd1
`define A_ZERO      2'd2

// ---------------- Writeback source select ----------------
`define WB_ALU      3'd0
`define WB_MEM      3'd1
`define WB_PC4      3'd2
`define WB_CSR      3'd3
`define WB_MD       3'd4    // RV32M multiply/divide result

// ---------------- RV32M ----------------
// The M extension reuses OP_REG; funct7 tells it apart from base
// arithmetic, and funct3 selects one of the eight operations.
`define F7_MULDIV   7'b0000001
`define F3_MUL      3'b000
`define F3_MULH     3'b001
`define F3_MULHSU   3'b010
`define F3_MULHU    3'b011
`define F3_DIV      3'b100
`define F3_DIVU     3'b101
`define F3_REM      3'b110
`define F3_REMU     3'b111

// ---------------- CSR operations ----------------
`define CSR_NONE    2'd0
`define CSR_RW      2'd1
`define CSR_RS      2'd2
`define CSR_RC      2'd3

// ---------------- Forwarding mux select ----------------
`define FWD_NONE    2'd0
`define FWD_EXMEM   2'd1
`define FWD_MEMWB   2'd2

// ---------------- funct3 for loads/stores ----------------
`define F3_LB       3'b000
`define F3_LH       3'b001
`define F3_LW       3'b010
`define F3_LBU      3'b100
`define F3_LHU      3'b101

// ---------------- funct3 for branches ----------------
`define F3_BEQ      3'b000
`define F3_BNE      3'b001
`define F3_BLT      3'b100
`define F3_BGE      3'b101
`define F3_BLTU     3'b110
`define F3_BGEU     3'b111

// ---------------- CSR addresses implemented ----------------
`define CSR_MSCRATCH  12'h340
`define CSR_MTVEC     12'h305
`define CSR_MCYCLE    12'hB00
`define CSR_MINSTRET  12'hB02
`define CSR_MCYCLEH   12'hB80
`define CSR_MINSTRETH 12'hB82
`define CSR_MHARTID   12'hF14

// ---------------- Canonical NOP (addi x0, x0, 0) ----------------
`define NOP_INSTR   32'h0000_0013

`endif // CASCADE_DEFS_VH
