//==============================================================================
// File: rv32i_core.v
// Description: 5-Stage Pipelined RISC-V RV32I Processor Core
//              Features: Full EX/MEM & MEM/WB Forwarding, Load-Use Stall Unit,
//              64-Entry 2-Bit BHT + BTB Branch Predictor, Hardware Perf Counters
//==============================================================================
`timescale 1ns/1ps

module rv32i_core #(
    parameter [31:0] RESET_PC = 32'h0000_0000
) (
    input  wire        clk,
    input  wire        rst_n,
    // Instruction Memory Interface (combinational/0-cycle read)
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,
    // Data Memory Interface (combinational read, synchronous byte-strobe write)
    output wire [31:0] dmem_addr,
    output wire [31:0] dmem_wdata,
    output wire [3:0]  dmem_wstrb,
    output wire        dmem_we,
    output wire        dmem_re,
    input  wire [31:0] dmem_rdata,
    // Hardware Performance Counters
    output reg  [31:0] perf_cycles,
    output reg  [31:0] perf_instret,
    output reg  [31:0] perf_stalls,
    output reg  [31:0] perf_branches,
    output reg  [31:0] perf_mispredicts,
    // Retirement Debug Trace Ports
    output wire        debug_wb_valid,
    output wire [31:0] debug_wb_pc,
    output wire        debug_wb_wen,
    output wire [4:0]  debug_wb_rd,
    output wire [31:0] debug_wb_wdata
);
    `include "rv32i_pkg.vh"

    // =========================================================================
    // Pipeline Control Wires
    // =========================================================================
    wire [1:0]  fwd_a, fwd_b;
    wire        stall_if, stall_id, flush_id, flush_ex;
    wire        ex_redirect;
    wire [31:0] ex_redirect_target;

    // =========================================================================
    // IF Stage
    // =========================================================================
    reg  [31:0] pc;
    wire [31:0] pc_plus4 = pc + 32'd4;
    wire        if_pred_taken;
    wire [31:0] if_pred_target;
    wire        ex_is_ctrl;
    wire        ex_actual_taken;
    wire [31:0] ex_actual_target;

    reg  [31:0] id_ex_pc;

    rv32i_branch_pred #(.INDEX_BITS(6)) u_bpred (
        .clk         (clk),
        .rst_n       (rst_n),
        .if_pc       (pc),
        .pred_taken  (if_pred_taken),
        .pred_target (if_pred_target),
        .upd_valid   (ex_is_ctrl),
        .upd_pc      (id_ex_pc),
        .upd_taken   (ex_actual_taken),
        .upd_target  (ex_actual_target)
    );

    assign imem_addr = pc;

    wire [31:0] pc_next = ex_redirect   ? ex_redirect_target :
                          stall_if      ? pc :
                          if_pred_taken ? if_pred_target :
                                          pc_plus4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            pc <= RESET_PC;
        else
            pc <= pc_next;
    end

    // IF/ID Pipeline Register
    reg         if_id_valid;
    reg  [31:0] if_id_pc;
    reg  [31:0] if_id_pc_plus4;
    reg  [31:0] if_id_instr;
    reg         if_id_pred_taken;
    reg  [31:0] if_id_pred_target;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            if_id_valid       <= 1'b0;
            if_id_pc          <= 32'd0;
            if_id_pc_plus4    <= 32'd0;
            if_id_instr       <= RV32I_NOP;
            if_id_pred_taken  <= 1'b0;
            if_id_pred_target <= 32'd0;
        end else if (flush_id) begin
            if_id_valid       <= 1'b0;
            if_id_instr       <= RV32I_NOP;
            if_id_pred_taken  <= 1'b0;
            if_id_pred_target <= 32'd0;
        end else if (!stall_id) begin
            if_id_valid       <= 1'b1;
            if_id_pc          <= pc;
            if_id_pc_plus4    <= pc_plus4;
            if_id_instr       <= imem_rdata;
            if_id_pred_taken  <= if_pred_taken;
            if_id_pred_target <= if_pred_target;
        end
    end

    // =========================================================================
    // ID Stage (Decode + Register File Read)
    // =========================================================================
    wire [6:0] id_opcode = if_id_instr[6:0];
    wire [4:0] id_rd     = if_id_instr[11:7];
    wire [2:0] id_funct3 = if_id_instr[14:12];
    wire [4:0] id_rs1    = if_id_instr[19:15];
    wire [4:0] id_rs2    = if_id_instr[24:20];
    wire id_funct7_b5 = if_id_instr[30];

    // Immediate Generators
    wire [31:0] imm_i = {{20{if_id_instr[31]}}, if_id_instr[31:20]};
    wire [31:0] imm_s = {{20{if_id_instr[31]}}, if_id_instr[31:25], if_id_instr[11:7]};
    wire [31:0] imm_b = {{19{if_id_instr[31]}}, if_id_instr[31], if_id_instr[7],
                         if_id_instr[30:25], if_id_instr[11:8], 1'b0};
    wire [31:0] imm_u = {if_id_instr[31:12], 12'd0};
    wire [31:0] imm_j = {{11{if_id_instr[31]}}, if_id_instr[31], if_id_instr[19:12],
                         if_id_instr[20], if_id_instr[30:21], 1'b0};

    reg  [31:0] id_imm;
    reg  [3:0]  id_alu_op;
    reg         id_alu_src_a_pc;
    reg         id_alu_src_b_imm;
    reg         id_mem_read;
    reg         id_mem_write;
    reg         id_reg_write;
    reg         id_is_branch;
    reg         id_is_jal;
    reg         id_is_jalr;
    reg         id_wb_sel_pc4;
    reg         id_uses_rs1;
    reg         id_uses_rs2;

    always @(*) begin
        id_imm           = 32'd0;
        id_alu_op        = ALU_ADD;
        id_alu_src_a_pc  = 1'b0;
        id_alu_src_b_imm = 1'b0;
        id_mem_read      = 1'b0;
        id_mem_write     = 1'b0;
        id_reg_write     = 1'b0;
        id_is_branch     = 1'b0;
        id_is_jal        = 1'b0;
        id_is_jalr       = 1'b0;
        id_wb_sel_pc4    = 1'b0;
        id_uses_rs1      = 1'b0;
        id_uses_rs2      = 1'b0;

        case (id_opcode)
            OP_LUI: begin
                id_imm           = imm_u;
                id_alu_op        = ALU_PASS_B;
                id_alu_src_b_imm = 1'b1;
                id_reg_write     = 1'b1;
            end
            OP_AUIPC: begin
                id_imm           = imm_u;
                id_alu_op        = ALU_ADD;
                id_alu_src_a_pc  = 1'b1;
                id_alu_src_b_imm = 1'b1;
                id_reg_write     = 1'b1;
            end
            OP_JAL: begin
                id_imm           = imm_j;
                id_reg_write     = 1'b1;
                id_is_jal        = 1'b1;
                id_wb_sel_pc4    = 1'b1;
            end
            OP_JALR: begin
                id_imm           = imm_i;
                id_reg_write     = 1'b1;
                id_is_jalr       = 1'b1;
                id_wb_sel_pc4    = 1'b1;
                id_uses_rs1      = 1'b1;
            end
            OP_BRANCH: begin
                id_imm           = imm_b;
                id_is_branch     = 1'b1;
                id_uses_rs1      = 1'b1;
                id_uses_rs2      = 1'b1;
            end
            OP_LOAD: begin
                id_imm           = imm_i;
                id_alu_op        = ALU_ADD;
                id_alu_src_b_imm = 1'b1;
                id_mem_read      = 1'b1;
                id_reg_write     = 1'b1;
                id_uses_rs1      = 1'b1;
            end
            OP_STORE: begin
                id_imm           = imm_s;
                id_alu_op        = ALU_ADD;
                id_alu_src_b_imm = 1'b1;
                id_mem_write     = 1'b1;
                id_uses_rs1      = 1'b1;
                id_uses_rs2      = 1'b1;
            end
            OP_ALUI: begin
                id_imm           = imm_i;
                id_alu_src_b_imm = 1'b1;
                id_reg_write     = 1'b1;
                id_uses_rs1      = 1'b1;
                case (id_funct3)
                    3'b000: id_alu_op = ALU_ADD;
                    3'b010: id_alu_op = ALU_SLT;
                    3'b011: id_alu_op = ALU_SLTU;
                    3'b100: id_alu_op = ALU_XOR;
                    3'b110: id_alu_op = ALU_OR;
                    3'b111: id_alu_op = ALU_AND;
                    3'b001: id_alu_op = ALU_SLL;
                    3'b101: id_alu_op = id_funct7_b5 ? ALU_SRA : ALU_SRL;
                endcase
            end
            OP_ALU: begin
                id_reg_write     = 1'b1;
                id_uses_rs1      = 1'b1;
                id_uses_rs2      = 1'b1;
                case (id_funct3)
                    3'b000: id_alu_op = id_funct7_b5 ? ALU_SUB : ALU_ADD;
                    3'b001: id_alu_op = ALU_SLL;
                    3'b010: id_alu_op = ALU_SLT;
                    3'b011: id_alu_op = ALU_SLTU;
                    3'b100: id_alu_op = ALU_XOR;
                    3'b101: id_alu_op = id_funct7_b5 ? ALU_SRA : ALU_SRL;
                    3'b110: id_alu_op = ALU_OR;
                    3'b111: id_alu_op = ALU_AND;
                endcase
            end
            default: begin
                // FENCE / SYSTEM / unknown treated as NOP in base RV32I core
            end
        endcase
    end

    wire [31:0] id_rs1_val, id_rs2_val;
    wire        wb_reg_write_en;
    reg  [4:0]  mem_wb_rd;
    wire [31:0] wb_write_data;

    rv32i_regfile u_regfile (
        .clk      (clk),
        .rst_n    (rst_n),
        .rs1_addr (id_rs1),
        .rs2_addr (id_rs2),
        .rs1_data (id_rs1_val),
        .rs2_data (id_rs2_val),
        .wr_en    (wb_reg_write_en),
        .wr_addr  (mem_wb_rd),
        .wr_data  (wb_write_data)
    );

    // ID/EX Pipeline Register
    reg         id_ex_valid;
    reg  [31:0] id_ex_pc_plus4;
    reg  [31:0] id_ex_rs1_val;
    reg  [31:0] id_ex_rs2_val;
    reg  [31:0] id_ex_imm;
    reg  [4:0]  id_ex_rs1;
    reg  [4:0]  id_ex_rs2;
    reg  [4:0]  id_ex_rd;
    reg  [2:0]  id_ex_funct3;
    reg  [3:0]  id_ex_alu_op;
    reg         id_ex_alu_src_a_pc;
    reg         id_ex_alu_src_b_imm;
    reg         id_ex_mem_read;
    reg         id_ex_mem_write;
    reg         id_ex_reg_write;
    reg         id_ex_is_branch;
    reg         id_ex_is_jal;
    reg         id_ex_is_jalr;
    reg         id_ex_wb_sel_pc4;
    reg         id_ex_pred_taken;
    reg  [31:0] id_ex_pred_target;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            id_ex_valid         <= 1'b0;
            id_ex_pc            <= 32'd0;
            id_ex_pc_plus4      <= 32'd0;
            id_ex_rs1_val       <= 32'd0;
            id_ex_rs2_val       <= 32'd0;
            id_ex_imm           <= 32'd0;
            id_ex_rs1           <= 5'd0;
            id_ex_rs2           <= 5'd0;
            id_ex_rd            <= 5'd0;
            id_ex_funct3        <= 3'd0;
            id_ex_alu_op        <= ALU_ADD;
            id_ex_alu_src_a_pc  <= 1'b0;
            id_ex_alu_src_b_imm <= 1'b0;
            id_ex_mem_read      <= 1'b0;
            id_ex_mem_write     <= 1'b0;
            id_ex_reg_write     <= 1'b0;
            id_ex_is_branch     <= 1'b0;
            id_ex_is_jal        <= 1'b0;
            id_ex_is_jalr       <= 1'b0;
            id_ex_wb_sel_pc4    <= 1'b0;
            id_ex_pred_taken    <= 1'b0;
            id_ex_pred_target   <= 32'd0;
        end else if (flush_ex) begin
            id_ex_valid         <= 1'b0;
            id_ex_rs1           <= 5'd0;
            id_ex_rs2           <= 5'd0;
            id_ex_rd            <= 5'd0;
            id_ex_mem_read      <= 1'b0;
            id_ex_mem_write     <= 1'b0;
            id_ex_reg_write     <= 1'b0;
            id_ex_is_branch     <= 1'b0;
            id_ex_is_jal        <= 1'b0;
            id_ex_is_jalr       <= 1'b0;
            id_ex_pred_taken    <= 1'b0;
        end else begin
            id_ex_valid         <= if_id_valid;
            id_ex_pc            <= if_id_pc;
            id_ex_pc_plus4      <= if_id_pc_plus4;
            id_ex_rs1_val       <= id_rs1_val;
            id_ex_rs2_val       <= id_rs2_val;
            id_ex_imm           <= id_imm;
            id_ex_rs1           <= id_rs1;
            id_ex_rs2           <= id_rs2;
            id_ex_rd            <= id_rd;
            id_ex_funct3        <= id_funct3;
            id_ex_alu_op        <= id_alu_op;
            id_ex_alu_src_a_pc  <= id_alu_src_a_pc;
            id_ex_alu_src_b_imm <= id_alu_src_b_imm;
            id_ex_mem_read      <= id_mem_read && if_id_valid;
            id_ex_mem_write     <= id_mem_write && if_id_valid;
            id_ex_reg_write     <= id_reg_write && if_id_valid;
            id_ex_is_branch     <= id_is_branch && if_id_valid;
            id_ex_is_jal        <= id_is_jal && if_id_valid;
            id_ex_is_jalr       <= id_is_jalr && if_id_valid;
            id_ex_wb_sel_pc4    <= id_wb_sel_pc4;
            id_ex_pred_taken    <= if_id_pred_taken;
            id_ex_pred_target   <= if_id_pred_target;
        end
    end

    // =========================================================================
    // EX Stage (Forwarding + ALU + Branch/Jump Resolution)
    // =========================================================================
    reg         ex_mem_valid;
    reg  [31:0] ex_mem_pc;
    reg  [31:0] ex_mem_pc_plus4;
    reg  [31:0] ex_mem_alu_res;
    reg  [31:0] ex_mem_store_data;
    reg  [4:0]  ex_mem_rd;
    reg  [2:0]  ex_mem_funct3;
    reg         ex_mem_mem_read;
    reg         ex_mem_mem_write;
    reg         ex_mem_reg_write;
    reg         ex_mem_wb_sel_pc4;

    wire [31:0] ex_mem_fwd_val = ex_mem_wb_sel_pc4 ? ex_mem_pc_plus4 : ex_mem_alu_res;

    wire [31:0] ex_rs1_fwd = (fwd_a == FWD_MEM) ? ex_mem_fwd_val :
                             (fwd_a == FWD_WB)  ? wb_write_data  :
                                                  id_ex_rs1_val;

    wire [31:0] ex_rs2_fwd = (fwd_b == FWD_MEM) ? ex_mem_fwd_val :
                             (fwd_b == FWD_WB)  ? wb_write_data  :
                                                  id_ex_rs2_val;

    wire [31:0] ex_alu_a = id_ex_alu_src_a_pc  ? id_ex_pc  : ex_rs1_fwd;
    wire [31:0] ex_alu_b = id_ex_alu_src_b_imm ? id_ex_imm : ex_rs2_fwd;

    wire [31:0] ex_alu_res;
    wire        ex_branch_taken;

    rv32i_alu u_alu (
        .op_a         (ex_alu_a),
        .op_b         (ex_alu_b),
        .alu_op       (id_ex_alu_op),
        .br_funct3    (id_ex_funct3),
        .result       (ex_alu_res),
        .branch_taken (ex_branch_taken)
    );

    assign ex_is_ctrl       = id_ex_valid && (id_ex_is_branch || id_ex_is_jal || id_ex_is_jalr);
    assign ex_actual_taken  = id_ex_valid && (id_ex_is_jal || id_ex_is_jalr || (id_ex_is_branch && ex_branch_taken));
    assign ex_actual_target = id_ex_is_jalr ? ((ex_rs1_fwd + id_ex_imm) & 32'hFFFF_FFFE) :
                                              (id_ex_pc + id_ex_imm);

    wire pred_mismatch = (ex_actual_taken != id_ex_pred_taken) ||
                         (ex_actual_taken && (ex_actual_target != id_ex_pred_target));

    // Also recover if a non-control instruction was falsely predicted taken (BTB alias)
    assign ex_redirect        = (ex_is_ctrl && pred_mismatch) ||
                                (id_ex_valid && !ex_is_ctrl && id_ex_pred_taken);
    assign ex_redirect_target = ex_actual_taken ? ex_actual_target : id_ex_pc_plus4;

    // Hazard & Forwarding Unit
    rv32i_hazard_unit u_hazard (
        .id_rs1        (id_rs1),
        .id_rs2        (id_rs2),
        .id_uses_rs1   (id_uses_rs1 && if_id_valid),
        .id_uses_rs2   (id_uses_rs2 && if_id_valid),
        .ex_rs1        (id_ex_rs1),
        .ex_rs2        (id_ex_rs2),
        .ex_rd         (id_ex_rd),
        .ex_mem_read   (id_ex_mem_read),
        .ex_redirect   (ex_redirect),
        .mem_rd        (ex_mem_rd),
        .mem_reg_write (ex_mem_reg_write && ex_mem_valid),
        .wb_rd         (mem_wb_rd),
        .wb_reg_write  (wb_reg_write_en),
        .fwd_a         (fwd_a),
        .fwd_b         (fwd_b),
        .stall_if      (stall_if),
        .stall_id      (stall_id),
        .flush_id      (flush_id),
        .flush_ex      (flush_ex)
    );

    // EX/MEM Pipeline Register
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ex_mem_valid      <= 1'b0;
            ex_mem_pc         <= 32'd0;
            ex_mem_pc_plus4   <= 32'd0;
            ex_mem_alu_res    <= 32'd0;
            ex_mem_store_data <= 32'd0;
            ex_mem_rd         <= 5'd0;
            ex_mem_funct3     <= 3'd0;
            ex_mem_mem_read   <= 1'b0;
            ex_mem_mem_write  <= 1'b0;
            ex_mem_reg_write  <= 1'b0;
            ex_mem_wb_sel_pc4 <= 1'b0;
        end else begin
            ex_mem_valid      <= id_ex_valid;
            ex_mem_pc         <= id_ex_pc;
            ex_mem_pc_plus4   <= id_ex_pc_plus4;
            ex_mem_alu_res    <= ex_alu_res;
            ex_mem_store_data <= ex_rs2_fwd;
            ex_mem_rd         <= id_ex_rd;
            ex_mem_funct3     <= id_ex_funct3;
            ex_mem_mem_read   <= id_ex_mem_read;
            ex_mem_mem_write  <= id_ex_mem_write;
            ex_mem_reg_write  <= id_ex_reg_write;
            ex_mem_wb_sel_pc4 <= id_ex_wb_sel_pc4;
        end
    end

    // =========================================================================
    // MEM Stage (LSU + Data Memory Interface)
    // =========================================================================
    wire [3:0]  lsu_wstrb;
    wire [31:0] lsu_store_data;
    wire [31:0] lsu_load_data;

    rv32i_lsu u_lsu (
        .byte_offset    (ex_mem_alu_res[1:0]),
        .funct3         (ex_mem_funct3),
        .store_data_in  (ex_mem_store_data),
        .load_data_in   (dmem_rdata),
        .wstrb          (lsu_wstrb),
        .store_data_out (lsu_store_data),
        .load_data_out  (lsu_load_data)
    );

    assign dmem_addr  = ex_mem_alu_res;
    assign dmem_wdata = lsu_store_data;
    assign dmem_wstrb = (ex_mem_valid && ex_mem_mem_write) ? lsu_wstrb : 4'b0000;
    assign dmem_we    = ex_mem_valid && ex_mem_mem_write;
    assign dmem_re    = ex_mem_valid && ex_mem_mem_read;

    // MEM/WB Pipeline Register
    reg         mem_wb_valid;
    reg  [31:0] mem_wb_pc;
    reg  [31:0] mem_wb_pc_plus4;
    reg  [31:0] mem_wb_alu_res;
    reg  [31:0] mem_wb_load_data;
    reg         mem_wb_mem_read;
    reg         mem_wb_reg_write;
    reg         mem_wb_wb_sel_pc4;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_wb_valid      <= 1'b0;
            mem_wb_pc         <= 32'd0;
            mem_wb_pc_plus4   <= 32'd0;
            mem_wb_alu_res    <= 32'd0;
            mem_wb_load_data  <= 32'd0;
            mem_wb_rd         <= 5'd0;
            mem_wb_mem_read   <= 1'b0;
            mem_wb_reg_write  <= 1'b0;
            mem_wb_wb_sel_pc4 <= 1'b0;
        end else begin
            mem_wb_valid      <= ex_mem_valid;
            mem_wb_pc         <= ex_mem_pc;
            mem_wb_pc_plus4   <= ex_mem_pc_plus4;
            mem_wb_alu_res    <= ex_mem_alu_res;
            mem_wb_load_data  <= lsu_load_data;
            mem_wb_rd         <= ex_mem_rd;
            mem_wb_mem_read   <= ex_mem_mem_read;
            mem_wb_reg_write  <= ex_mem_reg_write;
            mem_wb_wb_sel_pc4 <= ex_mem_wb_sel_pc4;
        end
    end

    // =========================================================================
    // WB Stage & Performance Counters
    // =========================================================================
    assign wb_write_data   = mem_wb_mem_read   ? mem_wb_load_data :
                             mem_wb_wb_sel_pc4 ? mem_wb_pc_plus4  :
                                                 mem_wb_alu_res;
    assign wb_reg_write_en = mem_wb_valid && mem_wb_reg_write;

    assign debug_wb_valid  = mem_wb_valid;
    assign debug_wb_pc     = mem_wb_pc;
    assign debug_wb_wen    = wb_reg_write_en && (mem_wb_rd != 5'd0);
    assign debug_wb_rd     = mem_wb_rd;
    assign debug_wb_wdata  = wb_write_data;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            perf_cycles      <= 32'd0;
            perf_instret     <= 32'd0;
            perf_stalls      <= 32'd0;
            perf_branches    <= 32'd0;
            perf_mispredicts <= 32'd0;
        end else begin
            perf_cycles      <= perf_cycles + 32'd1;
            if (mem_wb_valid)
                perf_instret <= perf_instret + 32'd1;
            if (stall_if)
                perf_stalls  <= perf_stalls + 32'd1;
            if (ex_is_ctrl)
                perf_branches <= perf_branches + 32'd1;
            if (ex_redirect)
                perf_mispredicts <= perf_mispredicts + 32'd1;
        end
    end

endmodule
