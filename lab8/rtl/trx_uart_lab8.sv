/**
 * trx_uart_lab8.sv - Lab 8 top level.
 *
 * Wires together:
 *   - uart_phy          : baud-rate pulse generator (1 Mbps)
 *   - rx_phy/mac/parser : decode {Wxxx,Vyyy} RGF writes
 *   - img_rgf           : control + status registers
 *   - rgb_rom x3        : R/G/B BRAM ROMs from .mem files
 *   - sync_fifo         : 24-bit x 16 staging FIFO with dynamic flags
 *   - sequencer         : producer/consumer state machines
 *   - msg_composer      : build the 16-byte TX frame
 *   - tx_mac            : serialize to UART with CTS gating
 *   - seven_segment_*   : 8-digit display showing row/col status
 *
 *  Backpressure paths:
 *    PC -> FPGA : cts_n  (active low) gates TX MAC at byte boundaries
 *    FPGA -> PC : rts_n  (active low) asserts when sequencer is busy
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module trx_uart_lab8 (
    input  logic        clk,
    input  logic        rst_n,       // CPU reset push-button, active low

    // UART pads
    input  logic        rx_in,       // FPGA RX  (PC TXD)
    output logic        tx_out,      // FPGA TX  (PC RXD)
    input  logic        cts_n,       // PC -> FPGA flow control, active low
    output logic        rts_n,       // FPGA -> PC flow control, active low

    // Board outputs
    output logic [14:0] led,
    output logic [7:0]  an,
    output logic [6:0]  segment,
    output logic        dp
);

    // -----------------------------------------------------------------
    // Baud pulse
    // -----------------------------------------------------------------
    logic baud_pulse;
    uart_phy #(.DIVISOR(BAUD_DIVISOR)) u_phy (
        .clk        (clk),
        .rst_n      (rst_n),
        .baud_pulse (baud_pulse)
    );

    // -----------------------------------------------------------------
    // RX chain
    // -----------------------------------------------------------------
    logic [7:0] rx_byte;
    logic       rx_byte_ready;
    rx_phy #(
        .BAUD_DIVISOR(BAUD_DIVISOR),
        .HALF_BAUD   (HALF_BAUD)
    ) u_rx_phy (
        .clk        (clk),
        .rst_n      (rst_n),
        .rx_line    (rx_in),
        .rx_byte    (rx_byte),
        .byte_ready (rx_byte_ready)
    );

    logic [7:0] rx_msg [MSG_LEN_RGF-1:0];
    logic       is_msg;
    rx_mac u_rx_mac (
        .clk        (clk),
        .rst_n      (rst_n),
        .rx_byte    (rx_byte),
        .byte_ready (rx_byte_ready),
        .msg        (rx_msg),
        .is_msg     (is_msg)
    );

    logic [RGF_ADDR_W-1:0] rgf_wr_addr;
    logic [11:0]           rgf_wr_data;
    logic                  rgf_wr_en;
    logic                  rx_msg_valid, rx_msg_error;
    rx_parser u_rx_parser (
        .clk          (clk),
        .rst_n        (rst_n),
        .msg          (rx_msg),
        .is_msg       (is_msg),
        .wr_addr      (rgf_wr_addr),
        .wr_data      (rgf_wr_data),
        .wr_en        (rgf_wr_en),
        .rx_msg_valid (rx_msg_valid),
        .rx_msg_error (rx_msg_error)
    );

    // -----------------------------------------------------------------
    // FIFO signals (declared here so RGF can read them)
    // -----------------------------------------------------------------
    logic                  fifo_push, fifo_pop;
    logic [FIFO_WIDTH-1:0] fifo_wdata, fifo_rdata;
    logic                  fifo_full, fifo_empty;
    logic                  fifo_almost_full, fifo_almost_empty;
    logic [FIFO_ADDR_W:0]  fifo_count;
    logic [FIFO_ADDR_W:0]  af_th, ae_th;

    // -----------------------------------------------------------------
    // Sequencer signals
    // -----------------------------------------------------------------
    logic seq_busy, seq_complete_set, seq_error_set;
    logic [9:0] seq_row, seq_col;

    // -----------------------------------------------------------------
    // RGF
    // -----------------------------------------------------------------
    logic        img_start_pulse;
    logic [31:0] rgf_rd_data; // unused for now but exposed
    img_rgf u_rgf (
        .clk               (clk),
        .rst_n             (rst_n),
        .wr_en             (rgf_wr_en),
        .wr_addr           (rgf_wr_addr),
        .wr_data           (rgf_wr_data),
        .rd_addr           (4'h0),
        .rd_data           (rgf_rd_data),
        .seq_row           (seq_row),
        .seq_col           (seq_col),
        .seq_complete_set  (seq_complete_set),
        .seq_error_set     (seq_error_set),
        .seq_busy          (seq_busy),
        .fifo_full         (fifo_full),
        .fifo_empty        (fifo_empty),
        .fifo_almost_full  (fifo_almost_full),
        .fifo_almost_empty (fifo_almost_empty),
        .fifo_count        (fifo_count),
        .img_start_pulse   (img_start_pulse),
        .af_th             (af_th),
        .ae_th             (ae_th)
    );

    // -----------------------------------------------------------------
    // ROMs (3 channels) - instantiate via generate to satisfy the spec
    // -----------------------------------------------------------------
    logic [ROM_ADDR_W-1:0] rom_addr;
    logic                  rom_rd_en;
    logic [ROM_WIDTH-1:0]  rom_data [0:2];

    localparam string MEM_FILES [0:2] = '{
        "red_hex.mem", "green_hex.mem", "blue_hex.mem"
    };

    generate
        for (genvar ch = 0; ch < 3; ch++) begin : g_rom
            rgb_rom #(.MEM_FILE(MEM_FILES[ch])) u_rom (
                .clk   (clk),
                .addr  (rom_addr),
                .rd_en (rom_rd_en),
                .data  (rom_data[ch])
            );
        end
    endgenerate

    // -----------------------------------------------------------------
    // FIFO
    // -----------------------------------------------------------------
    sync_fifo #(
        .WIDTH (FIFO_WIDTH),
        .DEPTH (FIFO_DEPTH)
    ) u_fifo (
        .clk          (clk),
        .rst_n        (rst_n),
        .af_th        (af_th),
        .ae_th        (ae_th),
        .push         (fifo_push),
        .wdata        (fifo_wdata),
        .pop          (fifo_pop),
        .rdata        (fifo_rdata),
        .full         (fifo_full),
        .empty        (fifo_empty),
        .almost_full  (fifo_almost_full),
        .almost_empty (fifo_almost_empty),
        .count        (fifo_count)
    );

    // -----------------------------------------------------------------
    // Sequencer
    // -----------------------------------------------------------------
    logic        tx_start_seq;
    logic [9:0]  tx_row, tx_col;
    logic [23:0] tx_pixel;
    logic        tx_busy, tx_done;

    sequencer u_seq (
        .clk               (clk),
        .rst_n             (rst_n),
        .start_pulse       (img_start_pulse),
        .busy              (seq_busy),
        .complete_set      (seq_complete_set),
        .error_set         (seq_error_set),
        .row_cnt           (seq_row),
        .col_cnt           (seq_col),
        .rom_addr          (rom_addr),
        .rom_rd_en         (rom_rd_en),
        .rom_r_data        (rom_data[0]),
        .rom_g_data        (rom_data[1]),
        .rom_b_data        (rom_data[2]),
        .fifo_push         (fifo_push),
        .fifo_wdata        (fifo_wdata),
        .fifo_almost_full  (fifo_almost_full),
        .fifo_almost_empty (fifo_almost_empty),
        .fifo_empty        (fifo_empty),
        .fifo_pop          (fifo_pop),
        .fifo_rdata        (fifo_rdata),
        .tx_start          (tx_start_seq),
        .tx_row            (tx_row),
        .tx_col            (tx_col),
        .tx_pixel          (tx_pixel),
        .tx_busy           (tx_busy),
        .tx_done           (tx_done)
    );

    // -----------------------------------------------------------------
    // Message composer + TX MAC
    // -----------------------------------------------------------------
    logic [127:0] tx_msg;
    logic [4:0]   tx_len;
    msg_composer u_comp (
        .row   (tx_row),
        .col   (tx_col),
        .pixel (tx_pixel),
        .msg   (tx_msg),
        .len   (tx_len)
    );

    // Synchronize CTS (async pad). cts_n is active low.
    logic cts_s0, cts_s1;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin cts_s0 <= 1'b1; cts_s1 <= 1'b1; end
        else        begin cts_s0 <= cts_n;  cts_s1 <= cts_s0; end
    end
    wire cts_ok = ~cts_s1;

    tx_mac #(.MSG_BYTES(16)) u_tx_mac (
        .clk        (clk),
        .rst_n      (rst_n),
        .baud_pulse (baud_pulse),
        .cts_ok     (cts_ok),
        .start      (tx_start_seq),
        .msg        (tx_msg),
        .len        (5'(tx_len)),
        .tx_line    (tx_out),
        .busy       (tx_busy),
        .done       (tx_done)
    );

    // -----------------------------------------------------------------
    // RTS: asserts (low) while sequencer is busy
    // -----------------------------------------------------------------
    assign rts_n = ~seq_busy;

    // -----------------------------------------------------------------
    // LEDs - status indicators
    //   led[0]      : seq_busy
    //   led[1]      : fifo_almost_full
    //   led[2]      : fifo_almost_empty
    //   led[3]      : tx_busy
    //   led[4]      : cts_ok
    //   led[5]      : rx_msg_valid (latched briefly via the parser pulse)
    //   led[14:6]   : fifo_count (low bits, padded)
    // -----------------------------------------------------------------
    assign led = {
        {(15-6-FIFO_ADDR_W-1){1'b0}}, fifo_count,
        rx_msg_valid, cts_ok, tx_busy, fifo_almost_empty, fifo_almost_full, seq_busy
    };

    // -----------------------------------------------------------------
    // 7-segment: T3=row[9:8]/[7:0], T2=col[9:8]/[7:0], T1=fifo count, T0=state
    // Pack so each Ti gets a useful 8-bit nibble pair.
    // -----------------------------------------------------------------
    logic [7:0] t0_data, t1_data, t2_data, t3_data;
    assign t3_data = {6'b0, seq_row[9:8]} ^ 8'h00; // upper bits of row (mostly 0)
    assign t2_data = seq_row[7:0];
    assign t1_data = seq_col[7:0];
    assign t0_data = {3'b0, seq_busy, fifo_almost_full, fifo_almost_empty, fifo_empty, fifo_full};

    seven_segment_controller #(
        .DIGIT_PERIOD(DIGIT_PERIOD)
    ) u_disp (
        .clk         (clk),
        .rst_n       (rst_n),
        .t0_data     (t0_data),
        .t1_data     (t1_data),
        .t2_data     (t2_data),
        .t3_data     (t3_data),
        .dp_enable   (8'b0),
        .dash_enable (8'b0),
        .an          (an),
        .segment     (segment),
        .dp          (dp)
    );

endmodule
