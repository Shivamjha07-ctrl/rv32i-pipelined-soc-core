//==============================================================================
// File: rv32i_soc_top.v
// Description: RV32I SoC Top-Level with Instruction ROM, Byte-Strobe Data SRAM,
//              and MMIO Halt/Signature Register (0x0000_FFF0)
//==============================================================================
`timescale 1ns/1ps

module rv32i_soc_top #(
    parameter IMEM_WORDS = 1024,
    parameter DMEM_WORDS = 1024
) (
    input  wire        clk,
    input  wire        rst_n,
    output reg         halted,
    output reg  [31:0] mmio_signature,
    output wire [31:0] perf_cycles,
    output wire [31:0] perf_instret,
    output wire [31:0] perf_stalls,
    output wire [31:0] perf_branches,
    output wire [31:0] perf_mispredicts,
    output wire        debug_wb_valid,
    output wire [31:0] debug_wb_pc,
    output wire        debug_wb_wen,
    output wire [4:0]  debug_wb_rd,
    output wire [31:0] debug_wb_wdata
);
    localparam [31:0] MMIO_HALT_ADDR = 32'h0000_FFF0;

    wire [31:0] imem_addr;
    wire [31:0] imem_rdata;
    wire [31:0] dmem_addr;
    wire [31:0] dmem_wdata;
    wire [3:0]  dmem_wstrb;
    wire        dmem_we;
    wire        dmem_re;
    wire [31:0] dmem_rdata;

    reg [31:0] imem [0:IMEM_WORDS-1];
    reg [31:0] dmem [0:DMEM_WORDS-1];

    wire [9:0] imem_word_idx = imem_addr[11:2];
    wire [9:0] dmem_word_idx = dmem_addr[11:2];
    wire       is_mmio_halt  = (dmem_addr == MMIO_HALT_ADDR);

    assign imem_rdata = imem[imem_word_idx];
    assign dmem_rdata = is_mmio_halt ? mmio_signature : dmem[dmem_word_idx];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            halted         <= 1'b0;
            mmio_signature <= 32'd0;
        end else if (dmem_we) begin
            if (is_mmio_halt) begin
                halted         <= 1'b1;
                mmio_signature <= dmem_wdata;
            end else begin
                if (dmem_wstrb[0]) dmem[dmem_word_idx][7:0]   <= dmem_wdata[7:0];
                if (dmem_wstrb[1]) dmem[dmem_word_idx][15:8]  <= dmem_wdata[15:8];
                if (dmem_wstrb[2]) dmem[dmem_word_idx][23:16] <= dmem_wdata[23:16];
                if (dmem_wstrb[3]) dmem[dmem_word_idx][31:24] <= dmem_wdata[31:24];
            end
        end
    end

    // Unused dmem_re sink for clean lint
    wire _unused_re = dmem_re;

    rv32i_core #(.RESET_PC(32'h0000_0000)) u_core (
        .clk              (clk),
        .rst_n            (rst_n),
        .imem_addr        (imem_addr),
        .imem_rdata       (imem_rdata),
        .dmem_addr        (dmem_addr),
        .dmem_wdata       (dmem_wdata),
        .dmem_wstrb       (dmem_wstrb),
        .dmem_we          (dmem_we),
        .dmem_re          (dmem_re),
        .dmem_rdata       (dmem_rdata),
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

endmodule
