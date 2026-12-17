// ============================================================================
// Module: collswitch_rv_top
// Description: Top-Level CollSwitch-RV Tile:
//              5-Port 2-VC Credit Switch + 8-Slot ST-OAT + Shared 2-Lane
//              Deterministic DA-WFA MP-RE + Embedded RV32I Fabric Mgmt Core.
// ============================================================================
module collswitch_rv_top #(
    parameter NUM_PORTS    = 5,
    parameter FLIT_W       = 64,
    parameter VC_DEPTH     = 4,
    parameter NUM_SLOTS    = 8,
    parameter INIT_CREDITS = 4
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // 5 Bidirectional Chiplet/GPU/Cascade Switch Ports
    input  wire [NUM_PORTS-1:0]        in_valid,
    input  wire [NUM_PORTS*FLIT_W-1:0] in_flits,
    output wire [NUM_PORTS*2-1:0]      in_credit_ret,

    output wire [NUM_PORTS-1:0]        out_valid,
    output wire [NUM_PORTS*FLIT_W-1:0] out_flits,
    input  wire [NUM_PORTS*2-1:0]      out_credit_ret,

    // RV32I Fabric Management Core Firmware Loader & Status
    input  wire                        fmc_en,
    input  wire                        fmc_imem_we,
    input  wire [5:0]                  fmc_imem_addr,
    input  wire [31:0]                 fmc_imem_wdata,
    output wire [31:0]                 fmc_dbg_pc,
    output wire                        fmc_halted
);
    // Internal interconnects between Input Ports, ST-OAT, Crossbar, CGT, and RV32I
    wire [NUM_PORTS-1:0]        vc0_valid;
    wire [NUM_PORTS*FLIT_W-1:0] vc0_flits;
    wire [NUM_PORTS-1:0]        vc0_pop;

    wire [NUM_PORTS-1:0]        vc1_valid;
    wire [NUM_PORTS*FLIT_W-1:0] vc1_flits;
    wire [NUM_PORTS-1:0]        vc1_coll_pop;
    wire [NUM_PORTS-1:0]        vc1_mc_pop;
    wire [NUM_PORTS-1:0]        vc1_pop = vc1_coll_pop | vc1_mc_pop;

    wire [NUM_PORTS-1:0]        vc0_full, vc1_full;

    // 5 Dual-VC Input Ports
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

    // RV32I MMIO bus & CGT lookup signals
    wire        mmio_valid, mmio_we;
    wire [7:0]  mmio_addr;
    wire [31:0] mmio_wdata, mmio_rdata;

    wire [2:0]  cgt_lk_grp;
    wire [4:0]  cgt_expected_mask, cgt_bcast_mask, fault_mask;
    wire [1:0]  cgt_result_type;
    wire        cgt_active;
    wire [31:0] ctrl_reg;

    wire [31:0] stat_unicast_cnt;
    wire [31:0] stat_coll_done_cnt;
    wire [31:0] stat_oat_stall_cnt;
    wire [31:0] stat_oat_peak_occ;

    // Embedded RV32I Fabric Management Core
    rv32i_fmc #(
        .IMEM_DEPTH(64),
        .DMEM_DEPTH(32)
    ) u_rv32i_fmc (
        .clk         (clk),
        .rst_n       (rst_n),
        .core_en     (fmc_en),
        .imem_wr_en  (fmc_imem_we),
        .imem_wr_addr(fmc_imem_addr),
        .imem_wr_data(fmc_imem_wdata),
        .mmio_valid  (mmio_valid),
        .mmio_we     (mmio_we),
        .mmio_addr   (mmio_addr),
        .mmio_wdata  (mmio_wdata),
        .mmio_rdata  (mmio_rdata),
        .dbg_pc      (fmc_dbg_pc),
        .halted      (fmc_halted)
    );

    // Collective Group Table & Telemetry Registers
    cgt_regs #(
        .NUM_GROUPS(8)
    ) u_cgt_regs (
        .clk               (clk),
        .rst_n             (rst_n),
        .mmio_valid        (mmio_valid),
        .mmio_we           (mmio_we),
        .mmio_addr         (mmio_addr),
        .mmio_wdata        (mmio_wdata),
        .mmio_rdata        (mmio_rdata),
        .lk_grp            (cgt_lk_grp),
        .lk_expected_mask  (cgt_expected_mask),
        .lk_bcast_mask     (cgt_bcast_mask),
        .lk_result_type    (cgt_result_type),
        .lk_active         (cgt_active),
        .fault_mask        (fault_mask),
        .ctrl_reg          (ctrl_reg),
        .stat_unicast_cnt  (stat_unicast_cnt),
        .stat_coll_done_cnt(stat_coll_done_cnt),
        .stat_oat_stall_cnt(stat_oat_stall_cnt),
        .stat_oat_peak_occ (stat_oat_peak_occ)
    );

    // Skew-Tolerant Out-of-Order Aggregation Table + Shared Deterministic MP-RE
    wire              coll_out_valid;
    wire [FLIT_W-1:0] coll_out_flit;
    wire              coll_out_pop;

    st_oat #(
        .NUM_PORTS(NUM_PORTS),
        .FLIT_W   (FLIT_W),
        .NUM_SLOTS(NUM_SLOTS)
    ) u_st_oat (
        .clk               (clk),
        .rst_n             (rst_n),
        .vc1_valid         (vc1_valid),
        .vc1_flits         (vc1_flits),
        .vc1_coll_pop      (vc1_coll_pop),
        .cgt_lk_grp        (cgt_lk_grp),
        .cgt_expected_mask (cgt_expected_mask),
        .cgt_bcast_mask    (cgt_bcast_mask),
        .cgt_result_type   (cgt_result_type),
        .cgt_active        (cgt_active),
        .coll_out_valid    (coll_out_valid),
        .coll_out_flit     (coll_out_flit),
        .coll_out_pop      (coll_out_pop),
        .stat_coll_done_cnt(stat_coll_done_cnt),
        .stat_oat_stall_cnt(stat_oat_stall_cnt),
        .stat_oat_peak_occ (stat_oat_peak_occ)
    );

    // 6x5 Non-Blocking Credit-Based Switch Crossbar
    switch_crossbar #(
        .NUM_PORTS   (NUM_PORTS),
        .FLIT_W      (FLIT_W),
        .INIT_CREDITS(INIT_CREDITS)
    ) u_crossbar (
        .clk             (clk),
        .rst_n           (rst_n),
        .fault_mask      (fault_mask),
        .vc0_valid       (vc0_valid),
        .vc0_flits       (vc0_flits),
        .vc0_pop         (vc0_pop),
        .vc1_valid       (vc1_valid),
        .vc1_flits       (vc1_flits),
        .vc1_mc_pop      (vc1_mc_pop),
        .coll_valid      (coll_out_valid),
        .coll_flit       (coll_out_flit),
        .coll_pop        (coll_out_pop),
        .ds_credit_ret   (out_credit_ret),
        .out_valid       (out_valid),
        .out_flits       (out_flits),
        .stat_unicast_cnt(stat_unicast_cnt)
    );
endmodule
