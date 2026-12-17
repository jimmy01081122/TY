// ============================================================================
// Module: cgt_regs
// Description: RV32I-Programmable Collective Group Table (CGT), Fault Mask,
//              and Live Fabric Telemetry Register File (MMIO 0x4000_0000).
// ============================================================================
module cgt_regs #(
    parameter NUM_GROUPS = 8
) (
    input  wire        clk,
    input  wire        rst_n,

    // RV32I FMC MMIO bus
    input  wire        mmio_valid,
    input  wire        mmio_we,
    input  wire [7:0]  mmio_addr,  // byte offset inside 0x4000_0000 space
    input  wire [31:0] mmio_wdata,
    output reg  [31:0] mmio_rdata,

    // Lookup interface for ST-OAT (combinational read by coll_grp)
    input  wire [2:0]  lk_grp,
    output wire [4:0]  lk_expected_mask,
    output wire [4:0]  lk_bcast_mask,
    output wire [1:0]  lk_result_type,
    output wire        lk_active,

    // Global fault & control outputs
    output reg  [4:0]  fault_mask,
    output reg  [31:0] ctrl_reg,

    // Telemetry inputs from switch datapath
    input  wire [31:0] stat_unicast_cnt,
    input  wire [31:0] stat_coll_done_cnt,
    input  wire [31:0] stat_oat_stall_cnt,
    input  wire [31:0] stat_oat_peak_occ
);
    // CGT entry format (16 bits per group):
    // [4:0]   expected_mask
    // [9:5]   bcast_mask
    // [11:10] result_type (2'b10 = Multicast Broadcast, 2'b01 = Upstream Reduce)
    // [12]    active_en
    reg [12:0] cgt [0:NUM_GROUPS-1];

    wire [12:0] lk_entry = cgt[lk_grp];
    // Automatically mask out faulty ports from broadcast/expected masks
    assign lk_expected_mask = lk_entry[4:0]  & ~fault_mask;
    assign lk_bcast_mask    = lk_entry[9:5]  & ~fault_mask;
    assign lk_result_type   = lk_entry[11:10];
    assign lk_active        = lk_entry[12];

    integer g;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fault_mask <= 5'b00000;
            ctrl_reg   <= 32'h0000_0001; // enable switch
            // Default multi-tenant Collective Group presets (reprogrammable by RV32I!)
            // Group 0: 4-GPU AllReduce on Ports 0..3 -> Broadcast to Ports 0..3
            cgt[0] <= {1'b1, 2'b10, 5'b01111, 5'b01111};
            // Group 1: 2-GPU TP=2 AllReduce on Ports 0..1 -> Broadcast to Ports 0..1
            cgt[1] <= {1'b1, 2'b10, 5'b00011, 5'b00011};
            // Group 2: 2-GPU TP=2 AllReduce on Ports 2..3 -> Broadcast to Ports 2..3
            cgt[2] <= {1'b1, 2'b10, 5'b01100, 5'b01100};
            // Group 3: Hierarchical 4-GPU Reduce -> Upstream Cascade Port 4
            cgt[3] <= {1'b1, 2'b01, 5'b10000, 5'b01111};
            // Group 4: 5-Port Full AllReduce (Ports 0..4) -> Broadcast all
            cgt[4] <= {1'b1, 2'b10, 5'b11111, 5'b11111};
            // Group 5: 4-GPU ReduceScatter root=Port 0
            cgt[5] <= {1'b1, 2'b10, 5'b00001, 5'b01111};
            // Groups 6..7: Reserved for RV32I dynamic tenant allocation
            cgt[6] <= {1'b0, 2'b10, 5'b00000, 5'b00000};
            cgt[7] <= {1'b0, 2'b10, 5'b00000, 5'b00000};
        end else if (mmio_valid && mmio_we) begin
            if (mmio_addr[7:5] == 3'b000) begin
                // 0x00 .. 0x1C -> CGT[0..7]
                cgt[mmio_addr[4:2]] <= mmio_wdata[12:0];
            end else if (mmio_addr == 8'h20) begin
                fault_mask <= mmio_wdata[4:0];
            end else if (mmio_addr == 8'h24) begin
                ctrl_reg <= mmio_wdata;
            end
        end
    end

    always @(*) begin
        if (mmio_addr[7:5] == 3'b000) begin
            mmio_rdata = {19'd0, cgt[mmio_addr[4:2]]};
        end else begin
            case (mmio_addr)
                8'h20:   mmio_rdata = {27'd0, fault_mask};
                8'h24:   mmio_rdata = ctrl_reg;
                8'h40:   mmio_rdata = stat_unicast_cnt;
                8'h44:   mmio_rdata = stat_coll_done_cnt;
                8'h48:   mmio_rdata = stat_oat_stall_cnt;
                8'h4C:   mmio_rdata = stat_oat_peak_occ;
                default: mmio_rdata = 32'd0;
            endcase
        end
    end
endmodule
