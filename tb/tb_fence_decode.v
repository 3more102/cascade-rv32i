`timescale 1ns/1ps
module tb_fence_decode;
    reg [31:0] instr;
    wire illegal, rf_we;
    integer i;
    integer failures = 0;
    decoder dut(.instr(instr), .illegal(illegal), .rf_we(rf_we));
    initial begin
        for (i=0; i<8; i=i+1) begin
            instr = {17'b0,i[2:0],5'b0,7'h0f};
            #1;
            if ({illegal, rf_we} !== (i < 2 ? 2'b00 : 2'b10)) begin
                $display("Wrong FENCE class funct3=%0d", i);
                failures = failures + 1;
            end
        end
        if (failures) $fatal(1, "%0d failures", failures);
        $display("PASS all eight FENCE opcode funct3 values");
        $finish;
    end
endmodule
