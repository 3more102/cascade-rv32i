`timescale 1ns / 1ps
//======================================================================
// uart_tx.v -- 8N1 UART transmitter
//
// One start bit, eight data bits LSB first, one stop bit. `busy` is
// held from the cycle a byte is accepted until the stop bit completes,
// so software polls the status register before writing the next byte.
//
// CLK_HZ / BAUD are elaborated into an integer divider; pick a pair
// that divides cleanly to keep the bit period error small.
//======================================================================
module uart_tx #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD   = 115200
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       valid,
    input  wire [7:0] data,
    output reg        busy,
    output reg        tx
);

    // A nonpositive or sub-cycle bit period cannot be represented.
    generate
        if (BAUD <= 0 || CLK_HZ < BAUD) begin : invalid_rate
            initial $fatal(1, "UART requires 0 < BAUD <= CLK_HZ");
        end
    endgenerate
    localparam integer DIV = (BAUD > 0) ? CLK_HZ / BAUD : 0;

    reg [15:0] cnt;
    reg [3:0]  bit_idx;
    reg [9:0]  shifter;      // {stop, data[7:0], start}

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt     <= 16'd0;
            bit_idx <= 4'd0;
            shifter <= 10'h3FF;
            busy    <= 1'b0;
            tx      <= 1'b1;
        end else if (!busy) begin
            tx <= 1'b1;
            if (valid) begin
                shifter <= {1'b1, data, 1'b0};
                cnt     <= 16'd0;
                bit_idx <= 4'd0;
                busy    <= 1'b1;
                tx      <= 1'b0;               // start bit
            end
        end else begin
            if (cnt == DIV[15:0] - 16'd1) begin
                cnt <= 16'd0;
                if (bit_idx == 4'd9) begin
                    busy <= 1'b0;
                    tx   <= 1'b1;
                end else begin
                    bit_idx <= bit_idx + 4'd1;
                    tx      <= shifter[bit_idx + 4'd1];
                end
            end else begin
                cnt <= cnt + 16'd1;
            end
        end
    end

endmodule
