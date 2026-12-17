// ============================================================================
// Module: st_oat
// Description: Skew-Tolerant Out-of-Order Aggregation Table (ST-OAT) with
//              shared 2-lane Deterministic DA-WFA MP-RE and 1-cycle VC release.
// ============================================================================
module st_oat #(
    parameter NUM_PORTS = 5,
    parameter FLIT_W    = 64,
    parameter NUM_SLOTS = 8
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // VC1 Collective inputs from 5 ports
    input  wire [NUM_PORTS-1:0]        vc1_valid,
    input  wire [NUM_PORTS*FLIT_W-1:0] vc1_flits,
    output reg  [NUM_PORTS-1:0]        vc1_coll_pop,

    // CGT lookup interface
    output wire [2:0]                  cgt_lk_grp,
    input  wire [4:0]                  cgt_expected_mask,
    input  wire [4:0]                  cgt_bcast_mask,
    input  wire [1:0]                  cgt_result_type,
    input  wire                        cgt_active,

    // Completed collective flit output queue interface (to Crossbar)
    output wire                        coll_out_valid,
    output wire [FLIT_W-1:0]           coll_out_flit,
    input  wire                        coll_out_pop,

    // Live telemetry counters
    output reg  [31:0]                 stat_coll_done_cnt,
    output reg  [31:0]                 stat_oat_stall_cnt,
    output reg  [31:0]                 stat_oat_peak_occ
);
    // Extract collective requests (pkt_type == 2'b01)
    wire [NUM_PORTS-1:0] coll_req;
    genvar p;
    generate
        for (p = 0; p < NUM_PORTS; p = p + 1) begin : gen_req
            wire [FLIT_W-1:0] pf = vc1_flits[p*FLIT_W +: FLIT_W];
            assign coll_req[p] = vc1_valid[p] && (pf[63:62] == 2'b01);
        end
    endgenerate

    // Round-robin port arbiter across 5 ports
    reg [2:0] rr_ptr;
    reg       arb_valid;
    reg [2:0] arb_port;
    integer k;
    reg [2:0] idx;
    always @(*) begin
        arb_valid = 1'b0;
        arb_port  = 3'd0;
        for (k = 0; k < NUM_PORTS; k = k + 1) begin
            idx = rr_ptr + k[2:0];
            if (idx >= NUM_PORTS[2:0]) idx = idx - NUM_PORTS[2:0];
            if (!arb_valid && coll_req[idx]) begin
                arb_valid = 1'b1;
                arb_port  = idx;
            end
        end
    end

    // Selected flit decode
    reg [FLIT_W-1:0] sel_flit;
    always @(*) begin
        case (arb_port)
            3'd0: sel_flit = vc1_flits[0*FLIT_W +: FLIT_W];
            3'd1: sel_flit = vc1_flits[1*FLIT_W +: FLIT_W];
            3'd2: sel_flit = vc1_flits[2*FLIT_W +: FLIT_W];
            3'd3: sel_flit = vc1_flits[3*FLIT_W +: FLIT_W];
            default: sel_flit = vc1_flits[4*FLIT_W +: FLIT_W];
        endcase
    end

    wire [2:0]  in_grp     = sel_flit[54:52];
    wire [1:0]  in_op      = sel_flit[51:50];
    wire [5:0]  in_tag     = sel_flit[49:44];
    wire [31:0] in_payload = sel_flit[31:0];
    wire [4:0]  in_port_bit = (5'b00001 << arb_port);

    assign cgt_lk_grp = in_grp;

    // Effective expected mask: if CGT active and non-zero, use CGT; else fallback to single port
    wire [4:0] eff_expected = (cgt_active && (cgt_expected_mask != 5'd0)) ?
                              cgt_expected_mask : in_port_bit;
    wire [4:0] eff_bcast    = (cgt_active && (cgt_bcast_mask != 5'd0)) ?
                              cgt_bcast_mask : sel_flit[43:39];
    wire [1:0] eff_rtype    = cgt_active ? cgt_result_type : 2'b10;

    // ST-OAT Slot Storage (NUM_SLOTS = 8)
    reg        slot_valid   [0:NUM_SLOTS-1];
    reg        slot_ready   [0:NUM_SLOTS-1];
    reg [2:0]  slot_grp     [0:NUM_SLOTS-1];
    reg [5:0]  slot_tag     [0:NUM_SLOTS-1];
    reg [1:0]  slot_op      [0:NUM_SLOTS-1];
    reg [4:0]  slot_arrived [0:NUM_SLOTS-1];
    reg [4:0]  slot_bcast   [0:NUM_SLOTS-1];
    reg [1:0]  slot_rtype   [0:NUM_SLOTS-1];

    reg        slot_z_hi    [0:NUM_SLOTS-1];
    reg [7:0]  slot_exp_hi  [0:NUM_SLOTS-1];
    reg [47:0] slot_acc_hi  [0:NUM_SLOTS-1];
    reg        slot_z_lo    [0:NUM_SLOTS-1];
    reg [7:0]  slot_exp_lo  [0:NUM_SLOTS-1];
    reg [47:0] slot_acc_lo  [0:NUM_SLOTS-1];

    // Associative lookup & free slot finder
    reg       hit_found;
    reg [2:0] hit_idx;
    reg       free_found;
    reg [2:0] free_idx;
    reg       emit_found;
    reg [2:0] emit_idx;
    reg [3:0] cur_occ;

    integer s;
    always @(*) begin
        hit_found  = 1'b0;
        hit_idx    = 3'd0;
        free_found = 1'b0;
        free_idx   = 3'd0;
        emit_found = 1'b0;
        emit_idx   = 3'd0;
        cur_occ    = 4'd0;
        for (s = 0; s < NUM_SLOTS; s = s + 1) begin
            if (slot_valid[s]) cur_occ = cur_occ + 4'd1;
            if (!hit_found && slot_valid[s] && !slot_ready[s] &&
                (slot_grp[s] == in_grp) && (slot_tag[s] == in_tag)) begin
                hit_found = 1'b1;
                hit_idx   = s[2:0];
            end
            if (!free_found && !slot_valid[s]) begin
                free_found = 1'b1;
                free_idx   = s[2:0];
            end
            if (!emit_found && slot_valid[s] && slot_ready[s]) begin
                emit_found = 1'b1;
                emit_idx   = s[2:0];
            end
        end
    end

    // Unpack incoming BF16 for first-arrival initialization
    wire        init_z_hi, init_z_lo;
    wire [7:0]  init_exp_hi, init_exp_lo;
    wire [47:0] init_acc_hi, init_acc_lo;

    bf16_to_dawfa u_init_hi (
        .bf16_in(in_payload[31:16]),
        .is_zero(init_z_hi),
        .exp_out(init_exp_hi),
        .acc_out(init_acc_hi)
    );
    bf16_to_dawfa u_init_lo (
        .bf16_in(in_payload[15:0]),
        .is_zero(init_z_lo),
        .exp_out(init_exp_lo),
        .acc_out(init_acc_lo)
    );

    // Shared MP-RE ALU for associative HIT fold
    wire        mpre_z_hi, mpre_z_lo;
    wire [7:0]  mpre_exp_hi, mpre_exp_lo;
    wire [47:0] mpre_acc_hi, mpre_acc_lo;

    mpre_alu u_mpre (
        .red_op    (slot_op[hit_idx]),
        .cur_z_hi  (slot_z_hi[hit_idx]),
        .cur_exp_hi(slot_exp_hi[hit_idx]),
        .cur_acc_hi(slot_acc_hi[hit_idx]),
        .cur_z_lo  (slot_z_lo[hit_idx]),
        .cur_exp_lo(slot_exp_lo[hit_idx]),
        .cur_acc_lo(slot_acc_lo[hit_idx]),
        .in_payload(in_payload),
        .nxt_z_hi  (mpre_z_hi),
        .nxt_exp_hi(mpre_exp_hi),
        .nxt_acc_hi(mpre_acc_hi),
        .nxt_z_lo  (mpre_z_lo),
        .nxt_exp_lo(mpre_exp_lo),
        .nxt_acc_lo(mpre_acc_lo)
    );

    // Single-Shot Finalizer (DA-WFA -> BF16 RNE) for EMIT slot
    wire [15:0] emit_bf16_hi, emit_bf16_lo;
    dawfa_to_bf16 u_norm_hi (
        .is_zero   (slot_z_hi[emit_idx]),
        .exp_anchor(slot_exp_hi[emit_idx]),
        .acc_in    (slot_acc_hi[emit_idx]),
        .bf16_out  (emit_bf16_hi)
    );
    dawfa_to_bf16 u_norm_lo (
        .is_zero   (slot_z_lo[emit_idx]),
        .exp_anchor(slot_exp_lo[emit_idx]),
        .acc_in    (slot_acc_lo[emit_idx]),
        .bf16_out  (emit_bf16_lo)
    );

    reg [31:0] emit_payload;
    always @(*) begin
        case (slot_op[emit_idx])
            2'b00:   emit_payload = {emit_bf16_hi, emit_bf16_lo};
            2'b01:   emit_payload = slot_acc_lo[emit_idx][31:0];
            2'b10:   emit_payload = {slot_acc_hi[emit_idx][15:0], slot_acc_lo[emit_idx][15:0]};
            default: emit_payload = slot_acc_lo[emit_idx][31:0];
        endcase
    end

    wire [FLIT_W-1:0] emit_flit = {
        slot_rtype[emit_idx], // [63:62] pkt_type
        1'b1,                 // [61]    VC1
        3'd4,                 // [60:58] dst_port (cascade root if upstream)
        3'd4,                 // [57:55] src_port (switch tile)
        slot_grp[emit_idx],   // [54:52] coll_grp
        slot_op[emit_idx],    // [51:50] red_op
        slot_tag[emit_idx],   // [49:44] tag_id
        slot_bcast[emit_idx], // [43:39] mcast_mask
        7'd0,                 // [38:32] parity_seq
        emit_payload          // [31:0]  reduced payload
    };

    // Collective Output Injection Queue (4-deep FIFO)
    wire out_q_full, out_q_empty;
    wire [2:0] out_q_cnt;
    wire do_emit = emit_found && !out_q_full;

    vc_fifo #(
        .DATA_W(FLIT_W),
        .DEPTH (4),
        .ADDR_W(2)
    ) u_coll_out_q (
        .clk  (clk),
        .rst_n(rst_n),
        .push (do_emit),
        .din  (emit_flit),
        .pop  (coll_out_pop),
        .dout (coll_out_flit),
        .full (out_q_full),
        .empty(out_q_empty),
        .count(out_q_cnt)
    );
    assign coll_out_valid = !out_q_empty;

    // Accept condition & VC1 pop combinational pulse
    wire can_accept = arb_valid && (hit_found || free_found);
    always @(*) begin
        vc1_coll_pop = {NUM_PORTS{1'b0}};
        if (can_accept) begin
            vc1_coll_pop[arb_port] = 1'b1;
        end
    end

    wire [4:0] hit_next_mask  = slot_arrived[hit_idx] | in_port_bit;
    wire       hit_completes  = ((hit_next_mask & eff_expected) == eff_expected);
    wire       miss_completes = ((in_port_bit   & eff_expected) == eff_expected);

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rr_ptr             <= 3'd0;
            stat_coll_done_cnt <= 32'd0;
            stat_oat_stall_cnt <= 32'd0;
            stat_oat_peak_occ  <= 32'd0;
            for (i = 0; i < NUM_SLOTS; i = i + 1) begin
                slot_valid[i]   <= 1'b0;
                slot_ready[i]   <= 1'b0;
                slot_grp[i]     <= 3'd0;
                slot_tag[i]     <= 6'd0;
                slot_op[i]      <= 2'd0;
                slot_arrived[i] <= 5'd0;
                slot_bcast[i]   <= 5'd0;
                slot_rtype[i]   <= 2'b10;
                slot_z_hi[i]    <= 1'b1;
                slot_exp_hi[i]  <= 8'd0;
                slot_acc_hi[i]  <= 48'd0;
                slot_z_lo[i]    <= 1'b1;
                slot_exp_lo[i]  <= 8'd0;
                slot_acc_lo[i]  <= 48'd0;
            end
        end else begin
            // Peak occupancy tracking
            if ({28'd0, cur_occ} > stat_oat_peak_occ) begin
                stat_oat_peak_occ <= {28'd0, cur_occ};
            end

            // Emit completed slot & free it
            if (do_emit) begin
                slot_valid[emit_idx] <= 1'b0;
                slot_ready[emit_idx] <= 1'b0;
                stat_coll_done_cnt   <= stat_coll_done_cnt + 32'd1;
            end

            // Process incoming collective operand (1-cycle accept)
            if (arb_valid) begin
                if (hit_found) begin
                    slot_arrived[hit_idx] <= hit_next_mask;
                    slot_z_hi[hit_idx]    <= mpre_z_hi;
                    slot_exp_hi[hit_idx]  <= mpre_exp_hi;
                    slot_acc_hi[hit_idx]  <= mpre_acc_hi;
                    slot_z_lo[hit_idx]    <= mpre_z_lo;
                    slot_exp_lo[hit_idx]  <= mpre_exp_lo;
                    slot_acc_lo[hit_idx]  <= mpre_acc_lo;
                    if (hit_completes) begin
                        slot_ready[hit_idx] <= 1'b1;
                        slot_bcast[hit_idx] <= eff_bcast;
                        slot_rtype[hit_idx] <= eff_rtype;
                    end
                    rr_ptr <= (arb_port == NUM_PORTS[2:0] - 3'd1) ? 3'd0 : (arb_port + 3'd1);
                end else if (free_found) begin
                    slot_valid[free_idx]   <= 1'b1;
                    slot_ready[free_idx]   <= miss_completes;
                    slot_grp[free_idx]     <= in_grp;
                    slot_tag[free_idx]     <= in_tag;
                    slot_op[free_idx]      <= in_op;
                    slot_arrived[free_idx] <= in_port_bit;
                    slot_bcast[free_idx]   <= eff_bcast;
                    slot_rtype[free_idx]   <= eff_rtype;
                    case (in_op)
                        2'b00: begin
                            slot_z_hi[free_idx]   <= init_z_hi;
                            slot_exp_hi[free_idx] <= init_exp_hi;
                            slot_acc_hi[free_idx] <= init_acc_hi;
                            slot_z_lo[free_idx]   <= init_z_lo;
                            slot_exp_lo[free_idx] <= init_exp_lo;
                            slot_acc_lo[free_idx] <= init_acc_lo;
                        end
                        2'b10: begin
                            slot_z_hi[free_idx]   <= 1'b0;
                            slot_exp_hi[free_idx] <= 8'd0;
                            slot_acc_hi[free_idx] <= {32'd0, in_payload[31:16]};
                            slot_z_lo[free_idx]   <= 1'b0;
                            slot_exp_lo[free_idx] <= 8'd0;
                            slot_acc_lo[free_idx] <= {32'd0, in_payload[15:0]};
                        end
                        default: begin
                            slot_z_hi[free_idx]   <= 1'b0;
                            slot_exp_hi[free_idx] <= 8'd0;
                            slot_acc_hi[free_idx] <= 48'd0;
                            slot_z_lo[free_idx]   <= 1'b0;
                            slot_exp_lo[free_idx] <= 8'd0;
                            slot_acc_lo[free_idx] <= {16'd0, in_payload};
                        end
                    endcase
                    rr_ptr <= (arb_port == NUM_PORTS[2:0] - 3'd1) ? 3'd0 : (arb_port + 3'd1);
                end else begin
                    stat_oat_stall_cnt <= stat_oat_stall_cnt + 32'd1;
                end
            end
        end
    end
endmodule
