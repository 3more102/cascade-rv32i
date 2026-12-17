`timescale 1ns / 1ps
//======================================================================
// cascade_core.v -- Cascade: a 5-stage in-order RV32IM(+Zicsr) core
//
//   IF  | ID  | EX  | MEM | WB
//   ----+-----+-----+-----+----
//   PC  | dec | alu | ld/ | reg
//   fet | rf  | br  | st  | wr
//
// Design points
//   * Full EX-stage bypass from EX/MEM and MEM/WB, plus a write-first
//     register file that closes the WB->ID path inside the regfile.
//   * Two stall sources: the load-use interlock, and a multi-cycle EX
//     for RV32M multiply/divide. Store *data* operands are exempt from
//     the former and use a MEM/WB -> MEM bypass instead.
//   * Static not-taken control flow; branches and jumps resolve in EX
//     for a fixed 2-cycle taken penalty.
//   * Harvard memories with combinational reads (see imem.v/dmem.v).
//
// Define CASCADE_TRACE to expose the RVFI-style retirement trace used
// by the co-simulation testbench. It is compiled out for synthesis.
//======================================================================
`include "cascade_defs.vh"

module cascade_core #(
    parameter [31:0] RESET_PC = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,

    // instruction fetch port (combinational read)
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    // data port (combinational read, synchronous write)
    output wire [31:0] dmem_addr,
    output wire [31:0] dmem_wdata,
    output wire [3:0]  dmem_wstrb,
    output wire        dmem_we,
    output wire        dmem_re,
    input  wire [31:0] dmem_rdata,

    // status
    output wire        halt,
    output wire        illegal_instr
`ifdef CASCADE_TRACE
    ,
    output wire        rvfi_valid,
    output wire [31:0] rvfi_pc,
    output wire [31:0] rvfi_insn,
    output wire        rvfi_rd_we,
    output wire [4:0]  rvfi_rd,
    output wire [31:0] rvfi_rd_wdata,
    output wire        rvfi_mem_we,
    output wire [31:0] rvfi_mem_addr,
    output wire [31:0] rvfi_mem_wdata,
    output wire [3:0]  rvfi_mem_wstrb
`endif
);

    //==================================================================
    // forward declarations for backward-flowing control
    //==================================================================
    wire        stall_if;     // freeze PC + IF/ID
    wire        stall_id;     // bubble ID/EX (load-use)
    wire        stall_ex;     // hold ID/EX, bubble EX/MEM (multi-cycle EX)
    wire        flush;
    wire [31:0] ex_target;
    reg         halted;
    wire        halting;

    //==================================================================
    // IF -- fetch
    //==================================================================
    reg  [31:0] pc;
    wire [31:0] pc_plus4 = pc + 32'd4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)          pc <= RESET_PC;
        else if (halting)    pc <= pc;
        else if (flush)      pc <= ex_target;
        else if (!stall_if)  pc <= pc_plus4;
    end

    assign imem_addr = pc;

    //==================================================================
    // IF/ID
    //==================================================================
    reg        if_id_valid;
    reg [31:0] if_id_pc;
    reg [31:0] if_id_instr;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            if_id_valid <= 1'b0;
            if_id_pc    <= 32'd0;
            if_id_instr <= `NOP_INSTR;
        end else if (!halting) begin
            if (flush) begin
                if_id_valid <= 1'b0;
                if_id_pc    <= 32'd0;
                if_id_instr <= `NOP_INSTR;
            end else if (!stall_if) begin
                if_id_valid <= 1'b1;
                if_id_pc    <= pc;
                if_id_instr <= imem_rdata;
            end
        end
    end

    //==================================================================
    // ID -- decode and register read
    //==================================================================
    wire [4:0] id_rs1 = if_id_instr[19:15];
    wire [4:0] id_rs2 = if_id_instr[24:20];
    wire [4:0] id_rd  = if_id_instr[11: 7];
    wire [2:0] id_f3  = if_id_instr[14:12];

    wire        id_rf_we;
    wire [3:0]  id_alu_op;
    wire [1:0]  id_alu_a_sel;
    wire        id_alu_b_imm;
    wire        id_mem_re;
    wire        id_mem_we;
    wire [2:0]  id_wb_sel;
    wire        id_branch;
    wire        id_jal;
    wire        id_jalr;
    wire [1:0]  id_csr_op;
    wire        id_csr_uimm;
    wire        id_use_rs1;
    wire        id_use_rs2;
    wire        id_rs2_at_ex;
    wire        id_halt;
    wire        id_illegal;

    decoder u_decoder (
        .instr     (if_id_instr),
        .rf_we     (id_rf_we),
        .alu_op    (id_alu_op),
        .alu_a_sel (id_alu_a_sel),
        .alu_b_imm (id_alu_b_imm),
        .mem_re    (id_mem_re),
        .mem_we    (id_mem_we),
        .wb_sel    (id_wb_sel),
        .branch    (id_branch),
        .jal       (id_jal),
        .jalr      (id_jalr),
        .csr_op    (id_csr_op),
        .csr_uimm  (id_csr_uimm),
        .use_rs1   (id_use_rs1),
        .use_rs2   (id_use_rs2),
        .rs2_at_ex (id_rs2_at_ex),
        .halt      (id_halt),
        .illegal   (id_illegal)
    );

    wire [31:0] id_imm;
    imm_gen u_imm_gen (.instr(if_id_instr), .imm(id_imm));

    wire [31:0] id_rs1_val, id_rs2_val;
    wire        wb_rf_we;
    wire [4:0]  wb_rd;
    wire [31:0] wb_data;

    regfile u_regfile (
        .clk      (clk),
        .rst_n    (rst_n),
        .rs1_addr (id_rs1),
        .rs1_data (id_rs1_val),
        .rs2_addr (id_rs2),
        .rs2_data (id_rs2_val),
        .we       (wb_rf_we),
        .rd_addr  (wb_rd),
        .rd_data  (wb_data)
    );

    //==================================================================
    // ID/EX
    //==================================================================
    reg        ex_valid;
    reg [31:0] ex_pc;
    reg [31:0] ex_rs1_val, ex_rs2_val, ex_imm;
    reg [4:0]  ex_rs1, ex_rs2, ex_rd;
    reg [2:0]  ex_f3;
    reg        ex_rf_we;
    reg [3:0]  ex_alu_op;
    reg [1:0]  ex_alu_a_sel;
    reg        ex_alu_b_imm;
    reg        ex_mem_re, ex_mem_we;
    reg [2:0]  ex_wb_sel;
    reg        ex_branch, ex_jal, ex_jalr;
    reg [1:0]  ex_csr_op;
    reg        ex_csr_uimm;
    reg        ex_halt, ex_illegal;
`ifdef CASCADE_TRACE
    reg [31:0] ex_instr;
`endif

    // A bubble carries no architectural side effects. It is kept in its
    // own synchronous branch rather than folded in with the reset: the
    // two look identical in simulation, but sharing the branch would
    // make a synthesiser treat `flush` and `stall_id` as asynchronous
    // resets on every ID/EX register.
    wire ex_bubble = flush || stall_id;

    // `stall_ex` outranks the bubble: when a multi-cycle unit still owns
    // EX, the instruction sitting there must not be disturbed, so ID/EX
    // holds its contents rather than taking either a bubble or new work.
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_valid     <= 1'b0;
            ex_rf_we     <= 1'b0;
            ex_mem_re    <= 1'b0;
            ex_mem_we    <= 1'b0;
            ex_branch    <= 1'b0;
            ex_jal       <= 1'b0;
            ex_jalr      <= 1'b0;
            ex_csr_op    <= `CSR_NONE;
            ex_halt      <= 1'b0;
            ex_illegal   <= 1'b0;
            ex_rd        <= 5'd0;
            ex_rs1       <= 5'd0;
            ex_rs2       <= 5'd0;
            ex_pc        <= 32'd0;
            ex_rs1_val   <= 32'd0;
            ex_rs2_val   <= 32'd0;
            ex_imm       <= 32'd0;
            ex_f3        <= 3'd0;
            ex_alu_op    <= `ALU_ADD;
            ex_alu_a_sel <= `A_RS1;
            ex_alu_b_imm <= 1'b0;
            ex_wb_sel    <= `WB_ALU;
            ex_csr_uimm  <= 1'b0;
`ifdef CASCADE_TRACE
            ex_instr     <= `NOP_INSTR;
`endif
        end else if (stall_ex) begin
            // hold -- EX is still busy with what it already has
        end else if (ex_bubble) begin
            ex_valid     <= 1'b0;
            ex_rf_we     <= 1'b0;
            ex_mem_re    <= 1'b0;
            ex_mem_we    <= 1'b0;
            ex_branch    <= 1'b0;
            ex_jal       <= 1'b0;
            ex_jalr      <= 1'b0;
            ex_csr_op    <= `CSR_NONE;
            ex_halt      <= 1'b0;
            ex_illegal   <= 1'b0;
            ex_rd        <= 5'd0;
            ex_rs1       <= 5'd0;
            ex_rs2       <= 5'd0;
            ex_pc        <= 32'd0;
            ex_rs1_val   <= 32'd0;
            ex_rs2_val   <= 32'd0;
            ex_imm       <= 32'd0;
            ex_f3        <= 3'd0;
            ex_alu_op    <= `ALU_ADD;
            ex_alu_a_sel <= `A_RS1;
            ex_alu_b_imm <= 1'b0;
            ex_wb_sel    <= `WB_ALU;
            ex_csr_uimm  <= 1'b0;
`ifdef CASCADE_TRACE
            ex_instr     <= `NOP_INSTR;
`endif
        end else if (!halting) begin
            ex_valid     <= if_id_valid;
            ex_pc        <= if_id_pc;
            ex_rs1_val   <= id_rs1_val;
            ex_rs2_val   <= id_rs2_val;
            ex_imm       <= id_imm;
            ex_rs1       <= id_rs1;
            ex_rs2       <= id_rs2;
            ex_rd        <= id_rd;
            ex_f3        <= id_f3;
            ex_rf_we     <= id_rf_we    && if_id_valid;
            ex_alu_op    <= id_alu_op;
            ex_alu_a_sel <= id_alu_a_sel;
            ex_alu_b_imm <= id_alu_b_imm;
            ex_mem_re    <= id_mem_re   && if_id_valid;
            ex_mem_we    <= id_mem_we   && if_id_valid;
            ex_wb_sel    <= id_wb_sel;
            ex_branch    <= id_branch   && if_id_valid;
            ex_jal       <= id_jal      && if_id_valid;
            ex_jalr      <= id_jalr     && if_id_valid;
            ex_csr_op    <= if_id_valid ? id_csr_op : `CSR_NONE;
            ex_csr_uimm  <= id_csr_uimm;
            ex_halt      <= id_halt     && if_id_valid;
            ex_illegal   <= id_illegal  && if_id_valid;
`ifdef CASCADE_TRACE
            ex_instr     <= if_id_instr;
`endif
        end
    end

    //==================================================================
    // EX -- bypass, ALU, branch resolution, CSR
    //==================================================================
    // Bypass sources. Both are pipeline registers whose update logic
    // lives with their own stage further down; they are declared here
    // because the EX operand muxes are their first consumer.
    reg  [31:0] mem_result;       // EX/MEM: resolved value or store address
    reg  [31:0] wb_value;         // MEM/WB: final writeback value

    wire [1:0]  fwd_a, fwd_b;
    wire        mem_rf_we;        // EX/MEM
    wire        mem_is_load;
    wire [4:0]  mem_rd;
    wire        wbs_rf_we;        // MEM/WB
    wire [4:0]  wbs_rd;

    forward_unit u_forward (
        .ex_rs1        (ex_rs1),
        .ex_rs2        (ex_rs2),
        .exmem_rf_we   (mem_rf_we),
        .exmem_is_load (mem_is_load),
        .exmem_rd      (mem_rd),
        .memwb_rf_we   (wbs_rf_we),
        .memwb_rd      (wbs_rd),
        .fwd_a         (fwd_a),
        .fwd_b         (fwd_b)
    );

    reg [31:0] op_a_fwd, op_b_fwd;
    always @(*) begin
        case (fwd_a)
            `FWD_EXMEM: op_a_fwd = mem_result;
            `FWD_MEMWB: op_a_fwd = wb_value;
            default:    op_a_fwd = ex_rs1_val;
        endcase
    end
    always @(*) begin
        case (fwd_b)
            `FWD_EXMEM: op_b_fwd = mem_result;
            `FWD_MEMWB: op_b_fwd = wb_value;
            default:    op_b_fwd = ex_rs2_val;
        endcase
    end

    reg [31:0] alu_a;
    always @(*) begin
        case (ex_alu_a_sel)
            `A_PC   : alu_a = ex_pc;
            `A_ZERO : alu_a = 32'd0;
            default : alu_a = op_a_fwd;
        endcase
    end
    wire [31:0] alu_b = ex_alu_b_imm ? ex_imm : op_b_fwd;

    wire [31:0] alu_y;
    alu u_alu (.op(ex_alu_op), .a(alu_a), .b(alu_b), .y(alu_y));

    wire br_cond;
    branch_unit u_branch (
        .funct3 (ex_f3),
        .a      (op_a_fwd),
        .b      (op_b_fwd),
        .take   (br_cond)
    );

    wire        take_branch = ex_valid && ((ex_branch && br_cond) || ex_jal || ex_jalr);
    wire [31:0] br_target   = ex_pc + ex_imm;
    wire [31:0] jalr_target = (op_a_fwd + ex_imm) & ~32'd1;
    assign      ex_target   = ex_jalr ? jalr_target : br_target;

    // ---- RV32M multiply / divide ----
    // The unit owns EX for several cycles. `start` fires only on the
    // first of them; `stall_ex` holds the instruction in place until
    // `md_done`, at which point the result joins the normal EX result
    // mux and the pipeline moves on.
    wire        ex_is_md = (ex_wb_sel == `WB_MD);
    wire        md_done;
    wire [31:0] md_result;

    // Level-held request: true for every cycle EX holds a mul/div whose
    // result is not ready. The unit latches operands on the first such
    // cycle and ignores the request while it is working, so this doubles
    // as the busy signal that drives the interlock.
    wire        md_busy = ex_valid && ex_is_md && !md_done;

    mul_div u_mul_div (
        .clk    (clk),
        .rst_n  (rst_n),
        .req    (md_busy),
        .funct3 (ex_f3),
        .a      (op_a_fwd),
        .b      (op_b_fwd),
        .done   (md_done),
        .result (md_result)
    );

    // ---- CSR ----
    wire [31:0] csr_rdata;
    // A halt already in MEM is older than this EX instruction. Suppress
    // the CSR side effect before that halt reaches WB and raises halting.
    wire        csr_access  = ex_valid && (ex_csr_op != `CSR_NONE) &&
                              !(mem_valid && mem_halt) && !halting;
    wire [31:0] csr_wdata   = ex_csr_uimm ? {27'd0, ex_rs1} : op_a_fwd;
    // csrrs/csrrc with a zero source field must not write the CSR
    wire        csr_wr_en   = (ex_csr_op == `CSR_RW) ? 1'b1 : (ex_rs1 != 5'd0);
    wire        retire;

    csr_file u_csr (
        .clk    (clk),
        .rst_n  (rst_n),
        .retire (retire),
        .access (csr_access),
        .addr   (ex_imm[11:0]),
        .op     (ex_csr_op),
        .wdata  (csr_wdata),
        .wr_en  (csr_wr_en),
        .rdata  (csr_rdata)
    );

    // resolve everything except memory data before EX/MEM
    reg [31:0] ex_result;
    always @(*) begin
        case (ex_wb_sel)
            `WB_PC4 : ex_result = ex_pc + 32'd4;
            `WB_CSR : ex_result = csr_rdata;
            `WB_MD  : ex_result = md_result;
            default : ex_result = alu_y;
        endcase
    end

    //==================================================================
    // EX/MEM
    //==================================================================
    reg        mem_valid;
    reg [31:0] mem_pc;
    reg [31:0] mem_rs2_val;
    reg [4:0]  mem_rs2;
    reg [2:0]  mem_f3;
    reg        mem_rf_we_r, mem_re_r, mem_we_r;
    reg [4:0]  mem_rd_r;
    reg [2:0]  mem_wb_sel;
    reg        mem_halt, mem_illegal;
`ifdef CASCADE_TRACE
    reg [31:0] mem_instr;
`endif

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_valid   <= 1'b0;
            mem_result  <= 32'd0;
            mem_pc      <= 32'd0;
            mem_rs2_val <= 32'd0;
            mem_rs2     <= 5'd0;
            mem_f3      <= 3'd0;
            mem_rf_we_r <= 1'b0;
            mem_re_r    <= 1'b0;
            mem_we_r    <= 1'b0;
            mem_rd_r    <= 5'd0;
            mem_wb_sel  <= `WB_ALU;
            mem_halt    <= 1'b0;
            mem_illegal <= 1'b0;
`ifdef CASCADE_TRACE
            mem_instr   <= `NOP_INSTR;
`endif
        end else if (stall_ex) begin
            // EX is occupied for more cycles, so nothing retires behind
            // it. Only the signals with architectural side effects have
            // to be cleared; the datapath contents are don't-care while
            // `mem_valid` is low.
            mem_valid   <= 1'b0;
            mem_rf_we_r <= 1'b0;
            mem_re_r    <= 1'b0;
            mem_we_r    <= 1'b0;
            mem_rd_r    <= 5'd0;
            mem_halt    <= 1'b0;
            mem_illegal <= 1'b0;
`ifdef CASCADE_TRACE
            mem_instr   <= `NOP_INSTR;
`endif
        end else if (!halting) begin
            mem_valid   <= ex_valid;
            mem_result  <= ex_result;
            mem_pc      <= ex_pc;
            mem_rs2_val <= op_b_fwd;
            mem_rs2     <= ex_rs2;
            mem_f3      <= ex_f3;
            mem_rf_we_r <= ex_rf_we;
            mem_re_r    <= ex_mem_re;
            mem_we_r    <= ex_mem_we;
            mem_rd_r    <= ex_rd;
            mem_wb_sel  <= ex_wb_sel;
            mem_halt    <= ex_halt;
            mem_illegal <= ex_illegal;
`ifdef CASCADE_TRACE
            mem_instr   <= ex_instr;
`endif
        end
    end

    assign mem_rf_we   = mem_rf_we_r;
    assign mem_is_load = mem_re_r;
    assign mem_rd      = mem_rd_r;

    //==================================================================
    // MEM -- store alignment, load extension
    //==================================================================
    // Store-data bypass: a store's rs2 is consumed here, one stage
    // later than an EX operand, so a value produced by the immediately
    // preceding instruction (now in WB) is caught without a stall.
    wire        store_fwd = mem_we_r && wbs_rf_we && (wbs_rd != 5'd0) &&
                            (wbs_rd == mem_rs2);
    wire [31:0] store_val = store_fwd ? wb_value : mem_rs2_val;

    wire [1:0]  boff = mem_result[1:0];

    reg [3:0]  st_strb;
    reg [31:0] st_data;
    always @(*) begin
        case (mem_f3)
            3'b000: begin                                  // sb
                st_strb = 4'b0001 << boff;
                st_data = {4{store_val[7:0]}};
            end
            3'b001: begin                                  // sh
                st_strb = boff[1] ? 4'b1100 : 4'b0011;
                st_data = {2{store_val[15:0]}};
            end
            default: begin                                 // sw
                st_strb = 4'b1111;
                st_data = store_val;
            end
        endcase
    end

    assign dmem_addr  = mem_result;
    assign dmem_wdata = st_data;
    assign dmem_wstrb = st_strb;
    assign dmem_we    = mem_valid && mem_we_r && !halting;
    assign dmem_re    = mem_valid && mem_re_r && !halting;

    reg [7:0] ld_byte;
    always @(*) begin
        case (boff)
            2'd0: ld_byte = dmem_rdata[ 7: 0];
            2'd1: ld_byte = dmem_rdata[15: 8];
            2'd2: ld_byte = dmem_rdata[23:16];
            2'd3: ld_byte = dmem_rdata[31:24];
        endcase
    end
    wire [15:0] ld_half = boff[1] ? dmem_rdata[31:16] : dmem_rdata[15:0];

    reg [31:0] load_data;
    always @(*) begin
        case (mem_f3)
            `F3_LB : load_data = {{24{ld_byte[7]}},  ld_byte};
            `F3_LBU: load_data = {24'd0,             ld_byte};
            `F3_LH : load_data = {{16{ld_half[15]}}, ld_half};
            `F3_LHU: load_data = {16'd0,             ld_half};
            default: load_data = dmem_rdata;
        endcase
    end

    wire [31:0] mem_wb_value = (mem_wb_sel == `WB_MEM) ? load_data : mem_result;

    //==================================================================
    // MEM/WB
    //==================================================================
    reg        wb_valid;
    reg [31:0] wb_pc;
    reg        wb_rf_we_r;
    reg [4:0]  wb_rd_r;
    reg        wb_halt, wb_illegal;
`ifdef CASCADE_TRACE
    reg [31:0] wb_instr;
    reg        wb_mem_we;
    reg [31:0] wb_mem_addr, wb_mem_wdata;
    reg [3:0]  wb_mem_wstrb;
`endif

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_valid   <= 1'b0;
            wb_value   <= 32'd0;
            wb_pc      <= 32'd0;
            wb_rf_we_r <= 1'b0;
            wb_rd_r    <= 5'd0;
            wb_halt    <= 1'b0;
            wb_illegal <= 1'b0;
`ifdef CASCADE_TRACE
            wb_instr     <= `NOP_INSTR;
            wb_mem_we    <= 1'b0;
            wb_mem_addr  <= 32'd0;
            wb_mem_wdata <= 32'd0;
            wb_mem_wstrb <= 4'd0;
`endif
        end else if (!halting) begin
            wb_valid   <= mem_valid;
            wb_value   <= mem_wb_value;
            wb_pc      <= mem_pc;
            wb_rf_we_r <= mem_rf_we_r;
            wb_rd_r    <= mem_rd_r;
            wb_halt    <= mem_halt;
            wb_illegal <= mem_illegal;
`ifdef CASCADE_TRACE
            wb_instr     <= mem_instr;
            wb_mem_we    <= mem_valid && mem_we_r;
            wb_mem_addr  <= mem_result;
            wb_mem_wdata <= st_data;
            wb_mem_wstrb <= st_strb;
`endif
        end
    end

    assign wbs_rf_we = wb_rf_we_r;
    assign wbs_rd    = wb_rd_r;

    //==================================================================
    // WB -- architectural commit
    //==================================================================
    assign wb_rf_we = wb_valid && wb_rf_we_r && !halted;
    assign wb_rd    = wb_rd_r;
    assign wb_data  = wb_value;

    assign retire   = wb_valid && !halted;

    // The machine stops when ECALL/EBREAK commits. `halting` also kills
    // the data-memory requests of the instruction sitting in MEM behind
    // it, which is younger in program order and must not take effect.
    assign halting = halted || (wb_valid && wb_halt);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) halted <= 1'b0;
        else if (wb_valid && wb_halt) halted <= 1'b1;
    end

    assign halt          = halted;
    assign illegal_instr = wb_valid && wb_illegal && !halted;

    //==================================================================
    // hazard control
    //==================================================================
    hazard_unit u_hazard (
        .id_use_rs1     (id_use_rs1 && if_id_valid),
        .id_use_rs2     (id_use_rs2 && if_id_valid),
        .id_rs2_at_ex   (id_rs2_at_ex),
        .id_rs1         (id_rs1),
        .id_rs2         (id_rs2),
        .ex_valid       (ex_valid),
        .ex_mem_re      (ex_mem_re),
        .ex_rd          (ex_rd),
        .ex_md_busy     (md_busy),
        .ex_take_branch (take_branch),
        .stall_if       (stall_if),
        .stall_id       (stall_id),
        .stall_ex       (stall_ex),
        .flush          (flush)
    );

    //==================================================================
    // retirement trace (verification only)
    //==================================================================
`ifdef CASCADE_TRACE
    assign rvfi_valid     = wb_valid && !halted;
    assign rvfi_pc        = wb_pc;
    assign rvfi_insn      = wb_instr;
    assign rvfi_rd_we     = wb_rf_we_r && (wb_rd_r != 5'd0);
    assign rvfi_rd        = wb_rd_r;
    assign rvfi_rd_wdata  = wb_value;
    assign rvfi_mem_we    = wb_mem_we;
    assign rvfi_mem_addr  = wb_mem_addr;
    assign rvfi_mem_wdata = wb_mem_wdata;
    assign rvfi_mem_wstrb = wb_mem_wstrb;
`endif

endmodule
