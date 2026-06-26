/**
 * uart_pkg.sv - Lab 8 centralized parameters.
 *
 * UART baud bumps to 1 Mbps (spec default).
 * Adds ROM/FIFO/image params and the RGF address map.
 */

`timescale 1ns / 1ps

package uart_pkg;

    // -----------------------------------------------------------------
    // System / UART timing
    // -----------------------------------------------------------------
    localparam int CLK_FREQ_HZ   = 100_000_000;
    localparam int BAUD_RATE     = 1_000_000;                  // 1 Mbps
    localparam int BAUD_DIVISOR  = CLK_FREQ_HZ / BAUD_RATE;    // 100
    localparam int HALF_BAUD     = BAUD_DIVISOR / 2;           // 50

    // -----------------------------------------------------------------
    // RX message buffer (16-byte sliding window)
    // -----------------------------------------------------------------
    localparam int D_SIZE       = 8;
    localparam int MSG_LEN      = 16;
    localparam int MSG_LEN_LONG = 16;
    localparam int MSG_LEN_RGF  = 10;    // {Wxxx,Vyyy} - RGF write command

    // -----------------------------------------------------------------
    // ASCII used by both protocols
    // -----------------------------------------------------------------
    localparam logic [7:0] CHAR_LBRACE = 8'h7B;   // '{'
    localparam logic [7:0] CHAR_RBRACE = 8'h7D;   // '}'
    localparam logic [7:0] CHAR_COMMA  = 8'h2C;   // ','
    localparam logic [7:0] CHAR_R      = 8'h52;
    localparam logic [7:0] CHAR_C      = 8'h43;
    localparam logic [7:0] CHAR_P      = 8'h50;
    localparam logic [7:0] CHAR_W      = 8'h57;
    localparam logic [7:0] CHAR_V      = 8'h56;
    localparam logic [7:0] ASCII_0     = 8'h30;
    localparam logic [7:0] ASCII_9     = 8'h39;

    // -----------------------------------------------------------------
    // Image / ROM
    // -----------------------------------------------------------------
    localparam int IMG_WIDTH       = 256;
    localparam int IMG_HEIGHT      = 256;
    localparam int IMG_WIDTH_BITS  = 10;   // spec: limit to 10 bits
    localparam int IMG_HEIGHT_BITS = 10;
    // ROM is 32-bit wide, 4 pixels per word. 256x256 = 65536 px / 4 = 16384.
    localparam int ROM_DEPTH       = (IMG_WIDTH * IMG_HEIGHT) / 4;
    localparam int ROM_ADDR_W      = $clog2(ROM_DEPTH);   // 14
    localparam int ROM_WIDTH       = 32;
    localparam int PIXELS_PER_WORD = 4;

    // -----------------------------------------------------------------
    // TX IMG FIFO
    //  - 16 entries x 24-bit. One ROM read produces 4 pixels = 4 FIFO
    //    entries, so 16 entries = 4 ROM-reads of headroom. Sequencer
    //    pauses ROM read when count >= ALMOST_FULL_TH (12) and resumes
    //    when count <= ALMOST_EMPTY_TH (4). This leaves 4 entries above
    //    the high water mark to absorb the 4-pixel burst in flight when
    //    the stall fires.
    // -----------------------------------------------------------------
    localparam int FIFO_WIDTH        = 24;
    localparam int FIFO_DEPTH        = 16;
    localparam int FIFO_ADDR_W       = $clog2(FIFO_DEPTH);
    localparam int FIFO_AF_DEFAULT   = 12;
    localparam int FIFO_AE_DEFAULT   = 4;

    // -----------------------------------------------------------------
    // RGF address map (4-bit address space, plenty of room)
    // -----------------------------------------------------------------
    localparam int RGF_ADDR_W = 4;
    localparam logic [3:0] REG_IMG_STATUS  = 4'h0;   // RO
    localparam logic [3:0] REG_IMG_MONITOR = 4'h1;   // RO
    localparam logic [3:0] REG_IMG_CTRL    = 4'h2;   // RW, [0] = start
    localparam logic [3:0] REG_FIFO_FLAGS  = 4'h3;   // RO
    localparam logic [3:0] REG_FIFO_AF_TH  = 4'h4;   // RW, almost-full threshold
    localparam logic [3:0] REG_FIFO_AE_TH  = 4'h5;   // RW, almost-empty threshold

    // -----------------------------------------------------------------
    // 7-segment
    // -----------------------------------------------------------------
    localparam int NUM_DIGITS   = 8;
    localparam int DIGIT_PERIOD = 25_000;
    localparam int AN_SEL_WIDTH = 3;

endpackage : uart_pkg
