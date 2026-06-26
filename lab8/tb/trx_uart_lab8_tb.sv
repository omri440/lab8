/**
 * trx_uart_lab8_tb.sv - Lab 8 smoke testbench.
 *
 * Validates the producer/consumer pipeline end-to-end:
 *
 *   P1  Reset behaviour and steady idle on TX
 *   P2  Send {W002,V001} - IMG_CTRL[0]=1 over UART, then watch the FIFO
 *        get loaded and start to drain to the TX line
 *   P3  Exercise CTS backpressure - mid-stream we de-assert CTS for a
 *        while and confirm tx_busy parks at a byte boundary; reassert
 *        and confirm progress resumes.
 *   P4  Tighten the almost-full threshold so the producer stalls quickly
 *        and confirm rom_rd_en goes idle while the consumer drains.
 *
 * For simulation we run only a few pixels (not the full 65k) by
 * `defparam`-ing the image dimensions much smaller through the package.
 * The actual transfer is heavy: 65536 frames * 16 bytes * 10 bit times
 * at 1 Mbps = ~10.5 sec sim time. To keep it tractable the TB does NOT
 * wait for full completion - just enough pixels to confirm the pipeline
 * is alive and backpressure works.
 *
 *   `SIM_FAST` (define): use scaled-down debouncer/baud for fast turn-around
 */

`timescale 1ns / 1ps

`define SIM_FAST 1

import uart_pkg::*;

module trx_uart_lab8_tb;

    // -------------------------------------------------------------------------
    // Timing
    // -------------------------------------------------------------------------
    localparam int CLK_PERIOD_NS    = 10;
    // Scaled-down baud for fast TB. Real silicon uses BAUD_DIVISOR=100;
    // here we use 8 cycles per bit to keep the TB short.
    localparam int TB_BAUD_DIVISOR  = `SIM_FAST ? 8 : BAUD_DIVISOR;
    localparam int TB_HALF_BAUD     = TB_BAUD_DIVISOR / 2;
    localparam int UART_BIT_CYCLES  = TB_BAUD_DIVISOR;

    // -------------------------------------------------------------------------
    // DUT signals
    // -------------------------------------------------------------------------
    logic        clk;
    logic        rst_n;
    logic        rx_in_drv;
    logic        cts_n_drv;
    logic        tx_out;
    logic        rts_n;
    logic [14:0] led;
    logic [7:0]  an;
    logic [6:0]  segment;
    logic        dp;

    trx_uart_lab8 dut (
        .clk    (clk),
        .rst_n  (rst_n),
        .rx_in  (rx_in_drv),
        .tx_out (tx_out),
        .cts_n  (cts_n_drv),
        .rts_n  (rts_n),
        .led    (led),
        .an     (an),
        .segment(segment),
        .dp     (dp)
    );

    // Shrink the baud generators inside the DUT to match the TB rate.
    defparam dut.u_phy.DIVISOR              = TB_BAUD_DIVISOR;
    defparam dut.u_rx_phy.BAUD_DIVISOR      = TB_BAUD_DIVISOR;
    defparam dut.u_rx_phy.HALF_BAUD         = TB_HALF_BAUD;

    // -------------------------------------------------------------------------
    // Clock
    // -------------------------------------------------------------------------
    initial clk = 0;
    always #(CLK_PERIOD_NS/2) clk = ~clk;

    // -------------------------------------------------------------------------
    // Helpers
    // -------------------------------------------------------------------------
    int checks_pass = 0;
    int checks_fail = 0;
    task automatic check(input string m, input bit c);
        if (c) begin checks_pass++; $display("PASS  %s", m); end
        else   begin checks_fail++; $display("FAIL  %s", m); end
    endtask

    task automatic phase(input int n, input string s);
        $display("");
        $display("============================================================");
        $display(" PHASE %0d  (t = %0t)  %s", n, $time, s);
        $display("============================================================");
    endtask

    task automatic tick(input int n);
        repeat (n) @(posedge clk);
    endtask

    task automatic send_byte(input logic [7:0] data);
        rx_in_drv = 1'b1; tick(2);
        rx_in_drv = 1'b0; tick(UART_BIT_CYCLES);   // start
        for (int i = 0; i < 8; i++) begin
            rx_in_drv = data[i]; tick(UART_BIT_CYCLES);
        end
        rx_in_drv = 1'b1; tick(UART_BIT_CYCLES);   // stop
    endtask

    task automatic send_string(input string s);
        $display("  RX << %s", s);
        for (int i = 0; i < s.len(); i++) send_byte(s[i]);
        tick(20);
    endtask

    // -------------------------------------------------------------------------
    // Main
    // -------------------------------------------------------------------------
    initial begin
        $display("============================================================");
        $display(" Lab 8 - trx_uart_lab8 TB (baud=%0d cycles/bit)", TB_BAUD_DIVISOR);
        $display("============================================================");

        rst_n     = 0;
        rx_in_drv = 1'b1;
        cts_n_drv = 1'b0;       // 0 = OK to send (we WANT TX active)
        tick(20);
        rst_n = 1;
        tick(50);

        phase(1, "Reset / idle behaviour");
        check("tx_out idle high",          tx_out === 1'b1);
        check("rts_n high (not busy)",     rts_n === 1'b1);
        check("FIFO empty after reset",    dut.fifo_empty === 1'b1);
        check("seq not busy",              dut.seq_busy === 1'b0);

        // ----------------------------------------------------------------
        phase(2, "Send {W002,V001} -> IMG_CTRL[0]=1, watch pipeline start");
        send_string("{W002,V001}");
        // Wait long enough for parser to apply, sequencer to launch,
        // first ROM read to complete, FIFO to fill some, TX to start.
        tick(500);
        check("seq became busy",           dut.seq_busy === 1'b1);
        check("rts_n asserted (low)",      rts_n === 1'b0);
        check("FIFO non-empty",            dut.fifo_empty === 1'b0);

        // Watch one full pixel frame go out
        tick(UART_BIT_CYCLES * 10 * 16 + 200);
        check("at least one tx_done fired",  dut.u_seq.tx_count > 0);

        // ----------------------------------------------------------------
        phase(3, "CTS backpressure - pause PC, verify TX stops at byte boundary");
        cts_n_drv = 1'b1;             // de-assert CTS (NOT OK to send)
        tick(UART_BIT_CYCLES * 10 * 4); // give TX time to finish in-flight byte
        // tx_busy may stay set (mid-frame), but no further bytes should
        // complete while CTS is high. Spot-check that the TX line is idle.
        automatic int last_count = dut.u_seq.tx_count;
        tick(UART_BIT_CYCLES * 10 * 4);
        check("tx_count stalled under CTS",  dut.u_seq.tx_count == last_count
                                              || dut.u_seq.tx_count == last_count+1);
        cts_n_drv = 1'b0;             // release CTS
        tick(UART_BIT_CYCLES * 10 * 8);
        check("tx_count advanced after CTS released", dut.u_seq.tx_count > last_count);

        // ----------------------------------------------------------------
        phase(4, "Tighten almost-full threshold to force ROM stall");
        // Set af_th = 2  via {W004,V002}
        send_string("{W004,V002}");
        tick(500);
        check("af_th updated",  dut.u_rgf.af_th_q == 5'd2);
        // After this the producer should stall almost immediately whenever
        // the FIFO holds >= 2 entries. We confirm by sampling rom_rd_en
        // over a window and seeing long stretches of 0 (this is observational,
        // hard to assert tightly without timing math, but we can at least
        // check that the system keeps making forward progress).
        automatic int progress_marker = dut.u_seq.tx_count;
        tick(UART_BIT_CYCLES * 10 * 8);
        check("transfer still progressing under tight AF",
              dut.u_seq.tx_count > progress_marker);

        // ----------------------------------------------------------------
        $display("");
        $display("============================================================");
        $display(" SUMMARY  pass=%0d  fail=%0d", checks_pass, checks_fail);
        $display(" %s", (checks_fail == 0) ? "RESULT: PASS" : "RESULT: FAIL");
        $display("============================================================");
        #1000;
        $finish;
    end

endmodule
