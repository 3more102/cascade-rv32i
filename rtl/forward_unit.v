`timescale 1ns / 1ps
//======================================================================
// forward_unit.v -- EX-stage operand bypass network
//
// Two producers can be in flight ahead of the instruction in EX:
//   EX/MEM  -- one instruction ahead, highest priority (most recent)
//   MEM/WB  -- two instructions ahead
//
// A load in EX/MEM is deliberately *not* a forwarding source: its data
// is still in the memory array at that point, so `mem_result` holds the
// address rather than the value. The hazard unit stalls for that case
// instead.
//
// That guard turns out to be redundant -- mutation testing shows the
// design still passes with it removed. The interlock already keeps
// every EX-stage consumer away from a load in EX/MEM, and the one
// consumer it lets through on purpose, a store's data operand, is
// re-bypassed in MEM anyway. It stays because the store-data path
// should not silently depend on that second bypass to be correct.
//
// x0 is excluded because a write to x0 is architecturally discarded.
//======================================================================
`include "cascade_defs.vh"

module forward_unit (
    input  wire [4:0] ex_rs1,
    input  wire [4:0] ex_rs2,

    input  wire       exmem_rf_we,
    input  wire       exmem_is_load,
    input  wire [4:0] exmem_rd,

    input  wire       memwb_rf_we,
    input  wire [4:0] memwb_rd,

    output reg  [1:0] fwd_a,
    output reg  [1:0] fwd_b
);

    wire exmem_ok = exmem_rf_we && !exmem_is_load && (exmem_rd != 5'd0);
    wire memwb_ok = memwb_rf_we &&                   (memwb_rd != 5'd0);

    always @(*) begin
        if      (exmem_ok && (exmem_rd == ex_rs1)) fwd_a = `FWD_EXMEM;
        else if (memwb_ok && (memwb_rd == ex_rs1)) fwd_a = `FWD_MEMWB;
        else                                       fwd_a = `FWD_NONE;
    end

    always @(*) begin
        if      (exmem_ok && (exmem_rd == ex_rs2)) fwd_b = `FWD_EXMEM;
        else if (memwb_ok && (memwb_rd == ex_rs2)) fwd_b = `FWD_MEMWB;
        else                                       fwd_b = `FWD_NONE;
    end

endmodule
