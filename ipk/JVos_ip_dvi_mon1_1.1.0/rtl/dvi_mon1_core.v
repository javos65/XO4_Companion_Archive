// -----------------------------------------------------------------------------
// dvi_mon1_core.v
// APB register block and character engine of the DVI_Mon1 monochrome text monitor.
// Single clock domain (clk_i). Zero wait states (PREADY = 1, PSLVERR = 0).
//
// Register map (32-bit words, PADDR[7:0]):
//   0x00 ID       RO  0x44564D31 ("DVM1")
//   0x04 STATUS   RW  [0] BUSY  [1] OVERRUN (write 1 to clear)  [2] VBLANK  [3] LOCK
//   0x08 CONTROL  RW  [0] DISP_EN  [1] CURSOR_EN  [2] CURSOR_BLINK     reset 0x7
//   0x0C CURSOR   RW  [6:0] COL (0..99)  [14:8] ROW (0..74); out of range is clamped
//   0x10 COMMAND  WO  [0] CLEAR (blank screen, cursor and scroll to home)  [1] HOME (cursor to 0,0)
//   0x14 SEND     RW  [6:0] N: write starts the engine on the first N bytes (1..80) of TXBUF;
//                     N = 0 is ignored, N > 80 is limited to 80; read returns the last N
//   0x18 CHAR     WO  [7:0] send one character (same as a TXBUF[0] write plus SEND = 1)
//   0x20 COLOR    RW  [15:0] foreground (character) RGB565, [31:16] background RGB565; reset 0x000007E0 (green on black)
//   0x24 INFO     RO  [7:0] columns, [15:8] rows, [16] 1 = 40x30 double pixel mode, [17] 1 = C64 style font, [18] 1 = 90x60 (720x480) mode, [19] 1 = 70x50 mode with border
//   0x28 BORDER   RW  [15:0] border colour RGB565 (70x50 screen only, no effect on the other sizes); reset = IP option Border color
//   0x1C SCROLL  RO  [6:0] TOP, frame buffer row that is shown on the first text line
//   0x40..0x8F TXBUF  WO  20 words, byte i is bits [8*(i%4)+7 : 8*(i%4)] of word i/4 (little endian)
// While BUSY = 1 every write to CURSOR, COMMAND, SEND, CHAR and TXBUF is ignored and sets OVERRUN.
//
// Characters: 0x20..0x7E are printed at the cursor, the cursor advances and wraps to the next
// line at column 80. 0x0D (CR) moves to column 0. 0x0A (LF) moves one line down and scrolls the
// screen by one line when the cursor is on line 59. All other codes are reserved and ignored.
// -----------------------------------------------------------------------------
module dvi_mon1_core #(
    parameter HIRES       = 0,             // 1 = 90 x 60 characters (720 x 480 video)
    parameter PIX_DOUBLE = 0,             // 0 = 80 x 60 characters, 1 = 40 x 30 characters (double pixels)
    parameter BORDER     = 0,             // 1 = 70 x 50 characters (text window inside a passive border)
    parameter FONT_C64   = 0,             // reported in the INFO register only
    parameter [15:0] FG565 = 16'h07E0,    // reset value of the character colour (RGB565)
    parameter [15:0] BG565 = 16'h0000,    // reset value of the background colour (RGB565)
    parameter [15:0] BORD565 = 16'h0000   // reset value of the border colour (RGB565, used by the 70x50 screen)
) (
    input  wire        clk_i,
    input  wire        rst_n_i,

    input  wire        PSEL,
    input  wire        PENABLE,
    input  wire [7:0]  PADDR,
    input  wire        PWRITE,
    input  wire [31:0] PWDATA,
    output reg  [31:0] PRDATA,
    output wire        PREADY,
    output wire        PSLVERR,

    // status inputs, already in the clk_i domain
    input  wire        vblank_i,
    input  wire        lock_i,

    // frame buffer write port (clk_i)
    output reg         fb_we_o,
    output reg  [13:0] fb_waddr_o,
    output reg  [7:0]  fb_wdata_o,

    // display state (clk_i domain, quasi static, sampled by the video side)
    output wire        disp_en_o,
    output wire        cur_en_o,
    output wire        cur_blink_o,
    output wire [6:0]  cur_x_o,
    output wire [6:0]  cur_y_o,
    output wire [6:0]  top_o,
    output wire [31:0] color_o,
    output wire [15:0] border_o
);

    localparam [31:0] ID_VALUE = 32'h44564D31;
    localparam integer COLS = HIRES ? 90 : (BORDER ? 70 : (PIX_DOUBLE ? 40 : 80));
    localparam integer ROWS = HIRES ? 60 : (BORDER ? 50 : (PIX_DOUBLE ? 30 : 60));
    localparam [31:0] INFO_VALUE = {12'd0, BORDER[0], HIRES[0], FONT_C64[0], PIX_DOUBLE[0], ROWS[7:0], COLS[7:0]};

    localparam [2:0] S_IDLE = 3'd0, S_FETCH = 3'd1, S_EXEC = 3'd2, S_SCRL = 3'd3, S_CLR = 3'd4;

    reg [2:0]  state;
    reg [31:0] txbuf [0:31];             // words 0..19 used (80 bytes)
    reg [6:0]  len;                      // number of bytes of the running or last transfer
    reg [6:0]  idx;                      // byte index inside TXBUF
    reg [7:0]  ch;
    reg [6:0]  cur_x;
    reg [6:0]  cur_y;
    reg [6:0]  top;
    reg        overrun;
    reg [31:0] color;                    // [15:0] foreground RGB565, [31:16] background RGB565
    reg [15:0] border;                   // border colour RGB565 (70x50 screen)
    reg        disp_en, cur_en, cur_blink;
    reg [13:0] clr_addr;
    reg [13:0] clr_left;

    assign PREADY  = 1'b1;
    assign PSLVERR = 1'b0;
    assign disp_en_o   = disp_en;
    assign cur_en_o    = cur_en;
    assign cur_blink_o = cur_blink;
    assign cur_x_o     = cur_x;
    assign cur_y_o     = cur_y;
    assign top_o       = top;
    assign color_o     = color;
    assign border_o    = border;

    wire busy    = (state != S_IDLE);
    wire wr_acc  = PSEL & PENABLE & PWRITE;
    wire [5:0] word_sel = PADDR[7:2];

    wire wr_cursor  = wr_acc && (word_sel == 6'h03);
    wire wr_command = wr_acc && (word_sel == 6'h04);
    wire wr_send    = wr_acc && (word_sel == 6'h05);
    wire wr_char    = wr_acc && (word_sel == 6'h06);
    wire wr_txbuf   = wr_acc && (word_sel >= 6'h10) && (word_sel <= 6'h23);
    wire wr_guarded = wr_cursor | wr_command | wr_send | wr_char | wr_txbuf;

    // ---- read data ----
    always @(*) begin
        case (word_sel)
            6'h00:   PRDATA = ID_VALUE;
            6'h09:   PRDATA = INFO_VALUE;
            6'h01:   PRDATA = {28'd0, lock_i, vblank_i, overrun, busy};
            6'h02:   PRDATA = {29'd0, cur_blink, cur_en, disp_en};
            6'h03:   PRDATA = {17'd0, cur_y, 1'b0, cur_x};
            6'h05:   PRDATA = {25'd0, len};
            6'h07:   PRDATA = {25'd0, top};
            6'h08:   PRDATA = color;
            6'h0A:   PRDATA = {16'd0, border};
            default: PRDATA = 32'd0;
        endcase
    end

    // ---- character selection and frame buffer address of the cursor ----
    wire [31:0] word_q = txbuf[idx[6:2]];
    wire [7:0]  byte_q = (idx[1:0] == 2'd0) ? word_q[7:0]   :
                         (idx[1:0] == 2'd1) ? word_q[15:8]  :
                         (idx[1:0] == 2'd2) ? word_q[23:16] : word_q[31:24];

    wire [7:0] prow_sum = {1'b0, cur_y} + {1'b0, top};
    wire [6:0] prow     = (prow_sum >= ROWS) ? (prow_sum[6:0] - ROWS) : prow_sum[6:0];
    wire [13:0] cur_addr = (prow * COLS) + cur_x;                               // prow * columns + col
    wire [13:0] top_addr = top * COLS;                                          // top * columns

    wire is_print = (ch >= 8'h20) && (ch <= 8'h7E);
    wire last     = ({1'b0, idx} + 8'd1 >= {1'b0, len});

    // After a scroll the byte index was already advanced in S_EXEC, so the test is idx >= len.
    wire last_after_scroll = ({1'b0, idx} >= {1'b0, len});

    // line feed result flags
    wire at_bottom = (cur_y == ROWS - 1);

    always @(posedge clk_i or negedge rst_n_i) begin
        if (!rst_n_i) begin
            state     <= S_IDLE;
            len       <= 7'd0;
            idx       <= 7'd0;
            ch        <= 8'h00;
            cur_x     <= 7'd0;
            cur_y     <= 7'd0;
            top       <= 7'd0;
            overrun   <= 1'b0;
            color     <= {BG565, FG565};      // default colours from the IP options
            border    <= BORD565;
            disp_en   <= 1'b1;
            cur_en    <= 1'b1;
            cur_blink <= 1'b1;
            clr_addr  <= 14'd0;
            clr_left  <= 14'd0;
            fb_we_o    <= 1'b0;
            fb_waddr_o <= 14'd0;
            fb_wdata_o <= 8'h20;
        end else begin
            fb_we_o <= 1'b0;

            // ---- registers that are not guarded ----
            if (wr_acc && word_sel == 6'h01 && PWDATA[1]) overrun <= 1'b0;
            if (wr_acc && word_sel == 6'h02) begin
                disp_en   <= PWDATA[0];
                cur_en    <= PWDATA[1];
                cur_blink <= PWDATA[2];
            end

            if (wr_acc && word_sel == 6'h08) color <= PWDATA;
            if (wr_acc && word_sel == 6'h0A) border <= PWDATA[15:0];

            if (wr_guarded && busy) overrun <= 1'b1;

            // ---- TXBUF write (word, only when idle) ----
            if (wr_txbuf && !busy)
                txbuf[PADDR[6:2] - 5'h10] <= PWDATA;   // word_sel 0x10..0x23 -> word 0..19

            case (state)
            S_IDLE: begin
                if (wr_cursor) begin
                    cur_x <= (PWDATA[6:0]  > COLS - 1) ? (COLS - 1) : PWDATA[6:0];
                    cur_y <= (PWDATA[14:8] > ROWS - 1) ? (ROWS - 1) : PWDATA[14:8];
                end
                if (wr_command) begin
                    if (PWDATA[0]) begin               // CLEAR
                        cur_x    <= 7'd0;
                        cur_y    <= 7'd0;
                        top      <= 7'd0;
                        clr_addr <= 14'd0;
                        clr_left <= COLS * ROWS;
                        state    <= S_CLR;
                    end else if (PWDATA[1]) begin      // HOME
                        cur_x <= 7'd0;
                        cur_y <= 7'd0;
                    end
                end
                if (wr_send && PWDATA[6:0] != 7'd0) begin
                    len   <= (PWDATA[6:0] > 7'd80) ? 7'd80 : PWDATA[6:0];
                    idx   <= 7'd0;
                    state <= S_FETCH;
                end
                if (wr_char) begin
                    ch    <= PWDATA[7:0];
                    len   <= 7'd1;
                    idx   <= 7'd0;
                    state <= S_EXEC;
                end
            end

            S_FETCH: begin
                ch    <= byte_q;
                state <= S_EXEC;
            end

            S_EXEC: begin
                // default: continue with the next byte
                idx   <= idx + 7'd1;
                state <= last ? S_IDLE : S_FETCH;

                if (ch == 8'h0D) begin
                    cur_x <= 7'd0;
                end else if (ch == 8'h0A || (is_print && cur_x == COLS - 1)) begin
                    // line feed (explicit or by wrap at column 80)
                    if (is_print) begin
                        fb_we_o    <= 1'b1;
                        fb_waddr_o <= cur_addr;
                        fb_wdata_o <= ch;
                    end
                    if (is_print) cur_x <= 7'd0;
                    if (at_bottom) begin
                        // scroll: the top line becomes the new bottom line, blank it
                        clr_addr <= top_addr;
                        clr_left <= COLS;
                        top      <= (top == ROWS - 1) ? 7'd0 : top + 7'd1;
                        state    <= S_SCRL;
                    end else begin
                        cur_y <= cur_y + 7'd1;
                    end
                end else if (is_print) begin
                    fb_we_o    <= 1'b1;
                    fb_waddr_o <= cur_addr;
                    fb_wdata_o <= ch;
                    cur_x      <= cur_x + 7'd1;
                end
            end

            S_SCRL: begin
                // blank the line that scrolled to the bottom, then continue with the next byte
                fb_we_o    <= 1'b1;
                fb_waddr_o <= clr_addr;
                fb_wdata_o <= 8'h20;
                clr_addr   <= clr_addr + 14'd1;
                clr_left   <= clr_left - 14'd1;
                if (clr_left == 14'd1) state <= last_after_scroll ? S_IDLE : S_FETCH;
            end

            S_CLR: begin
                fb_we_o    <= 1'b1;
                fb_waddr_o <= clr_addr;
                fb_wdata_o <= 8'h20;
                clr_addr   <= clr_addr + 14'd1;
                clr_left   <= clr_left - 14'd1;
                if (clr_left == 14'd1) state <= S_IDLE;
            end

            default: state <= S_IDLE;
            endcase
        end
    end

endmodule

