// -----------------------------------------------------------------------------
// tb_cpu6510.v - testbench for cpu6510 + uart6526 (simulation only)
//   MODE 0: instruction test. Writes TRACE_FILE (PC A X Y P S per instruction, then the RAM and the
//           APB writes) for cmp_trace.py. Hooks: port_i = $3C, irq_i while port_o == $5A.
//   MODE 1: firmware test. Prints the UART output and types console commands.
// APB slave: a 64 KB byte memory with the mkr_spi timing (PREADY registered, one clock).
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps
module tb_cpu6510;
    parameter MODE       = 0;
    parameter INIT_FILE  = "cputest.mem";
    parameter TRACE_FILE = "rtl_trace.txt";
    parameter UART_FILE  = "uart_out.txt";

    reg clk = 1'b0;
    always #18.5 clk = ~clk;                      // 27 MHz

    reg rst_n = 1'b0, lock = 1'b0;
    initial begin
        #200 rst_n = 1'b1;
        #300 lock  = 1'b1;
    end

    // ---------------------------------------------------------------- DUT
    wire        sys_rst_n, psel, penable, pwrite;
    wire        pslverr = 1'b0;
    wire [17:0] paddr;
    wire [31:0] pwdata;
    reg  [31:0] prdata = 32'd0;
    reg         pready = 1'b0;
    wire [7:0]  io_addr, io_wd, io_rdata, port_o, port_dir;
    wire        io_wr, io_rd, uart_irq, tx;
    reg         rx = 1'b1;
    wire        irq_i = (MODE == 0) && (port_o == 8'h5A);

    cpu6510 #(.INIT_FILE(INIT_FILE)) dut (
        .clk_i(clk), .rst_n_i(rst_n), .pll_lock_i(lock), .sys_rst_n_o(sys_rst_n),
        .PSEL(psel), .PENABLE(penable), .PADDR(paddr), .PWRITE(pwrite), .PWDATA(pwdata),
        .PRDATA(prdata), .PREADY(pready), .PSLVERR(pslverr), .irq_i(irq_i),
        .io_addr_o(io_addr), .io_wd_o(io_wd), .io_wr_o(io_wr), .io_rd_o(io_rd),
        .io_rd_i(io_rdata), .io_irq_i(uart_irq),
        .port_i(8'h3C), .port_o(port_o), .port_dir_o(port_dir)
    );

    uart6526 u_uart (
        .clk_i(clk), .rst_n_i(sys_rst_n),
        .io_addr_i(io_addr), .io_wd_i(io_wd), .io_wr_i(io_wr), .io_rd_i(io_rd), .io_rd_o(io_rdata),
        .irq_o(uart_irq), .rx_i(rx), .tx_o(tx)
    );

    // ---------------------------------------------------------------- APB slave (mkr_spi timing)
    reg [7:0] apbm  [0:65535];
    reg       wrote [0:65535];
    integer k;
    initial for (k = 0; k < 65536; k = k + 1) begin apbm[k] = 8'h00; wrote[k] = 1'b0; end
    always @(posedge clk) begin
        pready <= 1'b0;
        if (psel && penable && !pready) begin
            pready <= 1'b1;
            if (pwrite) begin apbm[paddr[17:2]] <= pwdata[7:0]; wrote[paddr[17:2]] <= 1'b1; end
            else prdata <= {24'd0, apbm[paddr[17:2]]};
        end
    end

    // ---------------------------------------------------------------- MODE 0: trace
    integer tf, n = 0;
    reg [15:0] lastpc = 16'hFFFF;
    wire take_int = dut.u_core.nmi_pend | (~dut.u_core.irq_n_i & ~dut.u_core.I);
    generate if (MODE == 0) begin : g_trace
        initial tf = $fopen(TRACE_FILE, "w");
        always @(posedge clk)
            if (sys_rst_n && dut.ce && dut.u_core.st == 5'd0 && !take_int) begin
                if (dut.u_core.PC == lastpc) begin
                    $fwrite(tf, "RAM\n");
                    for (k = 0; k < 2048; k = k + 1) begin
                        $fwrite(tf, "%02X", dut.mem[k]);
                        if (k % 16 == 15) $fwrite(tf, "\n"); else $fwrite(tf, " ");
                    end
                    $fwrite(tf, "APB\n");
                    for (k = 16'hD000; k < 16'hE000; k = k + 1)
                        if (wrote[k]) $fwrite(tf, "%04X %02X\n", k, apbm[k]);
                    $fclose(tf);
                    $display("MODE 0: %0d instructions, end PC $%04X, %0t", n, lastpc, $time);
                    $finish;
                end
                $fwrite(tf, "%04X %02X %02X %02X %02X %02X\n", dut.u_core.PC, dut.u_core.A, dut.u_core.X,
                        dut.u_core.Y, {dut.u_core.N, dut.u_core.V, 2'b00, dut.u_core.D, dut.u_core.I,
                        dut.u_core.Z, dut.u_core.C}, dut.u_core.S);
                lastpc = dut.u_core.PC;
                n = n + 1;
            end
        initial begin
            #50_000_000;
            $display("MODE 0: TIMEOUT after %0d instructions, PC $%04X", n, dut.u_core.PC);
            $fclose(tf);
            $finish;
        end
    end endgenerate

    // ---------------------------------------------------------------- MODE 1: firmware over the UART
    localparam BIT = 234;                         // clocks per bit, 115200 baud
    integer uf, idle = 0, i, b;
    reg [7:0] ch;
    generate if (MODE == 1) begin : g_fw
        initial begin
            uf = $fopen(UART_FILE, "w");
            apbm[16'hD080] = "X"; apbm[16'hD081] = "O"; apbm[16'hD082] = "4"; apbm[16'hD083] = "C";
            apbm[16'hD084] = 8'h27; apbm[16'hD085] = 8'h0B; apbm[16'hD03F] = 8'h07;
            apbm[16'hD088] = 8'h01; apbm[16'hD092] = 8'h00; apbm[16'hD09D] = 8'h02;
            apbm[16'hD0A1] = 8'h10;                                  // MKR reset asserted
            apbm[16'hD0A4] = 8'h78; apbm[16'hD0A5] = 8'h56; apbm[16'hD0A6] = 8'h34; apbm[16'hD0A7] = 8'h12;
            apbm[16'hD0A8] = 8'h0A;
            apbm[16'hD0AC] = 8'hFF; apbm[16'hD0AD] = 8'hFF; apbm[16'hD0AE] = 8'hFF; apbm[16'hD0AF] = 8'hFF;
        end
        // frame counter: +1 every 20000 clocks
        integer fc = 0;
        always @(posedge clk) begin
            fc = fc + 1;
            if (fc == 20000) begin fc = 0; apbm[16'hD030] <= apbm[16'hD030] + 8'd1; end
        end
        // UART receiver (from the DUT)
        always begin
            @(negedge tx);
            repeat (BIT / 2) @(posedge clk);
            if (!tx) begin
                for (i = 0; i < 8; i = i + 1) begin
                    repeat (BIT) @(posedge clk);
                    ch[i] = tx;
                end
                repeat (BIT) @(posedge clk);
                if (ch != 8'd13) begin $write("%c", ch); $fwrite(uf, "%c", ch); end
                idle = 0;
            end
        end
        always @(posedge clk) idle = idle + 1;
        // console commands, each typed when the DUT has been quiet for 20000 clocks
        task send(input [7:0] c);
            begin
                rx = 1'b0; repeat (BIT) @(posedge clk);
                for (b = 0; b < 8; b = b + 1) begin rx = c[b]; repeat (BIT) @(posedge clk); end
                rx = 1'b1; repeat (BIT * 2) @(posedge clk);
            end
        endtask
        task cmd(input [8*16-1:0] s);
            integer j;
            begin
                while (idle < 20000) @(posedge clk);
                for (j = 15; j >= 0; j = j - 1) if (s[j*8 +: 8] != 8'd0) send(s[j*8 +: 8]);
            end
        endtask
        initial begin
            #1000;
            // firmware 1.1: holds the MKR (writes $01), shows the boot screen 30 frames, then releases it
            wait (apbm[16'hD0A1] == 8'h01);
            wait (apbm[16'hD0A1] == 8'h00);
            $display("\nMODE 1: MKR released after the boot screen at frame %0d, %0t", apbm[16'hD030], $time);
            cmd("?"); cmd("s"); cmd("qD084"); cmd("w d09c 05"); cmd("q d09c"); cmd("q1234");
            cmd("qD0g"); cmd("h"); cmd("h"); cmd("r"); cmd("b"); cmd("z");
            while (idle < 20000) @(posedge clk);
            $display("\nMODE 1: done, D09C = %02X, D0A1 = %02X, D0A0 = %02X, %0t",
                     apbm[16'hD09C], apbm[16'hD0A1], apbm[16'hD0A0], $time);
            $fclose(uf);
            $finish;
        end
    end endgenerate
endmodule
