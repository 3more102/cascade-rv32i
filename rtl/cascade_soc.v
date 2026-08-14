`timescale 1ns / 1ps
//======================================================================
// cascade_soc.v -- core + Harvard memories + memory-mapped I/O
//
// Address map (data side; instruction fetch has its own space)
//   0x0000_0000 .. DMEM_WORDS*4-1   data RAM (aliases above that)
//   0x8000_0000                     W: character out (UART transmit)
//   0x8000_0004                     R: status, bit0 = transmitter busy
//   0x8000_0008                     R/W: eight-bit LED output register
//
// Anything with address bit 31 set is I/O; everything else is RAM. One
// bit of decode keeps the MEM stage combinational path short.
//======================================================================
`include "cascade_defs.vh"

module cascade_soc #(
    parameter integer IMEM_WORDS = 1024,
    parameter integer IMEM_AW    = 10,
    parameter integer DMEM_WORDS = 1024,
    parameter integer DMEM_AW    = 10,
    parameter         IMEM_HEX   = "",
    parameter         DMEM_HEX   = ""
) (
    input  wire        clk,
    input  wire        rst_n,

    // character output port
    output wire        tx_valid,
    output wire [7:0]  tx_data,
    input  wire        tx_busy,

    // LED output register
    output reg  [7:0]  led,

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

    wire [31:0] imem_addr, imem_rdata;
    wire [31:0] dmem_addr, dmem_wdata, core_rdata;
    wire [3:0]  dmem_wstrb;
    wire        dmem_we, dmem_re;

    cascade_core u_core (
        .clk           (clk),
        .rst_n         (rst_n),
        .imem_addr     (imem_addr),
        .imem_rdata    (imem_rdata),
        .dmem_addr     (dmem_addr),
        .dmem_wdata    (dmem_wdata),
        .dmem_wstrb    (dmem_wstrb),
        .dmem_we       (dmem_we),
        .dmem_re       (dmem_re),
        .dmem_rdata    (core_rdata),
        .halt          (halt),
        .illegal_instr (illegal_instr)
`ifdef CASCADE_TRACE
        ,
        .rvfi_valid     (rvfi_valid),
        .rvfi_pc        (rvfi_pc),
        .rvfi_insn      (rvfi_insn),
        .rvfi_rd_we     (rvfi_rd_we),
        .rvfi_rd        (rvfi_rd),
        .rvfi_rd_wdata  (rvfi_rd_wdata),
        .rvfi_mem_we    (rvfi_mem_we),
        .rvfi_mem_addr  (rvfi_mem_addr),
        .rvfi_mem_wdata (rvfi_mem_wdata),
        .rvfi_mem_wstrb (rvfi_mem_wstrb)
`endif
    );

    imem #(
        .WORDS    (IMEM_WORDS),
        .AW       (IMEM_AW),
        .INIT_HEX (IMEM_HEX)
    ) u_imem (
        .addr  (imem_addr),
        .rdata (imem_rdata)
    );

    // ---------------- data-side decode ----------------
    wire is_io = dmem_addr[31];

    wire [31:0] ram_rdata;
    dmem #(
        .WORDS    (DMEM_WORDS),
        .AW       (DMEM_AW),
        .INIT_HEX (DMEM_HEX)
    ) u_dmem (
        .clk   (clk),
        .addr  (dmem_addr),
        .wdata (dmem_wdata),
        .wstrb (dmem_wstrb),
        .we    (dmem_we && !is_io),
        .rdata (ram_rdata)
    );

    // ---------------- memory-mapped I/O ----------------
    wire io_hit_tx  = is_io && (dmem_addr[7:0] == 8'h00);
    wire io_hit_sts = is_io && (dmem_addr[7:0] == 8'h04);
    wire io_hit_led = is_io && (dmem_addr[7:0] == 8'h08);

    assign tx_valid = dmem_we && io_hit_tx && dmem_wstrb[0];
    assign tx_data  = dmem_wdata[7:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)                              led <= 8'd0;
        else if (dmem_we && io_hit_led && dmem_wstrb[0]) led <= dmem_wdata[7:0];
    end

    wire [31:0] io_rdata = io_hit_sts ? {31'd0, tx_busy}  :
                           io_hit_led ? {24'd0, led}      : 32'd0;

    assign core_rdata = is_io ? io_rdata : ram_rdata;

endmodule
