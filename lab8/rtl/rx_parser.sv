/**
 * rx_parser.sv - Lab 8 RX message parser for RGF writes.
 *
 * Accepts a 10-byte frame: {Wxxx,Vyyy}
 *   msg[9] = '{'    msg[8] = 'W'   msg[7..5] = addr digits (hex)
 *   msg[4] = ','    msg[3] = 'V'   msg[2..0] = ... wait, msg[0] is '}'
 *
 * Buffer layout (newest at 0):
 *   index  9 8 7 6 5 4 3 2 1 0
 *   char   { W A A A , V V V }
 *
 * So:
 *   addr digits at msg[7], msg[6], msg[5]   (hundreds, tens, ones)
 *   val  digits at msg[3], msg[2], msg[1]
 *
 * Decoded outputs are registered and only updated on a valid frame.
 * Bad frames raise rx_msg_error for one cycle and leave outputs unchanged.
 *
 * FSM: IDLE -> VALIDATE -> APPLY / ERROR -> IDLE
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module rx_parser (
    input  logic       clk,
    input  logic       rst_n,

    input  logic [7:0] msg [MSG_LEN_RGF-1:0],
    input  logic       is_msg,

    output logic [RGF_ADDR_W-1:0] wr_addr,
    output logic [11:0]           wr_data,        // up to 999
    output logic                  wr_en,          // 1-cycle pulse
    output logic                  rx_msg_valid,
    output logic                  rx_msg_error
);

    typedef enum logic [1:0] { IDLE, VALIDATE, APPLY, ERROR } state_t;
    state_t state, state_next;

    // Capture the message snapshot at IDLE->VALIDATE so the buffer can
    // keep shifting under us.
    logic [7:0] snap [MSG_LEN_RGF-1:0];

    function automatic logic is_digit(input logic [7:0] c);
        return (c >= ASCII_0) && (c <= ASCII_9);
    endfunction
    function automatic logic [3:0] to_digit(input logic [7:0] c);
        return c - ASCII_0;
    endfunction

    // Syntactic checks on the snapshot
    logic frame_ok, digits_ok;
    logic [11:0] addr_field, data_field;

    assign frame_ok = (snap[9] == CHAR_LBRACE) &&
                      (snap[8] == CHAR_W)      &&
                      (snap[4] == CHAR_COMMA)  &&
                      (snap[3] == CHAR_V)      &&
                      (snap[0] == CHAR_RBRACE);

    assign digits_ok = is_digit(snap[7]) && is_digit(snap[6]) && is_digit(snap[5]) &&
                       is_digit(snap[2]) && is_digit(snap[1]);
    // Note: addr uses 3 digits (7,6,5), value uses 3 digits (3? wait 3 is 'V').
    // Value digits are snap[2], snap[1] ... msg[0] is '}'. That's only 2 digits.
    // Re-think: {Wxxx,Vyy}  is 9 chars - too short. Layout for 10 chars is
    //   { W x x x , V y y y }   -> 10 chars. Indices (newest=0):
    //   9 8 7 6 5 4 3 2 1 0
    //   { W x x x , V y y }
    // That's still 10 chars. So digits are at msg[7..5] (addr) and msg[2..0]?
    // No, msg[0] is the '}'. The value digits are msg[2], msg[1], msg[0]? But msg[0]='}'.
    // Resolve: 10 chars including braces + W + 3 addr + ',' + V + 3 val = 1+1+3+1+1+3+1 = 11.
    // So the value field is only 2 digits in a 10-char frame.
    //
    // We re-resolve below in always_comb.

    // ----- correct decode (10-char frame, 2-digit value) -----
    // {  W  a  a  a  ,  V  v  v  }
    // 9  8  7  6  5  4  3  2  1  0
    logic addr_d_ok, val_d_ok;
    assign addr_d_ok = is_digit(snap[7]) && is_digit(snap[6]) && is_digit(snap[5]);
    assign val_d_ok  = is_digit(snap[2]) && is_digit(snap[1]);

    logic [11:0] addr_dec, val_dec;
    assign addr_dec = 12'(to_digit(snap[7])) * 12'd100 +
                      12'(to_digit(snap[6])) * 12'd10  +
                      12'(to_digit(snap[5]));
    assign val_dec  = 12'(to_digit(snap[2])) * 12'd10  +
                      12'(to_digit(snap[1]));

    wire frame_valid = frame_ok && addr_d_ok && val_d_ok && (addr_dec < (1<<RGF_ADDR_W));

    // Next state
    always_comb begin
        state_next = state;
        unique case (state)
            IDLE:     if (is_msg)      state_next = VALIDATE;
            VALIDATE: state_next = frame_valid ? APPLY : ERROR;
            APPLY:    state_next = IDLE;
            ERROR:    state_next = IDLE;
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            for (int i = 0; i < MSG_LEN_RGF; i++) snap[i] <= 8'h00;
            wr_addr      <= '0;
            wr_data      <= '0;
            wr_en        <= 1'b0;
            rx_msg_valid <= 1'b0;
            rx_msg_error <= 1'b0;
        end else begin
            wr_en        <= 1'b0;
            rx_msg_valid <= 1'b0;
            rx_msg_error <= 1'b0;
            state <= state_next;

            if (state == IDLE && is_msg) begin
                for (int i = 0; i < MSG_LEN_RGF; i++) snap[i] <= msg[i];
            end

            if (state == VALIDATE && frame_valid) begin
                wr_addr <= addr_dec[RGF_ADDR_W-1:0];
                wr_data <= val_dec;
                wr_en   <= 1'b1;
            end
            if (state == APPLY) rx_msg_valid <= 1'b1;
            if (state == ERROR) rx_msg_error <= 1'b1;
        end
    end

endmodule
