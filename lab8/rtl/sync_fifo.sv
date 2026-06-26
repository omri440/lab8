/**
 * sync_fifo.sv - synchronous FIFO with dynamic almost-full / almost-empty flags.
 *
 * Single clock, gray-counter-free (one domain, so binary counters are fine).
 * Almost-full and almost-empty thresholds are runtime inputs so the RGF can
 * reprogram them per the lab spec.
 *
 *   - push  : write enable.  Ignored when full.
 *   - pop   : read enable.   Ignored when empty.
 *   - count : current occupancy, 0..DEPTH.
 *   - almost_full  asserts when count >= af_th
 *   - almost_empty asserts when count <= ae_th
 */

`timescale 1ns / 1ps

module sync_fifo #(
    parameter int WIDTH = 24,
    parameter int DEPTH = 16
) (
    input  logic                       clk,
    input  logic                       rst_n,

    // Programmable thresholds (driven by the RGF)
    input  logic [$clog2(DEPTH+1)-1:0] af_th,
    input  logic [$clog2(DEPTH+1)-1:0] ae_th,

    input  logic                       push,
    input  logic [WIDTH-1:0]           wdata,
    input  logic                       pop,
    output logic [WIDTH-1:0]           rdata,

    output logic                       full,
    output logic                       empty,
    output logic                       almost_full,
    output logic                       almost_empty,
    output logic [$clog2(DEPTH+1)-1:0] count
);

    localparam int AW = $clog2(DEPTH);

    logic [WIDTH-1:0] mem [0:DEPTH-1];
    logic [AW-1:0]    wr_ptr, rd_ptr;

    logic do_push, do_pop;
    assign do_push = push && !full;
    assign do_pop  = pop  && !empty;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            count  <= '0;
        end else begin
            if (do_push) begin
                mem[wr_ptr] <= wdata;
                wr_ptr      <= (wr_ptr == DEPTH-1) ? '0 : wr_ptr + 1'b1;
            end
            if (do_pop) begin
                rd_ptr      <= (rd_ptr == DEPTH-1) ? '0 : rd_ptr + 1'b1;
            end
            unique case ({do_push, do_pop})
                2'b10:   count <= count + 1'b1;
                2'b01:   count <= count - 1'b1;
                default: ;   // 00 or 11 -> no net change
            endcase
        end
    end

    // Look-ahead read (FWFT)
    assign rdata        = mem[rd_ptr];
    assign empty        = (count == 0);
    assign full         = (count == DEPTH);
    assign almost_full  = (count >= af_th);
    assign almost_empty = (count <= ae_th);

endmodule
