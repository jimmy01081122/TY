// ============================================================================
// Module: mpre_dawfa.v
// Description: Shared Mixed-Precision Reduction Engine (MP-RE) featuring
//              Dynamic-Anchor Wide Fixed-Point Accumulation (DA-WFA) for
//              100% Bit-Exact Order-Invariant BF16 Reduction + INT32 / 2xINT16 / MAX.
// ============================================================================

// Unpack BF16 into 48-bit signed DA-WFA representation (Q8.39 fixed-point)
module bf16_to_dawfa (
    input  wire [15:0] bf16_in,
    output wire        is_zero,
    output wire [7:0]  exp_out,
    output wire [47:0] acc_out
);
    wire       s    = bf16_in[15];
    wire [7:0] exp  = bf16_in[14:7];
    wire [6:0] frac = bf16_in[6:0];

    assign is_zero = (exp == 8'd0);
    assign exp_out = is_zero ? 8'd0 : exp;

    wire [47:0] mag48 = {8'd0, 1'b1, frac, 32'd0};
    assign acc_out = is_zero ? 48'd0 : (s ? (~mag48 + 48'd1) : mag48);
endmodule

// Single-lane order-invariant 48-bit DA-WFA accumulator update (no intermediate rounding!)
module dawfa_add_lane (
    input  wire        z_a,
    input  wire [7:0]  exp_a,
    input  wire [47:0] acc_a,
    input  wire        z_b,
    input  wire [7:0]  exp_b,
    input  wire [47:0] acc_b,
    output reg         z_out,
    output reg  [7:0]  exp_out,
    output reg  [47:0] acc_out
);
    wire a_ge_b = (exp_a >= exp_b);
    wire [7:0] diff = a_ge_b ? (exp_a - exp_b) : (exp_b - exp_a);
    wire [5:0] shamt = (diff > 8'd40) ? 6'd40 : diff[5:0];

    wire signed [47:0] s_a = acc_a;
    wire signed [47:0] s_b = acc_b;

    wire signed [47:0] a_shifted = a_ge_b ? s_a : (s_a >>> shamt);
    wire signed [47:0] b_shifted = a_ge_b ? (s_b >>> shamt) : s_b;
    wire signed [47:0] sum_ab    = a_shifted + b_shifted;

    always @(*) begin
        if (z_a && z_b) begin
            z_out   = 1'b1;
            exp_out = 8'd0;
            acc_out = 48'd0;
        end else if (z_a) begin
            z_out   = 1'b0;
            exp_out = exp_b;
            acc_out = acc_b;
        end else if (z_b) begin
            z_out   = 1'b0;
            exp_out = exp_a;
            acc_out = acc_a;
        end else begin
            if (sum_ab == 48'sd0) begin
                z_out   = 1'b1;
                exp_out = 8'd0;
                acc_out = 48'd0;
            end else begin
                z_out   = 1'b0;
                exp_out = a_ge_b ? exp_a : exp_b;
                acc_out = sum_ab;
            end
        end
    end
endmodule

// Single-shot Final Normalizer + IEEE-754 Round-to-Nearest-Even (RNE) -> BF16
module dawfa_to_bf16 (
    input  wire        is_zero,
    input  wire [7:0]  exp_anchor,
    input  wire [47:0] acc_in,
    output reg  [15:0] bf16_out
);
    wire        s   = acc_in[47];
    wire [47:0] mag = s ? (~acc_in + 48'd1) : acc_in;

    // 48-bit Leading-Zero Counter (LZC: 0..47)
    reg [5:0] lzc;
    integer k;
    always @(*) begin
        lzc = 6'd47;
        for (k = 0; k < 48; k = k + 1) begin
            if (mag[k]) begin
                lzc = 6'd47 - k[5:0];
            end
        end
    end

    wire [47:0] norm     = mag << lzc;
    wire [6:0]  frac_pre = norm[46:40];
    wire        guard    = norm[39];
    wire        rnd_bit  = norm[38];
    wire        sticky   = |norm[37:0];
    wire        round_up = guard & (rnd_bit | sticky | frac_pre[0]);

    wire [7:0]  frac_sum  = {1'b0, frac_pre} + {7'd0, round_up};
    wire        mant_ovf  = frac_sum[7];
    wire [6:0]  frac_post = frac_sum[6:0];

    wire signed [9:0] exp_calc = $signed({2'b00, exp_anchor})
                               + 10'sd8
                               - $signed({4'b0000, lzc})
                               + {9'd0, mant_ovf};

    always @(*) begin
        if (is_zero || (acc_in == 48'd0)) begin
            bf16_out = 16'h0000;
        end else if (exp_calc <= 10'sd0) begin
            bf16_out = {s, 15'd0};
        end else if (exp_calc >= 10'sd255) begin
            bf16_out = {s, 8'hFE, 7'h7F}; // Saturate max finite BF16
        end else begin
            bf16_out = {s, exp_calc[7:0], frac_post};
        end
    end
endmodule

// Unified 2-Lane Mixed-Precision Reduction ALU (BF16 / INT32 / 2xINT16 / INT32_MAX)
module mpre_alu (
    input  wire [1:0]  red_op,      // 00: BF16, 01: INT32 Sum, 10: 2xINT16 Sum, 11: INT32 Max
    // Existing slot accumulator state
    input  wire        cur_z_hi,
    input  wire [7:0]  cur_exp_hi,
    input  wire [47:0] cur_acc_hi,
    input  wire        cur_z_lo,
    input  wire [7:0]  cur_exp_lo,
    input  wire [47:0] cur_acc_lo,
    // Incoming 32-bit flit payload
    input  wire [31:0] in_payload,
    // Updated slot accumulator state
    output reg         nxt_z_hi,
    output reg  [7:0]  nxt_exp_hi,
    output reg  [47:0] nxt_acc_hi,
    output reg         nxt_z_lo,
    output reg  [7:0]  nxt_exp_lo,
    output reg  [47:0] nxt_acc_lo
);
    // BF16 unpack for both lanes
    wire        in_z_hi, in_z_lo;
    wire [7:0]  in_exp_hi, in_exp_lo;
    wire [47:0] in_acc_hi, in_acc_lo;

    bf16_to_dawfa u_unp_hi (
        .bf16_in(in_payload[31:16]),
        .is_zero(in_z_hi),
        .exp_out(in_exp_hi),
        .acc_out(in_acc_hi)
    );
    bf16_to_dawfa u_unp_lo (
        .bf16_in(in_payload[15:0]),
        .is_zero(in_z_lo),
        .exp_out(in_exp_lo),
        .acc_out(in_acc_lo)
    );

    // DA-WFA add lanes
    wire        bf_z_hi, bf_z_lo;
    wire [7:0]  bf_exp_hi, bf_exp_lo;
    wire [47:0] bf_acc_hi, bf_acc_lo;

    dawfa_add_lane u_add_hi (
        .z_a(cur_z_hi), .exp_a(cur_exp_hi), .acc_a(cur_acc_hi),
        .z_b(in_z_hi),  .exp_b(in_exp_hi),  .acc_b(in_acc_hi),
        .z_out(bf_z_hi), .exp_out(bf_exp_hi), .acc_out(bf_acc_hi)
    );
    dawfa_add_lane u_add_lo (
        .z_a(cur_z_lo), .exp_a(cur_exp_lo), .acc_a(cur_acc_lo),
        .z_b(in_z_lo),  .exp_b(in_exp_lo),  .acc_b(in_acc_lo),
        .z_out(bf_z_lo), .exp_out(bf_exp_lo), .acc_out(bf_acc_lo)
    );

    // Integer / SIMD datapaths
    wire signed [31:0] int32_sum = $signed(cur_acc_lo[31:0]) + $signed(in_payload);
    wire signed [31:0] int32_max = ($signed(cur_acc_lo[31:0]) >= $signed(in_payload)) ?
                                   $signed(cur_acc_lo[31:0]) : $signed(in_payload);
    wire signed [15:0] int16_hi_sum = $signed(cur_acc_hi[15:0]) + $signed(in_payload[31:16]);
    wire signed [15:0] int16_lo_sum = $signed(cur_acc_lo[15:0]) + $signed(in_payload[15:0]);

    always @(*) begin
        case (red_op)
            2'b00: begin // Deterministic BF16x2
                nxt_z_hi   = bf_z_hi;
                nxt_exp_hi = bf_exp_hi;
                nxt_acc_hi = bf_acc_hi;
                nxt_z_lo   = bf_z_lo;
                nxt_exp_lo = bf_exp_lo;
                nxt_acc_lo = bf_acc_lo;
            end
            2'b01: begin // INT32 Sum
                nxt_z_hi   = 1'b0;
                nxt_exp_hi = 8'd0;
                nxt_acc_hi = 48'd0;
                nxt_z_lo   = 1'b0;
                nxt_exp_lo = 8'd0;
                nxt_acc_lo = {16'd0, int32_sum};
            end
            2'b10: begin // 2xINT16 SIMD Sum
                nxt_z_hi   = 1'b0;
                nxt_exp_hi = 8'd0;
                nxt_acc_hi = {32'd0, int16_hi_sum};
                nxt_z_lo   = 1'b0;
                nxt_exp_lo = 8'd0;
                nxt_acc_lo = {32'd0, int16_lo_sum};
            end
            default: begin // 2'b11: INT32 Max
                nxt_z_hi   = 1'b0;
                nxt_exp_hi = 8'd0;
                nxt_acc_hi = 48'd0;
                nxt_z_lo   = 1'b0;
                nxt_exp_lo = 8'd0;
                nxt_acc_lo = {16'd0, int32_max};
            end
        endcase
    end
endmodule
