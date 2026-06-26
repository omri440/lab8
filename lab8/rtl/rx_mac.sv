/**
 * rx_mac.sv - Lab 8 RX message assembler (10-byte sliding buffer).
 *
 * Lab 8 RX only needs one message type: {Wxxx,Vyyy} (10 chars) for RGF
 * writes. Newest byte enters at slot 0, oldest at slot 9, so when the
 * frame is complete msg[9]=='{' and msg[0]=='}'.
 *
 * The pulse fires one cycle after the last byte lands so the parser
 * sees the fully-shifted buffer.
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module rx_mac (
    input  logic       clk,
    input  logic       rst_n,

    input  logic [7:0] rx_byte,
    input  logic       byte_ready,

    output logic [7:0] msg [MSG_LEN_RGF-1:0],
    output logic       is_msg
);

    logic byte_ready_d;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            byte_ready_d <= 1'b0;
            for (int i = 0; i < MSG_LEN_RGF; i++) msg[i] <= 8'h00;
        end else begin
            byte_ready_d <= byte_ready;
            if (byte_ready) begin
                for (int i = MSG_LEN_RGF-1; i > 0; i--) msg[i] <= msg[i-1];
                msg[0] <= rx_byte;
            end
        end
    end

    assign is_msg = byte_ready_d &&
                    (msg[MSG_LEN_RGF-1] == CHAR_LBRACE) &&
                    (msg[0]             == CHAR_RBRACE);

endmodule
