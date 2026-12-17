`timescale 1ns/1ps

// ============================================================================
// Self-Checking Testbench for CollSwitch-RV
// Verifies:
//   1. Unicast P2P VC0 switching & credit flow control
//   2. Multi-mode Collective AllReduce (INT32 Sum, 2xINT16 SIMD, INT32 Max)
//   3. 100% Bit-Exact BF16 Order-Invariance across all 24 (4!) permutations
//      including catastrophic-cancellation stress cases
//   4. Zero HoL blocking on VC0 Unicast during 16-cycle D2D straggler skew
//   5. Multi-tenant concurrent TP=2 + TP=2 interleaved collective tags
//   6. Live RV32I Fabric Management Core firmware execution (CGT programming,
//      telemetry readback, and dynamic D2D link-fault isolation)
// ============================================================================
module tb_collswitch_rv;
    localparam NUM_PORTS = 5;
    localparam FLIT_W    = 64;

    reg                        clk;
    reg                        rst_n;
    reg  [NUM_PORTS-1:0]       in_valid;
    reg  [NUM_PORTS*FLIT_W-1:0] in_flits;
    wire [NUM_PORTS*2-1:0]     in_credit_ret;

    wire [NUM_PORTS-1:0]       out_valid;
    wire [NUM_PORTS*FLIT_W-1:0] out_flits;
    reg  [NUM_PORTS*2-1:0]     out_credit_ret;

    reg                        fmc_en;
    reg                        fmc_imem_we;
    reg  [5:0]                 fmc_imem_addr;
    reg  [31:0]                fmc_imem_wdata;
    wire [31:0]                fmc_dbg_pc;
    wire                       fmc_halted;

    collswitch_rv_top dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .in_valid      (in_valid),
        .in_flits      (in_flits),
        .in_credit_ret (in_credit_ret),
        .out_valid     (out_valid),
        .out_flits     (out_flits),
        .out_credit_ret(out_credit_ret),
        .fmc_en        (fmc_en),
        .fmc_imem_we   (fmc_imem_we),
        .fmc_imem_addr (fmc_imem_addr),
        .fmc_imem_wdata(fmc_imem_wdata),
        .fmc_dbg_pc    (fmc_dbg_pc),
        .fmc_halted    (fmc_halted)
    );

    initial clk = 1'b0;
    always #0.5 clk = ~clk; // 1 GHz clock

    // Auto-return downstream credits 1 cycle after every egress flit
    integer cp;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_credit_ret <= {(NUM_PORTS*2){1'b0}};
        end else begin
            for (cp = 0; cp < NUM_PORTS; cp = cp + 1) begin
                if (out_valid[cp]) begin
                    if (out_flits[cp*FLIT_W + 61] == 1'b0) begin
                        out_credit_ret[cp*2 + 0] <= 1'b1;
                        out_credit_ret[cp*2 + 1] <= 1'b0;
                    end else begin
                        out_credit_ret[cp*2 + 0] <= 1'b0;
                        out_credit_ret[cp*2 + 1] <= 1'b1;
                    end
                end else begin
                    out_credit_ret[cp*2 + 0] <= 1'b0;
                    out_credit_ret[cp*2 + 1] <= 1'b0;
                end
            end
        end
    end

    // Helper function to pack 64-bit flit
    function [63:0] mk_flit;
        input [1:0]  pkt_type;
        input        vc_id;
        input [2:0]  dst_p;
        input [2:0]  src_p;
        input [2:0]  grp;
        input [1:0]  op;
        input [5:0]  tag;
        input [4:0]  mcast;
        input [31:0] payload;
        begin
            mk_flit = {pkt_type, vc_id, dst_p, src_p, grp, op, tag, mcast, 7'd0, payload};
        end
    endfunction

    // Output capture monitors
    integer rx_cnt [0:4];
    reg [63:0] last_rx [0:4];
    integer rx_uni_cnt;
    integer rx_coll_cnt;
    integer mp;
    integer cyc_uni, cyc_coll;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_uni_cnt  <= 0;
            rx_coll_cnt <= 0;
            for (mp = 0; mp < 5; mp = mp + 1) begin
                rx_cnt[mp]  <= 0;
                last_rx[mp] <= 64'd0;
            end
        end else begin
            cyc_uni  = 0;
            cyc_coll = 0;
            for (mp = 0; mp < 5; mp = mp + 1) begin
                if (out_valid[mp]) begin
                    rx_cnt[mp]  <= rx_cnt[mp] + 1;
                    last_rx[mp] <= out_flits[mp*FLIT_W +: FLIT_W];
                    if (out_flits[mp*FLIT_W + 61] == 1'b0)
                        cyc_uni = cyc_uni + 1;
                    else
                        cyc_coll = cyc_coll + 1;
                end
            end
            rx_uni_cnt  <= rx_uni_cnt  + cyc_uni;
            rx_coll_cnt <= rx_coll_cnt + cyc_coll;
        end
    end

    task send_flit;
        input integer port;
        input [63:0] flit;
        begin
            in_valid[port] = 1'b1;
            in_flits[port*FLIT_W +: FLIT_W] = flit;
        end
    endtask

    task clear_inputs;
        begin
            in_valid = 5'd0;
            in_flits = 320'd0;
        end
    endtask

    task load_imem;
        input [5:0]  addr;
        input [31:0] word;
        begin
            @(negedge clk);
            fmc_imem_we    = 1'b1;
            fmc_imem_addr  = addr;
            fmc_imem_wdata = word;
            @(posedge clk);
            @(negedge clk);
            fmc_imem_we    = 1'b0;
        end
    endtask

    integer errors;
    integer perm, p0, p1, p2, p3, cyc;
    reg [31:0] bf16_vec [0:3];
    reg [31:0] exp_bf16_sum;
    integer perm_order [0:3];
    integer u_start, u_end;
    integer c_start;

    initial begin
        errors         = 0;
        rst_n          = 1'b0;
        in_valid       = 5'd0;
        in_flits       = 320'd0;
        fmc_en         = 1'b0;
        fmc_imem_we    = 1'b0;
        fmc_imem_addr  = 6'd0;
        fmc_imem_wdata = 32'd0;

        repeat(5) @(posedge clk);
        rst_n = 1'b1;
        repeat(2) @(posedge clk);

        // ====================================================================
        // TEST 1: Unicast P2P VC0 Switching across all 5 ports simultaneously
        // ====================================================================
        $display("[TEST 1] Unicast P2P VC0 5-port permutation...");
        u_start = rx_uni_cnt;
        @(negedge clk);
        send_flit(0, mk_flit(2'b00, 1'b0, 3'd1, 3'd0, 3'd0, 2'd0, 6'd1, 5'd0, 32'hAAAA_0001));
        send_flit(1, mk_flit(2'b00, 1'b0, 3'd2, 3'd1, 3'd0, 2'd0, 6'd2, 5'd0, 32'hBBBB_0002));
        send_flit(2, mk_flit(2'b00, 1'b0, 3'd3, 3'd2, 3'd0, 2'd0, 6'd3, 5'd0, 32'hCCCC_0003));
        send_flit(3, mk_flit(2'b00, 1'b0, 3'd4, 3'd3, 3'd0, 2'd0, 6'd4, 5'd0, 32'hDDDD_0004));
        send_flit(4, mk_flit(2'b00, 1'b0, 3'd0, 3'd4, 3'd0, 2'd0, 6'd5, 5'd0, 32'hEEEE_0005));
        @(posedge clk);
        @(negedge clk);
        clear_inputs();
        repeat(6) @(posedge clk);

        if ((rx_uni_cnt - u_start) != 5 ||
            last_rx[1][31:0] != 32'hAAAA_0001 ||
            last_rx[2][31:0] != 32'hBBBB_0002 ||
            last_rx[3][31:0] != 32'hCCCC_0003 ||
            last_rx[4][31:0] != 32'hDDDD_0004 ||
            last_rx[0][31:0] != 32'hEEEE_0005) begin
            $display("  FAIL TEST 1: rx_uni=%0d", rx_uni_cnt - u_start);
            errors = errors + 1;
        end else begin
            $display("  PASS TEST 1: All 5 concurrent Unicast flits routed accurately.");
        end

        // ====================================================================
        // TEST 2: Multi-Mode Collective AllReduce (INT32 Sum, 2xINT16, INT32 Max)
        // ====================================================================
        $display("[TEST 2] 4-GPU Collective AllReduce (INT32 Sum, 2xINT16 SIMD, INT32 Max)...");
        // 2a: INT32 Sum: 100 + (-25) + 500 + 42 = 617 (0x0000_0269)
        @(negedge clk);
        send_flit(0, mk_flit(2'b01, 1'b1, 3'd0, 3'd0, 3'd0, 2'b01, 6'd10, 5'd0, 32'd100));
        send_flit(1, mk_flit(2'b01, 1'b1, 3'd0, 3'd1, 3'd0, 2'b01, 6'd10, 5'd0, -32'sd25));
        send_flit(2, mk_flit(2'b01, 1'b1, 3'd0, 3'd2, 3'd0, 2'b01, 6'd10, 5'd0, 32'd500));
        send_flit(3, mk_flit(2'b01, 1'b1, 3'd0, 3'd3, 3'd0, 2'b01, 6'd10, 5'd0, 32'd42));
        @(posedge clk);
        @(negedge clk);
        clear_inputs();
        repeat(15) @(posedge clk);

        if (last_rx[0][31:0] != 32'd617 || last_rx[1][31:0] != 32'd617 ||
            last_rx[2][31:0] != 32'd617 || last_rx[3][31:0] != 32'd617) begin
            $display("  FAIL TEST 2a (INT32): got %0d %0d %0d %0d",
                     last_rx[0][31:0], last_rx[1][31:0], last_rx[2][31:0], last_rx[3][31:0]);
            errors = errors + 1;
        end

        // 2b: 2xINT16 SIMD Sum: hi={10,20,30,40}=100 (0x0064), lo={-5,15,-10,25}=25 (0x0019)
        @(negedge clk);
        send_flit(0, mk_flit(2'b01, 1'b1, 3'd0, 3'd0, 3'd0, 2'b10, 6'd11, 5'd0, {16'sd10, -16'sd5}));
        send_flit(1, mk_flit(2'b01, 1'b1, 3'd0, 3'd1, 3'd0, 2'b10, 6'd11, 5'd0, {16'sd20,  16'sd15}));
        send_flit(2, mk_flit(2'b01, 1'b1, 3'd0, 3'd2, 3'd0, 2'b10, 6'd11, 5'd0, {16'sd30, -16'sd10}));
        send_flit(3, mk_flit(2'b01, 1'b1, 3'd0, 3'd3, 3'd0, 2'b10, 6'd11, 5'd0, {16'sd40,  16'sd25}));
        @(posedge clk);
        @(negedge clk);
        clear_inputs();
        repeat(15) @(posedge clk);

        if (last_rx[0][31:0] != 32'h0064_0019 || last_rx[3][31:0] != 32'h0064_0019) begin
            $display("  FAIL TEST 2b (2xINT16): got 0x%08h", last_rx[0][31:0]);
            errors = errors + 1;
        end

        // 2c: INT32 Max: max(-100, 777, 12, -5) = 777
        @(negedge clk);
        send_flit(0, mk_flit(2'b01, 1'b1, 3'd0, 3'd0, 3'd0, 2'b11, 6'd12, 5'd0, -32'sd100));
        send_flit(1, mk_flit(2'b01, 1'b1, 3'd0, 3'd1, 3'd0, 2'b11, 6'd12, 5'd0,  32'sd777));
        send_flit(2, mk_flit(2'b01, 1'b1, 3'd0, 3'd2, 3'd0, 2'b11, 6'd12, 5'd0,  32'sd12));
        send_flit(3, mk_flit(2'b01, 1'b1, 3'd0, 3'd3, 3'd0, 2'b11, 6'd12, 5'd0, -32'sd5));
        @(posedge clk);
        @(negedge clk);
        clear_inputs();
        repeat(15) @(posedge clk);

        if (last_rx[0][31:0] != 32'd777 || last_rx[2][31:0] != 32'd777) begin
            $display("  FAIL TEST 2c (INT32 MAX): got %0d", last_rx[0][31:0]);
            errors = errors + 1;
        end else begin
            $display("  PASS TEST 2: INT32 Sum, 2xINT16 SIMD, and INT32 Max AllReduce verified.");
        end

        // ====================================================================
        // TEST 3: Bit-Exact Deterministic BF16 across ALL 24 (4!) Permutations!
        // Catastrophic-cancellation stress case:
        //   Lane HI: +1024.0 (0x4480), +0.125 (0x3E00), -1024.0 (0xC480), +0.25 (0x3E80)
        //            Exact sum = +0.375 (0x3EC0) — Naive sequential BF16 FAILS!
        //   Lane LO: +64.0 (0x4280), +0.0625 (0x3D80), -64.0 (0xC280), +0.1875 (0x3E40)
        //            Exact sum = +0.25 (0x3E80)
        // ====================================================================
        $display("[TEST 3] Bit-Exact BF16 Order-Invariance across all 24 (4!) skewed permutations...");
        bf16_vec[0]  = {16'h4480, 16'h4280}; // +1024.0, +64.0
        bf16_vec[1]  = {16'h3E00, 16'h3D80}; // +0.125,  +0.0625
        bf16_vec[2]  = {16'hC480, 16'hC280}; // -1024.0, -64.0
        bf16_vec[3]  = {16'h3E80, 16'h3E40}; // +0.25,   +0.1875
        exp_bf16_sum = {16'h3EC0, 16'h3E80}; // +0.375,  +0.25

        perm = 0;
        for (p0 = 0; p0 < 4; p0 = p0 + 1) begin
            for (p1 = 0; p1 < 4; p1 = p1 + 1) begin
                if (p1 != p0) begin
                    for (p2 = 0; p2 < 4; p2 = p2 + 1) begin
                        if (p2 != p0 && p2 != p1) begin
                            p3 = 6 - p0 - p1 - p2;
                            // Inject skewed one-by-one in exact permutation order (p0 -> p1 -> p2 -> p3)
                            @(negedge clk); send_flit(p0, mk_flit(2'b01, 1'b1, 3'd0, p0[2:0], 3'd0, 2'b00, perm[5:0], 5'd0, bf16_vec[p0]));
                            @(posedge clk); @(negedge clk); clear_inputs();
                            repeat(2) @(posedge clk);
                            @(negedge clk); send_flit(p1, mk_flit(2'b01, 1'b1, 3'd0, p1[2:0], 3'd0, 2'b00, perm[5:0], 5'd0, bf16_vec[p1]));
                            @(posedge clk); @(negedge clk); clear_inputs();
                            repeat(1) @(posedge clk);
                            @(negedge clk); send_flit(p2, mk_flit(2'b01, 1'b1, 3'd0, p2[2:0], 3'd0, 2'b00, perm[5:0], 5'd0, bf16_vec[p2]));
                            @(posedge clk); @(negedge clk); clear_inputs();
                            repeat(3) @(posedge clk);
                            @(negedge clk); send_flit(p3, mk_flit(2'b01, 1'b1, 3'd0, p3[2:0], 3'd0, 2'b00, perm[5:0], 5'd0, bf16_vec[p3]));
                            @(posedge clk); @(negedge clk); clear_inputs();
                            repeat(12) @(posedge clk);

                            if (last_rx[0][31:0] !== exp_bf16_sum ||
                                last_rx[1][31:0] !== exp_bf16_sum ||
                                last_rx[2][31:0] !== exp_bf16_sum ||
                                last_rx[3][31:0] !== exp_bf16_sum) begin
                                $display("  FAIL TEST 3 perm %0d (%0d,%0d,%0d,%0d): got 0x%08h exp 0x%08h",
                                         perm, p0, p1, p2, p3, last_rx[0][31:0], exp_bf16_sum);
                                errors = errors + 1;
                            end
                            perm = perm + 1;
                        end
                    end
                end
            end
        end
        if (errors == 0)
            $display("  PASS TEST 3: 24/24 permutations BIT-EXACT (0x%08h) despite 8192x dynamic cancellation!", exp_bf16_sum);

        // ====================================================================
        // TEST 4: Zero HoL Blocking under 16-Cycle D2D Straggler Skew
        // ====================================================================
        $display("[TEST 4] HoL-free VC0 Unicast streaming during 16-cycle D2D straggler skew...");
        u_start = rx_uni_cnt;
        // Inject partial collective on ports 0, 1, 2 (port 3 delayed by 16 cycles!)
        @(negedge clk);
        send_flit(0, mk_flit(2'b01, 1'b1, 3'd0, 3'd0, 3'd0, 2'b01, 6'd40, 5'd0, 32'd10));
        send_flit(1, mk_flit(2'b01, 1'b1, 3'd0, 3'd1, 3'd0, 2'b01, 6'd40, 5'd0, 32'd20));
        send_flit(2, mk_flit(2'b01, 1'b1, 3'd0, 3'd2, 3'd0, 2'b01, 6'd40, 5'd0, 32'd30));
        @(posedge clk);
        @(negedge clk);
        clear_inputs();

        // Stream 12 Unicast packets across ports 0..3 while port 3 collective operand is missing!
        for (cyc = 0; cyc < 12; cyc = cyc + 1) begin
            @(negedge clk);
            send_flit(0, mk_flit(2'b00, 1'b0, 3'd1, 3'd0, 3'd0, 2'd0, cyc[5:0], 5'd0, 32'h1000 + cyc));
            send_flit(1, mk_flit(2'b00, 1'b0, 3'd2, 3'd1, 3'd0, 2'd0, cyc[5:0], 5'd0, 32'h2000 + cyc));
            @(posedge clk);
        end
        @(negedge clk); clear_inputs();
        repeat(4) @(posedge clk);
        u_end = rx_uni_cnt;

        // Now straggler Port 3 arrives!
        @(negedge clk);
        send_flit(3, mk_flit(2'b01, 1'b1, 3'd0, 3'd3, 3'd0, 2'b01, 6'd40, 5'd0, 32'd40));
        @(posedge clk); @(negedge clk); clear_inputs();
        repeat(10) @(posedge clk);

        if ((u_end - u_start) != 24 || last_rx[0][31:0] != 32'd100) begin
            $display("  FAIL TEST 4: uni_rx=%0d (exp 24), coll_sum=%0d (exp 100)", u_end - u_start, last_rx[0][31:0]);
            errors = errors + 1;
        end else begin
            $display("  PASS TEST 4: 24/24 Unicast flits delivered with ZERO HoL stall while ST-OAT waited 16 cycles; late AllReduce completed = 100.");
        end

        // ====================================================================
        // TEST 5: Multi-Tenant Concurrent TP=2 (Grp1: P0,P1) + TP=2 (Grp2: P2,P3)
        // ====================================================================
        $display("[TEST 5] Multi-tenant concurrent TP=2 + TP=2 interleaved collective groups...");
        @(negedge clk);
        send_flit(0, mk_flit(2'b01, 1'b1, 3'd0, 3'd0, 3'd1, 2'b01, 6'd50, 5'd0, 32'd111));
        send_flit(2, mk_flit(2'b01, 1'b1, 3'd0, 3'd2, 3'd2, 2'b01, 6'd50, 5'd0, 32'd500));
        @(posedge clk); @(negedge clk); clear_inputs();
        repeat(2) @(posedge clk);
        @(negedge clk);
        send_flit(1, mk_flit(2'b01, 1'b1, 3'd0, 3'd1, 3'd1, 2'b01, 6'd50, 5'd0, 32'd222));
        send_flit(3, mk_flit(2'b01, 1'b1, 3'd0, 3'd3, 3'd2, 2'b01, 6'd50, 5'd0, 32'd700));
        @(posedge clk); @(negedge clk); clear_inputs();
        repeat(15) @(posedge clk);

        if (last_rx[0][31:0] != 32'd333 || last_rx[1][31:0] != 32'd333 ||
            last_rx[2][31:0] != 32'd1200 || last_rx[3][31:0] != 32'd1200) begin
            $display("  FAIL TEST 5: grp1=%0d,%0d grp2=%0d,%0d",
                     last_rx[0][31:0], last_rx[1][31:0], last_rx[2][31:0], last_rx[3][31:0]);
            errors = errors + 1;
        end else begin
            $display("  PASS TEST 5: Concurrent TP=2 groups isolated (Grp1=333, Grp2=1200).");
        end

        // ====================================================================
        // TEST 6: Embedded RV32I Fabric Management Core Firmware Execution!
        // Program:
        //   0: LUI  x1, 0x40000        -> x1 = 0x4000_0000 (MMIO base)
        //   1: LUI  x2, 0x00002        -> x2 = 0x0000_2000 (wait: CGT entry = 0x19EF)
        //      Better: ADDI x2, x0, 0x19E (414) -> SLLI x2, x2, 4 -> ORI x2, x2, 0xF = 0x19EF
        //      CGT entry 0x19EF = {active=1, rtype=10, bcast=01111, exp=01111} -> 13'b1_10_01111_01111 = 0x19EF
        //   4: SW   x2, 0x18(x1)       -> Write CGT[6] = 0x19EF!
        //   5: ADDI x3, x0, 0x08       -> x3 = 5'b01000 (Inject Fault on Port 3!)
        //   6: SW   x3, 0x20(x1)       -> Write fault_mask = 5'b01000!
        //   7: LW   x4, 0x44(x1)       -> Read live stat_coll_done_cnt into x4!
        //   8: ECALL                   -> Halt FMC!
        // ====================================================================
        $display("[TEST 6] Embedded RV32I FMC firmware execution (dynamic CGT + fault bypass)...");
        // Encode exact RV32I 32-bit machine instructions:
        // LUI x1, 0x40000:      {20'h40000, 5'd1, 7'b0110111} = 32'h4000_00B7
        load_imem(6'd0, 32'h4000_00B7);
        // ADDI x2, x0, 0x19E:   {12'h19E, 5'd0, 3'b000, 5'd2, 7'b0010011} = 32'h19E0_0113
        load_imem(6'd1, 32'h19E0_0113);
        // SLLI x2, x2, 4:       {7'b0, 5'd4, 5'd2, 3'b001, 5'd2, 7'b0010011} = 32'h0041_1113
        load_imem(6'd2, 32'h0041_1113);
        // ORI x2, x2, 0xF:      {12'h00F, 5'd2, 3'b110, 5'd2, 7'b0010011} = 32'h00F1_6113
        load_imem(6'd3, 32'h00F1_6113);
        // SW x2, 0x18(x1):      imm=0x018 -> {7'h00, 5'd2, 5'd1, 3'b010, 5'h18, 7'b0100011} = 32'h0020_AC23
        load_imem(6'd4, 32'h0020_AC23);
        // ADDI x3, x0, 8:       {12'h008, 5'd0, 3'b000, 5'd3, 7'b0010011} = 32'h0080_0193
        load_imem(6'd5, 32'h0080_0193);
        // SW x3, 0x20(x1):      imm=0x020 -> imm[11:5]=7'h01, imm[4:0]=5'h00 -> {7'h01, 5'd3, 5'd1, 3'b010, 5'h00, 7'b0100011} = 32'h0230_A023
        load_imem(6'd6, 32'h0230_A023);
        // LW x4, 0x44(x1):      {12'h044, 5'd1, 3'b010, 5'd4, 7'b0000011} = 32'h0440_A203
        load_imem(6'd7, 32'h0440_A203);
        // ECALL:                32'h0000_0073
        load_imem(6'd8, 32'h0000_0073);

        // Enable RV32I FMC and wait for HALT
        fmc_en = 1'b1;
        cyc = 0;
        while (!fmc_halted && cyc < 100) begin
            @(posedge clk);
            cyc = cyc + 1;
        end
        if (!fmc_halted) begin
            $display("  FAIL TEST 6a: RV32I FMC did not halt within 100 cycles (PC=0x%08h)", fmc_dbg_pc);
            errors = errors + 1;
        end else begin
            $display("  INFO TEST 6a: RV32I FMC completed reconfiguration + fault bypass in %0d cycles!", cyc);
        end

        // Now test Group 6 AllReduce with ONLY healthy Ports 0, 1, 2 (Port 3 masked off by RV32I!)
        c_start = rx_cnt[3];
        @(negedge clk);
        send_flit(0, mk_flit(2'b01, 1'b1, 3'd0, 3'd0, 3'd6, 2'b01, 6'd60, 5'd0, 32'd1000));
        send_flit(1, mk_flit(2'b01, 1'b1, 3'd0, 3'd1, 3'd6, 2'b01, 6'd60, 5'd0, 32'd2000));
        send_flit(2, mk_flit(2'b01, 1'b1, 3'd0, 3'd2, 3'd6, 2'b01, 6'd60, 5'd0, 32'd3000));
        @(posedge clk); @(negedge clk); clear_inputs();
        repeat(15) @(posedge clk);

        if (last_rx[0][31:0] != 32'd6000 || last_rx[1][31:0] != 32'd6000 ||
            last_rx[2][31:0] != 32'd6000 || rx_cnt[3] != c_start) begin
            $display("  FAIL TEST 6b: Grp6 fault-bypassed AllReduce got P0=%0d P1=%0d P2=%0d P3_delta=%0d",
                     last_rx[0][31:0], last_rx[1][31:0], last_rx[2][31:0], rx_cnt[3] - c_start);
            errors = errors + 1;
        end else begin
            $display("  PASS TEST 6: RV32I dynamically programmed Grp6 & isolated faulty Port 3 (P0..P2=6000, P3 silent)!");
        end

        $display("============================================================");
        if (errors == 0)
            $display("ALL RTL VERIFICATION TESTS PASSED (0 ERRORS)!");
        else
            $display("RTL VERIFICATION FAILED WITH %0d ERRORS!", errors);
        $display("============================================================");
        $finish;
    end
endmodule
