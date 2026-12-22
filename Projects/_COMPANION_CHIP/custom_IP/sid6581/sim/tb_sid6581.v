`timescale 1ns/1ps
// tb_sid6581.v - self-checking testbench for sid6581; writes sid_samples.txt (49262 Hz, 16-bit)
// for tools/samples2wav.py.
module tb_sid6581;
    reg clk = 1'b0;
    always #18.518 clk = ~clk;                   // 27 MHz
    reg        rst_n = 1'b0;
    reg        req = 1'b0, we = 1'b0;
    reg [15:0] addr = 16'd0;
    reg [7:0]  wd = 8'd0;
    wire       ack, irq, audio;
    wire [7:0] rd;
    wire [15:0] sample;
    wire       stb;

    sid6581 #(.FADE(0)) dut (.clk_i(clk), .rst_n_i(rst_n), .req_i(req), .we_i(we), .addr_i(addr), .wd_i(wd),
                 .cpu_i(1'b0), .ack_o(ack), .rd_o(rd), .irq_o(irq), .audio_o(audio),
                 .sample_o(sample), .sample_stb_o(stb));

    integer errors = 0;
    integer fh;
    integer dec = 0;
    // tick counter
    integer ticks = 0;
    always @(posedge clk) if (dut.tick) ticks = ticks + 1;
    // sigma-delta statistics
    real ones = 0.0, nclk = 0.0, ssum = 0.0;
    always @(posedge clk) if (rst_n) begin
        nclk = nclk + 1.0;
        if (audio) ones = ones + 1.0;
        ssum = ssum + $itor($signed(dut.samp));
    end
    // sample dump: sample_o at 48 kHz; also count the strobes
    integer nstb = 0;
    always @(posedge clk) if (stb) begin
        nstb = nstb + 1;
        $fdisplay(fh, "%0d", $signed(sample));
    end

    task wr(input [4:0] a, input [7:0] d);
        begin
            @(posedge clk); req <= 1'b1; we <= 1'b1; addr <= {11'd0, a}; wd <= d;
            @(posedge clk); req <= 1'b0; we <= 1'b0;
            @(posedge clk);
        end
    endtask
    reg [7:0] rv;
    task rdr(input [4:0] a);
        begin
            @(posedge clk); req <= 1'b1; we <= 1'b0; addr <= {11'd0, a};
            @(posedge clk); req <= 1'b0;
            @(posedge clk); if (!ack) begin $display("ERROR: no ack"); errors = errors + 1; end
            rv = rd;
        end
    endtask
    task wait_ticks(input integer n);
        integer t0;
        begin t0 = ticks; while (ticks < t0 + n) @(posedge clk); end
    endtask
    task wait_ms(input integer ms);
        begin wait_ticks(ms * 985); end
    endtask
    task voice(input integer v, input [15:0] f, input [11:0] p, input [7:0] ad, input [7:0] sr);
        begin
            wr(v*7+0, f[7:0]); wr(v*7+1, f[15:8]); wr(v*7+2, p[7:0]); wr(v*7+3, {4'd0, p[11:8]});
            wr(v*7+5, ad); wr(v*7+6, sr);
        end
    endtask

    integer i, r0, rises, distinct;
    reg [255:0] seen;
    real duty, dexp;

    initial begin
        fh = $fopen("sid_samples.txt", "w");
        repeat (20) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        // ---- register read-back of write-only and pot registers ----
        rdr(5'd0);  if (rv !== 8'hFF) begin $display("ERROR: $00 read %h", rv); errors = errors + 1; end
        rdr(5'd25); if (rv !== 8'hFF) begin $display("ERROR: $19 read %h", rv); errors = errors + 1; end

        // ---- test 1: oscillator frequency (voice 3, FREQ $4000 -> MSB rise every 1024 ticks) ----
        wr(5'd24, 8'h8F);                                  // 3OFF, volume 15 (voice 3 silent)
        voice(2, 16'h4000, 12'h800, 8'h00, 8'hF0);
        wr(5'd18, 8'h20);                                  // sawtooth, gate off
        wait_ticks(100);
        rises = 0; r0 = ticks;
        while (ticks < r0 + 10240) begin
            @(posedge clk); if (dut.tick && dut.r3) rises = rises + 1;
        end
        $display("T1 oscillator: %0d MSB rises in 10240 ticks (expect 10)", rises);
        if (rises < 9 || rises > 11) errors = errors + 1;

        // ---- test 2: ENV3 attack 0 = 9 ticks per step -> $FF after 2295 ticks ----
        wr(5'd18, 8'h21);                                  // sawtooth + gate
        wait_ticks(2000);
        rdr(5'd28); $display("T2 ENV3 after 2000 ticks = %h (expect DE..E2)", rv);
        if (rv < 8'hD8 || rv > 8'hE8) errors = errors + 1;
        wait_ticks(400);
        rdr(5'd28); $display("T2 ENV3 after 2400 ticks = %h (expect FF)", rv);
        if (rv !== 8'hFF) errors = errors + 1;
        rdr(5'd27); $display("T2 OSC3 = %h", rv);

        // ---- test 3: noise on OSC3 ----
        wr(5'd18, 8'h81);
        seen = 256'd0; distinct = 0;
        for (i = 0; i < 100; i = i + 1) begin
            wait_ticks(64); rdr(5'd27);
            if (!seen[rv]) begin seen[rv] = 1'b1; distinct = distinct + 1; end
        end
        $display("T3 noise: %0d distinct OSC3 values in 100 reads (expect > 50)", distinct);
        if (distinct <= 50) errors = errors + 1;
        wr(5'd18, 8'h80);                                  // gate off

        // ---- audio segments (analysed by samples2wav.py) ----
        // A 0.30 s: voice 1 sawtooth 440 Hz, AD $09 SR $A0, no filter
        wr(5'd24, 8'h8F); wr(5'd23, 8'h00);
        voice(0, 16'd7493, 12'h800, 8'h09, 8'hA0);
        wr(5'd4, 8'h21);
        wait_ms(300);
        wr(5'd4, 8'h20);
        // B1 0.15 s: voice 1 pulse 1 kHz, unfiltered
        voice(0, 16'd17029, 12'h800, 8'h00, 8'hF0);
        wr(5'd4, 8'h41);
        wait_ms(150);
        // B2 0.15 s: same, through LP, FC = 128 (about 230 Hz), resonance 0
        wr(5'd21, 8'h00); wr(5'd22, 8'h10); wr(5'd23, 8'h01); wr(5'd24, 8'h9F);
        wait_ms(150);
        wr(5'd4, 8'h40);
        // C 0.30 s: voice 1 pulse 220 Hz through LP with FC sweep up, resonance 15
        wr(5'd23, 8'hF1);
        voice(0, 16'd3746, 12'h400, 8'h00, 8'hF0);
        wr(5'd4, 8'h41);
        for (i = 0; i < 60; i = i + 1) begin
            wr(5'd22, 8'h08 + i * 3); wait_ms(5);
        end
        wr(5'd4, 8'h40);
        wr(5'd23, 8'h00); wr(5'd24, 8'h8F);
        // D 0.30 s: voice 1 triangle 660 Hz ring-modulated by voice 3 (430 Hz), voice 2 noise hit
        voice(2, 16'd7323, 12'h800, 8'h00, 8'hF0);
        voice(0, 16'd11240, 12'h800, 8'h00, 8'hF0);
        voice(1, 16'd30000, 12'h800, 8'h06, 8'h06);
        wr(5'd4, 8'h15); wr(5'd11, 8'h81);
        wait_ms(300);
        wr(5'd4, 8'h14); wr(5'd11, 8'h80);
        wait_ms(20);

        // ---- test 4: audio_o duty vs mean sample (PWM: 0.5 + s/65536, sigma-delta: 0.5 + s/131072) ----
        duty = ones / nclk;
        dexp = 0.5 + (ssum / nclk) / ((dut.AUDIO_MODE != 0) ? 65536.0 : 131072.0);
        $display("T4 audio_o duty %f, expected %f", duty, dexp);
        if (duty - dexp > 0.002 || dexp - duty > 0.002) errors = errors + 1;

        // ---- test 5: sample_o rate 48 kHz ----
        $display("T5 sample_o strobes %0d in %0d clocks: %f Hz (expect 48000)", nstb, $rtoi(nclk),
                 nstb * 27.0e6 / nclk);
        if (nstb * 27.0e6 / nclk < 47990.0 || nstb * 27.0e6 / nclk > 48010.0) errors = errors + 1;

        $fclose(fh);
        if (errors == 0) $display("PASS: tb_sid6581");
        else             $display("FAIL: tb_sid6581 errors=%0d", errors);
        $finish;
    end
endmodule
