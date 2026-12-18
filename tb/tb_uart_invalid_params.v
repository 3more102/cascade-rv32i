`timescale 1ns/1ps
module tb_uart_invalid_params;
    parameter integer CLK_HZ=12, BAUD=4;
    reg clk=0, rst_n=0, valid=0;
    wire busy, tx;
    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) dut(
        .clk(clk), .rst_n(rst_n), .valid(valid), .data(8'h01), .busy(busy), .tx(tx));
    always #5 clk=~clk;
    initial begin
        @(negedge clk); rst_n=1; valid=1;
        @(negedge clk); valid=0;
        if (!busy || tx) $fatal(1, "start bit missing");
        repeat (3) @(negedge clk);
        if (!busy || !tx) $fatal(1, "data bit missing");
        repeat (27) @(negedge clk);
        if (busy || !tx) $fatal(1, "stop bit did not complete");
        $display("PASS valid UART control");
        $finish;
    end
endmodule
