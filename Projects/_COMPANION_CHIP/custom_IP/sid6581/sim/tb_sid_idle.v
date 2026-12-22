`timescale 1ns/1ps
// tb_sid_idle.v - idle-tone check of the sigma-delta output after a note ends.
// Two sid6581 instances get the same register writes: u0 PWM without fade, u1 PWM with silence fade.
// Plays a 1 kHz triangle (as SID_Sound menu 7) for 40 ms, releases it, and records 600 ms (covers the u1 fade).
// Each instance's audio_o is reduced to ones-per-64-clocks (421875 Hz) in idle_d0.txt / idle_d1.txt
// for tools/idle_tone.py.
module tb_sid_idle;
    reg clk = 1'b0;
    always #18.518 clk = ~clk;                   // 27 MHz
    reg        rst_n = 1'b0;
    reg        req = 1'b0, we = 1'b0;
    reg [15:0] addr = 16'd0;
    reg [7:0]  wd = 8'd0;
    wire       a0, a1;
    wire [7:0] rd0, rd1;
    wire [15:0] s0, s1;
    wire       k0, k1, i0, i1, st0, st1;

    sid6581 #(.AUDIO_MODE(1), .FADE(0)) u0 (.clk_i(clk), .rst_n_i(rst_n), .req_i(req), .we_i(we), .addr_i(addr),
        .wd_i(wd), .cpu_i(1'b0), .ack_o(k0), .rd_o(rd0), .irq_o(i0), .audio_o(a0),
        .sample_o(s0), .sample_stb_o(st0));
    sid6581 #(.AUDIO_MODE(1), .FADE(1)) u1 (.clk_i(clk), .rst_n_i(rst_n), .req_i(req), .we_i(we), .addr_i(addr),
        .wd_i(wd), .cpu_i(1'b0), .ack_o(k1), .rd_o(rd1), .irq_o(i1), .audio_o(a1),
        .sample_o(s1), .sample_stb_o(st1));

    integer f0, f1, f2;
    integer n = 0, c0 = 0, c1 = 0;
    reg rec = 1'b0;
    always @(posedge clk) if (rec) begin
        c0 = c0 + a0; c1 = c1 + a1; n = n + 1;
        if (n == 64) begin
            $fdisplay(f0, "%0d", c0); $fdisplay(f1, "%0d", c1);
            $fdisplay(f2, "%0d", $signed(s1));
            n = 0; c0 = 0; c1 = 0;
        end
    end

    integer fo = 0, fn = 0, ferr = 0;
    reg fcount = 1'b0;
    always @(posedge clk) if (fcount) begin fo = fo + a1; fn = fn + 1; end

    integer ticks = 0;
    always @(posedge clk) if (u0.tick) ticks = ticks + 1;
    task wr(input [4:0] a, input [7:0] d);
        begin
            @(posedge clk); req <= 1'b1; we <= 1'b1; addr <= {11'd0, a}; wd <= d;
            @(posedge clk); req <= 1'b0; we <= 1'b0;
            @(posedge clk);
        end
    endtask
    task wait_ms(input integer ms);
        integer t0;
        begin t0 = ticks; while (ticks < t0 + ms * 985) @(posedge clk); end
    endtask

    initial begin
        f0 = $fopen("idle_d0.txt", "w"); f1 = $fopen("idle_d1.txt", "w"); f2 = $fopen("idle_s.txt", "w");
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);
        wr(5'd24, 8'h0F);                                  // volume 15
        wait_ms(30);                                       // let the DC blocker settle
        rec = 1'b1;
        // voice 1: 1 kHz triangle (FREQ 17029), AD $00, SR $F0, gate on
        wr(5'd0, 8'h85); wr(5'd1, 8'h42); wr(5'd2, 8'h00); wr(5'd3, 8'h08);
        wr(5'd5, 8'h00); wr(5'd6, 8'hF0);
        wr(5'd4, 8'h11);
        wait_ms(40);
        wr(5'd4, 8'h10);                                   // gate off: release
        wait_ms(600);
        rec = 1'b0;
        $fclose(f0); $fclose(f1); $fclose(f2);
        // ---- fade check (u1, FADE = 1): pin low after the fade, back up on the next note ----
        fo = 0; fn = 0; fcount = 1;
        wait_ms(50);
        fcount = 0;
        $display("FADE: u1 ped %0d, ones %0d of %0d clocks in 50 ms of silence (expect 0)",
                 u1.g_pwm.ped, fo, fn);
        if (fo != 0 || u1.g_pwm.ped != 0) ferr = ferr + 1;
        if (u0.g_pwm.ped != 32768) ferr = ferr + 1;      // FADE = 0 never fades
        wr(5'd4, 8'h11);                                   // next note
        wait_ms(5);
        $display("FADE: u1 ped %0d 5 ms after note start", u1.g_pwm.ped);
        wait_ms(7);
        $display("FADE: u1 ped %0d 12 ms after note start (expect 32768)", u1.g_pwm.ped);
        if (u1.g_pwm.ped != 32768) ferr = ferr + 1;
        wr(5'd4, 8'h10);
        $display("FADE %s", (ferr == 0) ? "PASS" : "FAIL");
        $display("DONE: tb_sid_idle");
        $finish;
    end
endmodule
