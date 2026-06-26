/**
 * tx_mac.sv - Lab 8 byte-oriented UART transmitter with CTS backpressure.
 *
 * The sequencer hands us one full message (up to MSG_BYTES bytes) and
 * the byte count; the MAC then shifts each byte out 8N1 at the baud
 * pulse rate. Between bytes we check CTS - if the PC asserts CTS-high
 * (active low input, so cts_n_sync = 1 means "not clear to send") we
 * pause at byte boundaries.
 *
 * Interface:
 *   - start    : 1-cycle pulse with msg/len valid on that edge
 *   - msg      : flat byte vector, byte 0 is sent first
 *   - len      : how many bytes to send (1..MSG_BYTES)
 *   - busy     : high while a frame is in flight
 *   - done     : 1-cycle pulse when the last stop bit completes
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module tx_mac #(
    parameter int MSG_BYTES = 16
) (
    input  logic                       clk,
    input  logic                       rst_n,
    input  logic                       baud_pulse,
    input  logic                       cts_ok,        // 1 = OK to send

    input  logic                       start,
    input  logic [MSG_BYTES*8-1:0]     msg,
    input  logic [$clog2(MSG_BYTES+1)-1:0] len,

    output logic                       tx_line,
    output logic                       busy,
    output logic                       done
);

    typedef enum logic [1:0] { IDLE, GAP, BIT, GAP_END } state_t;
    state_t state;

    logic [MSG_BYTES*8-1:0]      msg_q;
    logic [$clog2(MSG_BYTES):0]  byte_idx;
    logic [$clog2(MSG_BYTES+1)-1:0] len_q;
    logic [3:0]                  bit_idx;          // 0=start, 1..8=data, 9=stop
    logic [7:0]                  cur_byte;

    assign cur_byte = msg_q[byte_idx*8 +: 8];
    assign busy     = (state != IDLE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= IDLE;
            tx_line  <= 1'b1;
            byte_idx <= '0;
            bit_idx  <= '0;
            msg_q    <= '0;
            len_q    <= '0;
            done     <= 1'b0;
        end else begin
            done <= 1'b0;

            unique case (state)
                IDLE: begin
                    tx_line <= 1'b1;
                    if (start) begin
                        msg_q    <= msg;
                        len_q    <= len;
                        byte_idx <= '0;
                        bit_idx  <= '0;
                        state    <= GAP;          // wait for CTS + baud
                    end
                end

                // Inter-byte gap: hold idle high. Honour CTS here so we
                // never split a byte mid-shift; we only pause on byte
                // boundaries.
                GAP: begin
                    tx_line <= 1'b1;
                    if (baud_pulse && cts_ok) begin
                        bit_idx <= '0;
                        state   <= BIT;
                    end
                end

                BIT: begin
                    if (baud_pulse) begin
                        unique case (bit_idx)
                            4'd0: tx_line <= 1'b0;                 // start
                            4'd1,4'd2,4'd3,4'd4,
                            4'd5,4'd6,4'd7,4'd8:
                                  tx_line <= cur_byte[bit_idx-1];   // LSB first
                            default: tx_line <= 1'b1;               // stop
                        endcase
                        if (bit_idx == 4'd9) begin
                            state <= GAP_END;
                        end else begin
                            bit_idx <= bit_idx + 1'b1;
                        end
                    end
                end

                GAP_END: begin
                    tx_line <= 1'b1;
                    if (baud_pulse) begin
                        if (byte_idx + 1 == len_q) begin
                            done  <= 1'b1;
                            state <= IDLE;
                        end else begin
                            byte_idx <= byte_idx + 1'b1;
                            state    <= GAP;
                        end
                    end
                end
            endcase
        end
    end

endmodule
