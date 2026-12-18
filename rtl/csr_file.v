`timescale 1ns / 1ps
//======================================================================
// csr_file.v -- minimal Zicsr control/status registers
//
// Implemented:
//   0xB00/0xB80  mcycle   / mcycleh    free-running cycle counter
//   0xB02/0xB82  minstret / minstreth  retired instruction counter
//   0x340        mscratch              scratch, fully read/write
//   0x305        mtvec                 read/write (no trap logic yet)
//   0xF14        mhartid               reads 0
//
// Accesses happen in EX. That is safe because an instruction that has
// reached EX can no longer be flushed -- only ID and IF are killed by a
// taken branch -- so a CSR write in EX is never speculative.
//
// mcycle/minstret are the two counters the testbench uses to report
// cycles-per-instruction, so they are wired to real events: mcycle
// counts every cycle out of reset, minstret counts WB-stage retires.
//======================================================================
`include "cascade_defs.vh"

module csr_file (
    input  wire        clk,
    input  wire        rst_n,

    input  wire        retire,          // an instruction committed in WB

    input  wire        access,          // CSR instruction in EX
    input  wire [11:0] addr,
    input  wire [1:0]  op,
    input  wire [31:0] wdata,
    input  wire        wr_en,           // csrrs/csrrc with rs1==x0 must not write
    output reg  [31:0] rdata
);

    reg [63:0] mcycle;
    reg [63:0] minstret;
    reg [31:0] mscratch;
    reg [31:0] mtvec;

    // ---------------- read ----------------
    always @(*) begin
        case (addr)
            `CSR_MCYCLE   : rdata = mcycle[31:0];
            `CSR_MCYCLEH  : rdata = mcycle[63:32];
            `CSR_MINSTRET : rdata = minstret[31:0];
            `CSR_MINSTRETH: rdata = minstret[63:32];
            `CSR_MSCRATCH : rdata = mscratch;
            `CSR_MTVEC    : rdata = mtvec;
            `CSR_MHARTID  : rdata = 32'd0;
            default       : rdata = 32'd0;
        endcase
    end

    // ---------------- write ----------------
    reg [31:0] next;
    always @(*) begin
        case (op)
            `CSR_RW : next = wdata;
            `CSR_RS : next = rdata |  wdata;
            `CSR_RC : next = rdata & ~wdata;
            default : next = rdata;
        endcase
    end

    wire do_wr = access && wr_en;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mcycle   <= 64'd0;
            minstret <= 64'd0;
            mscratch <= 32'd0;
            mtvec    <= 32'd0;
        end else begin
            // An explicit write replaces one half of the pre-edge counter.
            // In particular a low-word write must not propagate a carry
            // from the discarded increment into the preserved high word.
            if (do_wr && addr == `CSR_MCYCLE)
                mcycle <= {mcycle[63:32], next};
            else if (do_wr && addr == `CSR_MCYCLEH)
                mcycle <= {next, mcycle[31:0]};
            else
                mcycle <= mcycle + 64'd1;
            if (retire)
                minstret <= minstret + 64'd1;

            if (do_wr) begin
                case (addr)
                    `CSR_MSCRATCH : mscratch      <= next;
                    `CSR_MTVEC    : mtvec         <= next;
                    `CSR_MINSTRET : minstret[31:0]  <= next;
                    `CSR_MINSTRETH: minstret[63:32] <= next;
                    default       : ;   // read-only or unimplemented: ignore
                endcase
            end
        end
    end

endmodule
