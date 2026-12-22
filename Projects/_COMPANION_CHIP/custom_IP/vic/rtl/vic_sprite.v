// -----------------------------------------------------------------------------
// vic_sprite.v
// Sprite unit of the VIC IP (V3): 8 sprites of 24 x 21 pixels, 4 bits per pixel,
// VIC-II registers and coordinates (doc/VIC_Plan.md section 5.3).
//
// Sprite RAM: sprite n at n x 256, line r at r x 12, byte b; high nibble = left pixel.
// Coordinates: X 24 = left edge of the 320 x 200 window, Y 51 = its top line. The
// sprites use the 320 x 200 grid in every display mode (also in 640 x 400 mono).
//
// Fetch: in the horizontal blanking of each DVI line (h = 646..743) the unit reads
// 12 bytes for every sprite (96 reads, one per clock) for the source line of the next
// DVI line. A sprite that is off or not on that line gets zeros (transparent).
//
// Pixel: the unit is fed with the counters of stage t+1 (h1, v1) and gives its
// result registered at stage t+2, in step with the bitmap and text pixel.
// -----------------------------------------------------------------------------
module vic_sprite (
    input  wire         clk_i,
    input  wire         rst_i,

    input  wire [9:0]   h_i,              // counters of stage t (fetch timing)
    input  wire [9:0]   v_next_i,         // next DVI line
    input  wire [9:0]   h1_i,             // counter of stage t+1 (pixel)

    input  wire [375:0] sregs_i,          // VIC registers $D000-$D02E, byte n at [8n +: 8]

    output reg  [10:0]  spr_addr_o,       // sprite RAM read port (data one clock later)
    input  wire [7:0]   spr_q_i,

    // stage t+2 (combinational from registers)
    output wire         on_o,             // a sprite pixel is shown here (before priority vs graphics)
    output wire [3:0]   col_o,            // its colour (index in the sprite's CLUT)
    output wire         dp_o,             // that sprite is behind the foreground (MxDP)
    output wire [7:0]   mask_o,           // all sprites with a non-transparent pixel here
    output wire [2:0]   top_o             // the sprite shown (for its CLUT)
);

    wire [7:0] men  = sregs_i[8 * (21) +: 8];              // $D015 enable
    wire [7:0] mye  = sregs_i[8 * (23) +: 8];              // $D017 Y expand
    wire [7:0] mdp  = sregs_i[8 * (27) +: 8];              // $D01B behind foreground
    wire [7:0] mmc  = sregs_i[8 * (28) +: 8];              // $D01C mono mode
    wire [7:0] mxe  = sregs_i[8 * (29) +: 8];              // $D01D X expand
    wire [7:0] msx  = sregs_i[8 * (16) +: 8];              // $D010 X bit 8

    // ------------------------------------------------------------- fetch
    localparam [9:0] F_START = 10'd646;
    reg        f_act;
    reg  [2:0] fs;                         // sprite
    reg  [3:0] fb;                         // byte 0..11

    // VIC-II Y of the source line shown on the next DVI line
    wire [9:0] vn_off = v_next_i - 10'd40;
    wire       vn_win = (v_next_i >= 10'd40) && (v_next_i < 10'd440);
    wire [8:0] vline  = {1'b0, vn_off[8:1]} + 9'd51;

    wire [7:0] fy  = sregs_i[8 * (2 * fs + 1) +: 8];
    wire [8:0] dy  = vline - {1'b0, fy};               // valid if vline >= Y
    wire [8:0] row = mye[fs] ? {1'b0, dy[8:1]} : dy;
    wire       vis = vn_win && men[fs] && (vline >= {1'b0, fy}) && (row < 9'd21);
    wire [7:0] lofs = {row[4:0], 3'd0} + {1'b0, row[4:0], 2'd0} + {4'd0, fb};   // row x 12 + b

    reg        w1, w2, v1, v2;
    reg  [2:0] fs1, fs2;
    reg  [3:0] fb1, fb2;

    always @(posedge clk_i) begin
        if (rst_i) begin
            f_act <= 1'b0; fs <= 3'd0; fb <= 4'd0;
            w1 <= 1'b0; w2 <= 1'b0; v1 <= 1'b0; v2 <= 1'b0;
            fs1 <= 3'd0; fs2 <= 3'd0; fb1 <= 4'd0; fb2 <= 4'd0;
            spr_addr_o <= 11'd0;
        end else begin
            if (h_i == F_START) begin
                f_act <= 1'b1; fs <= 3'd0; fb <= 4'd0;
            end else if (f_act) begin
                if (fb == 4'd11) begin
                    fb <= 4'd0;
                    fs <= fs + 3'd1;
                    if (fs == 3'd7) f_act <= 1'b0;
                end else begin
                    fb <= fb + 4'd1;
                end
            end
            spr_addr_o <= {fs, lofs};
            w1 <= f_act; v1 <= vis; fs1 <= fs; fb1 <= fb;
            w2 <= w1;    v2 <= v1;  fs2 <= fs1; fb2 <= fb1;
        end
    end

    // ------------------------------------------------------------- per sprite
    wire [8:0] vx = {1'b0, h1_i[9:1]} + 9'd24;         // VIC-II X of the pixel at stage t+1
    reg  [3:0] spix [0:7];                             // stage t+2

    genvar s;
    generate
        for (s = 0; s < 8; s = s + 1) begin : g_spr
            reg  [95:0] sd;                            // byte b at [8b +: 8]
            always @(posedge clk_i) begin
                if (w2 && fs2 == s)
                    sd[8 * fb2 +: 8] <= v2 ? spr_q_i : 8'h00;
            end

            wire [8:0] sx  = {msx[s], sregs_i[8 * (2 * s) +: 8]};
            wire [9:0] dx  = {1'b0, vx} - {1'b0, sx};
            wire [8:0] p   = mxe[s] ? {1'b0, dx[8:1]} : dx[8:0];
            wire       inr = !dx[9] && (p < 9'd24);
            wire [7:0] byt = sd[8 * p[4:1] +: 8];
            wire [3:0] nib = p[0] ? byt[3:0] : byt[7:4];

            always @(posedge clk_i) begin
                spix[s] <= inr ? nib : 4'd0;
            end
        end
    endgenerate

    // ------------------------------------------------------------- priority (sprite 0 on top)
    wire [7:0] nz;
    genvar m;
    generate
        for (m = 0; m < 8; m = m + 1) begin : g_nz
            assign nz[m] = (spix[m] != 4'd0);
        end
    endgenerate

    reg [2:0] top;
    always @(*) begin
        casez (nz)
            8'b???????1: top = 3'd0;
            8'b??????10: top = 3'd1;
            8'b?????100: top = 3'd2;
            8'b????1000: top = 3'd3;
            8'b???10000: top = 3'd4;
            8'b??100000: top = 3'd5;
            8'b?1000000: top = 3'd6;
            default:     top = 3'd7;
        endcase
    end

    wire [7:0] mxc = sregs_i[8 * (39 + top) +: 8];                      // $D027 + n
    assign on_o   = |nz;
    assign col_o  = mmc[top] ? mxc[3:0] : spix[top];
    assign dp_o   = mdp[top];
    assign mask_o = nz;
    assign top_o  = top;

endmodule
