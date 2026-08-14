`timescale 1ns / 1ps
//======================================================================
// hazard_unit.v -- pipeline interlock and control-flow flush
//
// Load-use interlock
// -----------------
// A load produces its result at the end of MEM, one cycle too late for
// a consumer sitting in EX. When the instruction in ID needs a register
// that the load in EX will write, we freeze PC and IF/ID for one cycle
// and inject a bubble into ID/EX.
//
// Store-data exemption
// --------------------
// A store's rs2 operand is not consumed until MEM, one full stage after
// the address operand. So `lw x5,0(x1)` immediately followed by
// `sw x5,0(x2)` does *not* need to stall -- the value is caught by a
// dedicated MEM/WB -> MEM bypass in the datapath. Only the address
// operand (rs1) of a store can force a stall. `rs2_at_ex` from the
// decoder is what carries that distinction.
//
// Control hazards
// ---------------
// Branches and jumps resolve in EX under a static not-taken policy.
// A taken transfer kills the two instructions behind it (the ones in
// ID and IF), costing 2 cycles. The instruction in EX itself is never
// killed, so EX-stage side effects such as CSR writes are safe.
//======================================================================
module hazard_unit (
    // consumer in ID
    input  wire       id_use_rs1,
    input  wire       id_use_rs2,
    input  wire       id_rs2_at_ex,
    input  wire [4:0] id_rs1,
    input  wire [4:0] id_rs2,

    // producer in EX
    input  wire       ex_valid,
    input  wire       ex_mem_re,
    input  wire [4:0] ex_rd,

    // resolved control transfer from EX
    input  wire       ex_take_branch,

    output wire       stall,
    output wire       flush
);

    wire load_in_ex = ex_valid && ex_mem_re && (ex_rd != 5'd0);

    wire hit_rs1 = id_use_rs1 && (id_rs1 == ex_rd);
    wire hit_rs2 = id_use_rs2 && id_rs2_at_ex && (id_rs2 == ex_rd);

    assign stall = load_in_ex && (hit_rs1 || hit_rs2);
    assign flush = ex_take_branch;

endmodule
