//======================================================================
// tb_alu.v -- randomised unit test for the ALU
//
// Checks the DUT against an independently written behavioural model
// over directed corner cases plus random vectors. The corner list is
// deliberately loaded with the values that break naive shift and
// signed-compare implementations.
//======================================================================
`timescale 1ns / 1ps
`include "cascade_defs.vh"

module tb_alu;

    reg  [3:0]  op;
    reg  [31:0] a, b;
    wire [31:0] y;

    alu dut (.op(op), .a(a), .b(b), .y(y));

    integer errors = 0;
    integer i, j, k;

    reg [31:0] corners [0:9];
    initial begin
        corners[0] = 32'h0000_0000;
        corners[1] = 32'h0000_0001;
        corners[2] = 32'hFFFF_FFFF;
        corners[3] = 32'h8000_0000;
        corners[4] = 32'h7FFF_FFFF;
        corners[5] = 32'h0000_001F;
        corners[6] = 32'h0000_0020;
        corners[7] = 32'hFFFF_8000;
        corners[8] = 32'h5A5A_5A5A;
        corners[9] = 32'hA5A5_A5A5;
    end

    function [31:0] model;
        input [3:0]  o;
        input [31:0] x;
        input [31:0] z;
        reg signed [31:0] xs, zs;
        begin
            xs = x; zs = z;
            case (o)
                `ALU_ADD : model = x + z;
                `ALU_SUB : model = x - z;
                `ALU_SLL : model = x << z[4:0];
                `ALU_SLT : model = (xs < zs) ? 32'd1 : 32'd0;
                `ALU_SLTU: model = (x  < z ) ? 32'd1 : 32'd0;
                `ALU_XOR : model = x ^ z;
                `ALU_SRL : model = x >> z[4:0];
                `ALU_SRA : model = xs >>> z[4:0];
                `ALU_OR  : model = x | z;
                `ALU_AND : model = x & z;
                default  : model = x + z;
            endcase
        end
    endfunction

    task check;
        begin
            #1;
            if (y !== model(op, a, b)) begin
                errors = errors + 1;
                if (errors < 20)
                    $display("  MISMATCH op=%0d a=%08h b=%08h  dut=%08h exp=%08h",
                             op, a, b, y, model(op, a, b));
            end
        end
    endtask

    initial begin
        $display("tb_alu: exhaustive corners + random vectors");

        for (k = 0; k <= 9; k = k + 1) begin
            for (i = 0; i <= 9; i = i + 1) begin
                for (j = 0; j <= 9; j = j + 1) begin
                    op = k[3:0]; a = corners[i]; b = corners[j];
                    check;
                end
            end
        end

        for (i = 0; i < 20000; i = i + 1) begin
            op = $random % 10;
            op = (op < 0) ? -op : op;
            a  = $random;
            b  = $random;
            check;
        end

        if (errors == 0) $display("tb_alu: PASS");
        else begin
            $display("tb_alu: FAIL (%0d mismatches)", errors);
            $fatal;
        end
        $finish;
    end

endmodule
