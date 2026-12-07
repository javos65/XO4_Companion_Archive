// -----------------------------------------------------------------------------
// dvi_mon1_fb.v
// Character frame buffer, simple dual port, two clocks, built from banks of 2048 x 8 so that
// each bank maps to one block RAM and the size follows the screen option:
//   90x60 = 5400 bytes (3 banks), 80x60 = 4800 bytes (3 banks), 40x30 = 1200 bytes (1 bank).
//   write port : APB / engine clock (clk_i)
//   read  port : pixel clock, one clock read latency
// A read of the address that is written in the same moment returns old or new
// data; this only affects one character cell for one frame.
// -----------------------------------------------------------------------------
module dvi_mon1_fb #(
    parameter DEPTH = 4800
) (
    input  wire        wclk,
    input  wire        we,
    input  wire [13:0] waddr,
    input  wire [7:0]  wdata,
    input  wire        rclk,
    input  wire [13:0] raddr,
    output reg  [7:0]  rdata
);
    localparam integer NB = (DEPTH + 2047) / 2048;

    wire [7:0] bank_q [0:NB-1];
    reg  [2:0] rsel;

    genvar g;
    generate
        for (g = 0; g < NB; g = g + 1) begin : g_bank
            reg [7:0] mem [0:2047] /* synthesis syn_ramstyle = "block_ram" */;
            reg [7:0] q;
            always @(posedge wclk)
                if (we && (waddr[13:11] == g)) mem[waddr[10:0]] <= wdata;
            always @(posedge rclk)
                q <= mem[raddr[10:0]];
            assign bank_q[g] = q;
        end
    endgenerate

    always @(posedge rclk) begin
        rsel  <= raddr[13:11];
    end

    integer i;
    always @(*) begin
        rdata = 8'h00;
        for (i = 0; i < NB; i = i + 1)
            if (rsel == i) rdata = bank_q[i];
    end

    // simulation mirror of the whole buffer (testbench access), ignored by synthesis
    // synthesis translate_off
    reg [7:0] sim_mem [0:16383];
    always @(posedge wclk) if (we) sim_mem[waddr] <= wdata;
    // synthesis translate_on
endmodule
