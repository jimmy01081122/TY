// ============================================================================
// Module: baseline_vc_switch_top
// Description: Ablation Baseline 1 (Baseline-VC):
//              5-Port 2-VC Credit-Based Switch Crossbar WITHOUT ST-OAT,
//              MP-RE, or Embedded RV32I Fabric Management Core.
// ============================================================================
module baseline_vc_switch_top #(
    parameter NUM_PORTS    = 5,
    parameter FLIT_W       = 64,
    parameter VC_DEPTH     = 4,
    parameter INIT_CREDITS = 4
) (
    input  wire                        clk,
    input  wire                        rst_n,

    input  wire [NUM_PORTS-1:0]        in_valid,
    input  wire [NUM_PORTS*FLIT_W-1:0] in_flits,
    output wire [NUM_PORTS*2-1:0]      in_credit_ret,

    output wire [NUM_PORTS-1:0]        out_valid,
    output wire [NUM_PORTS*FLIT_W-1:0] out_flits,
    input  wire [NUM_PORTS*2-1:0]      out_credit_ret
);
    wire [NUM_PORTS-1:0]        vc0_valid, vc0_pop;
    wire [NUM_PORTS*FLIT_W-1:0] vc0_flits;
    wire [NUM_PORTS-1:0]        vc1_valid, vc1_mc_pop;
    wire [NUM_PORTS*FLIT_W-1:0] vc1_flits;
    wire [NUM_PORTS-1:0]        vc0_full, vc1_full;
    wire                        unused_coll_pop;
    wire [31:0]                 unused_unicast_cnt;

    genvar p;
    generate
        for (p = 0; p < NUM_PORTS; p = p + 1) begin : gen_in_ports
            input_port_vc #(
                .FLIT_W(FLIT_W),
                .DEPTH (VC_DEPTH),
                .ADDR_W(2)
            ) u_in_port (
                .clk       (clk),
                .rst_n     (rst_n),
                .in_valid  (in_valid[p]),
                .in_flit   (in_flits[p*FLIT_W +: FLIT_W]),
                .credit_ret(in_credit_ret[p*2 +: 2]),
                .vc0_valid (vc0_valid[p]),
                .vc0_flit  (vc0_flits[p*FLIT_W +: FLIT_W]),
                .vc0_pop   (vc0_pop[p]),
                .vc1_valid (vc1_valid[p]),
                .vc1_flit  (vc1_flits[p*FLIT_W +: FLIT_W]),
                .vc1_pop   (vc1_mc_pop[p]),
                .vc0_full  (vc0_full[p]),
                .vc1_full  (vc1_full[p])
            );
        end
    endgenerate

    switch_crossbar #(
        .NUM_PORTS   (NUM_PORTS),
        .FLIT_W      (FLIT_W),
        .INIT_CREDITS(INIT_CREDITS)
    ) u_crossbar (
        .clk             (clk),
        .rst_n           (rst_n),
        .fault_mask      (5'b00000),
        .vc0_valid       (vc0_valid),
        .vc0_flits       (vc0_flits),
        .vc0_pop         (vc0_pop),
        .vc1_valid       (vc1_valid),
        .vc1_flits       (vc1_flits),
        .vc1_mc_pop      (vc1_mc_pop),
        .coll_valid      (1'b0),
        .coll_flit       (64'd0),
        .coll_pop        (unused_coll_pop),
        .ds_credit_ret   (out_credit_ret),
        .out_valid       (out_valid),
        .out_flits       (out_flits),
        .stat_unicast_cnt(unused_unicast_cnt)
    );
endmodule
