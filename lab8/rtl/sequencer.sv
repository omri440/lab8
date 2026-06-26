/**
 * sequencer.sv - Lab 8 orchestrator.
 *
 *   ROM reads -> FIFO writes  (producer side, gated by almost_full)
 *   FIFO pops -> TX MAC sends (consumer side, gated by tx busy + CTS)
 *
 * Producer side:
 *   - On start, address counter sweeps 0..ROM_DEPTH-1.
 *   - Each ROM word holds 4 packed pixels per channel; we unpack a
 *     pixel per cycle and push to the FIFO (so 4 FIFO entries per ROM
 *     read). ROM reads are issued at most once every 4 cycles, matching
 *     the spec ("Sequencer will read once every 4 cycles").
 *   - When almost_full asserts we stop issuing new ROM reads and
 *     finish draining the current word. We resume once almost_empty
 *     asserts again.
 *
 * Consumer side:
 *   - When the FIFO is non-empty and tx_mac is idle, pop one entry,
 *     build the message via the composer and pulse tx_start.
 *   - row/col counters track which pixel is being sent so the message
 *     carries correct R/C indicators. They live on the consumer side
 *     because that is what the PC sees.
 *
 * busy: high from start_pulse until the last pixel is acknowledged
 * by tx_mac done. Drives the upstream RTS.
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module sequencer (
    input  logic                  clk,
    input  logic                  rst_n,

    // Control
    input  logic                  start_pulse,
    output logic                  busy,
    output logic                  complete_set,    // 1-cycle pulse
    output logic                  error_set,       // 1-cycle pulse (unused for now)

    // Sequencer status to RGF
    output logic [9:0]            row_cnt,
    output logic [9:0]            col_cnt,

    // ROM interface (3 channels in parallel)
    output logic [ROM_ADDR_W-1:0] rom_addr,
    output logic                  rom_rd_en,
    input  logic [ROM_WIDTH-1:0]  rom_r_data,
    input  logic [ROM_WIDTH-1:0]  rom_g_data,
    input  logic [ROM_WIDTH-1:0]  rom_b_data,

    // FIFO interface
    output logic                  fifo_push,
    output logic [FIFO_WIDTH-1:0] fifo_wdata,
    input  logic                  fifo_almost_full,
    input  logic                  fifo_almost_empty,
    input  logic                  fifo_empty,
    output logic                  fifo_pop,
    input  logic [FIFO_WIDTH-1:0] fifo_rdata,

    // TX interface
    output logic                  tx_start,
    output logic [9:0]            tx_row,
    output logic [9:0]            tx_col,
    output logic [23:0]           tx_pixel,
    input  logic                  tx_busy,
    input  logic                  tx_done
);

    localparam int LAST_ADDR = ROM_DEPTH - 1;

    // -----------------------------------------------------------------
    // Producer FSM
    // -----------------------------------------------------------------
    typedef enum logic [2:0] {
        P_IDLE,
        P_REQ,         // issue rom_rd_en, wait one cycle for data
        P_WAIT,        // ROM has 1-cycle read latency
        P_UNPACK,      // push 4 pixels to the FIFO over 4 cycles
        P_STALL,       // FIFO almost-full, hold
        P_DONE
    } prod_state_t;
    prod_state_t pstate;

    logic [ROM_ADDR_W-1:0] rd_addr_q;
    logic [1:0]            unpack_idx;
    logic [ROM_WIDTH-1:0]  r_word_q, g_word_q, b_word_q;
    logic                  prod_active;
    assign prod_active = (pstate != P_IDLE) && (pstate != P_DONE);

    // -----------------------------------------------------------------
    // Consumer FSM
    // -----------------------------------------------------------------
    typedef enum logic [1:0] { C_IDLE, C_POP, C_WAIT_TX_DONE } cons_state_t;
    cons_state_t cstate;

    logic [9:0]  send_row, send_col;
    logic [23:0] send_pixel;
    logic        cons_active;
    assign cons_active = (cstate != C_IDLE);

    // -----------------------------------------------------------------
    // Busy tracker (gates RTS upstream)
    // -----------------------------------------------------------------
    logic transfer_in_flight;
    assign busy = transfer_in_flight;

    // Total pixels to send
    localparam int TOTAL_PIXELS = IMG_WIDTH * IMG_HEIGHT;
    logic [$clog2(TOTAL_PIXELS+1)-1:0] tx_count;

    // -----------------------------------------------------------------
    // Producer logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pstate     <= P_IDLE;
            rd_addr_q  <= '0;
            unpack_idx <= '0;
            r_word_q   <= '0;
            g_word_q   <= '0;
            b_word_q   <= '0;
            rom_addr   <= '0;
            rom_rd_en  <= 1'b0;
            fifo_push  <= 1'b0;
            fifo_wdata <= '0;
        end else begin
            rom_rd_en <= 1'b0;
            fifo_push <= 1'b0;

            unique case (pstate)
                P_IDLE: begin
                    if (start_pulse) begin
                        rd_addr_q  <= '0;
                        unpack_idx <= '0;
                        pstate     <= P_REQ;
                    end
                end

                P_REQ: begin
                    if (fifo_almost_full) begin
                        pstate <= P_STALL;
                    end else begin
                        rom_addr  <= rd_addr_q;
                        rom_rd_en <= 1'b1;
                        pstate    <= P_WAIT;
                    end
                end

                P_WAIT: begin
                    // ROM output settled this cycle
                    r_word_q   <= rom_r_data;
                    g_word_q   <= rom_g_data;
                    b_word_q   <= rom_b_data;
                    unpack_idx <= '0;
                    pstate     <= P_UNPACK;
                end

                P_UNPACK: begin
                    // Push one pixel per cycle. Word layout: pixel index
                    // 0 in the LSByte (matches typical $readmemh of a
                    // packed image dumped left-to-right).
                    fifo_wdata <= { r_word_q[unpack_idx*8 +: 8],
                                    g_word_q[unpack_idx*8 +: 8],
                                    b_word_q[unpack_idx*8 +: 8] };
                    fifo_push  <= 1'b1;

                    if (unpack_idx == 2'd3) begin
                        if (rd_addr_q == LAST_ADDR) begin
                            pstate <= P_DONE;
                        end else begin
                            rd_addr_q <= rd_addr_q + 1'b1;
                            pstate    <= P_REQ;
                        end
                    end else begin
                        unpack_idx <= unpack_idx + 1'b1;
                    end
                end

                P_STALL: begin
                    if (!fifo_almost_full) pstate <= P_REQ;
                end

                P_DONE: begin
                    // Wait here until the transfer wraps; cleared by the
                    // top-level reset of transfer_in_flight.
                    if (!transfer_in_flight) pstate <= P_IDLE;
                end
            endcase
        end
    end

    // -----------------------------------------------------------------
    // Consumer logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cstate     <= C_IDLE;
            send_row   <= '0;
            send_col   <= '0;
            send_pixel <= '0;
            fifo_pop   <= 1'b0;
            tx_start   <= 1'b0;
            tx_count   <= '0;
        end else begin
            fifo_pop <= 1'b0;
            tx_start <= 1'b0;

            unique case (cstate)
                C_IDLE: begin
                    if (transfer_in_flight && !fifo_empty && !tx_busy) begin
                        fifo_pop <= 1'b1;
                        cstate   <= C_POP;
                    end
                end

                C_POP: begin
                    // FIFO is FWFT: rdata already valid when we set pop.
                    // Latch it and pulse tx_start on this cycle.
                    send_pixel <= fifo_rdata;
                    tx_start   <= 1'b1;
                    cstate     <= C_WAIT_TX_DONE;
                end

                C_WAIT_TX_DONE: begin
                    if (tx_done) begin
                        tx_count <= tx_count + 1'b1;
                        // advance pixel coordinates
                        if (send_col == IMG_WIDTH-1) begin
                            send_col <= '0;
                            send_row <= send_row + 1'b1;
                        end else begin
                            send_col <= send_col + 1'b1;
                        end
                        cstate <= C_IDLE;
                    end
                end
            endcase
        end
    end

    // -----------------------------------------------------------------
    // Transfer-in-flight tracker
    // -----------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            transfer_in_flight <= 1'b0;
            complete_set       <= 1'b0;
            error_set          <= 1'b0;
            row_cnt            <= '0;
            col_cnt            <= '0;
        end else begin
            complete_set <= 1'b0;
            error_set    <= 1'b0;

            if (start_pulse) begin
                transfer_in_flight <= 1'b1;
            end else if (transfer_in_flight && (tx_count == TOTAL_PIXELS)) begin
                transfer_in_flight <= 1'b0;
                complete_set       <= 1'b1;
            end

            // Expose live row/col to RGF
            row_cnt <= send_row;
            col_cnt <= send_col;
        end
    end

    // Drive composer inputs
    assign tx_row   = send_row;
    assign tx_col   = send_col;
    assign tx_pixel = send_pixel;

endmodule
