// ============================================================================
// Module: perport_fp32_switch_top
// Description: Ablation Baseline 2 (PerPort-FP32):
//              Conventional Unshared Per-Port IEEE-754 FP32 Reduction Switch
//              (4 dedicated 2-lane FP32 Add/Normalize/Round units, one per
//              GPU port) for apples-to-apples VLSI PPA ablation against
//              CollSwitch-RV's Shared DA-WFA MP-RE.
// ============================================================================

// Single-lane IEEE-754 FP32 Adder (full align + 24-bit add + LZC normalize + RNE)
module fp32_adder_lane (
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg  [31:0] res
);
    wire        sa = a[31];
    wire [7:0]  ea = a[30:23];
    wire [22:0] fa = a[22:0];
    wire        sb = b[31];
    wire [7:0]  eb = b[30:23];
    wire [22:0] fb = b[22:0];

    wire za = (ea == 8'd0);
    wire zb = (eb == 8'd0);

    wire [26:0] ma = {1'b0, 1'b1, fa, 2'b00}; // 27-bit with guard/round
    wire [26:0] mb = {1'b0, 1'b1, fb, 2'b00};

    wire a_ge_b = (ea > eb) || ((ea == eb) && (fa >= fb));
    wire [7:0]  e_big  = a_ge_b ? ea : eb;
    wire [7:0]  e_diff = a_ge_b ? (ea - eb) : (eb - ea);
    wire [4:0]  shamt  = (e_diff > 8'd26) ? 5'd26 : e_diff[4:0];
    wire        s_big  = a_ge_b ? sa : sb;
    wire        s_sml  = a_ge_b ? sb : sa;
    wire [26:0] m_big  = a_ge_b ? ma : mb;
    wire [26:0] m_sml  = (a_ge_b ? mb : ma) >> shamt;

    wire eff_sub = (s_big != s_sml);
    wire [27:0] m_sum = eff_sub ? ({1'b0, m_big} - {1'b0, m_sml}) :
                                  ({1'b0, m_big} + {1'b0, m_sml});

    // 28-bit LZC
    reg [4:0] lzc;
    integer k;
    always @(*) begin
        lzc = 5'd27;
        for (k = 0; k < 28; k = k + 1) begin
            if (m_sum[k]) lzc = 5'd27 - k[4:0];
        end
    end

    wire [27:0] m_norm = m_sum << lzc;
    wire [22:0] f_pre  = m_norm[26:4];
    wire        g_bit  = m_norm[3];
    wire        r_bit  = m_norm[2];
    wire        st_bit = |m_norm[1:0];
    wire        rnd_up = g_bit & (r_bit | st_bit | f_pre[0]);
    wire [23:0] f_sum  = {1'b0, f_pre} + {23'd0, rnd_up};

    wire signed [9:0] e_out = $signed({2'b00, e_big}) + 10'sd2 - $signed({5'd0, lzc}) + {9'd0, f_sum[23]};

    always @(*) begin
        if (za && zb)      res = 32'd0;
        else if (za)       res = b;
        else if (zb)       res = a;
        else if (m_sum == 28'd0) res = 32'd0;
        else if (e_out <= 10'sd0) res = {s_big, 31'd0};
        else if (e_out >= 10'sd255) res = {s_big, 8'hFE, 23'h7FFFFF};
        else res = {s_big, e_out[7:0], f_sum[22:0]};
    end
endmodule

module perport_fp32_switch_top #(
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
    wire [NUM_PORTS-1:0]        vc1_red_pop;
    wire [NUM_PORTS-1:0]        vc1_pop = vc1_mc_pop | vc1_red_pop;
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
                .vc1_pop   (vc1_pop[p]),
                .vc0_full  (vc0_full[p]),
                .vc1_full  (vc1_full[p])
            );
        end
    endgenerate

    // 4 Dedicated Unshared Per-Port 2-Lane IEEE-754 FP32 Reduction Units
    // Each port accumulates 2-lane FP32 locally + 1 cross-port tree stage
    reg  [31:0] port_acc_hi [0:3];
    reg  [31:0] port_acc_lo [0:3];
    reg  [3:0]  port_cnt    [0:3];
    reg  [63:0] port_hdr    [0:3];
    wire [31:0] port_sum_hi [0:3];
    wire [31:0] port_sum_lo [0:3];

    generate
        for (p = 0; p < 4; p = p + 1) begin : gen_pp_fp32
            wire [63:0] pf = vc1_flits[p*FLIT_W +: FLIT_W];
            wire        is_red = vc1_valid[p] && (pf[63:62] == 2'b01);
            wire [31:0] in_hi_fp32 = {pf[31:16], 16'd0};
            wire [31:0] in_lo_fp32 = {pf[15:0],  16'd0};

            assign vc1_red_pop[p] = is_red;

            fp32_adder_lane u_fp32_hi (
                .a  (port_acc_hi[p]),
                .b  (in_hi_fp32),
                .res(port_sum_hi[p])
            );
            fp32_adder_lane u_fp32_lo (
                .a  (port_acc_lo[p]),
                .b  (in_lo_fp32),
                .res(port_sum_lo[p])
            );

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    port_acc_hi[p] <= 32'd0;
                    port_acc_lo[p] <= 32'd0;
                    port_cnt[p]    <= 4'd0;
                    port_hdr[p]    <= 64'd0;
                end else if (is_red) begin
                    port_acc_hi[p] <= port_sum_hi[p];
                    port_acc_lo[p] <= port_sum_lo[p];
                    port_cnt[p]    <= port_cnt[p] + 4'd1;
                    port_hdr[p]    <= pf;
                end
            end
        end
    endgenerate
    assign vc1_red_pop[4] = 1'b0;

    // Cross-port binary FP32 reduction tree (3 more 2-lane FP32 adders to merge ports 0..3)
    wire [31:0] t01_hi, t01_lo, t23_hi, t23_lo, t_all_hi, t_all_lo;
    fp32_adder_lane u_t01_hi (.a(port_acc_hi[0]), .b(port_acc_hi[1]), .res(t01_hi));
    fp32_adder_lane u_t01_lo (.a(port_acc_lo[0]), .b(port_acc_lo[1]), .res(t01_lo));
    fp32_adder_lane u_t23_hi (.a(port_acc_hi[2]), .b(port_acc_hi[3]), .res(t23_hi));
    fp32_adder_lane u_t23_lo (.a(port_acc_lo[2]), .b(port_acc_lo[3]), .res(t23_lo));
    fp32_adder_lane u_tall_hi(.a(t01_hi), .b(t23_hi), .res(t_all_hi));
    fp32_adder_lane u_tall_lo(.a(t01_lo), .b(t23_lo), .res(t_all_lo));

    reg        tree_valid;
    reg [63:0] tree_flit;
    wire       tree_pop;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tree_valid <= 1'b0;
            tree_flit  <= 64'd0;
        end else begin
            if (&{port_cnt[0][0], port_cnt[1][0], port_cnt[2][0], port_cnt[3][0]} && !tree_valid) begin
                tree_valid <= 1'b1;
                tree_flit  <= {2'b10, 1'b1, 3'd4, 3'd4, port_hdr[0][54:32], t_all_hi[31:16], t_all_lo[31:16]};
            end else if (tree_pop) begin
                tree_valid <= 1'b0;
            end
        end
    end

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
        .coll_valid      (tree_valid),
        .coll_flit       (tree_flit),
        .coll_pop        (tree_pop),
        .ds_credit_ret   (out_credit_ret),
        .out_valid       (out_valid),
        .out_flits       (out_flits),
        .stat_unicast_cnt(unused_unicast_cnt)
    );
endmodule
