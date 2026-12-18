`timescale 1ns / 1ps
module tb_system_decode;
    reg [31:0] instr;
    wire stop, illegal, rf_we;
    integer imm, fields, failures;
    decoder dut (.instr(instr), .halt(stop), .illegal(illegal), .rf_we(rf_we));

    initial begin
        failures = 0;
        for (imm = 0; imm < 2; imm = imm + 1) begin
            for (fields = 0; fields < 1024; fields = fields + 1) begin
                // Enumerate every rs1/rd pair, holding funct3 at zero.
                instr = {imm[11:0], fields[9:5], 3'b000, fields[4:0], 7'h73};
                #1;
                if ({stop, illegal, rf_we} !== ((fields == 0) ? 3'b100 : 3'b010))
                    failures = failures + 1;
            end
        end
        instr = 32'h00200073; // unsupported privileged instruction
        #1;
        if ({stop, illegal, rf_we} !== 3'b010) failures = failures + 1;
        instr = 32'h340090f3; // valid CSRRW with nonzero rs1 and rd
        #1;
        if ({stop, illegal, rf_we} !== 3'b001) failures = failures + 1;
        if (failures != 0) $fatal(1, "%0d incorrect SYSTEM decodes", failures);
        $display("PASS");
        $finish;
    end
endmodule
