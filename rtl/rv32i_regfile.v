//==============================================================================
// File: rv32i_regfile.v
// Description: 32x32-bit Register File with hardwired x0 and WB-to-ID bypass
//==============================================================================
`timescale 1ns/1ps

module rv32i_regfile (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [4:0]  rs1_addr,
    input  wire [4:0]  rs2_addr,
    output wire [31:0] rs1_data,
    output wire [31:0] rs2_data,
    input  wire        wr_en,
    input  wire [4:0]  wr_addr,
    input  wire [31:0] wr_data
);
    reg [31:0] regs [1:31];
    integer i;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 1; i < 32; i = i + 1) begin
                regs[i] <= 32'd0;
            end
        end else if (wr_en && (wr_addr != 5'd0)) begin
            regs[wr_addr] <= wr_data;
        end
    end

    // Write-first internal bypass for simultaneous WB write and ID read
    assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 :
                      (wr_en && (wr_addr == rs1_addr)) ? wr_data : regs[rs1_addr];

    assign rs2_data = (rs2_addr == 5'd0) ? 32'd0 :
                      (wr_en && (wr_addr == rs2_addr)) ? wr_data : regs[rs2_addr];

endmodule
