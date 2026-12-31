//==============================================================================
// File: tb_rv32i_soc.v
// Description: Self-checking Testbench for 5-Stage Pipelined RV32I SoC Core
//==============================================================================
`timescale 1ns/1ps

module tb_rv32i_soc;
    reg         clk;
    reg         rst_n;
    wire        halted;
    wire [31:0] mmio_signature;
    wire [31:0] perf_cycles;
    wire [31:0] perf_instret;
    wire [31:0] perf_stalls;
    wire [31:0] perf_branches;
    wire [31:0] perf_mispredicts;
    wire        debug_wb_valid;
    wire [31:0] debug_wb_pc;
    wire        debug_wb_wen;
    wire [4:0]  debug_wb_rd;
    wire [31:0] debug_wb_wdata;

    rv32i_soc_top #(
        .IMEM_WORDS(1024),
        .DMEM_WORDS(1024)
    ) u_dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .halted           (halted),
        .mmio_signature   (mmio_signature),
        .perf_cycles      (perf_cycles),
        .perf_instret     (perf_instret),
        .perf_stalls      (perf_stalls),
        .perf_branches    (perf_branches),
        .perf_mispredicts (perf_mispredicts),
        .debug_wb_valid   (debug_wb_valid),
        .debug_wb_pc      (debug_wb_pc),
        .debug_wb_wen     (debug_wb_wen),
        .debug_wb_rd      (debug_wb_rd),
        .debug_wb_wdata   (debug_wb_wdata)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk; // 100 MHz

    integer i;
    integer max_cycles;
    reg [1023:0] hex_file;
    reg [1023:0] vcd_file;

    initial begin
        if (!$value$plusargs("HEX=%s", hex_file))
            hex_file = "program.hex";
        if (!$value$plusargs("MAX_CYCLES=%d", max_cycles))
            max_cycles = 20000;
        if ($value$plusargs("VCD=%s", vcd_file)) begin
            $dumpfile(vcd_file);
            $dumpvars(0, tb_rv32i_soc);
        end

        // Initialize memories to NOP / 0
        for (i = 0; i < 1024; i = i + 1) begin
            u_dut.imem[i] = 32'h0000_0013;
            u_dut.dmem[i] = 32'h0000_0000;
        end
        $readmemh(hex_file, u_dut.imem);

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        while (!halted && (perf_cycles < max_cycles)) begin
            @(posedge clk);
        end

        // Drain final in-flight WB stage
        repeat (2) @(posedge clk);

        if (!halted) begin
            $display("STATUS=TIMEOUT");
        end else begin
            $display("STATUS=HALTED");
        end
        $display("SIG=%08h", mmio_signature);
        $display("PERF cycles=%0d instret=%0d stalls=%0d branches=%0d mispredicts=%0d",
                 perf_cycles, perf_instret, perf_stalls, perf_branches, perf_mispredicts);

        for (i = 1; i < 32; i = i + 1) begin
            $display("REG x%0d=%08h", i, u_dut.u_core.u_regfile.regs[i]);
        end
        for (i = 0; i < 32; i = i + 1) begin
            $display("MEM %0d=%08h", i, u_dut.dmem[i]);
        end
        $finish;
    end
endmodule
