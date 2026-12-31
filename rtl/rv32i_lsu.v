//==============================================================================
// File: rv32i_lsu.v
// Description: Load/Store Alignment, Byte-Enable Strobe, and Sign Extension Unit
//==============================================================================
`timescale 1ns/1ps

module rv32i_lsu (
    input  wire [1:0]  byte_offset,
    input  wire [2:0]  funct3,
    input  wire [31:0] store_data_in,
    input  wire [31:0] load_data_in,
    output reg  [3:0]  wstrb,
    output reg  [31:0] store_data_out,
    output reg  [31:0] load_data_out
);
    `include "rv32i_pkg.vh"

    // Store alignment and byte strobes
    always @(*) begin
        wstrb          = 4'b0000;
        store_data_out = 32'd0;
        case (funct3)
            MEM_B: begin
                wstrb          = 4'b0001 << byte_offset;
                store_data_out = {4{store_data_in[7:0]}};
            end
            MEM_H: begin
                wstrb          = byte_offset[1] ? 4'b1100 : 4'b0011;
                store_data_out = {2{store_data_in[15:0]}};
            end
            MEM_W: begin
                wstrb          = 4'b1111;
                store_data_out = store_data_in;
            end
            default: begin
                wstrb          = 4'b0000;
                store_data_out = 32'd0;
            end
        endcase
    end

    // Load extraction and sign/zero extension
    reg [7:0]  sel_byte;
    reg [15:0] sel_half;

    always @(*) begin
        case (byte_offset)
            2'b00: sel_byte = load_data_in[7:0];
            2'b01: sel_byte = load_data_in[15:8];
            2'b10: sel_byte = load_data_in[23:16];
            2'b11: sel_byte = load_data_in[31:24];
        endcase

        sel_half = byte_offset[1] ? load_data_in[31:16] : load_data_in[15:0];

        case (funct3)
            MEM_B:   load_data_out = {{24{sel_byte[7]}}, sel_byte};
            MEM_H:   load_data_out = {{16{sel_half[15]}}, sel_half};
            MEM_W:   load_data_out = load_data_in;
            MEM_BU:  load_data_out = {24'd0, sel_byte};
            MEM_HU:  load_data_out = {16'd0, sel_half};
            default: load_data_out = load_data_in;
        endcase
    end

endmodule
