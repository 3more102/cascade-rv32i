`timescale 1ns / 1ps
module uart_case #(parameter DIV=1)(output reg finished=0);
    reg clk=0, rst_n=0, valid=0;
    wire busy, tx;
    localparam [9:0] FRAME={1'b1,8'hA5,1'b0};
    integer bit_n, cycle;
    always #1 clk=~clk;
    uart_tx #(.CLK_HZ(DIV), .BAUD(1)) dut(clk,rst_n,valid,8'hA5,busy,tx);
    initial begin
        @(negedge clk); rst_n=1; valid=1;
        for (bit_n=0; bit_n<10; bit_n=bit_n+1)
            for (cycle=0; cycle<DIV; cycle=cycle+1) begin
                @(posedge clk); #0.1;
                if (busy !== 1'b1 || tx !== FRAME[bit_n])
                    $fatal(1,"DIV=%0d incorrect frame bit %0d cycle %0d",DIV,bit_n,cycle);
                @(negedge clk); valid=0;
            end
        @(posedge clk); #0.1;
        if (busy !== 0 || tx !== 1) $fatal(1,"DIV=%0d incorrect idle",DIV);
        finished=1;
    end
endmodule

module tb_uart;
    wire a,b,c;
    uart_case #(.DIV(1)) one(a);
    uart_case #(.DIV(434)) normal(b);
    uart_case #(.DIV(65537)) wide(c);
    initial begin wait(a && b && c); $display("PASS tb_uart: three complete 8N1 frames"); $finish; end
endmodule
