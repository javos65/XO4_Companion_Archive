// -----------------------------------------------------------------------------
// cpu6510.v
// cpu6510 IP: replaces the RISC-V SoC of the VICII companion chip. Own 6502 core (cpu6502_core.v)
// with the 6510 I/O port, 2 KB memory (EBR, firmware image), a UART and an APB master to the
// mkr_spi IP, plus the system reset.
//
// 6510 address map
//   $0000        I/O port data direction (1 = output), reset 0
//   $0001        I/O port data (read: outputs where the direction is 1, port_i elsewhere)
//   $0002-$07FF  memory (zero page, stack $0100-$01FF, data, code)
//   $D000-$DFFF  VICII bus window over APB (VIC $D000, system registers $D080, CLUT $D400,
//                colour RAM $D800), the same addresses as the MKR uses
//   $E000-$E0FF  I/O bus to the separate uart6526 block (16 registers, repeated every 16 bytes)
//   $F800-$FFFF  the same 2 KB memory again (code and the NMI / RESET / IRQ vectors)
//   other        reads $FF, writes ignored
//
// Timing: the core runs one cycle every second clock (13.5 MHz at 27 MHz). On the clock edge in
// between ("memory edge") the memory registers the address and writes, the UART and the I/O port
// take writes, and a VICII bus access starts on APB; the core waits (ce low) until PREADY.
// -----------------------------------------------------------------------------
module cpu6510 #(
    parameter INIT_FILE = "fw6510.mem"    // 2048 lines, one hex byte each (memory offset 0..7FF)
) (
    input  wire        clk_i,
    input  wire        rst_n_i,           // board reset (button), active low
    input  wire        pll_lock_i,
    output wire        sys_rst_n_o,       // system reset for the other IPs

    // APB master to mkr_spi (bus address = PADDR[17:2], data in bits [7:0])
    output reg         PSEL,
    output reg         PENABLE,
    output reg  [17:0] PADDR,
    output reg         PWRITE,
    output reg  [31:0] PWDATA,
    input  wire [31:0] PRDATA,
    input  wire        PREADY,
    input  wire        PSLVERR,
    input  wire        irq_i,             // from mkr_spi (mailbox, VIC IRQ), active high

    // I/O bus $E000-$E0FF to an external block (uart6526): strobes last one clock
    output wire [7:0]  io_addr_o,
    output wire [7:0]  io_wd_o,
    output wire        io_wr_o,
    output wire        io_rd_o,           // read strobe, for read side effects
    input  wire [7:0]  io_rd_i,           // read data, combinational in the external block
    input  wire        io_irq_i,          // active high

    input  wire [7:0]  port_i,
    output wire [7:0]  port_o,
    output wire [7:0]  port_dir_o
);
    // ---------------------------------------------------------------- reset
    reg [1:0] rs;
    reg [4:0] rcnt;
    always @(posedge clk_i or negedge rst_n_i)
        if (!rst_n_i) rs <= 2'b00;
        else          rs <= {rs[0], pll_lock_i};
    always @(posedge clk_i or negedge rst_n_i)
        if (!rst_n_i)      rcnt <= 5'd0;
        else if (!rs[1])   rcnt <= 5'd0;
        else if (!rcnt[4]) rcnt <= rcnt + 5'd1;
    wire rst_n = rcnt[4];
    wire rst   = ~rst_n;
    assign sys_rst_n_o = rst_n;

    // ---------------------------------------------------------------- core
    wire [15:0] a;
    wire [7:0]  dout;
    wire        we;
    reg  [7:0]  din;
    reg         ph;                       // 1: next edge is a CPU edge
    wire        io_sel  = (a[15:12] == 4'hD);
    wire        uart_sel = (a[15:8] == 8'hE0);
    wire        port_sel = (a[15:1] == 15'd0);
    wire        ram_sel  = (a[15:11] == 5'b00000) | (a[15:11] == 5'b11111);
    reg         io_busy, io_done;
    reg  [7:0]  io_q;
    wire        ce = ph & ~(io_sel & ~io_done);
    wire        uart_irq = io_irq_i;

    cpu6502_core u_core (
        .clk_i(clk_i), .rst_i(rst), .ce_i(ce),
        .addr_o(a), .din_i(din), .dout_o(dout), .we_o(we),
        .irq_n_i(~(uart_irq | irq_i)), .nmi_n_i(1'b1), .sync_o()
    );

    always @(posedge clk_i)
        if (rst) ph <= 1'b0;
        else     ph <= ~ph;
    wire medge = ~ph & ~rst;              // memory edge

    // ---------------------------------------------------------------- memory 2 KB
    reg [7:0] mem [0:2047];
    reg [7:0] ram_q;
    initial $readmemh(INIT_FILE, mem);
    always @(posedge clk_i) begin
        if (medge && we && ram_sel) mem[a[10:0]] <= dout;
        ram_q <= mem[a[10:0]];
    end

    // ---------------------------------------------------------------- 6510 I/O port
    reg  [7:0] pdir, pdat;
    wire [7:0] ppin = (pdir & pdat) | (~pdir & port_i);
    assign port_o = pdat;
    assign port_dir_o = pdir;
    always @(posedge clk_i)
        if (rst) begin pdir <= 8'd0; pdat <= 8'd0; end
        else if (medge && we && port_sel) begin
            if (a[0]) pdat <= dout; else pdir <= dout;
        end

    // ---------------------------------------------------------------- I/O bus $E000-$E0FF (uart6526)
    reg  [7:0] uart_q;
    assign io_addr_o = a[7:0];
    assign io_wd_o   = dout;
    assign io_wr_o   = medge & we & uart_sel;
    assign io_rd_o   = medge & ~we & uart_sel;
    always @(posedge clk_i) if (medge) uart_q <= io_rd_i;

    // ---------------------------------------------------------------- APB master ($D000-$DFFF)
    always @(posedge clk_i) begin
        if (rst) begin
            PSEL <= 1'b0; PENABLE <= 1'b0; PADDR <= 18'd0; PWRITE <= 1'b0; PWDATA <= 32'd0;
            io_busy <= 1'b0; io_done <= 1'b0; io_q <= 8'hFF;
        end else begin
            if (ce) io_done <= 1'b0;
            if (medge && io_sel && !io_busy && !io_done) begin
                PSEL <= 1'b1; PENABLE <= 1'b0; PADDR <= {a, 2'b00}; PWRITE <= we;
                PWDATA <= {24'd0, dout}; io_busy <= 1'b1;
            end else if (PSEL && !PENABLE)
                PENABLE <= 1'b1;
            else if (PSEL && PENABLE && PREADY) begin
                PSEL <= 1'b0; PENABLE <= 1'b0; io_busy <= 1'b0; io_done <= 1'b1;
                io_q <= PRDATA[7:0];
            end
        end
    end

    // ---------------------------------------------------------------- read data to the core
    always @* begin
        if (port_sel)      din = a[0] ? ppin : pdir;
        else if (uart_sel) din = uart_q;
        else if (io_sel)   din = io_q;
        else if (ram_sel)  din = ram_q;
        else               din = 8'hFF;
    end
endmodule
