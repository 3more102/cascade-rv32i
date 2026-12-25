`timescale 1ns/1ps
// Standalone sequencing checks: operand capture, constant latency, reset abort.
module tb_mul_div;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n = 0, req = 0;
    reg [2:0] funct3 = 0;
    reg [31:0] a = 0, b = 0;
    wire done;
    wire [31:0] result;
    integer i;
    mul_div dut(.clk(clk), .rst_n(rst_n), .req(req), .funct3(funct3),
                .a(a), .b(b), .done(done), .result(result));

    task check;
        input [2:0] op;
        input [31:0] lhs, rhs, expected;
        input integer work_cycles;
        integer k;
        begin
            @(negedge clk);
            req = 1; funct3 = op; a = lhs; b = rhs;
            @(negedge clk);
            // EX forwarding can change after capture; req remains held.
            funct3 = ~op; a = ~lhs; b = ~rhs;
            for (k = 0; k < work_cycles; k = k + 1) begin
                if (done !== 1'b0) begin
                    $display("FAIL early done op=%0d cycle=%0d", op, k);
                    $finish;
                end
                @(negedge clk);
            end
            if (done !== 1'b1 || result !== expected) begin
                $display("FAIL completion op=%0d expected=%h actual=%h done=%b",
                         op, expected, result, done);
                $finish;
            end
            req = 0;
            @(negedge clk);
            if (done !== 1'b0) begin
                $display("FAIL done did not clear");
                $finish;
            end
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst_n = 1;
        check(3'b000, 32'd7, 32'd9, 32'd63, 1);
        check(3'b100, -32'd21, 32'd4, -32'd5, 32);
        check(3'b110, -32'd21, 32'd4, -32'd1, 32);
        // Abort an in-flight divide between rising edges.
        @(negedge clk);
        req = 1; funct3 = 3'b101; a = 32'd100; b = 32'd3;
        repeat (10) @(negedge clk);
        #1 rst_n = 0; req = 0;
        #2 rst_n = 1;
        // No stale completion should emerge from the aborted transaction.
        for (i = 0; i < 36; i = i + 1) begin
            @(negedge clk);
            if (done !== 1'b0) begin
                $display("FAIL stale completion after reset");
                $finish;
            end
        end
        check(3'b101, 32'd100, 32'd3, 32'd33, 32);
        check(3'b011, 32'hffffffff, 32'hffffffff, 32'hfffffffe, 1);
        $display("PASS mul_div capture, latency, reset abort, and restart");
        $finish;
    end
endmodule
