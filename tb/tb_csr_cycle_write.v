`timescale 1ns/1ps
`include "cascade_defs.vh"
module tb_csr_cycle_write;
    reg clk=0, rst_n=0, access=0, wr_en=0;
    reg [11:0] addr=`CSR_MCYCLE;
    reg [31:0] wdata=0;
    wire [31:0] rdata;
    integer errors=0;
    always #5 clk=~clk;
    csr_file dut(clk,rst_n,1'b0,access,addr,`CSR_RW,wdata,wr_en,rdata);
    task write_csr;
        input [11:0] target;
        input [31:0] value;
        begin
            addr=target; wdata=value; access=1; wr_en=1;
            @(negedge clk);
            access=0; wr_en=0;
        end
    endtask
    task expect_csr;
        input [11:0] target;
        input [31:0] value;
        begin
            addr=target; #1;
            if (rdata !== value) begin
                $display("CSR %h got %h expected %h", target,rdata,value);
                errors=errors+1;
            end
        end
    endtask
    initial begin
        @(negedge clk); rst_n=1;
        write_csr(`CSR_MCYCLE, 32'hffffffff);
        write_csr(`CSR_MCYCLE, 32'h00000020);
        expect_csr(`CSR_MCYCLEH, 0);
        expect_csr(`CSR_MCYCLE, 'h20);
        write_csr(`CSR_MCYCLEH, 32'h12345678);
        expect_csr(`CSR_MCYCLE, 'h20);
        expect_csr(`CSR_MCYCLEH, 'h12345678);
        @(negedge clk);
        expect_csr(`CSR_MCYCLE, 'h21);
        write_csr(`CSR_MCYCLE, 32'hffffffff);
        @(negedge clk);
        expect_csr(`CSR_MCYCLE, 0);
        expect_csr(`CSR_MCYCLEH, 'h12345679);
        if (errors != 0) $fatal(1,"%0d counter checks failed",errors);
        $display("PASS: mcycle CSR write precedence and natural rollover");
        $finish;
    end
endmodule
