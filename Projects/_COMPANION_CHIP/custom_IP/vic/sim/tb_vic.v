// -----------------------------------------------------------------------------
// tb_vic.v - self-checking testbench for the VIC IP (step V0/V1)
// SPI controller model (mode 0, 12 MHz), APB model, 25.2 MHz pixel/system clock,
// 126 MHz serial clock. One video frame is written to frame.ppm (640 x 480).
// The reset controller runs with CLK_HZ = 25200, so one "millisecond" is 25 clocks.
// -----------------------------------------------------------------------------
`timescale 1ns/1ps
`ifndef FONT_HEX
`define FONT_HEX "font_vic.hex"
`endif
module tb_vic;

    localparam real TSER  = 7.936;          // 126 MHz
    localparam real THALF = 41.667;         // 12 MHz SPI: half period

    reg clk_ser = 0, clk = 0, rst_n = 0, lock = 0;
    always #(TSER/2) clk_ser = ~clk_ser;
    always #(TSER*5/2) clk = ~clk;          // 25.2 MHz, edges aligned with clk_ser

    reg         PSEL = 0, PENABLE = 0, PWRITE = 0;
    reg  [17:0] PADDR = 0;
    reg  [31:0] PWDATA = 0;
    wire [31:0] PRDATA;
    wire        PREADY, PSLVERR, int_o;

    reg  sck = 0, cs_n = 1, mosi = 0;
    wire miso, irq_n;
    tri1 rst_mkr_n;
    reg  [1:0] dip = 2'b11;
    wire [3:0] led;
    wire tclk_p, tclk_n;
    wire [2:0] td_p, td_n;

    vic #(.CLK_HZ(25200), .HOLD_AT_RESET(1), .AUTO_MS(5000), .DIP_BYPASS_LEVEL(0)) dut (
        .clk_i(clk), .clk_ser_i(clk_ser), .pll_lock_i(lock), .rst_n_i(rst_n),
        .PSEL(PSEL), .PENABLE(PENABLE), .PADDR(PADDR), .PWRITE(PWRITE), .PWDATA(PWDATA),
        .PRDATA(PRDATA), .PREADY(PREADY), .PSLVERR(PSLVERR), .int_o(int_o),
        .mkr_sck_i(sck), .mkr_cs_n_i(cs_n), .mkr_mosi_i(mosi), .mkr_miso_o(miso),
        .mkr_irq_n_o(irq_n), .mkr_rst_n_o(rst_mkr_n),
        .dip_i(dip), .led_o(led),
        .tmds_clk_p_o(tclk_p), .tmds_clk_n_o(tclk_n), .tmds_d_p_o(td_p), .tmds_d_n_o(td_n)
    );

    integer errors = 0;
    integer checks = 0;

    task check(input [255:0] what, input [31:0] got, input [31:0] exp);
        begin
            checks = checks + 1;
            if (got !== exp) begin
                errors = errors + 1;
                $display("FAIL %0s: got 0x%0h, expected 0x%0h (t=%0t)", what, got, exp, $time);
            end
        end
    endtask

    // ------------------------------------------------------------- APB model
    task apb_write(input [15:0] a, input [7:0] d);
        begin
            @(posedge clk); #1 PSEL = 1; PWRITE = 1; PADDR = {a, 2'b00}; PWDATA = {24'd0, d}; PENABLE = 0;
            @(posedge clk); #1 PENABLE = 1;
            @(posedge clk); while (!PREADY) @(posedge clk);
            #1 PSEL = 0; PENABLE = 0; PWRITE = 0;
        end
    endtask

    task apb_read(input [15:0] a, output [7:0] d);
        begin
            @(posedge clk); #1 PSEL = 1; PWRITE = 0; PADDR = {a, 2'b00}; PENABLE = 0;
            @(posedge clk); #1 PENABLE = 1;
            @(posedge clk); while (!PREADY) @(posedge clk);
            d = PRDATA[7:0]; #1 PSEL = 0; PENABLE = 0;
        end
    endtask

    // ------------------------------------------------------------- SPI model
    task spi_byte(input [7:0] tx, output [7:0] rx);
        integer i;
        begin
            for (i = 7; i >= 0; i = i - 1) begin
                mosi = tx[i];
                #(THALF) sck = 1; rx[i] = miso;
                #(THALF) sck = 0;
            end
        end
    endtask

    task spi_begin; begin cs_n = 0; #(THALF); end endtask
    task spi_end;   begin #(THALF); cs_n = 1; #1000; end endtask

    reg [7:0] rb [0:4095];
    reg [7:0] st0, r;
    integer k;

    task wr8(input [7:0] a, input integer n);           // data from rb[0..n-1]
        begin
            spi_begin; spi_byte(8'h02, st0); spi_byte(a, r);
            for (k = 0; k < n; k = k + 1) spi_byte(rb[k], r);
            spi_end;
        end
    endtask
    task rd8(input [7:0] a, input integer n);           // data into rb[0..n-1]
        begin
            spi_begin; spi_byte(8'h03, st0); spi_byte(a, r); spi_byte(8'h00, r);
            for (k = 0; k < n; k = k + 1) spi_byte(8'h00, rb[k]);
            spi_end;
        end
    endtask
    task wr16(input [15:0] a, input integer n);
        begin
            spi_begin; spi_byte(8'h0A, st0); spi_byte(a[15:8], r); spi_byte(a[7:0], r);
            for (k = 0; k < n; k = k + 1) spi_byte(rb[k], r);
            spi_end;
        end
    endtask
    task rd16(input [15:0] a, input integer n);
        begin
            spi_begin; spi_byte(8'h0B, st0); spi_byte(a[15:8], r); spi_byte(a[7:0], r); spi_byte(8'h00, r);
            for (k = 0; k < n; k = k + 1) spi_byte(8'h00, rb[k]);
            spi_end;
        end
    endtask
    task reg_w(input [7:0] a, input [7:0] v); begin rb[0] = v; wr8(a, 1); end endtask
    task reg_r(input [7:0] a, output [7:0] v); begin rd8(a, 1); v = rb[0]; end endtask

    // ------------------------------------------------------------- frame dump
    // The frame is also kept in fb[] for the pixel checks.
    integer fd, px, ln;
    reg [23:0] fb [0:640*480-1];
    task dump_frame(input [8*24-1:0] fname);
        begin
            // wait for the start of a frame: first active pixel after vsync
            @(negedge dut.vs_n);
            @(posedge dut.de);
            fd = $fopen(fname, "w");
            $fwrite(fd, "P3\n640 480\n255\n");
            for (ln = 0; ln < 480; ln = ln + 1) begin
                if (ln != 0) @(posedge dut.de);
                for (px = 0; px < 640; px = px + 1) begin
                    @(negedge clk);
                    fb[ln * 640 + px] = {dut.r, dut.g, dut.b};
                    $fwrite(fd, "%0d %0d %0d\n", dut.r, dut.g, dut.b);
                end
            end
            $fclose(fd);
        end
    endtask

    // ------------------------------------------------------------- reference model
    // VIC-II palette (CLUT0 as loaded at reset)
    function [23:0] pal(input [3:0] n);
        case (n)
            4'd0: pal = 24'h000000;  4'd1: pal = 24'hFFFFFF;  4'd2: pal = 24'h68372B;  4'd3: pal = 24'h70A4B2;
            4'd4: pal = 24'h6F3D86;  4'd5: pal = 24'h588D43;  4'd6: pal = 24'h352879;  4'd7: pal = 24'hB8C76F;
            4'd8: pal = 24'h6F4F25;  4'd9: pal = 24'h433900;  4'd10: pal = 24'h9A6759; 4'd11: pal = 24'h444444;
            4'd12: pal = 24'h6C6C6C; 4'd13: pal = 24'h9AD284; 4'd14: pal = 24'h6C5EB5; default: pal = 24'h959595;
        endcase
    endfunction

    integer tdx = 0, tdy = 0;               // text shift back (= scx, scy with CR3 bit 5 fixed text)
    // expected colour index of source pixel (x, y) in the 320 x 200 window (RSEL = CSEL = 1)
    function [3:0] model_idx(input integer x, input integer y, input bmm, input ovl,
                             input font10, input cellbg, input [3:0] b0c);
        integer row, line, cidx, tx, ty;
        reg [7:0] code, colr, fbyte, bmb;
        reg       tb;
        reg [3:0] nib;
        begin
            tx   = (x + 320 - tdx) % 320; ty = (y + 200 - tdy) % 200;   // text position (fixed text)
            row  = font10 ? ty / 10 : ty / 8;
            line = font10 ? ty % 10 : ty % 8;
            cidx = row * 40 + tx / 8;
            code = (row < 25) ? dut.u_core.scr[cidx] : 8'h00;
            colr = (row < 25) ? dut.u_core.col[cidx] : 8'h00;
            fbyte = dut.u_core.fnt[{code[6:0], line[3:0]}];
            tb   = fbyte[7 - (tx % 8)] ^ code[7];
            bmb  = dut.u_core.bm[y * 160 + x / 2];
            nib  = (x % 2) ? bmb[3:0] : bmb[7:4];
            if (!bmm)                                   model_idx = tb ? colr[3:0] : (cellbg ? colr[7:4] : b0c);
            else if (ovl && tb)                         model_idx = colr[3:0];
            else if (ovl && cellbg && colr[7:4] != 0)   model_idx = colr[7:4];
            else if (nib == 4'd0)                       model_idx = b0c;
            else                                        model_idx = nib;
        end
    endfunction

    // CLUT1 is loaded by the test with a slightly different palette, so a wrong table shows up
    function [23:0] pal1(input [3:0] n);
        pal1 = pal(n) ^ 24'h0F0F0F;
    endfunction
    // CLUT2 / CLUT3 are loaded later with other variants; palt gives the colour of table t
    reg [1:0] clut_ld = 2'd0;               // highest table loaded with its test variant
    integer scx = 0, scy = 0;               // expected scroll start (x0, y0) in pixels of the mode
    function [23:0] palt(input [1:0] t, input [3:0] n);
        case (t)
            2'd0: palt = pal(n);
            2'd1: palt = pal1(n);
            2'd2: palt = (clut_ld >= 2) ? pal(n) ^ 24'h303030 : pal(n);
            default: palt = (clut_ld >= 3) ? pal(n) ^ 24'h3C3C3C : pal(n);
        endcase
    endfunction
    // table of a layer (0 graphics, 1 text, 2 border) or of sprite s (layer 3), with the CR3 swap
    function [1:0] model_tab(input [1:0] lay, input [2:0] s);
        reg [15:0] sc;
        begin
            sc = {dut.u_core.vr[57], dut.u_core.vr[56]};
            case (lay)
                2'd0: model_tab = dut.u_core.vr[55][1:0];
                2'd1: model_tab = dut.u_core.vr[55][3:2];
                2'd2: model_tab = dut.u_core.vr[55][5:4];
                default: model_tab = sc[2 * s +: 2];
            endcase
            model_tab = model_tab ^ {1'b0, dut.u_core.vr[47][0]};
        end
    endfunction
    // layer of a graphics pixel: 1 = text, 0 = graphics (same decisions as model_idx)
    function model_lay(input integer x, input integer y, input bmm, input ovl, input font10, input cellbg);
        integer row, line, cidx, tx, ty;
        reg [7:0] code, colr, fbyte;
        reg       tb;
        begin
            tx   = (x + 320 - tdx) % 320; ty = (y + 200 - tdy) % 200;   // text position (fixed text)
            row  = font10 ? ty / 10 : ty / 8;
            line = font10 ? ty % 10 : ty % 8;
            cidx = row * 40 + tx / 8;
            code = (row < 25) ? dut.u_core.scr[cidx] : 8'h00;
            colr = (row < 25) ? dut.u_core.col[cidx] : 8'h00;
            fbyte = dut.u_core.fnt[{code[6:0], line[3:0]}];
            tb   = fbyte[7 - (tx % 8)] ^ code[7];
            model_lay = !bmm || (ovl && tb) || (ovl && cellbg && colr[7:4] != 0);
        end
    endfunction
    // screen X / Y register value of a relative sprite (start x0, y0 in 320 x 200 pixels)
    function [8:0] rel_sx(input integer px, input integer x0);
        integer t;
        begin t = (px + 616 - x0) % 320; rel_sx = (t >= 308) ? t - 296 : t + 24; end
    endfunction
    function [7:0] rel_sy(input integer py, input integer y0);
        integer t;
        begin t = (py + 349 - y0) % 200; rel_sy = (t >= 190) ? t - 149 : t + 51; end
    endfunction

    // sprite model at source pixel (x, y): returns {mask[7:0], dp, on, colour[3:0]}
    function [16:0] model_spr(input integer x, input integer y);
        integer s, dx, dy, p, row, first, sx, sy;
        reg [2:0] top;
        reg [7:0] mask, b, r;
        reg [3:0] n, colr;
        reg       dp;
        begin
            mask = 8'd0; colr = 4'd0; dp = 1'b0; first = 1; top = 3'd0;
            for (s = 0; s < 8; s = s + 1) begin
                r  = dut.u_core.vr[21];
                sx = dut.u_core.vr[2 * s] + (dut.u_core.vr[16][s] ? 256 : 0);
                sy = dut.u_core.vr[2 * s + 1];
                if (dut.u_core.vr[58][s]) begin sx = rel_sx(sx, scx); sy = rel_sy(sy, scy); end
                dx = x + 24 - sx;
                dy = y + 51 - sy;
                p   = dut.u_core.vr[29][s] ? ((dx >= 0) ? dx / 2 : -1) : dx;
                row = dut.u_core.vr[23][s] ? ((dy >= 0) ? dy / 2 : -1) : dy;
                if (r[s] && p >= 0 && p < 24 && row >= 0 && row < 21) begin
                    b = dut.u_core.spr[s * 256 + row * 12 + p / 2];
                    n = (p % 2) ? b[3:0] : b[7:4];
                    if (n != 4'd0) begin
                        mask[s] = 1'b1;
                        if (first) begin
                            first = 0; top = s;
                            dp    = dut.u_core.vr[27][s];
                            colr  = dut.u_core.vr[28][s] ? dut.u_core.vr[39 + s][3:0] : n;
                        end
                    end
                end
            end
            model_spr = {top, mask, dp, (mask != 8'd0), colr};
        end
    endfunction

    // graphics foreground at source pixel (x, y) (multicolour bitmap or text)
    function model_fg(input integer x, input integer y, input bmm, input ovl, input font10);
        integer row, line, cidx, tx, ty;
        reg [7:0] code, fbyte, bmb;
        reg       tb;
        begin
            tx   = (x + 320 - tdx) % 320; ty = (y + 200 - tdy) % 200;   // text position (fixed text)
            row  = font10 ? ty / 10 : ty / 8;
            line = font10 ? ty % 10 : ty % 8;
            cidx = row * 40 + tx / 8;
            code = (row < 25) ? dut.u_core.scr[cidx] : 8'h00;
            fbyte = dut.u_core.fnt[{code[6:0], line[3:0]}];
            tb   = fbyte[7 - (tx % 8)] ^ code[7];
            bmb  = dut.u_core.bm[y * 160 + x / 2];
            model_fg = !bmm ? tb : ((((x % 2) ? bmb[3:0] : bmb[7:4]) != 4'd0) | (ovl & tb));
        end
    endfunction

    // compare the 320 x 200 window of fb[] with the model, all four display pixels per source pixel
    integer cx, cy, bad, mx, my;
    reg [7:0] exp_mm, exp_md;
    task check_window(input [255:0] what, input bmm, input ovl, input font10, input cellbg, input [3:0] b0c);
        reg [23:0] e;
        reg [16:0] sp;
        reg        g;
        begin
            bad = 0; exp_mm = 8'd0; exp_md = 8'd0;
            for (cy = 0; cy < 200; cy = cy + 1)
                for (cx = 0; cx < 320; cx = cx + 1) begin
                    mx = (cx + scx) % 320; my = (cy + scy) % 200;          // graphics scroll, sprites do not
                    sp = model_spr(cx, cy);
                    g  = model_fg(mx, my, bmm, ovl, font10);
                    if (sp[4] && !(sp[5] && g)) e = palt(model_tab(2'd3, sp[16:14]), sp[3:0]);
                    else                        e = palt(model_tab({1'b0, model_lay(mx, my, bmm, ovl, font10, cellbg)}, 3'd0),
                                                         model_idx(mx, my, bmm, ovl, font10, cellbg, b0c));
                    if ((sp[13:6] & (sp[13:6] - 8'd1)) != 8'd0) exp_mm = exp_mm | sp[13:6];
                    if (g) exp_md = exp_md | sp[13:6];
                    if (fb[(40 + 2 * cy) * 640 + 2 * cx] !== e || fb[(41 + 2 * cy) * 640 + 2 * cx + 1] !== e) begin
                        if (bad < 5) $display("  %0s: pixel (%0d,%0d) got %h expected %h", what, cx, cy,
                                              fb[(40 + 2 * cy) * 640 + 2 * cx], e);
                        bad = bad + 1;
                    end
                end
            check(what, bad, 0);
        end
    endtask

    // compare the 640 x 400 hires window of fb[] with the model (8-line font for the overlay text)
    task check_hires(input [255:0] what, input ovl, input cellbg, input [3:0] b0c, input [3:0] b1c);
        reg [23:0] e;
        reg [7:0]  hb, code, colr, fbyte;
        reg        pb, tb;
        reg [3:0]  ei, ln4;
        integer    celli;
        begin
            bad = 0;
            for (cy = 0; cy < 400; cy = cy + 1)
                for (cx = 0; cx < 640; cx = cx + 1) begin
                    mx    = (cx + scx) % 640; my = (cy + scy) % 400;
                    hb    = dut.u_core.bm[my * 80 + mx / 8];
                    pb    = hb[7 - (mx % 8)];
                    celli = (my / 16) * 40 + mx / 16;
                    code  = dut.u_core.scr[celli];
                    colr  = dut.u_core.col[celli];
                    ln4   = (my / 2) % 8;
                    fbyte = dut.u_core.fnt[{code[6:0], ln4}];
                    tb    = fbyte[7 - ((mx / 2) % 8)] ^ code[7];
                    if (ovl && tb) ei = colr[3:0];
                    else if (pb)   ei = cellbg ? colr[3:0] : b1c;
                    else           ei = cellbg ? colr[7:4] : b0c;
                    e = pal(ei);
                    if (fb[(40 + cy) * 640 + cx] !== e) begin
                        if (bad < 5) $display("  %0s: pixel (%0d,%0d) got %h expected %h", what, cx, cy,
                                              fb[(40 + cy) * 640 + cx], e);
                        bad = bad + 1;
                    end
                end
            check(what, bad, 0);
        end
    endtask

    // ------------------------------------------------------------- test
    reg [7:0] v, v2;
    integer i, fr0, n_ok, ax0, ay0, ax1, ay1;

    task set_offset(input integer x, input integer y);
        begin
            rb[0] = x; rb[1] = x >> 8; rb[2] = y; rb[3] = y >> 8;
            wr8(8'h31, 4);
        end
    endtask
    integer sn, rw, bx, pl, pr, cl, cr2;

    initial begin
        #200 lock = 1;
        #200 rst_n = 1;
        #2000;

        // ---- identification over APB and SPI
        apb_read(16'hD080, v); check("APB ID0", v, 8'h58);
        apb_read(16'hD083, v); check("APB ID3", v, 8'h43);
        rd8(8'h80, 5);
        check("SPI ID0", rb[0], 8'h58); check("SPI ID1", rb[1], 8'h4F);
        check("SPI ID2", rb[2], 8'h34); check("SPI ID3", rb[3], 8'h43);
        check("SPI VERSION", rb[4], 8'h26);
        apb_read(16'hD085, v); check("APB CAPS", v, 8'hFF);

        // ---- VIC registers
        reg_w(8'h20, 8'h06);                     // border blue
        reg_w(8'h21, 8'h00);                     // background black
        reg_w(8'h11, 8'h3B);                     // BMM, DEN, RSEL, YSCROLL 3
        reg_w(8'h16, 8'h08);                     // CSEL
        reg_r(8'h20, v); check("D020 read", v, 8'hF6);
        reg_r(8'h11, v); check("D011 read", v, 8'h3B);
        reg_r(8'h3F, v); check("D03F VICVER", v, 8'h07);
        rd8(8'h37, 5);
        check("CLUTSEL reset", rb[0], 8'h00); check("SPRCLUTA reset", rb[1], 8'h55);
        check("SPRCLUTB reset", rb[2], 8'h55); check("SPRREL reset", rb[3], 8'h00); check("D03B read", rb[4], 8'hFF);
        reg_r(8'h18, v); check("D018 read", v, 8'hFF);
        apb_read(16'hD020, v); check("APB D020", v, 8'hF6);

        // ---- bitmap burst write and read back over SPI
        for (i = 0; i < 160; i = i + 1) rb[i] = i * 7 + 3;
        wr16(16'h1000, 160);
        rd16(16'h1000, 160);
        n_ok = 0;
        for (i = 0; i < 160; i = i + 1) if (rb[i] == ((i * 7 + 3) & 8'hFF)) n_ok = n_ok + 1;
        check("bitmap burst 160", n_ok, 160);
        apb_read(16'h1005, v); check("APB bitmap read", v, (5 * 7 + 3));

        // ---- CLUT write / read back (entry 1 of CLUT0 = R, G, B at D404-D406)
        rb[0] = 8'h12; rb[1] = 8'h34; rb[2] = 8'h56;
        wr16(16'hD404, 3);
        rd16(16'hD404, 3);
        check("CLUT R", rb[0], 8'h12); check("CLUT G", rb[1], 8'h34); check("CLUT B", rb[2], 8'h56);
        apb_read(16'hD405, v); check("APB CLUT G", v, 8'h34);
        rb[0] = 8'hFF; rb[1] = 8'hFF; rb[2] = 8'hFF;   // back to white
        wr16(16'hD404, 3);

        // ---- APB and DMA at the same time
        for (i = 0; i < 64; i = i + 1) rb[i] = 8'hA0 + i;
        fork
            wr16(16'h2000, 64);
            for (i = 0; i < 64; i = i + 1) apb_write(16'h3000 + i, 8'h40 + i);
        join
        rd16(16'h2000, 64);
        n_ok = 0;
        for (i = 0; i < 64; i = i + 1) if (rb[i] == 8'hA0 + i) n_ok = n_ok + 1;
        check("DMA during APB", n_ok, 64);
        n_ok = 0;
        for (i = 0; i < 64; i = i + 1) begin apb_read(16'h3000 + i, v); if (v == 8'h40 + i) n_ok = n_ok + 1; end
        check("APB during DMA", n_ok, 64);

        // ---- mailbox MKR -> CPU interrupt
        apb_write(16'hD0B1, 8'h01);
        rb[0] = 8'h11; rb[1] = 8'h22; rb[2] = 8'h33; rb[3] = 8'h44;
        wr8(8'h94, 4);
        repeat (4) @(posedge clk);
        check("int_o mailbox", int_o, 1'b1);
        apb_read(16'hD097, v); check("MBOX_IN[31:24]", v, 8'h44);
        apb_write(16'hD0B0, 8'h01);
        repeat (4) @(posedge clk);
        check("int_o cleared", int_o, 1'b0);

        // ---- bad opcode sets the error bit in STATUS
        spi_begin; spi_byte(8'h77, st0); spi_end;
        reg_r(8'h88, v); check("STATUS error bit", v[7], 1'b1);
        reg_w(8'h92, 8'h04);
        reg_r(8'h88, v); check("STATUS error cleared", v[7], 1'b0);

        // ---- reset controller: CPU only
        reg_w(8'hA1, 8'h00);                     // MKR write must be ignored
        repeat (10) @(posedge clk);
        check("MKR reset still held", rst_mkr_n, 1'b0);
        apb_write(16'hD0A1, 8'h00);              // CPU releases
        repeat (10) @(posedge clk);
        check("MKR reset released", rst_mkr_n, 1'b1);

        // ---- test picture through the back door (fast), then VBL IRQ and frame dump
        for (i = 0; i < 32000; i = i + 1)
            dut.u_core.bm[i] = (i / 160 < 100) ? ((i % 160) / 10) * 17 :
                               (((i / 160) / 8 + (i % 160) / 4) % 2) ? 8'h11 : 8'h00;
        for (i = 0; i < 160; i = i + 1) dut.u_core.bm[i] = 8'h11;              // top line white
        for (i = 199 * 160; i < 32000; i = i + 1) dut.u_core.bm[i] = 8'h11;    // bottom line white

        reg_w(8'h1A, 8'h08);                     // enable VBL IRQ
        reg_r(8'h30, v); fr0 = v;
        @(negedge irq_n);
        reg_r(8'h19, v); check("D019 VBL + IRQ", v, 8'hF8);
        reg_w(8'h19, 8'h08);
        repeat (4) @(posedge clk);
        check("irq_n cleared", irq_n, 1'b1);
        reg_r(8'h30, v); check("frame counter", v, (fr0 + 1) & 8'hFF);

        dump_frame("frame.ppm");
        check_window("bitmap frame", 1, 0, 0, 0, 4'd0);

        // ---- text mode (V2)
        // font through the back door, then screen / colour / font accesses through SPI
        $readmemh(`FONT_HEX, dut.u_core.fnt);
        rb[0] = 8'h5A; rb[1] = 8'hC3;
        wr16(16'h8FF0, 2);                       // last font slot, lines 0-1 (unused code 0x7F)
        rd16(16'h8FF0, 2);
        check("font write/read 0", rb[0], 8'h5A); check("font write/read 1", rb[1], 8'hC3);
        rd16(16'h8800 + 16'h41 * 16, 2);         // 'A' row 0 and 1 from the hex file
        check("font A row 0", rb[0], 8'h0C); check("font A row 1", rb[1], 8'h1E);

        // screen: row 0 text over SPI, rows 1-24 through the back door
        for (i = 0; i < 18; i = i + 1) rb[i] = "HELLO VIC-II TEXT!" >> (8 * (17 - i));
        wr16(16'h8000, 18);
        for (i = 0; i < 18; i = i + 1) rb[i] = 8'h01 + (i % 15);    // colours 1..15
        wr16(16'hD800, 18);
        rd16(16'h8000, 18);
        check("screen read H", rb[0], "H"); check("screen read !", rb[17], "!");
        rd16(16'hD800, 3);
        check("colour read", {rb[0], rb[1], rb[2]}, 24'h010203);
        apb_read(16'h8004, v); check("APB screen O", v, "O");
        for (i = 18; i < 1000; i = i + 1) begin
            dut.u_core.scr[i] = (i / 40 == 24) ? (8'h80 | (8'h20 + i % 40)) : (8'h20 + i % 96);
            dut.u_core.col[i] = (((i / 40) % 16) << 4) | (1 + i % 15);
        end

        reg_w(8'h11, 8'h1B);                     // BMM = 0: text mode, DEN, RSEL
        reg_w(8'h21, 8'h06);                     // background blue
        repeat (2) @(posedge dut.vs_n);
        dump_frame("frame_text.ppm");
        check_window("text 40x25", 0, 0, 0, 0, 4'd6);

        reg_w(8'h2F, 8'h0C);                     // 10-line font + cell background
        dump_frame("frame_text10.ppm");
        check_window("text 40x20 cell bg", 0, 0, 1, 1, 4'd6);

        reg_w(8'h2F, 8'h02);                     // back to 8 lines, text over bitmap
        reg_w(8'h11, 8'h3B);                     // BMM = 1
        dump_frame("frame_ovl.ppm");
        check_window("text over bitmap", 1, 1, 0, 0, 4'd6);

        reg_w(8'h2F, 8'h00);                     // graphics only again
        dump_frame("frame_gfx.ppm");
        check_window("back to bitmap", 1, 0, 0, 0, 4'd6);

        reg_w(8'h11, 8'h1B);                     // and text again
        dump_frame("frame_text2.ppm");
        check_window("back to text", 0, 0, 0, 0, 4'd6);

        // ---- 640 x 400 mono (V2.2): pseudo-random bit pattern, every pixel checked
        for (i = 0; i < 32000; i = i + 1)
            dut.u_core.bm[i] = ((i / 80) * 37 + (i % 80) * 11 + (i / 80) * (i % 80)) & 8'hFF;
        reg_w(8'h22, 8'h07);                     // B1C yellow
        reg_w(8'h11, 8'h3B);                     // BMM = 1
        reg_w(8'h2F, 8'h10);                     // HIRES
        dump_frame("frame_hires.ppm");
        check_hires("hires global colours", 0, 0, 4'd6, 4'd7);
        rd16(16'hD404, 3);                       // CLUT bus read while every clock is a video read
        check("CLUT read in hires", {rb[0], rb[1], rb[2]}, 24'hFFFFFF);

        reg_w(8'h2F, 8'h18);                     // HIRES + per-cell colours
        dump_frame("frame_hires_cell.ppm");
        check_hires("hires cell colours", 0, 1, 4'd6, 4'd7);

        reg_w(8'h2F, 8'h12);                     // HIRES + text over bitmap
        dump_frame("frame_hires_ovl.ppm");
        check_hires("hires text over bitmap", 1, 0, 4'd6, 4'd7);

        reg_w(8'h2F, 8'h00);                     // multicolour bitmap again (same memory)
        dump_frame("frame_gfx2.ppm");
        check_window("hires -> multicolour", 1, 0, 0, 0, 4'd6);

        reg_w(8'h11, 8'h1B);                     // text again
        dump_frame("frame_text3.ppm");
        check_window("multicolour -> text", 0, 0, 0, 0, 4'd6);

        // ---- sprites (V3)
        for (i = 0; i < 16; i = i + 1) begin                 // CLUT1 = palette ^ 0F0F0F
            rb[4 * i] = pal1(i) >> 16; rb[4 * i + 1] = pal1(i) >> 8; rb[4 * i + 2] = pal1(i); rb[4 * i + 3] = 8'h00;
        end
        wr16(16'hD440, 64);
        for (i = 0; i < 12; i = i + 1) rb[i] = 8'h10 * i + 8'h0F - i;
        wr16(16'h9000 + 7 * 256, 12);                        // sprite 7 line 0 (sprite 7 stays off)
        rd16(16'h9000 + 7 * 256, 12);
        n_ok = 0;
        for (i = 0; i < 12; i = i + 1) if (rb[i] == ((8'h10 * i + 8'h0F - i) & 8'hFF)) n_ok = n_ok + 1;
        check("sprite RAM write/read", n_ok, 12);
        // patterns through the back door: 0 stripes, 1 columns, 2 checker with holes, 3 diamond
        for (i = 0; i < 4 * 256; i = i + 1) begin
            sn = i / 256; rw = (i % 256) / 12; bx = (i % 256) % 12;
            pl = 2 * bx; pr = 2 * bx + 1;
            case (sn)
                0: begin cl = rw % 15 + 1; cr2 = cl; end
                1: begin cl = (pl / 2) % 15 + 1; cr2 = cl; end
                2: begin cl = ((pl / 3 + rw / 3) % 4 == 0) ? 0 : (pl / 3 + rw / 3) % 15 + 1;
                         cr2 = ((pr / 3 + rw / 3) % 4 == 0) ? 0 : (pr / 3 + rw / 3) % 15 + 1; end
                default: begin
                         cl  = (((pl > 12) ? pl - 12 : 12 - pl) + ((rw > 10) ? rw - 10 : 10 - rw) <= 10) ? (pl + rw) % 15 + 1 : 0;
                         cr2 = (((pr > 12) ? pr - 12 : 12 - pr) + ((rw > 10) ? rw - 10 : 10 - rw) <= 10) ? (pr + rw) % 15 + 1 : 0; end
            endcase
            dut.u_core.spr[i] = (rw < 21) ? {cl[3:0], cr2[3:0]} : 8'h00;
        end
        reg_w(8'h00, 8'd34);  reg_w(8'h01, 8'd56);           // 0: top left
        reg_w(8'h02, 8'd40);  reg_w(8'h03, 8'd60);           // 1: overlaps 0, Y expand, mono yellow
        reg_w(8'h04, 8'd68);  reg_w(8'h05, 8'd100);          // 2: X = 324 (bit 8), X expand: clipped right
        reg_w(8'h06, 8'd150); reg_w(8'h07, 8'd230);          // 3: X and Y expand, behind foreground, clipped bottom
        reg_w(8'h10, 8'h04);                                 // MSIGX
        reg_w(8'h17, 8'h0A);                                 // Y expand 1, 3
        reg_w(8'h1D, 8'h0C);                                 // X expand 2, 3
        reg_w(8'h1B, 8'h08);                                 // 3 behind foreground
        reg_w(8'h1C, 8'h02);                                 // 1 mono
        reg_w(8'h28, 8'h07);                                 // M1C yellow
        reg_w(8'h1A, 8'h06);                                 // collision IRQs on
        reg_w(8'h15, 8'h0F);                                 // sprites 0-3 on
        repeat (2) @(posedge dut.vs_n);
        reg_r(8'h19, v); check("D019 collision IRQs", v & 8'h86, 8'h86);
        reg_w(8'h19, 8'h0F);
        reg_r(8'h1E, v); reg_r(8'h1F, v);                    // clear, then collect one full frame
        dump_frame("frame_spr_text.ppm");
        check_window("sprites over text", 0, 0, 0, 0, 4'd6);
        reg_r(8'h1E, v); check("D01E sprite-sprite", v, exp_mm);
        reg_r(8'h1F, v); check("D01F sprite-text", v, exp_md);
        reg_r(8'h1E, v); check("D01E cleared on read", v, 8'h00);

        reg_w(8'h11, 8'h3B);                                 // multicolour bitmap behind the sprites
        dump_frame("frame_spr_gfx.ppm");
        check_window("sprites over bitmap", 1, 0, 0, 0, 4'd6);

        // ---- scrolling (V4): OFFSETX/Y, XSCROLL/YSCROLL, wrap, auto-scroll
        reg_w(8'h15, 8'h00);                                 // sprites off for the hires checks
        for (i = 0; i < 32000; i = i + 1)                    // pattern without repeats
            dut.u_core.bm[i] = ((i / 160) * 13 + (i % 160) * 7 + ((i / 160) ^ (i % 160))) & 8'hFF;
        rb[0] = 8'hFF; rb[1] = 8'hFF; rb[2] = 8'hFF; rb[3] = 8'hFF; rb[4] = 8'hFF; rb[5] = 8'hFF;
        wr8(8'h31, 6);
        rd8(8'h31, 6);
        check("OFFSETXL read", rb[0], 8'hFF); check("OFFSETXH read", rb[1], 8'h03);
        check("OFFSETYL read", rb[2], 8'hFF); check("OFFSETYH read", rb[3], 8'h01);
        check("AUTOSCROLLX read", rb[4], 8'h0F); check("AUTOSCROLLY read", rb[5], 8'h0F);
        rb[0] = 8'h00; rb[1] = 8'h00; wr8(8'h35, 2);         // auto-scroll off
        rd8(8'h35, 2);
        check("AUTOSCROLLX off", rb[0], 8'h00); check("AUTOSCROLLY off", rb[1], 8'h00);

        reg_w(8'h11, 8'h3B); reg_w(8'h2F, 8'h00);            // multicolour bitmap, YSCROLL 3
        set_offset(37, 91);  scx = 37; scy = 91;
        @(posedge dut.vbl); dump_frame("frame_scroll_bm.ppm");
        check_window("bitmap OFFSET 37,91", 1, 0, 0, 0, 4'd6);

        set_offset(319, 199); scx = 319; scy = 199;          // last position before the wrap
        @(posedge dut.vbl); dump_frame("frame_scroll_bm2.ppm");
        check_window("bitmap OFFSET 319,199", 1, 0, 0, 0, 4'd6);

        set_offset(1000, 450); scx = 1000 % 320; scy = 450 % 200;   // out of range: wrapped by the VIC
        @(posedge dut.vbl); dump_frame("frame_scroll_bm3.ppm");
        check_window("bitmap OFFSET out of range", 1, 0, 0, 0, 4'd6);

        set_offset(10, 20);
        reg_w(8'h16, 8'h0D); reg_w(8'h11, 8'h3E);            // XSCROLL 5, YSCROLL 6: 5 right, 3 down
        scx = 10 - 5; scy = 20 + 3 - 6;
        @(posedge dut.vbl); dump_frame("frame_scroll_fine.ppm");
        check_window("bitmap XSCROLL 5 YSCROLL 6", 1, 0, 0, 0, 4'd6);

        set_offset(2, 1);
        reg_w(8'h16, 8'h0F); reg_w(8'h11, 8'h38);            // XSCROLL 7, YSCROLL 0: wraps below 0
        scx = 2 - 7 + 320; scy = 1 + 3;
        @(posedge dut.vbl); dump_frame("frame_scroll_fine2.ppm");
        check_window("bitmap fine scroll wrap", 1, 0, 0, 0, 4'd6);
        reg_w(8'h16, 8'h08);                                 // fine scroll back to 0 / 3

        reg_w(8'h11, 8'h1B);                                 // text 40 x 25
        set_offset(13, 5); scx = 13; scy = 5;
        @(posedge dut.vbl); dump_frame("frame_scroll_text.ppm");
        check_window("text OFFSET 13,5", 0, 0, 0, 0, 4'd6);

        reg_w(8'h2F, 8'h0C);                                 // 10-line font + cell background
        set_offset(301, 187); scx = 301; scy = 187;
        @(posedge dut.vbl); dump_frame("frame_scroll_text10.ppm");
        check_window("text10 OFFSET 301,187", 0, 0, 1, 1, 4'd6);

        reg_w(8'h2F, 8'h02); reg_w(8'h11, 8'h3B);            // text over bitmap
        set_offset(77, 33); scx = 77; scy = 33;
        @(posedge dut.vbl); dump_frame("frame_scroll_ovl.ppm");
        check_window("text over bitmap OFFSET 77,33", 1, 1, 0, 0, 4'd6);

        reg_w(8'h2F, 8'h1A);                                 // hires + cell colours + text over bitmap
        set_offset(333, 277); scx = 333; scy = 277;
        @(posedge dut.vbl); dump_frame("frame_scroll_hires.ppm");
        check_hires("hires OFFSET 333,277", 1, 1, 4'd6, 4'd7);

        reg_w(8'h2F, 8'h10);                                 // hires, offset wrap edge
        set_offset(639, 399); scx = 639; scy = 399;
        @(posedge dut.vbl); dump_frame("frame_scroll_hires2.ppm");
        check_hires("hires OFFSET 639,399", 0, 0, 4'd6, 4'd7);

        // auto-scroll: step per frame, direction, wrap; checked on the registers
        reg_w(8'h2F, 8'h00); reg_w(8'h11, 8'h3B);            // multicolour (W x H = 320 x 200)
        set_offset(318, 1);
        rb[0] = 8'h04; rb[1] = 8'h0D; wr8(8'h35, 2);         // X +1 per frame, Y -2 per frame
        @(posedge dut.vbl); @(negedge dut.vbl);
        ax0 = {dut.u_core.vr[50][1:0], dut.u_core.vr[49]}; ay0 = {dut.u_core.vr[52][0], dut.u_core.vr[51]};
        repeat (4) @(posedge dut.vbl); @(negedge dut.vbl);
        ax1 = {dut.u_core.vr[50][1:0], dut.u_core.vr[49]}; ay1 = {dut.u_core.vr[52][0], dut.u_core.vr[51]};
        check("AUTOSCROLLX +1 x 4 frames", ax1, (ax0 + 4) % 320);
        check("AUTOSCROLLY -2 x 4 frames", ay1, (ay0 + 200 - 8) % 200);
        rb[0] = 8'h01; rb[1] = 8'h0F; wr8(8'h35, 2);         // X 1 per 8 frames, Y -8 per frame
        @(posedge dut.vbl); @(negedge dut.vbl);
        ax0 = {dut.u_core.vr[50][1:0], dut.u_core.vr[49]}; ay0 = {dut.u_core.vr[52][0], dut.u_core.vr[51]};
        repeat (8) @(posedge dut.vbl); @(negedge dut.vbl);
        ax1 = {dut.u_core.vr[50][1:0], dut.u_core.vr[49]}; ay1 = {dut.u_core.vr[52][0], dut.u_core.vr[51]};
        check("AUTOSCROLLX 1 per 8 frames", ax1, (ax0 + 1) % 320);
        check("AUTOSCROLLY -8 x 8 frames", ay1, (ay0 + 400 - 64) % 200);
        // the display follows the offsets: dump the frame that uses the values set at line 440
        @(posedge dut.vbl); @(negedge dut.vbl);
        scx = {dut.u_core.vr[50][1:0], dut.u_core.vr[49]}; scy = {dut.u_core.vr[52][0], dut.u_core.vr[51]};
        dump_frame("frame_scroll_auto.ppm");
        check_window("auto-scroll frame", 1, 0, 0, 0, 4'd6);
        rb[0] = 8'h00; rb[1] = 8'h00; wr8(8'h35, 2);

        // ---- 4 CLUTs (V5): a table per layer and per sprite
        for (i = 0; i < 16; i = i + 1) begin                 // CLUT2 = palette ^ 303030
            rb[4 * i] = (pal(i) ^ 24'h303030) >> 16; rb[4 * i + 1] = (pal(i) ^ 24'h303030) >> 8;
            rb[4 * i + 2] = pal(i) ^ 24'h303030;     rb[4 * i + 3] = 8'h00;
        end
        wr16(16'hD480, 64);
        for (i = 0; i < 16; i = i + 1) begin                 // CLUT3 = palette ^ 3C3C3C
            rb[4 * i] = (pal(i) ^ 24'h3C3C3C) >> 16; rb[4 * i + 1] = (pal(i) ^ 24'h3C3C3C) >> 8;
            rb[4 * i + 2] = pal(i) ^ 24'h3C3C3C;     rb[4 * i + 3] = 8'h00;
        end
        wr16(16'hD4C0, 64);
        clut_ld = 2'd3;
        rd16(16'hD484, 3); check("CLUT2 read", {rb[0], rb[1], rb[2]}, pal(4'd1) ^ 24'h303030);
        rd16(16'hD4C4, 3); check("CLUT3 read", {rb[0], rb[1], rb[2]}, pal(4'd1) ^ 24'h3C3C3C);
        apb_read(16'hD4C5, v); check("APB CLUT3 G", v, 8'hFF ^ 8'h3C);
        set_offset(0, 0); scx = 0; scy = 0;
        reg_w(8'h16, 8'h08); reg_w(8'h2F, 8'h02); reg_w(8'h11, 8'h3B);   // text over bitmap
        reg_w(8'h15, 8'h0F);                                 // sprites 0-3 on
        rb[0] = 8'h1E; rb[1] = 8'hC6; rb[2] = 8'h55; wr8(8'h37, 3);   // graphics 2, text 3, border 1; sprites 2, 1, 0, 3
        rd8(8'h37, 3); check("CLUTSEL read", rb[0], 8'h1E); check("SPRCLUTA read", rb[1], 8'hC6);
        @(posedge dut.vbl); dump_frame("frame_clut4.ppm");
        check_window("4 CLUTs, text over bitmap", 1, 1, 0, 0, 4'd6);
        check("border on CLUT1", fb[0], pal1(4'd6));
        reg_w(8'h2F, 8'h03);                                 // + CR3 bit 0: bit 0 of every table inverted
        @(posedge dut.vbl); dump_frame("frame_clut4s.ppm");
        check_window("4 CLUTs with CR3 swap", 1, 1, 0, 0, 4'd6);
        check("border on CLUT0 (swap)", fb[0], pal(4'd6));
        reg_w(8'h2F, 8'h01);                                 // swap only, default selections: old behaviour
        rb[0] = 8'h00; rb[1] = 8'h55; rb[2] = 8'h55; wr8(8'h37, 3);
        @(posedge dut.vbl); dump_frame("frame_clut4c.ppm");
        check_window("CR3 swap compatible", 1, 0, 0, 0, 4'd6);
        reg_w(8'h2F, 8'h00);

        // ---- relative sprites (V5): SPRREL, position in picture coordinates
        reg_w(8'h3A, 8'h05);                                 // sprites 0 and 2 relative
        set_offset(100, 37); scx = 100; scy = 37;
        @(posedge dut.vbl); dump_frame("frame_sprrel.ppm");
        check_window("relative sprites 0, 2", 1, 0, 0, 0, 4'd6);
        reg_w(8'h3A, 8'h0F);                                 // 0-3 relative, at the seam, with XSCROLL 3
        reg_w(8'h16, 8'h0B);
        set_offset(29, 190); scx = 29 - 3; scy = 190;        // sprite 0 ends at the right edge, 1 wraps to the left
        @(posedge dut.vbl); dump_frame("frame_sprrel2.ppm");
        check_window("relative sprites at the seam", 1, 0, 0, 0, 4'd6);
        reg_w(8'h2F, 8'h10);                                 // hires: start / 2 for the sprites
        reg_w(8'h16, 8'h08); set_offset(333, 277);
        @(posedge dut.vbl); @(posedge dut.vbl);
        check("hires relative X sprite 0", {dut.u_video.sregs_s[8 * 16], dut.u_video.sregs_s[7:0]}, rel_sx(34, 333 / 2));
        check("hires relative Y sprite 0", dut.u_video.sregs_s[15:8], rel_sy(56, 277 / 2));
        reg_w(8'h2F, 8'h00); reg_w(8'h3A, 8'h00); reg_w(8'h15, 8'h00); set_offset(0, 0);

        // ---- fixed text (V6, CR3 bit 5): the text layer ignores OFFSET and XSCROLL / YSCROLL
        reg_w(8'h2F, 8'h22); reg_r(8'h2F, v); check("CR3 bit 5 read", v, 8'h22);
        reg_w(8'h16, 8'h08); reg_w(8'h11, 8'h3B);            // text over bitmap, no fine scroll
        set_offset(77, 33); scx = 77; scy = 33; tdx = 77; tdy = 33;
        @(posedge dut.vbl); dump_frame("frame_txtfix_ovl.ppm");
        check_window("fixed text over bitmap 77,33", 1, 1, 0, 0, 4'd6);
        reg_w(8'h2F, 8'h2E);                                 // + 10-line font + cell background
        set_offset(301, 187);
        reg_w(8'h16, 8'h0D); reg_w(8'h11, 8'h3E);            // XSCROLL 5, YSCROLL 6
        scx = 301 - 5; scy = 187 + 3 - 6; tdx = scx; tdy = scy;
        @(posedge dut.vbl); dump_frame("frame_txtfix_cell.ppm");
        check_window("fixed text10 cell bg + fine", 1, 1, 1, 1, 4'd6);
        reg_w(8'h2F, 8'h20); reg_w(8'h16, 8'h08); reg_w(8'h11, 8'h1B);   // text mode, fixed
        set_offset(13, 5); scx = 13; scy = 5; tdx = 13; tdy = 5;
        @(posedge dut.vbl); dump_frame("frame_txtfix_text.ppm");
        check_window("fixed text mode 13,5", 0, 0, 0, 0, 4'd6);
        reg_w(8'h2F, 8'h02); reg_w(8'h11, 8'h3B);            // bit 5 off: text scrolls again
        set_offset(77, 33); scx = 77; scy = 33; tdx = 0; tdy = 0;
        @(posedge dut.vbl); dump_frame("frame_txtfix_off.ppm");
        check_window("text scrolls again 77,33", 1, 1, 0, 0, 4'd6);
        reg_w(8'h2F, 8'h00); set_offset(0, 0); scx = 0; scy = 0;

        $display("tb_vic: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("TEST PASSED"); else $display("TEST FAILED");
        $finish;
    end

    initial begin
        #1_600_000_000;
        $display("TIMEOUT");
        $finish;
    end

endmodule

// simple behavioural model of the Lattice ODDRXE (D0 in the first half of SCLK)
module ODDRXE (input D0, input D1, input SCLK, input RST, output Q);
    reg d0r, d1r;
    always @(posedge SCLK) begin d0r <= D0; d1r <= D1; end
    assign Q = SCLK ? d0r : d1r;
endmodule
