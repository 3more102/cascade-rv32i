`timescale 1ns / 1ps
//======================================================================
// regfile.v -- 32 x 32-bit architectural register file
//
// Two async read ports, one sync write port.
//
// x0 is hardwired to zero: writes to it are dropped and reads of it
// always return 0, so the decoder never has to special-case it.
//
// Reads are write-first (internally bypassed): an instruction in ID
// sees the value being written by the instruction in WB in the same
// cycle. That removes the need for a WB->ID forwarding path in the
// datapath proper.
//======================================================================
module regfile (
    input  wire        clk,
    input  wire        rst_n,

    input  wire [4:0]  rs1_addr,
    output wire [31:0] rs1_data,
    input  wire [4:0]  rs2_addr,
    output wire [31:0] rs2_data,

    input  wire        we,
    input  wire [4:0]  rd_addr,
    input  wire [31:0] rd_data
);

    reg [31:0] regs [0:31];
    integer    i;

    wire wr_en = rst_n && we && (rd_addr != 5'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 32; i = i + 1)
                regs[i] <= 32'd0;
        end else if (wr_en) begin
            regs[rd_addr] <= rd_data;
        end
    end

    // write-first bypass
    wire hit1 = wr_en && (rd_addr == rs1_addr);
    wire hit2 = wr_en && (rd_addr == rs2_addr);

    assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 : (hit1 ? rd_data : regs[rs1_addr]);
    assign rs2_data = (rs2_addr == 5'd0) ? 32'd0 : (hit2 ? rd_data : regs[rs2_addr]);

endmodule
