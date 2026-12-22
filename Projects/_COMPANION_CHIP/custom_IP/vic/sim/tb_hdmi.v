`timescale 1ns/1ps
// tb_hdmi.v - HDMI output of the VIC IP 2.1: runs the whole vic (RAM read data 0, no bus traffic)
// with a 1 kHz sine at 48 kHz on aud_i, and dumps the three TMDS symbols of every pixel clock
// (hdmi_sym.txt) and the audio samples sent in (hdmi_aud_in.txt). tools/hdmi_check.py decodes
// the stream independently and checks timing, guard bands, preambles, packets and the audio.
module tb_hdmi;
    reg clk = 1'b0, clk_ser = 1'b0;
    always #3.7037 clk_ser = ~clk_ser;           // 135 MHz
    initial begin #1.0; forever #18.5185 clk = ~clk; end   // 27 MHz
    reg rst_n = 1'b0, lock = 1'b0;

    // audio: exact 48 kHz strobe from 27 MHz, 1 kHz sine
    reg  [25:0] aacc = 26'd0;
    reg         astb = 1'b0;
    reg  [15:0] aud = 16'd0;
    integer     an = 0;
    integer     fa, fs;
    always @(posedge clk) begin
        if (aacc + 26'd48000 >= 26'd27000000) begin
            aacc <= aacc + 26'd48000 - 26'd27000000;
            astb <= 1'b1;
            aud  <= $rtoi(12000.0 * $sin(2.0 * 3.14159265358979 * an / 48.0)) + (an % 7);
            an   <= an + 1;
        end else begin
            aacc <= aacc + 26'd48000;
            astb <= 1'b0;
        end
    end
    reg rec = 1'b0;
    always @(posedge clk) if (rec && astb) $fdisplay(fa, "%0d", $signed(aud));

    wire        tclk_p, tclk_n;
    wire [2:0]  td_p, td_n;
    vic #(.HDMI(1)) dut (
        .clk_i(clk), .clk_ser_i(clk_ser), .pll_lock_i(lock), .rst_n_i(rst_n),
        .t_req_i(1'b0), .t_we_i(1'b0), .t_addr_i(16'd0), .t_wd_i(8'd0), .t_cpu_i(1'b0),
        .t_ack_o(), .t_rd_o(), .t_cons_i(1'b0), .t_cons_addr_i(16'd0), .irq_o(), .vblank_o(),
        .aud_i(aud), .aud_stb_i(astb),
        .vbm_ce_o(), .vbm_addr_o(), .vbm_wd_o(), .vbm_we_o(), .vbm_rd_i(8'h00),
        .vscr_ce_o(), .vscr_addr_o(), .vscr_wd_o(), .vscr_we_o(), .vscr_rd_i(8'h00),
        .vcol_ce_o(), .vcol_addr_o(), .vcol_wd_o(), .vcol_we_o(), .vcol_rd_i(8'h00),
        .vfnt_ce_o(), .vfnt_addr_o(), .vfnt_wd_o(), .vfnt_we_o(), .vfnt_rd_i(8'h00),
        .vspr_ce_o(), .vspr_addr_o(), .vspr_wd_o(), .vspr_we_o(), .vspr_rd_i(8'h00),
        .tmds_clk_p_o(tclk_p), .tmds_clk_n_o(tclk_n), .tmds_d_p_o(td_p), .tmds_d_n_o(td_n)
    );

    always @(posedge clk) if (rec) $fdisplay(fs, "%h %h %h", dut.sym0, dut.sym1, dut.sym2);

    initial begin
        fa = $fopen("hdmi_aud_in.txt", "w");
        fs = $fopen("hdmi_sym.txt", "w");
        #200; lock = 1'b1; rst_n = 1'b1;
        repeat (1000) @(posedge clk);
        rec = 1'b1;
        repeat (858 * 525 * 2 + 5000) @(posedge clk);       // a little over 2 frames
        rec = 1'b0;
        $fclose(fa); $fclose(fs);
        $display("DONE: tb_hdmi");
        $finish;
    end
endmodule

// behavioural model of the Lattice ODDRXE (D0 in the first half of SCLK)
module ODDRXE (input D0, input D1, input SCLK, input RST, output Q);
    reg d0r, d1r;
    always @(posedge SCLK) begin d0r <= D0; d1r <= D1; end
    assign Q = SCLK ? d0r : d1r;
endmodule
