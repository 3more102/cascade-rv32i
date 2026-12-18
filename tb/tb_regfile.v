//======================================================================
// tb_regfile.v -- unit test for the architectural register file
//
// Three properties matter here and each has a directed check:
//   * x0 reads as zero no matter what is written to it
//   * a normal write is visible on the next cycle
//   * a read in the same cycle as a write returns the new value
//     (write-first), which is what closes the WB->ID path
//======================================================================
`timescale 1ns / 1ps

module tb_regfile;

    reg         clk = 0;
    reg         rst_n = 0;
    reg  [4:0]  rs1_addr = 0, rs2_addr = 0, rd_addr = 0;
    reg  [31:0] rd_data = 0;
    reg         we = 0;
    wire [31:0] rs1_data, rs2_data;

    always #5 clk = ~clk;

    regfile dut (
        .clk(clk), .rst_n(rst_n),
        .rs1_addr(rs1_addr), .rs1_data(rs1_data),
        .rs2_addr(rs2_addr), .rs2_data(rs2_data),
        .we(we), .rd_addr(rd_addr), .rd_data(rd_data)
    );

    integer errors = 0;
    integer i;

    task expect;
        input [31:0] got, exp;
        input [127:0] what;
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("  MISMATCH %0s: got %08h expected %08h", what, got, exp);
            end
        end
    endtask

    initial begin
        $display("tb_regfile: x0, write/read, write-first bypass");
        @(negedge clk); rst_n = 1;

        // every register holds a distinct value
        for (i = 1; i < 32; i = i + 1) begin
            @(negedge clk);
            we = 1; rd_addr = i[4:0]; rd_data = 32'hA000_0000 + i;
        end
        @(negedge clk); we = 0;

        for (i = 1; i < 32; i = i + 1) begin
            rs1_addr = i[4:0]; #1;
            expect(rs1_data, 32'hA000_0000 + i, "readback");
        end

        // x0 stays zero even with a write in flight
        @(negedge clk);
        we = 1; rd_addr = 0; rd_data = 32'hDEAD_BEEF; rs1_addr = 0; #1;
        expect(rs1_data, 32'd0, "x0 during write");
        @(negedge clk); we = 0; rs1_addr = 0; #1;
        expect(rs1_data, 32'd0, "x0 after write");

        // write-first: the read port sees the value being written now
        @(negedge clk);
        we = 1; rd_addr = 7; rd_data = 32'h1234_5678;
        rs1_addr = 7; rs2_addr = 7; #1;
        expect(rs1_data, 32'h1234_5678, "bypass rs1");
        expect(rs2_data, 32'h1234_5678, "bypass rs2");
        @(negedge clk); we = 0; #1;
        expect(rs1_data, 32'h1234_5678, "committed value");

        // an unrelated read is unaffected by the bypass
        @(negedge clk);
        we = 1; rd_addr = 9; rd_data = 32'hFFFF_0000; rs1_addr = 8; #1;
        expect(rs1_data, 32'hA000_0008, "unrelated read");
        @(negedge clk); we = 0;

        // A held write must neither forward nor commit while reset is active.
        @(negedge clk);
        rst_n = 0; we = 1; rd_addr = 7; rd_data = 32'hdeadbeef;
        rs1_addr = 7; rs2_addr = 7; #1;
        expect(rs1_data, 32'd0, "reset rs1");
        expect(rs2_data, 32'd0, "reset rs2");
        @(negedge clk); we = 0; rst_n = 1; #1;
        expect(rs1_data, 32'd0, "reset discarded");

        if (errors == 0) $display("tb_regfile: PASS");
        else begin
            $display("tb_regfile: FAIL (%0d mismatches)", errors);
            $fatal;
        end
        $finish;
    end

endmodule
