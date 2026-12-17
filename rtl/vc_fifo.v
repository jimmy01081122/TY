// ============================================================================
// Module: vc_fifo
// Description: Parameterized synchronous circular FIFO for switch VC buffers
// ============================================================================
module vc_fifo #(
    parameter DATA_W = 64,
    parameter DEPTH  = 4,
    parameter ADDR_W = 2
) (
    input  wire              clk,
    input  wire              rst_n,
    input  wire              push,
    input  wire [DATA_W-1:0] din,
    input  wire              pop,
    output wire [DATA_W-1:0] dout,
    output wire              full,
    output wire              empty,
    output wire [ADDR_W:0]   count
);
    reg [DATA_W-1:0] mem [0:DEPTH-1];
    reg [ADDR_W-1:0] wr_ptr;
    reg [ADDR_W-1:0] rd_ptr;
    reg [ADDR_W:0]   cnt;

    wire do_push = push && !full;
    wire do_pop  = pop  && !empty;

    assign dout  = mem[rd_ptr];
    assign full  = (cnt == DEPTH[ADDR_W:0]);
    assign empty = (cnt == 0);
    assign count = cnt;

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_ptr <= {ADDR_W{1'b0}};
            rd_ptr <= {ADDR_W{1'b0}};
            cnt    <= {(ADDR_W+1){1'b0}};
            for (i = 0; i < DEPTH; i = i + 1) begin
                mem[i] <= {DATA_W{1'b0}};
            end
        end else begin
            if (do_push) begin
                mem[wr_ptr] <= din;
                wr_ptr      <= wr_ptr + {{(ADDR_W-1){1'b0}}, 1'b1};
            end
            if (do_pop) begin
                rd_ptr <= rd_ptr + {{(ADDR_W-1){1'b0}}, 1'b1};
            end
            case ({do_push, do_pop})
                2'b10:   cnt <= cnt + {{ADDR_W{1'b0}}, 1'b1};
                2'b01:   cnt <= cnt - {{ADDR_W{1'b0}}, 1'b1};
                default: cnt <= cnt;
            endcase
        end
    end
endmodule
