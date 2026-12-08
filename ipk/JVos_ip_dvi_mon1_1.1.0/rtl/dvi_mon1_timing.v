// -----------------------------------------------------------------------------
// dvi_mon1_timing.v (copied from MachXO4C_CSI_DVI video_timing.v)
// 640x480 @ 60 Hz (VESA DMT / CEA-861 format 1) timing generator.
// Pixel clock: 25.2 MHz (nominal 25.175 MHz; 25.2 MHz is within monitor
// tolerance and is the rate used by the RP2350 HSTX DVI examples).
//   H: 640 active | 16 FP | 96 sync | 48 BP  = 800 total
//   V: 480 active | 10 FP |  2 sync | 33 BP  = 525 total
//   HSYNC / VSYNC polarity: negative (active low)
// All outputs are registered and mutually aligned.
// -----------------------------------------------------------------------------
module dvi_mon1_timing #(
    parameter H_ACTIVE = 640,
    parameter H_FP     = 16,
    parameter H_SYNC   = 96,
    parameter H_BP     = 48,
    parameter V_ACTIVE = 480,
    parameter V_FP     = 10,
    parameter V_SYNC   = 2,
    parameter V_BP     = 33,
    parameter HSYNC_POS = 0,     // 1 = positive horizontal sync
    parameter VSYNC_POS = 0      // 1 = positive vertical sync
) (
    input  wire        clk,
    input  wire        rst,
    output reg  [10:0] x,        // pixel column (valid when de = 1)
    output reg  [10:0] y,        // pixel row    (valid when de = 1)
    output reg         de,       // data enable (active video)
    output reg         hsync_n,  // horizontal sync (active low unless HSYNC_POS / VSYNC_POS)
    output reg         vsync_n,  // vertical sync (active low unless HSYNC_POS / VSYNC_POS)
    output reg         frame_start // one pulse at x = 0, y = 0
);

    localparam H_TOTAL = H_ACTIVE + H_FP + H_SYNC + H_BP;  // 800
    localparam V_TOTAL = V_ACTIVE + V_FP + V_SYNC + V_BP;  // 525 (628 for 800x600)

    reg [10:0] h_cnt;
    reg [10:0] v_cnt;

    always @(posedge clk) begin
        if (rst) begin
            h_cnt <= 11'd0;
            v_cnt <= 11'd0;
        end else if (h_cnt == H_TOTAL - 1) begin
            h_cnt <= 11'd0;
            v_cnt <= (v_cnt == V_TOTAL - 1) ? 11'd0 : v_cnt + 11'd1;
        end else begin
            h_cnt <= h_cnt + 11'd1;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            x           <= 11'd0;
            y           <= 11'd0;
            de          <= 1'b0;
            hsync_n     <= (HSYNC_POS == 0);
            vsync_n     <= (VSYNC_POS == 0);
            frame_start <= 1'b0;
        end else begin
            x           <= h_cnt;
            y           <= v_cnt;
            de          <= (h_cnt < H_ACTIVE) && (v_cnt < V_ACTIVE);
            hsync_n     <= (HSYNC_POS != 0) ^ ~((h_cnt >= H_ACTIVE + H_FP) && (h_cnt < H_ACTIVE + H_FP + H_SYNC));
            vsync_n     <= (VSYNC_POS != 0) ^ ~((v_cnt >= V_ACTIVE + V_FP) && (v_cnt < V_ACTIVE + V_FP + V_SYNC));
            frame_start <= (h_cnt == 11'd0) && (v_cnt == 11'd0);
        end
    end

endmodule
