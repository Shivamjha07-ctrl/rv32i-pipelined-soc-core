/* verilator lint_off UNUSEDPARAM */
//==============================================================================
// File: rv32i_pkg.vh
// Description: RISC-V RV32I ISA Opcodes, ALU Operations, and Constants
//              (Included inside module scope; intentionally unguarded)
//==============================================================================

// Base RV32I Opcodes (bits [6:0])
localparam [6:0] OP_LUI     = 7'b0110111;
localparam [6:0] OP_AUIPC   = 7'b0010111;
localparam [6:0] OP_JAL     = 7'b1101111;
localparam [6:0] OP_JALR    = 7'b1100111;
localparam [6:0] OP_BRANCH  = 7'b1100011;
localparam [6:0] OP_LOAD    = 7'b0000011;
localparam [6:0] OP_STORE   = 7'b0100011;
localparam [6:0] OP_ALUI    = 7'b0010011;
localparam [6:0] OP_ALU     = 7'b0110011;
localparam [6:0] OP_FENCE   = 7'b0001111;
localparam [6:0] OP_SYSTEM  = 7'b1110011;

// ALU Control Operations
localparam [3:0] ALU_ADD    = 4'd0;
localparam [3:0] ALU_SUB    = 4'd1;
localparam [3:0] ALU_SLL    = 4'd2;
localparam [3:0] ALU_SLT    = 4'd3;
localparam [3:0] ALU_SLTU   = 4'd4;
localparam [3:0] ALU_XOR    = 4'd5;
localparam [3:0] ALU_SRL    = 4'd6;
localparam [3:0] ALU_SRA    = 4'd7;
localparam [3:0] ALU_OR     = 4'd8;
localparam [3:0] ALU_AND    = 4'd9;
localparam [3:0] ALU_PASS_B = 4'd10;

// Forwarding Select Encodings
localparam [1:0] FWD_NONE   = 2'b00;
localparam [1:0] FWD_MEM    = 2'b01; // Forward from EX/MEM stage
localparam [1:0] FWD_WB     = 2'b10; // Forward from MEM/WB stage

// Branch funct3 Encodings
localparam [2:0] BR_BEQ     = 3'b000;
localparam [2:0] BR_BNE     = 3'b001;
localparam [2:0] BR_BLT     = 3'b100;
localparam [2:0] BR_BGE     = 3'b101;
localparam [2:0] BR_BLTU    = 3'b110;
localparam [2:0] BR_BGEU    = 3'b111;

// Load/Store funct3 Encodings
localparam [2:0] MEM_B      = 3'b000;
localparam [2:0] MEM_H      = 3'b001;
localparam [2:0] MEM_W      = 3'b010;
localparam [2:0] MEM_BU     = 3'b100;
localparam [2:0] MEM_HU     = 3'b101;

// NOP encoding (ADDI x0, x0, 0)
localparam [31:0] RV32I_NOP = 32'h0000_0013;

/* verilator lint_on UNUSEDPARAM */
