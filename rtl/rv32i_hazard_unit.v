//==============================================================================
// File: rv32i_hazard_unit.v
// Description: Data Forwarding Unit and Load-Use / Control Hazard Controller
//==============================================================================
`timescale 1ns/1ps

module rv32i_hazard_unit (
    // ID stage source registers (for load-use detection)
    input  wire [4:0] id_rs1,
    input  wire [4:0] id_rs2,
    input  wire       id_uses_rs1,
    input  wire       id_uses_rs2,
    // EX stage info
    input  wire [4:0] ex_rs1,
    input  wire [4:0] ex_rs2,
    input  wire [4:0] ex_rd,
    input  wire       ex_mem_read,
    input  wire       ex_redirect,
    // MEM stage info (EX/MEM)
    input  wire [4:0] mem_rd,
    input  wire       mem_reg_write,
    // WB stage info (MEM/WB)
    input  wire [4:0] wb_rd,
    input  wire       wb_reg_write,
    // Forwarding controls
    output reg  [1:0] fwd_a,
    output reg  [1:0] fwd_b,
    // Pipeline stall and flush controls
    output wire       stall_if,
    output wire       stall_id,
    output wire       flush_id,
    output wire       flush_ex
);
    `include "rv32i_pkg.vh"

    // EX-stage forwarding (EX/MEM has priority over MEM/WB)
    always @(*) begin
        if (mem_reg_write && (mem_rd != 5'd0) && (mem_rd == ex_rs1))
            fwd_a = FWD_MEM;
        else if (wb_reg_write && (wb_rd != 5'd0) && (wb_rd == ex_rs1))
            fwd_a = FWD_WB;
        else
            fwd_a = FWD_NONE;
    end

    always @(*) begin
        if (mem_reg_write && (mem_rd != 5'd0) && (mem_rd == ex_rs2))
            fwd_b = FWD_MEM;
        else if (wb_reg_write && (wb_rd != 5'd0) && (wb_rd == ex_rs2))
            fwd_b = FWD_WB;
        else
            fwd_b = FWD_NONE;
    end

    // Load-use hazard: instruction in EX is a load whose rd matches ID rs1/rs2
    wire load_use_hazard = ex_mem_read && (ex_rd != 5'd0) &&
                           ((id_uses_rs1 && (ex_rd == id_rs1)) ||
                            (id_uses_rs2 && (ex_rd == id_rs2)));

    // Control redirect in EX overrides load-use stall
    assign stall_if = load_use_hazard && !ex_redirect;
    assign stall_id = load_use_hazard && !ex_redirect;
    assign flush_id = ex_redirect;
    assign flush_ex = load_use_hazard || ex_redirect;

endmodule
