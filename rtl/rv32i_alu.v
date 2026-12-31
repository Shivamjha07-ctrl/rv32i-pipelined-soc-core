//==============================================================================
// File: rv32i_alu.v
// Description: 32-bit RV32I ALU and Branch Comparator
//==============================================================================
`timescale 1ns/1ps

module rv32i_alu (
    input  wire [31:0] op_a,
    input  wire [31:0] op_b,
    input  wire [3:0]  alu_op,
    input  wire [2:0]  br_funct3,
    output reg  [31:0] result,
    output reg         branch_taken
);
    `include "rv32i_pkg.vh"

    wire signed [31:0] s_a = $signed(op_a);
    wire signed [31:0] s_b = $signed(op_b);
    wire [4:0]         shamt = op_b[4:0];

    always @(*) begin
        case (alu_op)
            ALU_ADD:    result = op_a + op_b;
            ALU_SUB:    result = op_a - op_b;
            ALU_SLL:    result = op_a << shamt;
            ALU_SLT:    result = (s_a < s_b) ? 32'd1 : 32'd0;
            ALU_SLTU:   result = (op_a < op_b) ? 32'd1 : 32'd0;
            ALU_XOR:    result = op_a ^ op_b;
            ALU_SRL:    result = op_a >> shamt;
            ALU_SRA:    result = $unsigned(s_a >>> shamt);
            ALU_OR:     result = op_a | op_b;
            ALU_AND:    result = op_a & op_b;
            ALU_PASS_B: result = op_b;
            default:    result = 32'd0;
        endcase
    end

    always @(*) begin
        case (br_funct3)
            BR_BEQ:  branch_taken = (op_a == op_b);
            BR_BNE:  branch_taken = (op_a != op_b);
            BR_BLT:  branch_taken = (s_a < s_b);
            BR_BGE:  branch_taken = (s_a >= s_b);
            BR_BLTU: branch_taken = (op_a < op_b);
            BR_BGEU: branch_taken = (op_a >= op_b);
            default: branch_taken = 1'b0;
        endcase
    end

endmodule
