// ============================================================================
// Module: input_port_vc
// Description: Dual-Virtual-Channel (VC0=Unicast/P2P, VC1=Collective/Multicast)
//              credit-based input port unit with HoL-blocking isolation.
// ============================================================================
module input_port_vc #(
    parameter FLIT_W = 64,
    parameter DEPTH  = 4,
    parameter ADDR_W = 2
) (
    input  wire              clk,
    input  wire              rst_n,

    // Link ingress
    input  wire              in_valid,
    input  wire [FLIT_W-1:0] in_flit,
    output reg  [1:0]        credit_ret, // [0]=VC0 credit pulse, [1]=VC1 credit pulse

    // VC0 output (Unicast/P2P -> Crossbar)
    output wire              vc0_valid,
    output wire [FLIT_W-1:0] vc0_flit,
    input  wire              vc0_pop,

    // VC1 output (Collective Reduce -> ST-OAT, or Multicast -> Crossbar)
    output wire              vc1_valid,
    output wire [FLIT_W-1:0] vc1_flit,
    input  wire              vc1_pop,

    // Status
    output wire              vc0_full,
    output wire              vc1_full
);
    wire flit_vc_id = in_flit[61];
    wire push_vc0   = in_valid && !flit_vc_id && !vc0_full;
    wire push_vc1   = in_valid &&  flit_vc_id && !vc1_full;

    wire vc0_empty, vc1_empty;
    wire [ADDR_W:0] vc0_cnt, vc1_cnt;

    vc_fifo #(
        .DATA_W(FLIT_W),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) u_vc0 (
        .clk  (clk),
        .rst_n(rst_n),
        .push (push_vc0),
        .din  (in_flit),
        .pop  (vc0_pop),
        .dout (vc0_flit),
        .full (vc0_full),
        .empty(vc0_empty),
        .count(vc0_cnt)
    );

    vc_fifo #(
        .DATA_W(FLIT_W),
        .DEPTH (DEPTH),
        .ADDR_W(ADDR_W)
    ) u_vc1 (
        .clk  (clk),
        .rst_n(rst_n),
        .push (push_vc1),
        .din  (in_flit),
        .pop  (vc1_pop),
        .dout (vc1_flit),
        .full (vc1_full),
        .empty(vc1_empty),
        .count(vc1_cnt)
    );

    assign vc0_valid = !vc0_empty;
    assign vc1_valid = !vc1_empty;

    // Registered 1-cycle credit return pulse on dequeue
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            credit_ret <= 2'b00;
        end else begin
            credit_ret[0] <= vc0_pop && !vc0_empty;
            credit_ret[1] <= vc1_pop && !vc1_empty;
        end
    end
endmodule
