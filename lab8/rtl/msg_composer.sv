/**
 * msg_composer.sv - build the 16-byte TX frame {R<r2,r1,r0>,C<c2,c1,c0>,P<r,g,b>}.
 *
 * Combinational: given row[9:0], col[9:0], pixel[23:0] produce 16 bytes
 * with the upper unused bits of row/col padded with zeros. Layout:
 *
 *   byte 15 14 13 12 11 10 9  8  7  6  5  4  3  2  1  0
 *   char  {  R  r2 r1 r0 ,  C  c2 c1 c0 ,  P  R  G  B  }
 *
 * The TX MAC sends byte 0 first per its convention, so we put '}' at
 * index 0 and '{' at the top.  Wait - we want '{' first when shifting
 * onto the wire, so reverse: tx_mac sends byte[0] first -> byte[0]='{'.
 *
 *   index 0  1  2  3  4  5  6  7  8  9  10 11 12 13 14 15
 *   char  {  R  r2 r1 r0 ,  C  c2 c1 c0 ,  P  R  G  B  }
 *
 * The row and col fields each carry the lower 24 bits of the value but
 * only the low byte is meaningful for 256x256 images. We send 3 bytes
 * each so the receiver parser sees a fixed-width frame the spec asked
 * for (24-bit row/col indicators).
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module msg_composer (
    input  logic [9:0]   row,
    input  logic [9:0]   col,
    input  logic [23:0]  pixel,           // {R[7:0], G[7:0], B[7:0]}
    output logic [127:0] msg,             // 16 bytes packed, byte 0 = LSByte
    output logic [4:0]   len              // always 16
);

    logic [23:0] row24, col24;
    assign row24 = {14'b0, row};
    assign col24 = {14'b0, col};

    assign len = 5'd16;

    // Build the byte vector. tx_mac uses msg[i*8 +: 8] for the i-th byte
    // and sends index 0 first.
    always_comb begin
        msg = '0;
        msg[ 0*8 +: 8] = CHAR_LBRACE;
        msg[ 1*8 +: 8] = CHAR_R;
        msg[ 2*8 +: 8] = row24[23:16];
        msg[ 3*8 +: 8] = row24[15: 8];
        msg[ 4*8 +: 8] = row24[ 7: 0];
        msg[ 5*8 +: 8] = CHAR_COMMA;
        msg[ 6*8 +: 8] = CHAR_C;
        msg[ 7*8 +: 8] = col24[23:16];
        msg[ 8*8 +: 8] = col24[15: 8];
        msg[ 9*8 +: 8] = col24[ 7: 0];
        msg[10*8 +: 8] = CHAR_COMMA;
        msg[11*8 +: 8] = CHAR_P;
        msg[12*8 +: 8] = pixel[23:16];  // R
        msg[13*8 +: 8] = pixel[15: 8];  // G
        msg[14*8 +: 8] = pixel[ 7: 0];  // B
        msg[15*8 +: 8] = CHAR_RBRACE;
    end

endmodule
