// -----------------------------------------------------------------------------
// vic_video.v
// Display pipeline of the VIC IP: 720x480p @ 59.94 Hz output timing (640 picture clocks plus
// 40 border pixels left and right), 320x200 display window
// with 2x2 pixels between lines 40 and 439, border, 4-bit bitmap, CLUT to RGB888.
//
// Pipeline, relative to the counters h/v in cycle t:
//   t+1  bitmap byte address registered (bm_addr_o)
//   t+2  bitmap byte from the RAM (bm_q_i); nibble select, border, colour index
//   t+3  colour index registered; CLUT read address
//   t+4  RGB registered; de/hs/vs delayed by 4 to match
// A source pixel lasts two clocks (h[0] = 0 and 1), a hires pixel one clock. The CLUT
// is read for the video every clock; the bus has its own read port.
//
// Text mode (V2): 40 x 25 cells (8-line font) or 40 x 20 (10-line font), screen code
// bit 7 = reverse video, foreground from colour RAM [3:0], background $D021 or colour
// RAM [7:4]; optional text over bitmap.
//
// Sprites (V3): vic_sprite gives the sprite pixel at stage t+2. A sprite pixel goes through
// CLUT1 (CLUT0 when CR3 bit 0 swaps the tables) and is drawn over the graphics, or behind the
// foreground when MxDP is set. The border is above everything. Collisions are reported to the
// core as one-clock masks.
//
// Hires (V2.2, CR3 bit 4 with BMM): 640 x 400 x 1 bit in the same 32 KB bitmap, 80 bytes per
// line, bit 7 = left pixel, 1 x 1 screen pixels. Colours: pixel 0 = $D021, 1 = $D022, or with
// CR3 bit 3 per text cell (16 x 16 pixels) from colour RAM [7:4] / [3:0]. Because a pixel lasts
// one clock here, the CLUT has a separate read port for the bus.
//
// Scrolling (V4): the bitmap and text fetches use a wrapping source position instead of the
// screen counters: cx (clocks, 0..639) and cy (screen lines, 0..399). Once per frame, just after
// the display window, the start position is computed from OFFSETX/Y ($D031-$D034) and the
// VIC-II fine scroll XSCROLL ($D016 [2:0]) / YSCROLL ($D011 [2:0], 3 = no shift):
//   x0 = (OFFSETX - XSCROLL) mod W,  y0 = (OFFSETY + 3 - YSCROLL) mod H
// with W x H = 320 x 200, or 640 x 400 in hires. The picture wraps at the edges. The border,
// the window and the sprites stay in screen coordinates. The horizontal counter is loaded 32
// clocks before the line (in the blanking), so the first text cell is fetched for any offset.
//
// CLUTs (V5): 4 tables of 16 entries. Each layer picks its table: CLUTSEL ($D037) [1:0] graphics
// (bitmap, hires, bitmap background), [3:2] text (characters, text background, opaque cell
// background), [5:4] border; SPRCLUTA/B ($D038/$D039) 2 bits per sprite. CR3 bit 0 inverts bit 0
// of every table number (compatible with the earlier CLUT swap; sprite selections reset to 1).
//
// Relative sprites (V5): a sprite with its SPRREL ($D03A) bit set has its position in picture
// coordinates. Once per frame, after the scroll start, the screen position is computed:
//   x = (X - 24 - x0) mod 320, y = (Y - 51 - y0) mod 200 (x0, y0 in 320 x 200 pixels, hires / 2)
// A sprite that crosses the picture seam (the screen edge) shows only one part: the part on the
// side where most of it is (x >= 308 or y >= 190 counts as left of / above the edge).
// -----------------------------------------------------------------------------
module vic_video (
    input  wire        clk_i,
    input  wire        rst_i,             // synchronous, active high

    // control (from the VIC registers, same clock)
    input  wire        bmm_i,             // $D011 bit 5: bitmap mode
    input  wire        den_i,             // $D011 bit 4: display enable
    input  wire        rsel_i,            // $D011 bit 3: 25 rows (1) / 24 rows (0)
    input  wire        csel_i,            // $D016 bit 3: 40 columns (1) / 38 columns (0)
    input  wire [3:0]  ec_i,              // $D020 border colour
    input  wire [3:0]  b0c_i,             // $D021 background colour
    input  wire        clut_swap_i,       // $D02F bit 0
    input  wire [7:0]  clutsel_i,         // $D037 [1:0] graphics [3:2] text [5:4] border CLUT
    input  wire [15:0] sprclut_i,         // $D038 / $D039 sprite 0-7 CLUT (2 bits each)
    input  wire [7:0]  sprrel_i,          // $D03A sprite 0-7 relative to the scroll
    input  wire        ovl_i,             // $D02F bit 1: text over bitmap
    input  wire        font10_i,          // $D02F bit 2: 10-line font, 40 x 20 cells
    input  wire        cellbg_i,          // $D02F bit 3: cell background from colour RAM [7:4]
    input  wire        hires_i,           // $D02F bit 4: 640 x 400 mono bitmap (with BMM)
    input  wire        txtfix_i,          // $D02F bit 5: text layer fixed (ignores the scroll)
    input  wire [3:0]  b1c_i,             // $D022: hires pixel 1 colour
    input  wire [375:0] sregs_i,          // VIC registers $D000-$D02E for the sprite unit
    input  wire [9:0]  offx_i,            // OFFSETX ($D031 / $D032 [1:0])
    input  wire [8:0]  offy_i,            // OFFSETY ($D033 / $D034 [0])
    input  wire [2:0]  xscroll_i,         // $D016 [2:0]
    input  wire [2:0]  yscroll_i,         // $D011 [2:0]

    // sprite RAM read port
    output wire [10:0] spr_addr_o,
    input  wire [7:0]  spr_q_i,

    // collisions (one clock per pixel, inside the display window)
    output reg  [7:0]  coll_mm_o,         // sprite-sprite
    output reg  [7:0]  coll_md_o,         // sprite-foreground

    // bitmap RAM read port
    output reg  [14:0] bm_addr_o,
    input  wire [7:0]  bm_q_i,

    // text RAM read ports (screen + colour share the address; data one clock after it)
    output reg  [9:0]  txt_addr_o,
    input  wire [7:0]  scr_q_i,
    input  wire [7:0]  col_q_i,
    output reg  [10:0] fnt_addr_o,
    input  wire [7:0]  fnt_q_i,

    // CLUT write / read port for the bus
    input  wire        clut_we_i,
    input  wire [7:0]  clut_addr_i,       // [7:6] table, [5:2] entry, [1:0] byte R G B -
    input  wire [7:0]  clut_wd_i,
    input  wire        clut_rd_req_i,     // read request (one clock)
    output reg         clut_rd_valid_o,   // read data valid (within 3 clocks)
    output reg  [7:0]  clut_rd_o,

    // video out
    output reg         de_o,
    output reg         hs_n_o,
    output reg         vs_n_o,
    output reg  [7:0]  r_o,
    output reg  [7:0]  g_o,
    output reg  [7:0]  b_o,
    output reg  [9:0]  h_o,               // h / v counters of the pixel on r/g/b_o (t+4)
    output reg  [9:0]  v_o,

    // status
    output reg         vbl_o,             // one clock pulse at the start of line 440
    output reg         vblank_o,          // 1 outside the display window lines 40..439
    output reg  [7:0]  raster_o           // source line 0..199, 255 outside the window
);

    // Internal picture: 640 clocks per line (h = 0..639) in an 858 x 525 frame at 27 MHz.
    // Output timing (V6, for HDMI audio): CEA-861 720x480p (VIC 2/3): the 720 active pixels are
    // h = 818..857 (40 border pixels, on the counter line before), 0..639 and 640..679 (40 border
    // pixels); front porch 680..695, HSYNC 696..757 (62), back porch 758..817 (60).
    // Lines 0..479 active, front porch 9, VSYNC 6, back porch 30, counted in lines from HSYNC to
    // HSYNC: VSYNC from the HSYNC of counter line 488 to the HSYNC of line 494. Both syncs negative.
    localparam integer H_ACT = 640;                             // internal picture width
    localparam integer H_TOT = 858;
    localparam integer V_ACT = 480;
    localparam integer V_TOT = 525;
    localparam integer O_ACT_END = 680, O_ACT_BEG = 818;        // output active: h >= 818 or h < 680
    localparam integer O_HS_BEG = 696, O_HS_END = 758;
    localparam integer O_VS_BEG = 488, O_VS_END = 494;
    localparam integer WIN_Y0 = 40, WIN_Y1 = 440;               // display window lines

    // ------------------------------------------------------------- counters
    reg [9:0] h, v;
    wire      h_last = (h == H_TOT - 1);
    wire [9:0] v_next = (v == V_TOT - 1) ? 10'd0 : v + 10'd1;

    always @(posedge clk_i) begin
        if (rst_i) begin
            h <= 10'd0; v <= 10'd0;
        end else if (h_last) begin
            h <= 10'd0; v <= v_next;
        end else begin
            h <= h + 10'd1;
        end
    end

    // ------------------------------------------------------------- scroll position
    // Computed once per frame from clock 8 of line 440 (the core updates the auto-scroll
    // offsets at the start of line 440), ready long before the next window.
    reg  [3:0]  sc_st;
    reg  [10:0] sc_x;                     // x in pixels of the mode
    reg  [9:0]  sc_y;                     // y in lines of the mode
    reg  [7:0]  sc_src;                   // first source line (0..199) for the text rows
    reg  [4:0]  sc_q;
    reg  [9:0]  cx0_m32;                  // (start clock - 32) mod 640: load value of cx
    reg  [8:0]  cy0;                      // start screen line (0..399): load value of cy
    reg  [4:0]  row0;                     // text row and line of the start line
    reg  [3:0]  line0;
    wire [10:0] sc_w = hires_i ? 11'd640 : 11'd320;
    wire [9:0]  sc_h = hires_i ? 10'd400 : 10'd200;
    wire [9:0]  sc_cx = hires_i ? sc_x[9:0] : {sc_x[8:0], 1'b0};
    wire [15:0] sc_m205 = {sc_src, 7'd0} + {1'b0, sc_src, 6'd0} + {5'd0, sc_src, 3'd0}
                        + {6'd0, sc_src, 2'd0} + {8'd0, sc_src};          // x 205 (/ 10 = x 205 / 2048)

    always @(posedge clk_i) begin
        if (rst_i) begin
            sc_st <= 4'd0; sc_x <= 11'd0; sc_y <= 10'd0; sc_src <= 8'd0; sc_q <= 5'd0;
            cx0_m32 <= 10'd608; cy0 <= 9'd0; row0 <= 5'd0; line0 <= 4'd0;
        end else begin
            case (sc_st)
                4'd0: if (v == WIN_Y1 && h == 10'd8) begin
                          sc_x  <= {1'b0, offx_i};
                          sc_y  <= {1'b0, offy_i} + 10'd3;
                          sc_st <= 4'd1;
                      end
                4'd1, 4'd2, 4'd3, 4'd4: begin                         // reduce into range
                          if (sc_x >= sc_w)         sc_x <= sc_x - sc_w;
                          if (sc_y >= sc_h)         sc_y <= sc_y - sc_h;
                          sc_st <= sc_st + 4'd1;
                      end
                4'd5: begin                                           // fine scroll
                          sc_x  <= (sc_x >= {8'd0, xscroll_i}) ? sc_x - {8'd0, xscroll_i}
                                                               : sc_x + sc_w - {8'd0, xscroll_i};
                          sc_y  <= (sc_y >= {7'd0, yscroll_i}) ? sc_y - {7'd0, yscroll_i}
                                                               : sc_y + sc_h - {7'd0, yscroll_i};
                          sc_st <= 4'd6;
                      end
                4'd6: begin
                          cx0_m32 <= (sc_cx >= 10'd32) ? sc_cx - 10'd32 : sc_cx + 10'd608;
                          cy0     <= hires_i ? sc_y[8:0] : {sc_y[7:0], 1'b0};
                          sc_src  <= hires_i ? sc_y[8:1] : sc_y[7:0];
                          sc_st   <= 4'd7;
                      end
                4'd7: begin
                          sc_q  <= sc_m205[15:11];                    // source line / 10
                          sc_st <= 4'd8;
                      end
                default: begin
                          row0  <= font10_i ? sc_q : sc_src[7:3];
                          line0 <= font10_i ? (sc_src[3:0] - {sc_q[2:0], 1'b0} - {sc_q[0], 3'b000})
                                            : {1'b0, sc_src[2:0]};
                          sc_st <= 4'd0;
                      end
            endcase
        end
    end

    // ------------------------------------------------------------- relative sprites
    // Started when the scroll start is complete (sc_st = 8); 5 clocks per sprite.
    wire [8:0]  rs_x0 = hires_i ? sc_x[9:1] : sc_x[8:0];   // start in 320 x 200 pixels
    wire [7:0]  rs_y0 = sc_src;
    reg  [2:0]  rs_st;                                     // 0 idle, 1 load, 2-4 reduce, 5 store
    reg  [2:0]  rs_s;
    reg  [10:0] rs_tx;
    reg  [9:0]  rs_ty;
    reg  [8:0]  rel_x [0:7];
    reg  [7:0]  rel_y [0:7];
    wire [8:0]  rs_px = {sregs_i[8 * 16 + rs_s], sregs_i[8 * {rs_s, 1'b0} +: 8]};
    wire [7:0]  rs_py = sregs_i[8 * {rs_s, 1'b1} +: 8];
    integer ri;
    always @(posedge clk_i) begin
        if (rst_i) begin
            rs_st <= 3'd0; rs_s <= 3'd0; rs_tx <= 11'd0; rs_ty <= 10'd0;
            for (ri = 0; ri < 8; ri = ri + 1) begin rel_x[ri] <= 9'd24; rel_y[ri] <= 8'd51; end
        end else begin
            case (rs_st)
                3'd0: if (sc_st == 4'd8) begin rs_s <= 3'd0; rs_st <= 3'd1; end
                3'd1: begin                                    // + 640 - 24, + 400 - 51: always positive
                          rs_tx <= {2'd0, rs_px} + 11'd616 - {2'd0, rs_x0};
                          rs_ty <= {2'd0, rs_py} + 10'd349 - {2'd0, rs_y0};
                          rs_st <= 3'd2;
                      end
                3'd2, 3'd3, 3'd4: begin                        // mod 320 / mod 200
                          if (rs_tx >= 11'd320) rs_tx <= rs_tx - 11'd320;
                          if (rs_ty >= 10'd200) rs_ty <= rs_ty - 10'd200;
                          rs_st <= rs_st + 3'd1;
                      end
                default: begin
                          rel_x[rs_s] <= (rs_tx >= 11'd308) ? rs_tx[8:0] - 9'd296 : rs_tx[8:0] + 9'd24;
                          rel_y[rs_s] <= (rs_ty >= 10'd190) ? rs_ty[7:0] - 8'd149 : rs_ty[7:0] + 8'd51;
                          rs_s  <= rs_s + 3'd1;
                          rs_st <= (rs_s == 3'd7) ? 3'd0 : 3'd1;
                      end
            endcase
        end
    end

    // registers for the sprite unit: positions of the relative sprites replaced
    wire [375:0] sregs_s;
    genvar gs;
    generate
        for (gs = 0; gs < 47; gs = gs + 1) begin : g_sreg
            if (gs < 16) begin : g_pos
                if (gs % 2 == 0) begin : g_x
                    assign sregs_s[8 * gs +: 8] = sprrel_i[gs / 2] ? rel_x[gs / 2][7:0] : sregs_i[8 * gs +: 8];
                end else begin : g_y
                    assign sregs_s[8 * gs +: 8] = sprrel_i[gs / 2] ? rel_y[gs / 2] : sregs_i[8 * gs +: 8];
                end
            end else if (gs == 16) begin : g_msb
                genvar gb;
                for (gb = 0; gb < 8; gb = gb + 1) begin : g_b
                    assign sregs_s[8 * 16 + gb] = sprrel_i[gb] ? rel_x[gb][8] : sregs_i[8 * 16 + gb];
                end
            end else begin : g_other
                assign sregs_s[8 * gs +: 8] = sregs_i[8 * gs +: 8];
            end
        end
    endgenerate

    // line base address, prepared at the end of the previous line from the bitmap line cy_n:
    //   multicolour: source line (0..199) * 160    hires: screen line (0..399) * 80
    reg  [8:0]  cy_n;                     // bitmap screen line (0..399) of the next line
    wire [8:0]  cy_inc = (cy_n == 9'd399) ? 9'd0 : cy_n + 9'd1;
    wire [7:0]  sy_n   = cy_n[8:1];
    reg  [14:0] lbase;
    always @(posedge clk_i) begin
        if (h_last) lbase <= hires_i ? ({cy_n, 6'd0} + {2'd0, cy_n, 4'd0})
                                     : ({sy_n, 7'd0} + {2'd0, sy_n, 5'd0});
    end

    // raster / vblank status
    wire [9:0] v_off = v - WIN_Y0;
    always @(posedge clk_i) begin
        if (rst_i) begin
            vbl_o <= 1'b0; vblank_o <= 1'b1; raster_o <= 8'hFF;
        end else begin
            vbl_o    <= (h == 10'd0) && (v == WIN_Y1);
            vblank_o <= (v < WIN_Y0) || (v >= WIN_Y1);
            raster_o <= ((v >= WIN_Y0) && (v < WIN_Y1)) ? v_off[8:1] : 8'hFF;
        end
    end

    // ------------------------------------------------------------ text fetch
    // A character cell is 8 source pixels = 16 clocks (hcell = h[9:4]). During cell c the
    // next cell c+1 is fetched (during cell 49, in the blanking, cell 0 of the next line):
    //   h[3:0] = 0  screen / colour RAM address registered
    //   h[3:0] = 2  screen code and colour valid -> font address registered
    //   h[3:0] = 4  font byte valid -> latched in the "next" registers
    // The "current" registers load when the delayed counter h2 crosses into the cell.
    // Row and line of the next source line are prepared at h = 640, from the scroll start of the
    // frame; the rows wrap after row 24 (row 19 with the 10-line font) together with cy.
    reg  [4:0] row_n;                     // character row of the next line (0..24)
    reg  [3:0] line_n;                    // line inside the character of the next line
    reg  [9:0] tbase_n, tbase;            // row x 40
    reg  [3:0] tline;
    wire [3:0] lmax = font10_i ? 4'd9 : 4'd7;
    wire [4:0] rmax = font10_i ? 5'd19 : 5'd24;
    // fixed text (CR3 bit 5): starts at row 0 line 0 and steps every 2 screen lines (the
    // window starts at the even line 40), independent of the bitmap line cy
    wire [4:0] trow0  = txtfix_i ? 5'd0 : row0;
    wire [3:0] tline0 = txtfix_i ? 4'd0 : line0;
    wire       tstep  = txtfix_i ? !v_next[0] : !cy_inc[0];

    always @(posedge clk_i) begin
        if (rst_i) begin
            row_n <= 5'd0; line_n <= 4'd0; tbase_n <= 10'd0; tbase <= 10'd0; tline <= 4'd0;
            cy_n <= 9'd0;
        end else begin
            if (h == H_ACT) begin
                if (v_next == WIN_Y0) begin
                    cy_n    <= cy0;
                    row_n   <= trow0;
                    line_n  <= tline0;
                    tbase_n <= {trow0, 5'd0} + {2'd0, trow0, 3'd0};
                end else if (v_next > WIN_Y0 && v_next < WIN_Y1) begin
                    cy_n <= cy_inc;
                    if (tstep) begin                            // next source line
                        if (line_n >= lmax) begin
                            line_n <= 4'd0;
                            if (row_n >= rmax) begin
                                row_n <= 5'd0; tbase_n <= 10'd0;
                            end else begin
                                row_n <= row_n + 5'd1; tbase_n <= tbase_n + 10'd40;
                            end
                        end else begin
                            line_n <= line_n + 4'd1;
                        end
                    end
                end
            end
            if (h_last) begin
                tbase <= tbase_n;
                tline <= line_n;
            end
        end
    end

    // Horizontal source position cx (clocks, wraps at 640): a source pixel is 2 clocks, a hires
    // pixel 1, a text cell 16. Loaded at h = H_TOT - 33 with the start minus 32, so it reaches the start
    // at h = 0; during the run-in (h >= H_TOT - 32) the fetches use the row of the next line.
    reg  [9:0] cx;
    always @(posedge clk_i) begin
        if (rst_i)             cx <= 10'd0;
        else if (h == H_TOT - 33) cx <= cx0_m32;
        else                   cx <= (cx == 10'd639) ? 10'd0 : cx + 10'd1;
    end

    // text position tcx: equal to cx, or from 0 at h = 0 when the text is fixed
    reg  [9:0] tcx;
    always @(posedge clk_i) begin
        if (rst_i)             tcx <= 10'd0;
        else if (h == H_TOT - 33) tcx <= txtfix_i ? 10'd608 : cx0_m32;
        else                   tcx <= (tcx == 10'd639) ? 10'd0 : tcx + 10'd1;
    end

    wire [5:0] ccell = tcx[9:4];
    wire [5:0] ncell = (ccell == 6'd39) ? 6'd0 : ccell + 6'd1;   // next cell, wraps after 39
    wire       runin = (h >= H_TOT - 32);
    reg  [7:0] col_n, font_n, col_c, font_c;
    reg        rev_n, rev_c;

    always @(posedge clk_i) begin
        case (tcx[3:0])
            4'd0: txt_addr_o <= (runin ? tbase_n : tbase) + {4'd0, ncell};
            4'd2: begin
                fnt_addr_o <= {scr_q_i[6:0], runin ? line_n : tline};
                col_n      <= col_q_i;
                rev_n      <= scr_q_i[7];          // code bit 7: reverse video
            end
            4'd4: font_n <= fnt_q_i;
            default: ;
        endcase
    end

    // --------------------------------------------------------- stage t+1
    reg [9:0] h1, v1, cx1;
    reg [3:0] tcx1;
    always @(posedge clk_i) begin
        bm_addr_o <= lbase + (hires_i ? {8'd0, cx[9:3]} : {7'd0, cx[9:2]});
        h1 <= h; v1 <= v; cx1 <= cx; tcx1 <= tcx[3:0];
    end

    // --------------------------------------------------------- stage t+2
    reg [9:0] h2, v2, cx2;
    reg [3:0] tcx2;
    always @(posedge clk_i) begin
        h2 <= h1; v2 <= v1; cx2 <= cx1; tcx2 <= tcx1;
    end

    // current cell: loaded at the end of the last clock of the previous cell (tcx2 = 15)
    always @(posedge clk_i) begin
        if (tcx2 == 4'd15) begin
            font_c <= font_n; col_c <= col_n; rev_c <= rev_n;
        end
    end
    wire       tbit = font_c[~tcx2[3:1]] ^ rev_c;        // bit 7 is the left pixel
    wire [3:0] tfg  = col_c[3:0];
    wire [3:0] tbg  = cellbg_i ? col_c[7:4] : b0c_i;

    wire [9:0] win_t = rsel_i ? 10'd40  : 10'd48;    // RSEL = 0: 4 source lines less at top
    wire [9:0] win_b = rsel_i ? 10'd440 : 10'd432;   //           and at the bottom
    wire [9:0] win_l = csel_i ? 10'd0   : 10'd14;    // CSEL = 0: 7 source pixels less left
    wire [9:0] win_r = csel_i ? 10'd640 : 10'd622;   //           and 9 less right
    wire in_win = den_i && (v2 >= win_t) && (v2 < win_b) && (h2 >= win_l) && (h2 < win_r);
    wire [3:0] nib = cx2[1] ? bm_q_i[3:0] : bm_q_i[7:4];
    wire       hbit = bm_q_i[~cx2[2:0]];                   // hires: bit 7 is the left pixel
    wire [3:0] hfg  = cellbg_i ? col_c[3:0] : b1c_i;
    wire [3:0] hbg  = cellbg_i ? col_c[7:4] : b0c_i;

    // ------------------------------------------------------------ sprites
    wire       sp_on, sp_dp;
    wire [2:0] sp_top;
    wire [3:0] sp_col;
    wire [7:0] sp_mask;
    vic_sprite u_spr (
        .clk_i(clk_i), .rst_i(rst_i),
        .h_i(h), .v_next_i(v_next), .h1_i(h1),
        .sregs_i(sregs_s),
        .spr_addr_o(spr_addr_o), .spr_q_i(spr_q_i),
        .on_o(sp_on), .col_o(sp_col), .dp_o(sp_dp), .mask_o(sp_mask), .top_o(sp_top)
    );

    // foreground of the graphics, for sprite priority and sprite-foreground collisions
    wire fg = !bmm_i ? tbit : ((hires_i ? hbit : (nib != 4'd0)) | (ovl_i & tbit));
    wire use_spr = in_win && sp_on && !(sp_dp && fg);

    always @(posedge clk_i) begin
        if (rst_i) begin
            coll_mm_o <= 8'd0; coll_md_o <= 8'd0;
        end else begin
            coll_mm_o <= (in_win && ((sp_mask & (sp_mask - 8'd1)) != 8'd0)) ? sp_mask : 8'd0;
            coll_md_o <= (in_win && fg) ? sp_mask : 8'd0;
        end
    end

    // colour index and its table: layer 0 graphics, 1 text, 2 border, 3 sprite
    reg  [3:0] cidx;
    reg  [1:0] lay;
    always @(*) begin
        lay = 2'd0;
        if (!in_win)                           begin cidx = ec_i;                lay = 2'd2; end
        else if (use_spr)                      begin cidx = sp_col;              lay = 2'd3; end   // sprite
        else if (!bmm_i)                       begin cidx = tbit ? tfg : tbg;    lay = 2'd1; end   // text mode
        else if (ovl_i && tbit)                begin cidx = tfg;                 lay = 2'd1; end   // text over bitmap
        else if (hires_i)                            cidx = hbit ? hfg : hbg;                      // 640 x 400 mono
        else if (ovl_i && cellbg_i && col_c[7:4] != 4'd0)
                                               begin cidx = col_c[7:4];          lay = 2'd1; end   //   opaque cell
        else if (nib == 4'd0)                        cidx = b0c_i;                                 // bitmap 0 = $D021
        else                                         cidx = nib;
    end
    wire [1:0] spr_tab = sprclut_i[2 * sp_top +: 2];
    wire [1:0] tab = ((lay == 2'd0) ? clutsel_i[1:0] : (lay == 2'd1) ? clutsel_i[3:2] :
                      (lay == 2'd2) ? clutsel_i[5:4] : spr_tab) ^ {1'b0, clut_swap_i};

    // --------------------------------------------------------- stage t+3
    reg [5:0] idx3;
    reg       ph3;
    always @(posedge clk_i) begin
        idx3 <= {tab, cidx};
        ph3  <= h2[0];
    end

    // ------------------------------------------------------------- CLUT
    // 4 tables x 16 entries x R, G, B (distributed RAM).
    // Synthesis ignores initial blocks for these arrays, so after every reset a sequencer writes
    // the VIC-II palette (Pepto) into all four tables in the first 64 clocks. Bus writes in that
    // window are dropped (the CPU and the SPI DMA cannot reach the CLUT that early).
    reg [7:0] cl_r [0:63];
    reg [7:0] cl_g [0:63];
    reg [7:0] cl_b [0:63];

    function [23:0] vic_pal;
        input [3:0] n;
        case (n)
            4'd0:  vic_pal = 24'h000000;  4'd1:  vic_pal = 24'hFFFFFF;
            4'd2:  vic_pal = 24'h68372B;  4'd3:  vic_pal = 24'h70A4B2;
            4'd4:  vic_pal = 24'h6F3D86;  4'd5:  vic_pal = 24'h588D43;
            4'd6:  vic_pal = 24'h352879;  4'd7:  vic_pal = 24'hB8C76F;
            4'd8:  vic_pal = 24'h6F4F25;  4'd9:  vic_pal = 24'h433900;
            4'd10: vic_pal = 24'h9A6759;  4'd11: vic_pal = 24'h444444;
            4'd12: vic_pal = 24'h6C6C6C;  4'd13: vic_pal = 24'h9AD284;
            4'd14: vic_pal = 24'h6C5EB5;  default: vic_pal = 24'h959595;
        endcase
    endfunction

    reg  [6:0]  ini;                       // [6] = palette loaded
    wire        ini_act = ~ini[6];
    wire [23:0] ini_rgb = vic_pal(ini[3:0]);
    always @(posedge clk_i) begin
        if (rst_i)        ini <= 7'd0;
        else if (ini_act) ini <= ini + 7'd1;
    end

    wire [5:0] cw_a  = ini_act ? ini[5:0] : {clut_addr_i[7:6], clut_addr_i[5:2]};
    wire       we_r  = ini_act | (clut_we_i & (clut_addr_i[1:0] == 2'd0));
    wire       we_g  = ini_act | (clut_we_i & (clut_addr_i[1:0] == 2'd1));
    wire       we_b  = ini_act | (clut_we_i & (clut_addr_i[1:0] == 2'd2));
    wire [7:0] wd_r  = ini_act ? ini_rgb[23:16] : clut_wd_i;
    wire [7:0] wd_g  = ini_act ? ini_rgb[15:8]  : clut_wd_i;
    wire [7:0] wd_b  = ini_act ? ini_rgb[7:0]   : clut_wd_i;
    always @(posedge clk_i) begin
        if (we_r) cl_r[cw_a] <= wd_r;
        if (we_g) cl_g[cw_a] <= wd_g;
        if (we_b) cl_b[cw_a] <= wd_b;
    end

    // video read port (every clock) and a separate bus read port (data one clock after the request)
    reg       crd_pend;
    reg [7:0] crd_a;
    wire [5:0] rd_b = {crd_a[7:6], crd_a[5:2]};
    wire [7:0] q_r = cl_r[idx3];
    wire [7:0] q_g = cl_g[idx3];
    wire [7:0] q_b = cl_b[idx3];
    wire [7:0] qb_r = cl_r[rd_b];
    wire [7:0] qb_g = cl_g[rd_b];
    wire [7:0] qb_b = cl_b[rd_b];

    // --------------------------------------------------------- stage t+4
    reg [3:0] de_d, hs_d, vs_d;
    wire de0 = ((h < O_ACT_END) && (v < V_ACT)) || ((h >= O_ACT_BEG) && (v_next < V_ACT));
    wire hs0 = ~((h >= O_HS_BEG) && (h < O_HS_END));
    wire vs0 = ~(((v == O_VS_BEG) && (h >= O_HS_BEG)) || ((v > O_VS_BEG) && (v < O_VS_END)) ||
                 ((v == O_VS_END) && (h < O_HS_BEG)));

    // counters at the output stage (t+4), for the HDMI data islands
    reg [9:0] h3, v3;
    always @(posedge clk_i) begin
        h3 <= h2; v3 <= v2;
        h_o <= h3; v_o <= v3;
    end

    always @(posedge clk_i) begin
        if (rst_i) begin
            de_d <= 4'd0; hs_d <= 4'hF; vs_d <= 4'hF;
            de_o <= 1'b0; hs_n_o <= 1'b1; vs_n_o <= 1'b1;
            r_o <= 8'd0; g_o <= 8'd0; b_o <= 8'd0;
            crd_pend <= 1'b0; crd_a <= 8'd0; clut_rd_valid_o <= 1'b0; clut_rd_o <= 8'd0;
        end else begin
            de_d <= {de_d[2:0], de0};
            hs_d <= {hs_d[2:0], hs0};
            vs_d <= {vs_d[2:0], vs0};
            de_o <= de_d[2]; hs_n_o <= hs_d[2]; vs_n_o <= vs_d[2];   // t+4, same as RGB

            r_o <= q_r; g_o <= q_g; b_o <= q_b;

            clut_rd_valid_o <= 1'b0;
            if (clut_rd_req_i) begin
                crd_pend <= 1'b1;
                crd_a    <= clut_addr_i;
            end else if (crd_pend) begin
                crd_pend        <= 1'b0;
                clut_rd_valid_o <= 1'b1;
                case (crd_a[1:0])
                    2'd0:    clut_rd_o <= qb_r;
                    2'd1:    clut_rd_o <= qb_g;
                    2'd2:    clut_rd_o <= qb_b;
                    default: clut_rd_o <= 8'h00;
                endcase
            end
        end
    end

endmodule
