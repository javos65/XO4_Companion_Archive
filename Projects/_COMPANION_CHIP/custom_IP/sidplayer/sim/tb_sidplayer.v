// tb_sidplayer.v - testbench for sidplayer.v
// Loads data/mario_sfx.mem through the slave port (as the MKR does with the 0x1A burst),
// runs a command schedule and logs every SID write as "frame reg value" (frame counted from
// the first command) to sid_writes.txt. tools/sidplayer_ref.py makes the expected log from
// the same image and schedule; compare with sidplayer_ref.py --check.
// Register checks (read-back, STATUS, END, IRQ, pass-through read) print PASS/FAIL here.
`timescale 1ns / 1ps
module tb_sidplayer;
    reg clk = 1'b0, rst_n = 1'b0;
    always #18.5 clk = ~clk;                       // 27 MHz

    reg         s_req = 1'b0, s_we = 1'b0, s_cpu = 1'b0;
    reg  [15:0] s_addr = 16'd0;
    reg  [7:0]  s_wd = 8'd0;
    wire        s_ack, s_irq;
    wire [7:0]  s_rd;
    wire        m_req, m_we, m_cpu;
    wire [15:0] m_addr;
    wire [7:0]  m_wd;
    reg         m_ack = 1'b0;
    reg  [7:0]  m_rd = 8'hFF;

    sidplayer #(.CLK_HZ(27000000), .TICK_US(50)) dut (
        .clk_i(clk), .rst_n_i(rst_n),
        .s_req_i(s_req), .s_we_i(s_we), .s_addr_i(s_addr), .s_wd_i(s_wd), .s_cpu_i(s_cpu),
        .s_ack_o(s_ack), .s_rd_o(s_rd), .s_irq_o(s_irq),
        .m_req_o(m_req), .m_we_o(m_we), .m_addr_o(m_addr), .m_wd_o(m_wd), .m_cpu_o(m_cpu),
        .m_ack_i(m_ack), .m_rd_i(m_rd));

    // frame counter: one per player tick
    integer frame = 0, base = 0, logf, errors = 0;
    always @(posedge clk) if (dut.tick_take) frame <= frame + 1;

    // SID model: ack one clock after req, log writes, reads return $55
    always @(posedge clk) begin
        m_ack <= m_req;
        if (m_req) begin
            m_rd <= 8'h55;
            if (m_we) $fwrite(logf, "%0d %02X %02X\n", frame - base, m_addr[4:0], m_wd);
        end
    end

    reg [7:0] q;
    task bus(input we, input [15:0] a, input [7:0] d);
        begin
            @(posedge clk); #1 s_req = 1'b1; s_we = we; s_addr = a; s_wd = d;
            @(posedge clk); #1 s_req = 1'b0;
            while (!s_ack) begin @(posedge clk); #1; end
            q = s_rd;
        end
    endtask
    task wr(input [15:0] a, input [7:0] d); bus(1'b1, a, d); endtask
    task rd(input [15:0] a); bus(1'b0, a, 8'h00); endtask
    task expect8(input [15:0] a, input [7:0] v, input [8*24-1:0] what);
        begin
            rd(a);
            if (q !== v) begin errors = errors + 1; $display("FAIL %0s: $%04X = %02X, expected %02X", what, a, q, v); end
            else $display("ok   %0s: $%04X = %02X", what, a, q);
        end
    endtask
    // wait until relative frame r has been processed (player idle again)
    task at(input integer r);
        begin
            while (frame - base < r) @(posedge clk);
            while (dut.st != 5'd0) @(posedge clk);
        end
    endtask

    reg [7:0] img [0:4095];
    integer n;
    localparam integer IMG_LEN = 1100;
    localparam [15:0] R = 16'hD020;

    initial begin
        logf = $fopen("sid_writes.txt", "w");
        $readmemh("../data/mario_sfx.mem", img);
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        expect8(R + 6, 8'h10, "VERSION");
        expect8(R + 3, 8'h01, "CTRL reset");
        expect8(16'h0005, 8'h00, "RAM empty");
        // load the image
        for (n = 0; n < IMG_LEN; n = n + 1) wr(n[15:0], img[n]);
        expect8(16'h0000, img[0], "RAM dir[0]");
        expect8(16'h0040, img[64], "RAM $040");
        expect8(16'h0041, img[65], "RAM $041");
        expect8(16'hD01B, 8'h55, "SID pass-through read");
        // SID pass-through write, logged before frame 0 as frame -N (ignored by the compare)

        // schedule (relative frames; commands after frame r is processed)
        base = frame;
        at(0);
        wr(R + 2, 8'h02);          // IEN: slot 1
        wr(R + 8, 8'h06);          // slot 0: entry 6 (level reached), voice as stored
        wr(R + 9, 8'h24);          // slot 1: entry 4 (jump) on voice 2
        // MKR loop RAM reads while the player reads the same RAM (read port arbitration)
        while (frame - base < 5) @(posedge clk);
        @(posedge clk); while (!dut.tick_take) @(posedge clk);
        for (n = 64; n < 96; n = n + 1) begin
            rd(n[15:0]);
            if (q !== img[n]) begin errors = errors + 1; $display("FAIL busy read $%04X = %02X, expected %02X", n, q, img[n]); end
        end
        $display("ok   32 RAM reads during player activity");
        at(20);
        wr(R + 10, 8'h30);         // slot 2: entry 0 (landing) on voice 3
        at(30);
        wr(R + 0, 8'h01);          // stop slot 0
        at(360);
        expect8(R + 0, 8'h00, "STATUS all done");
        expect8(R + 1, 8'h06, "END slots 1,2");
        if (s_irq !== 1'b1) begin errors = errors + 1; $display("FAIL irq not set"); end
        else $display("ok   irq set (END & IEN)");
        wr(R + 1, 8'hFF);
        if (s_irq !== 1'b0) begin errors = errors + 1; $display("FAIL irq not cleared"); end
        else $display("ok   irq cleared");
        wr(R + 3, 8'h03);          // player on + voice lock
        wr(R + 11, 8'h21);         // slot 3: entry 1 (hit hard) on voice 2
        at(371);
        expect8(R + 0, 8'h08, "STATUS slot 3");
        wr(16'hD008, 8'hAA);       // voice 2 freq hi: locked, dropped
        wr(16'hD00E, 8'hBB);       // voice 3 freq lo: passed
        wr(16'hD018, 8'h0F);       // volume: passed
        at(381);
        wr(R + 0, 8'h08);          // stop slot 3 -> control of voice 2 = $00 at frame 382
        at(390);
        expect8(R + 0, 8'h00, "STATUS after stop");
        expect8(R + 1, 8'h00, "END after stop");
        wr(16'hD008, 8'hCC);       // voice 2 no longer locked: passed
        at(392);
        $fclose(logf);
        if (errors == 0) $display("REGISTER CHECKS PASS"); else $display("REGISTER CHECKS FAIL (%0d)", errors);
        $finish;
    end
endmodule
