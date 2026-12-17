`timescale 1ns / 1ps
`default_nettype none

module tb_halt_side_effects;
    reg clk = 0;
    reg rst_n = 0;
    always #5 clk = !clk;
    wire [31:0] imem_addr;
    wire dmem_re, dmem_we, halt;
    reg [31:0] program [0:15];
    reg [31:0] stop_instruction;
    integer reads, writes, mode, cycle, failures;
    integer i;

    cascade_core dut (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(imem_addr), .imem_rdata(program[imem_addr[5:2]]),
        .dmem_addr(), .dmem_wdata(), .dmem_wstrb(),
        .dmem_re(dmem_re), .dmem_we(dmem_we), .dmem_rdata(32'h12345678),
        .halt(halt), .illegal_instr()
    );

    // Sample actual requests on the external data interface, not only retired
    // instructions. A post-stop request must not reach a bus peripheral.
    always @(posedge clk) begin
        if (!rst_n) begin
            reads <= 0;
            writes <= 0;
        end else begin
            if (dmem_re) reads <= reads + 1;
            if (dmem_we) writes <= writes + 1;
        end
    end

    initial begin
        failures = 0;
        for (mode = 0; mode < 6; mode = mode + 1) begin
            stop_instruction = (mode < 3) ? 32'h00000073 : 32'h00100073;
            for (i = 0; i < 16; i = i + 1) program[i] = 32'h00000013;
            program[0] = 32'h3402d073; // csrrwi x0, mscratch, 5
            program[1] = 32'h00002103; // lw x2, 0(x0)
            program[2] = 32'h00202223; // sw x2, 4(x0)
            program[3] = stop_instruction;
            case (mode % 3)
                0: program[4] = 32'h3403d073; // csrrwi x0, mscratch, 7
                1: program[5] = 32'h3403d073; // Same write, one slot later.
                2: program[4] = 32'h00802183; // lw x3, 8(x0)
            endcase
            program[6] = 32'h00202623; // sw x2, 12(x0)
            rst_n = 0;
            repeat (2) @(negedge clk);
            rst_n = 1;
            cycle = 0;
            while (!halt && cycle < 30) begin
                @(negedge clk);
                cycle = cycle + 1;
            end
            if (!halt) begin
                $display("FAIL: mode=%0d did not halt", mode);
                failures = failures + 1;
            end
            repeat (3) @(negedge clk);
            // Reading the actual CSR catches an EX-stage side effect that
            // never appeared in the retirement/commit log.
            if (reads !== 1 || writes !== 1 || dut.u_csr.mscratch !== 32'd5) begin
                $display("FAIL: mode=%0d reads=%0d writes=%0d mscratch=%h",
                         mode, reads, writes, dut.u_csr.mscratch);
                failures = failures + 1;
            end
        end
        if (failures == 0)
            $display("PASS: ECALL/EBREAK preserve only older CSR and data-bus operations (6 cases)");
        $finish;
    end
endmodule
`default_nettype wire
