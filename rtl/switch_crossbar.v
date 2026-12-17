// ============================================================================
// Module: switch_crossbar
// Description: Non-blocking 6x5 Credit-Based Switch Crossbar with Strict
//              VC0 (Unicast/P2P) / VC1 (Collective/Multicast) Flow Control
//              and Lossless Multi-Cycle Multicast Replication.
// ============================================================================
module switch_crossbar #(
    parameter NUM_PORTS    = 5,
    parameter FLIT_W       = 64,
    parameter INIT_CREDITS = 4
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // Fault mask from RV32I CGT
    input  wire [NUM_PORTS-1:0]        fault_mask,

    // Input VC0 (Unicast/P2P) from 5 ports
    input  wire [NUM_PORTS-1:0]        vc0_valid,
    input  wire [NUM_PORTS*FLIT_W-1:0] vc0_flits,
    output reg  [NUM_PORTS-1:0]        vc0_pop,

    // Input VC1 direct Multicast (pkt_type == 2'b10) from 5 ports
    input  wire [NUM_PORTS-1:0]        vc1_valid,
    input  wire [NUM_PORTS*FLIT_W-1:0] vc1_flits,
    output reg  [NUM_PORTS-1:0]        vc1_mc_pop,

    // Input 5: Collective Output Queue from ST-OAT
    input  wire                        coll_valid,
    input  wire [FLIT_W-1:0]           coll_flit,
    output wire                        coll_pop,

    // Downstream credits returned from neighbors: 2 bits per output port ([0]=VC0, [1]=VC1)
    input  wire [NUM_PORTS*2-1:0]      ds_credit_ret,

    // Switch Egress ports (registered outputs for clean timing closure!)
    output reg  [NUM_PORTS-1:0]        out_valid,
    output reg  [NUM_PORTS*FLIT_W-1:0] out_flits,

    // Telemetry
    output reg  [31:0]                 stat_unicast_cnt
);
    // Downstream credit counters per output port, per VC
    reg [3:0] cred_vc0 [0:NUM_PORTS-1];
    reg [3:0] cred_vc1 [0:NUM_PORTS-1];

    // Pending multicast mask for collective output queue head flit
    reg        coll_mc_active;
    reg [4:0]  coll_pending_mask;

    // Decode collective flit target mask
    wire [4:0] coll_raw_mask = (coll_flit[63:62] == 2'b10) ?
                               (coll_flit[43:39] & ~fault_mask) :
                               ((5'b00001 << coll_flit[60:58]) & ~fault_mask);
    wire [4:0] coll_eff_mask = coll_mc_active ? coll_pending_mask : coll_raw_mask;

    // Per-output-port round-robin pointer (over 6 sources: 0..4=port VC0, 5=Collective/VC1)
    reg [2:0] out_rr [0:NUM_PORTS-1];

    // Unpack port VC0 flits & VC1 multicast flits
    wire [FLIT_W-1:0] p_vc0 [0:NUM_PORTS-1];
    wire [FLIT_W-1:0] p_vc1 [0:NUM_PORTS-1];
    wire [2:0]        p_dst [0:NUM_PORTS-1];
    wire [NUM_PORTS-1:0] vc1_is_mc;

    genvar gp;
    generate
        for (gp = 0; gp < NUM_PORTS; gp = gp + 1) begin : gen_unp
            assign p_vc0[gp]     = vc0_flits[gp*FLIT_W +: FLIT_W];
            assign p_vc1[gp]     = vc1_flits[gp*FLIT_W +: FLIT_W];
            assign p_dst[gp]     = p_vc0[gp][60:58];
            assign vc1_is_mc[gp] = vc1_valid[gp] && (p_vc1[gp][63:62] == 2'b10);
        end
    endgenerate

    // Combinational arbitration:
    // Each output port o chooses among:
    //   - Collective injection flit (if coll_valid && coll_eff_mask[o] && cred_vc1[o] > 0)
    //   - Unicast VC0 from ports 0..4 (if vc0_valid[p] && p_dst[p]==o && cred_vc0[o] > 0 && !fault_mask[o])
    //   - Direct VC1 multicast from ports 0..4 (if vc1_is_mc[p] && p_vc1[p][39+o] && cred_vc1[o] > 0)
    // To guarantee an input port VC0 pops cleanly (single destination) and no input serves 2 outputs:
    // Each input port p has a single dst p_dst[p], so two outputs can NEVER both grant the same VC0 input!
    // For collective multicast, multiple outputs CAN simultaneously receive the same coll_flit in 1 cycle!

    reg [NUM_PORTS-1:0] grant_valid;
    reg [3:0]           grant_src [0:NUM_PORTS-1]; // 0..4=VC0, 5=Coll, 8..12=VC1_MC
    reg [NUM_PORTS-1:0] coll_sent_mask;
    reg [NUM_PORTS-1:0] vc0_granted;
    reg [NUM_PORTS-1:0] vc1_mc_granted;

    integer o, k, cand;
    reg found;
    always @(*) begin
        vc0_pop        = {NUM_PORTS{1'b0}};
        vc1_mc_pop     = {NUM_PORTS{1'b0}};
        coll_sent_mask = {NUM_PORTS{1'b0}};
        vc0_granted    = {NUM_PORTS{1'b0}};
        vc1_mc_granted = {NUM_PORTS{1'b0}};
        cand           = 0;
        found          = 1'b0;

        for (o = 0; o < NUM_PORTS; o = o + 1) begin
            grant_valid[o] = 1'b0;
            grant_src[o]   = 4'd0;
            found          = 1'b0;

            if (!fault_mask[o]) begin
                // Round-robin over 6 primary candidates: 0..4 = VC0 inputs, 5 = Collective Out Queue
                for (k = 0; k < 6; k = k + 1) begin
                    cand = out_rr[o] + k;
                    if (cand >= 6) cand = cand - 6;
                    if (!found) begin
                        if (cand < 5) begin
                            if (vc0_valid[cand] && (p_dst[cand] == o[2:0]) && (cred_vc0[o] > 4'd0)) begin
                                found            = 1'b1;
                                grant_valid[o]   = 1'b1;
                                grant_src[o]     = cand[3:0];
                                vc0_granted[cand]= 1'b1;
                            end
                        end else begin
                            if (coll_valid && coll_eff_mask[o] && (cred_vc1[o] > 4'd0)) begin
                                found             = 1'b1;
                                grant_valid[o]    = 1'b1;
                                grant_src[o]      = 4'd5;
                                coll_sent_mask[o] = 1'b1;
                            end
                        end
                    end
                end

                // Fallback: direct VC1 unicast/single-port multicast forwarding (for non-ST-OAT traffic)
                if (!found && (cred_vc1[o] > 4'd0)) begin
                    for (k = 0; k < NUM_PORTS; k = k + 1) begin
                        if (!found && vc1_is_mc[k] && p_vc1[k][39 + o] && !vc1_mc_granted[k]) begin
                            // Only grant direct VC1 MC if single-bit or handled one port at a time
                            found             = 1'b1;
                            grant_valid[o]    = 1'b1;
                            grant_src[o]      = 4'd8 + k[3:0];
                            vc1_mc_granted[k] = 1'b1;
                        end
                    end
                end
            end
        end

        vc0_pop    = vc0_granted;
        vc1_mc_pop = vc1_mc_granted;
    end

    // Collective output queue pops once ALL target bits in coll_eff_mask have been sent (or mask is empty)
    wire [4:0] coll_rem_mask = coll_eff_mask & ~coll_sent_mask;
    assign coll_pop = coll_valid && (coll_rem_mask == 5'd0);

    // Count unicast flits sent this cycle for telemetry
    reg [2:0] uni_this_cyc;
    integer u;
    always @(*) begin
        uni_this_cyc = 3'd0;
        for (u = 0; u < NUM_PORTS; u = u + 1) begin
            if (vc0_pop[u]) uni_this_cyc = uni_this_cyc + 3'd1;
        end
    end

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_valid         <= {NUM_PORTS{1'b0}};
            out_flits         <= {(NUM_PORTS*FLIT_W){1'b0}};
            coll_mc_active    <= 1'b0;
            coll_pending_mask <= 5'd0;
            stat_unicast_cnt  <= 32'd0;
            for (i = 0; i < NUM_PORTS; i = i + 1) begin
                cred_vc0[i] <= INIT_CREDITS[3:0];
                cred_vc1[i] <= INIT_CREDITS[3:0];
                out_rr[i]   <= 3'd0;
            end
        end else begin
            stat_unicast_cnt <= stat_unicast_cnt + {29'd0, uni_this_cyc};

            // Update multicast pending mask for Collective Output Queue
            if (coll_valid) begin
                if (coll_rem_mask == 5'd0) begin
                    coll_mc_active    <= 1'b0;
                    coll_pending_mask <= 5'd0;
                end else if (coll_sent_mask != 5'd0) begin
                    coll_mc_active    <= 1'b1;
                    coll_pending_mask <= coll_rem_mask;
                end
            end else begin
                coll_mc_active    <= 1'b0;
                coll_pending_mask <= 5'd0;
            end

            // Register outputs & update credit counters + round-robin pointers
            for (i = 0; i < NUM_PORTS; i = i + 1) begin
                out_valid[i] <= grant_valid[i];
                if (grant_valid[i]) begin
                    if (grant_src[i] < 4'd5) begin
                        out_flits[i*FLIT_W +: FLIT_W] <= p_vc0[grant_src[i][2:0]];
                        out_rr[i] <= (grant_src[i][2:0] == 3'd5) ? 3'd0 : (grant_src[i][2:0] + 3'd1);
                    end else if (grant_src[i] == 4'd5) begin
                        out_flits[i*FLIT_W +: FLIT_W] <= coll_flit;
                        out_rr[i] <= 3'd0;
                    end else begin
                        out_flits[i*FLIT_W +: FLIT_W] <= p_vc1[grant_src[i][2:0]];
                    end
                end

                // Credit updates for VC0
                begin : cred_upd
                    reg dec0, inc0, dec1, inc1;
                    dec0 = grant_valid[i] && (grant_src[i] < 4'd5);
                    inc0 = ds_credit_ret[i*2 + 0];
                    dec1 = grant_valid[i] && (grant_src[i] >= 4'd5);
                    inc1 = ds_credit_ret[i*2 + 1];

                    case ({inc0, dec0})
                        2'b10:   cred_vc0[i] <= cred_vc0[i] + 4'd1;
                        2'b01:   cred_vc0[i] <= cred_vc0[i] - 4'd1;
                        default: cred_vc0[i] <= cred_vc0[i];
                    endcase

                    case ({inc1, dec1})
                        2'b10:   cred_vc1[i] <= cred_vc1[i] + 4'd1;
                        2'b01:   cred_vc1[i] <= cred_vc1[i] - 4'd1;
                        default: cred_vc1[i] <= cred_vc1[i];
                    endcase
                end
            end
        end
    end
endmodule
