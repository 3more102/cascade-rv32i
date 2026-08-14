`timescale 1ns / 1ps
//======================================================================
// mul_div.v -- RV32M multiply / divide unit (EX stage, multi-cycle)
//
// Latency
// -------
//   MUL/MULH/MULHSU/MULHU   3 cycles in EX  (2 stall cycles)
//   DIV/DIVU/REM/REMU      34 cycles in EX (33 stall cycles)
//
// The multiply is a single `*` left for the synthesiser to map (DSP
// blocks on both FPGA targets). It is given its own register-to-register
// path -- operands are latched on `start`, the product is latched a
// cycle later -- so the widest combinational arc in the design does not
// also have to carry the EX result mux and the EX/MEM setup time.
//
// The divider is a plain radix-2 restoring divider over the operand
// magnitudes, with the signs reapplied at the end. 32 iterations, one
// quotient bit per cycle, constant latency regardless of operand values.
//
// Operands are captured on the first request cycle and never re-read,
// and that is load-bearing rather than tidiness. Stalling EX starves
// EX/MEM into bubbles, so a producer that was being forwarded into
// `a`/`b` walks off the end of the bypass network while this unit is
// still running: EX/MEM one cycle, MEM/WB the next, retired after that.
// ID/EX is frozen, so the rs1/rs2 values latched there are the ones read
// from the register file *before* that producer wrote back -- stale. By
// the second stall cycle there is, in general, no correct source for the
// operands left anywhere in the pipeline. The request cycle is the one
// cycle on which they are guaranteed right, and it is the only one the
// unit looks at.
//======================================================================

module mul_div (
    input  wire        clk,
    input  wire        rst_n,

    // Level-held request, not a pulse: it stays asserted for every cycle
    // EX holds a mul/div whose result is not ready. Only the S_IDLE
    // branch acts on it, so it is self-limiting -- the operand capture
    // below happens exactly once per instruction.
    input  wire        req,
    input  wire [2:0]  funct3,     // selects the eight RV32M operations
    input  wire [31:0] a,          // rs1, already forwarded
    input  wire [31:0] b,          // rs2, already forwarded

    output wire        done,       // result valid this cycle
    output reg  [31:0] result
);

    localparam [1:0] S_IDLE = 2'd0,
                     S_MUL  = 2'd1,
                     S_DIV  = 2'd2,
                     S_DONE = 2'd3;

    // funct3 encoding: 0xx = multiply family, 1xx = divide family
    wire is_div = funct3[2];

    //------------------------------------------------------------------
    // operand capture
    //------------------------------------------------------------------
    reg [1:0]  state;
    reg [2:0]  f3_r;
    reg [31:0] b_r;        // divisor, kept only for the div-by-zero test

    // Signedness of each multiply operand:
    //   000 MUL      low half, signedness irrelevant
    //   001 MULH     signed   x signed
    //   010 MULHSU   signed   x unsigned
    //   011 MULHU    unsigned x unsigned
    wire a_signed = (funct3 != 3'b011);
    wire b_signed = (funct3[1] == 1'b0);

    // Divide works on magnitudes; DIV/REM are signed, DIVU/REMU are not.
    wire div_signed = (funct3 == 3'b100) || (funct3 == 3'b110);
    wire [31:0] mag_a = (div_signed && a[31]) ? (~a + 32'd1) : a;
    wire [31:0] mag_b = (div_signed && b[31]) ? (~b + 32'd1) : b;

    //------------------------------------------------------------------
    // multiply: one 33x33 signed product covers all four variants
    //------------------------------------------------------------------
    reg  signed [32:0] mul_a_r, mul_b_r;
    reg         [63:0] prod_r;
    wire signed [65:0] prod = mul_a_r * mul_b_r;

    //------------------------------------------------------------------
    // divide: radix-2 restoring, one bit per iteration
    //------------------------------------------------------------------
    reg  [31:0] q;          // quotient, shifted in from the bottom
    reg  [32:0] r;          // running remainder; invariant r < divisor
    reg  [31:0] n;          // dividend, shifted out from the top
    reg  [31:0] d;          // divisor magnitude
    reg  [5:0]  cnt;
    reg         sign_q, sign_r;

    wire [32:0] r_shift = {r[31:0], n[31]};
    wire        ge      = (r_shift >= {1'b0, d});
    wire [32:0] r_next  = ge ? (r_shift - {1'b0, d}) : r_shift;

    //------------------------------------------------------------------
    // sequencer
    //------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state   <= S_IDLE;
            f3_r    <= 3'd0;
            b_r     <= 32'd0;
            mul_a_r <= 33'sd0;
            mul_b_r <= 33'sd0;
            prod_r  <= 64'd0;
            q       <= 32'd0;
            r       <= 33'd0;
            n       <= 32'd0;
            d       <= 32'd0;
            cnt     <= 6'd0;
            sign_q  <= 1'b0;
            sign_r  <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (req) begin
                        f3_r    <= funct3;
                        b_r     <= b;

                        mul_a_r <= $signed({a_signed & a[31], a});
                        mul_b_r <= $signed({b_signed & b[31], b});

                        q       <= 32'd0;
                        r       <= 33'd0;
                        n       <= mag_a;
                        d       <= mag_b;
                        cnt     <= 6'd32;
                        // quotient sign is the xor of the operand signs;
                        // the remainder always takes the dividend's sign
                        sign_q  <= div_signed && (a[31] ^ b[31]);
                        sign_r  <= div_signed && a[31];

                        state   <= is_div ? S_DIV : S_MUL;
                    end
                end

                S_MUL: begin
                    prod_r <= prod[63:0];
                    state  <= S_DONE;
                end

                S_DIV: begin
                    q   <= {q[30:0], ge};
                    r   <= r_next;
                    n   <= {n[30:0], 1'b0};
                    cnt <= cnt - 6'd1;
                    if (cnt == 6'd1) state <= S_DONE;
                end

                S_DONE: begin
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    assign done = (state == S_DONE);

    //------------------------------------------------------------------
    // result selection
    //------------------------------------------------------------------
    // Division by zero returns an all-ones quotient, which the loop does
    // not produce on its own, so the quotient needs an explicit override.
    // The *remainder* needs none: with d = 0 the loop subtracts nothing
    // and shifts the dividend straight through, so r ends up holding the
    // dividend magnitude and the sign fixup below restores it exactly.
    //
    // Signed overflow -- DIV(-2^31, -1) -- needs no special case either.
    // |-2^31| is 0x80000000, the quotient magnitude comes out 0x80000000,
    // and both operand signs are set so no negation is applied; the
    // required -2^31 falls out. REM of the same pair yields 0 as it must.
    wire div_by_zero = (b_r == 32'd0);

    wire [31:0] quotient  = sign_q ? (~q      + 32'd1) : q;
    wire [31:0] remainder = sign_r ? (~r[31:0] + 32'd1) : r[31:0];

    always @(*) begin
        case (f3_r)
            3'b000:  result = prod_r[31:0];                 // MUL
            3'b001:  result = prod_r[63:32];                // MULH
            3'b010:  result = prod_r[63:32];                // MULHSU
            3'b011:  result = prod_r[63:32];                // MULHU
            3'b100:  result = div_by_zero ? 32'hFFFF_FFFF   // DIV
                                          : quotient;
            3'b101:  result = div_by_zero ? 32'hFFFF_FFFF   // DIVU
                                          : quotient;
            default: result = remainder;                    // REM / REMU
        endcase
    end

endmodule
