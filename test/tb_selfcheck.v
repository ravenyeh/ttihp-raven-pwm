`timescale 1ns/1ps
module tb;
    reg clk = 0, rst_n = 0, sclk = 0, mosi = 0, cs_n = 1, fault_n = 1;
    wire [7:0] uo, uio, oe;
    tt_um_raven_pwm dut(.ui_in({4'b0, fault_n, cs_n, mosi, sclk}), .uo_out(uo), .uio_in(8'b0), .uio_out(uio), .uio_oe(oe), .ena(1'b1), .clk(clk), .rst_n(rst_n));
    always #10 clk = ~clk;                       // 50 MHz
    wire H = uo[0], L = uo[1], LOCK = uo[2], SYNC = uo[3];
    `ifdef GATE
    parameter N = 20;
    `else
    parameter N = 200;
    `endif
    integer err = 0, i, hi, lo, dt, per, both = 0, seed = 7; reg [7:0] r; realtime t0;
    integer cR, cG, cB, eR, eG, eB, edges, mx, mn, step, prev; reg [2:0] q;
    function integer lvl(input integer t, input integer e); integer x, j; begin x = (t*e + 255) / 256; lvl = 0; for (j = 0; j < x; j = j + 1) lvl = lvl + j/8 + 1; end endfunction
    task led; begin // 一個 LED 週期內各色亮的時脈數，以及上升緣數
        @(posedge uio[3]); @(negedge clk); @(negedge clk); cR = 0; cG = 0; cB = 0; edges = 0; q = 0;
        repeat (4200) begin cR = cR + uio[0]; cG = cG + uio[1]; cB = cB + uio[2];
            edges = edges + (uio[0] & ~q[0]) + (uio[1] & ~q[1]) + (uio[2] & ~q[2]); q = uio[2:0]; @(negedge clk); end end endtask
    task ok(input c, input [8*40:1] s); begin if (c === 1'b1) $display("PASS %0s", s); else begin err = err + 1; $display("FAIL %0s", s); end end endtask
    always @(H or L) if (H & L) both = both + 1; // 全程監看上下臂同時導通
    task spi(input [15:0] w); integer k; begin
        cs_n = 0; #200; for (k = 15; k >= 0; k = k - 1) begin mosi = w[k]; #100 sclk = 1; if (k < 8) r[k] = uo[5]; #100 sclk = 0; end #200 cs_n = 1; #200; end endtask
    task wr(input [6:0] a, input [7:0] d); spi({1'b1, a, d}); endtask
    task meas; begin // 量一整個週期
        repeat (2) @(posedge SYNC); hi = 0; lo = 0; dt = 0; per = 0;
        @(negedge clk); begin : m forever begin @(negedge clk); per = per + 1; if (H) hi = hi + 1; else if (L) lo = lo + 1; else dt = dt + 1; if (SYNC) disable m; end end end endtask
    initial begin
        #105 rst_n = 1; #200;
        ok(!H && !L && LOCK, "power-up locked, outputs off");
        #20_000_000 led; ok(cR > 0 && cR == cG && cG == cB, "LED breathes with no command");
        wr(8, 0); mx = 0; mn = 9999; step = 0; prev = -1;
        for (i = 0; i < 560; i = i + 1) begin led; if (cR > mx) mx = cR; if (i > 300 && cR < mn) mn = cR;
            if (prev >= 0 && (cR - prev > 40 || prev - cR > 40)) step = step + 1; prev = cR; end
        $display("     breathe min=%0d max=%0d", mn, mx);
        ok(mx == lvl(64, 255) && mn <= lvl(64,1) && step == 0, "breathe covers 0 to target smoothly");
        wr(7, 1); #23_000_000;
        begin : colors integer bad; bad = 0;
            for (i = 0; i < 30; i = i + 1) begin
                eR = i == 0 ? 0 : i == 1 ? 255 : $random(seed) & 255; eG = i == 0 ? 1 : $random(seed) & 255; eB = $random(seed) & 255;
                wr(4, eR); wr(5, eG); wr(6, eB); led; led; led;
                if (cR != lvl(eR,255) || cG != lvl(eG,255) || cB != lvl(eB,255) || edges > 3) begin bad = bad + 1; if (bad < 4) $display("     %0d %0d %0d got %0d %0d %0d edges %0d", eR, eG, eB, cR, cG, cB, edges); end end
            ok(bad == 0, "random colors match, one clean pulse"); end
        wr(7, 5); led; led; ok(cR == 4200 - lvl(eR,255), "inverted mode for common anode");
        wr(7, 0); #23_000_000; led; ok(cR == 0 && cG == 0 && cB == 0, "LED off fades to zero");
        spi(16'h0600); ok(r == eB, "LED register readback");
        wr(4, 200); wr(7, 1); #23_000_000;
        spi(16'h7F00); ok(r == 8'hA5, "chip-alive ID reads A5");
        wr(0, 128); spi(16'h0000); ok(r == 128, "register readback");
        wr(2, 4); wr(3, 1); #6000; ok(!H && !L, "run without arm stays off");
        wr(3, 3); meas;
        $display("     period=%0d clk (%0.1f kHz) high=%0d low=%0d dead=%0d", per, 50000.0/per, hi, lo, dt);
        ok(per == 256, "period 256 clk = 195.3 kHz"); ok(hi == 123 && lo == 123 && dt == 10, "50% duty, 5 clk dead time per edge");
        wr(1, 63); wr(0, 16); wr(2, 1); meas;
        $display("     period=%0d clk (%0.1f kHz) high=%0d low=%0d dead=%0d", per, 50000.0/per, hi, lo, dt);
        ok(per == 64 && hi == 14 && lo == 46, "fast mode 781 kHz, 25% duty");
        wr(0, 0);   meas; ok(hi == 0 && lo == 64, "0% duty");
        wr(0, 255); meas; ok(hi == 64 && lo == 0, "100% duty");
        // 隨機設定，每次都量，和公式比對
        begin : rnd integer bad, T, D, Z, eh, el; bad = 0;
            for (i = 0; i < N; i = i + 1) begin
                T = 40 + ($random(seed) & 8'h7F); Z = $random(seed) & 7; D = Z + 2 + ($unsigned($random(seed)) % (T - 2*Z - 4));
                wr(1, T); wr(2, Z); wr(0, D); meas; eh = D - (Z+1); el = T + 1 - D - (Z+1);
                if (per != T+1 || hi != eh || lo != el) begin bad = bad + 1; if (bad < 4) $display("     T=%0d Z=%0d D=%0d got %0d %0d %0d", T, Z, D, per, hi, lo); end end
            ok(bad == 0, "random PWM settings match formula"); end
        // 保護：在時脈邊緣之間觸發，1 ns 內就要關
        wr(1, 255); wr(0, 128); wr(2, 4); meas; @(posedge H); #3; fault_n = 0; #1;
        ok(!H && !L, "fault kills output within 1 ns"); led; ok(cR == lvl(200,255), "LED keeps running during fault"); fault_n = 1; #20000;
        ok(!H && !L && LOCK, "stays locked after fault clears");
        fault_n = 0; wr(3, 3); fault_n = 1; #10000; ok(LOCK, "cannot arm while fault active");
        wr(3, 3); meas; ok(hi == 123, "recovers after re-arm");
        @(posedge H); #7 rst_n = 0; #1 ok(!H && !L, "reset kills output"); #50;
        ok(both == 0, "H and L never on together");
        $display("%0s errors=%0d", err ? "RESULT: FAIL" : "RESULT: ALL PASS", err); $finish;
    end
endmodule
