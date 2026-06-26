/**
 * img_rgf.sv - Lab 8 register file (image + FIFO control / status).
 *
 * Simple address-mapped 32-bit registers. Two access ports:
 *   - PC port  : RX parser writes here (write only). Reads are returned via
 *                msg_composer for a future "RGF read response" path; for now
 *                we expose rdata for any consumer.
 *   - Internal : sequencer pushes live status (row/col/done/error/img_ready)
 *                directly into the corresponding register flops.
 *
 * Register map (see uart_pkg / docs/lab8_rgf.csv):
 *   0x0  IMG_STATUS   RO   {11'b0, img_ready, width[9:0], height[9:0]}
 *   0x1  IMG_MONITOR  RO   {10'b0, error, complete, col_cnt[9:0], row_cnt[9:0]}
 *   0x2  IMG_CTRL     RW   [0] start
 *   0x3  FIFO_FLAGS   RO   {26'b0, almost_full, almost_empty, full, empty, count[?]}
 *   0x4  FIFO_AF_TH   RW   programmable almost-full threshold
 *   0x5  FIFO_AE_TH   RW   programmable almost-empty threshold
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module img_rgf (
    input  logic                    clk,
    input  logic                    rst_n,

    // PC-facing write port (from RX parser)
    input  logic                    wr_en,
    input  logic [RGF_ADDR_W-1:0]   wr_addr,
    input  logic [11:0]             wr_data,        // 12-bit (3 ASCII digits, 0..999)

    // PC-facing read port
    input  logic [RGF_ADDR_W-1:0]   rd_addr,
    output logic [31:0]             rd_data,

    // Live status pushed by the sequencer
    input  logic [9:0]              seq_row,
    input  logic [9:0]              seq_col,
    input  logic                    seq_complete_set,
    input  logic                    seq_error_set,
    input  logic                    seq_busy,

    // FIFO live signals
    input  logic                    fifo_full,
    input  logic                    fifo_empty,
    input  logic                    fifo_almost_full,
    input  logic                    fifo_almost_empty,
    input  logic [FIFO_ADDR_W:0]    fifo_count,

    // Outputs driving the rest of the system
    output logic                    img_start_pulse,    // 1-cycle pulse
    output logic [FIFO_ADDR_W:0]    af_th,
    output logic [FIFO_ADDR_W:0]    ae_th
);

    // -----------------------------------------------------------------
    // IMG_CTRL[0] - start. The PC writes 1 to launch; sequencer
    // self-clears it after consuming the pulse.
    // -----------------------------------------------------------------
    logic ctrl_start_q;

    // -----------------------------------------------------------------
    // IMG_MONITOR sticky bits (complete, error). Cleared when start is
    // re-asserted.
    // -----------------------------------------------------------------
    logic complete_q, error_q;

    // -----------------------------------------------------------------
    // FIFO thresholds
    // -----------------------------------------------------------------
    logic [FIFO_ADDR_W:0] af_th_q, ae_th_q;

    // -----------------------------------------------------------------
    // IMG_STATUS - constant for this build (image is hard-coded 256x256
    // and the ROMs are always loaded). Image-ready is high once reset
    // releases.
    // -----------------------------------------------------------------
    wire        img_ready = 1'b1;
    wire [9:0]  img_h     = 10'(IMG_HEIGHT);
    wire [9:0]  img_w     = 10'(IMG_WIDTH);

    // Start pulse: PC writes 1 to ctrl[0] AND no transfer is in flight
    // (complete=1, error=0 allowed, busy=0). Gating happens here so the
    // sequencer just sees a clean 1-cycle pulse.
    assign img_start_pulse = ctrl_start_q & !seq_busy;

    assign af_th = af_th_q;
    assign ae_th = ae_th_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ctrl_start_q <= 1'b0;
            complete_q   <= 1'b0;
            error_q      <= 1'b0;
            af_th_q      <= (FIFO_ADDR_W+1)'(FIFO_AF_DEFAULT);
            ae_th_q      <= (FIFO_ADDR_W+1)'(FIFO_AE_DEFAULT);
        end else begin
            // Sticky status flags from the sequencer
            if (seq_complete_set) complete_q <= 1'b1;
            if (seq_error_set)    error_q    <= 1'b1;

            // Self-clear the start bit once the sequencer accepts it
            if (img_start_pulse) begin
                ctrl_start_q <= 1'b0;
                complete_q   <= 1'b0;
                error_q      <= 1'b0;
            end

            // PC writes
            if (wr_en) begin
                case (wr_addr)
                    REG_IMG_CTRL: begin
                        // Only honour start request if no transfer in flight
                        // and the previous run wasn't left in error state.
                        if (wr_data[0] && !seq_busy && !error_q) ctrl_start_q <= 1'b1;
                    end
                    REG_FIFO_AF_TH: af_th_q <= wr_data[FIFO_ADDR_W:0];
                    REG_FIFO_AE_TH: ae_th_q <= wr_data[FIFO_ADDR_W:0];
                    default: ;
                endcase
            end
        end
    end

    // -----------------------------------------------------------------
    // Read mux. RGF reads land here; the message-composer path could
    // sample rd_data for a future "RGF read response" frame. Today the
    // top doesn't expose read responses on TX, but the data is observable
    // for debug / sim.
    // -----------------------------------------------------------------
    always_comb begin
        unique case (rd_addr)
            REG_IMG_STATUS:  rd_data = {11'b0, img_ready, img_w, img_h};
            REG_IMG_MONITOR: rd_data = {10'b0, error_q, complete_q, seq_col, seq_row};
            REG_IMG_CTRL:    rd_data = {31'b0, ctrl_start_q};
            REG_FIFO_FLAGS:  rd_data = {{(32-FIFO_ADDR_W-1-4){1'b0}},
                                         fifo_almost_full, fifo_almost_empty,
                                         fifo_full, fifo_empty, fifo_count};
            REG_FIFO_AF_TH:  rd_data = {{(32-FIFO_ADDR_W-1){1'b0}}, af_th_q};
            REG_FIFO_AE_TH:  rd_data = {{(32-FIFO_ADDR_W-1){1'b0}}, ae_th_q};
            default:         rd_data = 32'h0;
        endcase
    end

endmodule
