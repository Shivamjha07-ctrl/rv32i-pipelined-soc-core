//==============================================================================
// File: rv32i_branch_pred.v
// Description: 64-Entry 2-Bit Saturating BHT + Direct-Mapped BTB Predictor
//==============================================================================
`timescale 1ns/1ps

module rv32i_branch_pred #(
    parameter INDEX_BITS = 6
) (
    input  wire        clk,
    input  wire        rst_n,
    // Fetch-stage prediction lookup
    input  wire [31:0] if_pc,
    output wire        pred_taken,
    output wire [31:0] pred_target,
    // Execute-stage resolution update
    input  wire        upd_valid,
    input  wire [31:0] upd_pc,
    input  wire        upd_taken,
    input  wire [31:0] upd_target
);
    localparam ENTRIES  = (1 << INDEX_BITS);
    localparam TAG_BITS = 32 - INDEX_BITS - 2; // Word-aligned PCs drop [1:0]

    reg [1:0]          bht_state  [0:ENTRIES-1];
    reg                btb_valid  [0:ENTRIES-1];
    reg [TAG_BITS-1:0] btb_tag    [0:ENTRIES-1];
    reg [31:0]         btb_target [0:ENTRIES-1];

    wire [INDEX_BITS-1:0] if_idx  = if_pc[INDEX_BITS+1:2];
    wire [TAG_BITS-1:0]   if_tag  = if_pc[31:INDEX_BITS+2];
    wire [INDEX_BITS-1:0] upd_idx = upd_pc[INDEX_BITS+1:2];
    wire [TAG_BITS-1:0]   upd_tag = upd_pc[31:INDEX_BITS+2];

    wire _unused_pc_lsb = &{1'b0, if_pc[1:0], upd_pc[1:0]};
    wire btb_hit = btb_valid[if_idx] && (btb_tag[if_idx] == if_tag);

    assign pred_taken  = btb_hit && bht_state[if_idx][1];
    assign pred_target = btb_target[if_idx];

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < ENTRIES; i = i + 1) begin
                bht_state[i]  <= 2'b01; // Weakly not-taken initial state
                btb_valid[i]  <= 1'b0;
                btb_tag[i]    <= {TAG_BITS{1'b0}};
                btb_target[i] <= 32'd0;
            end
        end else if (upd_valid) begin
            // Update 2-bit saturating counter
            if (upd_taken) begin
                if (bht_state[upd_idx] != 2'b11)
                    bht_state[upd_idx] <= bht_state[upd_idx] + 2'b01;
            end else begin
                if (bht_state[upd_idx] != 2'b00)
                    bht_state[upd_idx] <= bht_state[upd_idx] - 2'b01;
            end

            // Allocate/update BTB on taken branch/jump
            if (upd_taken) begin
                btb_valid[upd_idx]  <= 1'b1;
                btb_tag[upd_idx]    <= upd_tag;
                btb_target[upd_idx] <= upd_target;
            end
        end
    end

endmodule
