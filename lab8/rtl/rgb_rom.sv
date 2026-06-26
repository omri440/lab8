/**
 * rgb_rom.sv - three 32-bit BRAM ROMs (one per RGB channel).
 *
 * Each ROM holds the corresponding channel's hex data packed as four
 * 8-bit pixels per 32-bit word. The synthesizer infers BRAM from the
 * registered read and the $readmemh init.
 *
 * Layout assumed for word[31:0]:
 *   word = { p3, p2, p1, p0 }   // p0 is leftmost pixel in display order
 * The sequencer unpacks bytes in that order to match how uart2img.py
 * walks pixels left-to-right, top-to-bottom.
 */

`timescale 1ns / 1ps

import uart_pkg::*;

module rgb_rom #(
    parameter string MEM_FILE = ""
) (
    input  logic                   clk,
    input  logic [ROM_ADDR_W-1:0]  addr,
    input  logic                   rd_en,
    output logic [ROM_WIDTH-1:0]   data
);

    (* rom_style = "block" *)
    logic [ROM_WIDTH-1:0] mem [0:ROM_DEPTH-1];

    initial begin
        if (MEM_FILE != "") $readmemh(MEM_FILE, mem);
    end

    always_ff @(posedge clk) begin
        if (rd_en) data <= mem[addr];
    end

endmodule
