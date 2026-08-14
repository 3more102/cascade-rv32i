`timescale 1ns / 1ps
//======================================================================
// cascade_fpga_top.v -- board-level wrapper for the Cascade SoC
//
// Adds the two things a real board needs and simulation does not: a
// reset synchroniser, and a UART transmitter behind the character port.
//
// The instruction and data images are elaborated from $readmemh files,
// so reprogramming the demo is a rebuild of syn/fpga_demo.s rather than
// an edit to this file. Memories are kept small because both are
// asynchronous-read (see imem.v), which maps to distributed RAM.
//======================================================================
module cascade_fpga_top #(
    parameter integer CLK_HZ     = 50_000_000,
    parameter integer BAUD       = 115200,
    parameter integer IMEM_WORDS = 512,
    parameter integer IMEM_AW    = 9,
    parameter integer DMEM_WORDS = 256,
    parameter integer DMEM_AW    = 8,
    parameter         IMEM_HEX   = "fpga_demo.imem.hex",
    parameter         DMEM_HEX   = "fpga_demo.dmem.hex"
) (
    input  wire       clk,
    input  wire       rst_n,          // active-low push button
    output wire       uart_tx,
    output wire [7:0] led
);

    //------------------------------------------------------------------
    // reset synchroniser: assert asynchronously, release on a clock edge
    //------------------------------------------------------------------
    reg [2:0] rst_sync;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) rst_sync <= 3'b000;
        else        rst_sync <= {rst_sync[1:0], 1'b1};
    end
    wire srst_n = rst_sync[2];

    //------------------------------------------------------------------
    // SoC
    //------------------------------------------------------------------
    wire       tx_valid, tx_busy;
    wire [7:0] tx_data;

    cascade_soc #(
        .IMEM_WORDS (IMEM_WORDS),
        .IMEM_AW    (IMEM_AW),
        .DMEM_WORDS (DMEM_WORDS),
        .DMEM_AW    (DMEM_AW),
        .IMEM_HEX   (IMEM_HEX),
        .DMEM_HEX   (DMEM_HEX)
    ) u_soc (
        .clk           (clk),
        .rst_n         (srst_n),
        .tx_valid      (tx_valid),
        .tx_data       (tx_data),
        .tx_busy       (tx_busy),
        .led           (led),
        .halt          (),
        .illegal_instr ()
    );

    //------------------------------------------------------------------
    // UART
    //------------------------------------------------------------------
    uart_tx #(
        .CLK_HZ (CLK_HZ),
        .BAUD   (BAUD)
    ) u_uart (
        .clk   (clk),
        .rst_n (srst_n),
        .valid (tx_valid),
        .data  (tx_data),
        .busy  (tx_busy),
        .tx    (uart_tx)
    );

endmodule
