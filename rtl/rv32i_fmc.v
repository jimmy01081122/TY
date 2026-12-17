// ============================================================================
// Module: rv32i_fmc
// Description: Compact Synthesizable Multi-Cycle RV32I Fabric Management Core
//              (FMC) for Split-Plane Collective Group Programming, Fault Bypass,
//              and Live Switch Telemetry Monitoring.
// ============================================================================
module rv32i_fmc #(
    parameter IMEM_DEPTH = 64,
    parameter DMEM_DEPTH = 32
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        core_en,

    // Host firmware loader port (loads IMEM while core_en == 0)
    input  wire        imem_wr_en,
    input  wire [5:0]  imem_wr_addr,
    input  wire [31:0] imem_wr_data,

    // MMIO Master Interface (0x4000_0000 -> cgt_regs)
    output reg         mmio_valid,
    output reg         mmio_we,
    output reg  [7:0]  mmio_addr,
    output reg  [31:0] mmio_wdata,
    input  wire [31:0] mmio_rdata,

    // Debug / status
    output wire [31:0] dbg_pc,
    output reg         halted
);
    // FSM states
    localparam S_IDLE   = 3'd0;
    localparam S_FETCH  = 3'd1;
    localparam S_DECODE = 3'd2;
    localparam S_EXEC   = 3'd3;
    localparam S_WB     = 3'd4;

    reg [2:0]  state;
    reg [31:0] pc;
    reg [31:0] instr;
    reg [31:0] regfile [0:31];
    reg [31:0] imem    [0:IMEM_DEPTH-1];
    reg [31:0] dmem    [0:DMEM_DEPTH-1];

    assign dbg_pc = pc;

    // Decoded fields
    wire [6:0] opcode = instr[6:0];
    wire [4:0] rd     = instr[11:7];
    wire [2:0] funct3 = instr[14:12];
    wire [4:0] rs1    = instr[19:15];
    wire [4:0] rs2    = instr[24:20];
    wire [6:0] funct7 = instr[31:25];

    // Immediates
    wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
    wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
    wire [31:0] imm_u = {instr[31:12], 12'd0};
    wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

    // Registered operands
    reg [31:0] op_a;
    reg [31:0] op_b;
    reg [31:0] alu_res;
    reg [31:0] mem_addr_r;
    reg        take_branch;

    // ALU combinational
    wire [31:0] alu_in2 = (opcode == 7'b0010011) ? imm_i : op_b;
    wire [4:0]  shamt   = alu_in2[4:0];
    wire        sub_or_sra = (opcode == 7'b0110011) ? funct7[5] :
                             ((funct3 == 3'b101) ? funct7[5] : 1'b0);

    reg [31:0] alu_comb;
    always @(*) begin
        case (funct3)
            3'b000: alu_comb = sub_or_sra ? (op_a - alu_in2) : (op_a + alu_in2);
            3'b001: alu_comb = op_a << shamt;
            3'b010: alu_comb = ($signed(op_a) < $signed(alu_in2)) ? 32'd1 : 32'd0;
            3'b011: alu_comb = (op_a < alu_in2) ? 32'd1 : 32'd0;
            3'b100: alu_comb = op_a ^ alu_in2;
            3'b101: alu_comb = sub_or_sra ? ($signed(op_a) >>> shamt) : (op_a >> shamt);
            3'b110: alu_comb = op_a | alu_in2;
            3'b111: alu_comb = op_a & alu_in2;
            default: alu_comb = 32'd0;
        endcase
    end

    reg br_cond;
    always @(*) begin
        case (funct3)
            3'b000: br_cond = (op_a == op_b);
            3'b001: br_cond = (op_a != op_b);
            3'b100: br_cond = ($signed(op_a) <  $signed(op_b));
            3'b101: br_cond = ($signed(op_a) >= $signed(op_b));
            3'b110: br_cond = (op_a <  op_b);
            3'b111: br_cond = (op_a >= op_b);
            default: br_cond = 1'b0;
        endcase
    end

    wire is_mmio_addr = (mem_addr_r[31:28] == 4'h4);

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            pc         <= 32'd0;
            instr      <= 32'h0000_0013; // NOP (addi x0, x0, 0)
            op_a       <= 32'd0;
            op_b       <= 32'd0;
            alu_res    <= 32'd0;
            mem_addr_r <= 32'd0;
            take_branch<= 1'b0;
            mmio_valid <= 1'b0;
            mmio_we    <= 1'b0;
            mmio_addr  <= 8'd0;
            mmio_wdata <= 32'd0;
            halted     <= 1'b0;
            for (i = 0; i < 32; i = i + 1) regfile[i] <= 32'd0;
            for (i = 0; i < IMEM_DEPTH; i = i + 1) imem[i] <= 32'h0000_0013;
            for (i = 0; i < DMEM_DEPTH; i = i + 1) dmem[i] <= 32'd0;
        end else begin
            // Default deassert one-cycle MMIO pulses
            mmio_valid <= 1'b0;
            mmio_we    <= 1'b0;

            if (imem_wr_en) begin
                imem[imem_wr_addr] <= imem_wr_data;
            end

            if (!core_en) begin
                state  <= S_IDLE;
                pc     <= 32'd0;
                halted <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (!halted) state <= S_FETCH;
                    end

                    S_FETCH: begin
                        instr <= imem[pc[7:2]];
                        state <= S_DECODE;
                    end

                    S_DECODE: begin
                        op_a  <= (rs1 == 5'd0) ? 32'd0 : regfile[rs1];
                        op_b  <= (rs2 == 5'd0) ? 32'd0 : regfile[rs2];
                        state <= S_EXEC;
                    end

                    S_EXEC: begin
                        take_branch <= 1'b0;
                        case (opcode)
                            7'b0110111: alu_res <= imm_u;                     // LUI
                            7'b0010111: alu_res <= pc + imm_u;                // AUIPC
                            7'b1101111: begin                                 // JAL
                                alu_res     <= pc + 32'd4;
                                take_branch <= 1'b1;
                            end
                            7'b1100111: begin                                 // JALR
                                alu_res     <= pc + 32'd4;
                                take_branch <= 1'b1;
                            end
                            7'b1100011: begin                                 // BRANCH
                                take_branch <= br_cond;
                            end
                            7'b0000011: begin                                 // LW
                                mem_addr_r <= op_a + imm_i;
                                if ((op_a + imm_i) >= 32'h4000_0000) begin
                                    mmio_valid <= 1'b1;
                                    mmio_we    <= 1'b0;
                                    mmio_addr  <= (op_a + imm_i);
                                end
                            end
                            7'b0100011: begin                                 // SW
                                mem_addr_r <= op_a + imm_s;
                                if ((op_a + imm_s) >= 32'h4000_0000) begin
                                    mmio_valid <= 1'b1;
                                    mmio_we    <= 1'b1;
                                    mmio_addr  <= (op_a + imm_s);
                                    mmio_wdata <= op_b;
                                end else begin
                                    dmem[(op_a + imm_s) >> 2] <= op_b;
                                end
                            end
                            7'b0010011, 7'b0110011: begin                     // OP-IMM / OP
                                alu_res <= alu_comb;
                            end
                            7'b1110011: begin                                 // ECALL / EBREAK -> HALT
                                halted <= 1'b1;
                            end
                            default: begin end
                        endcase
                        state <= S_WB;
                    end

                    S_WB: begin
                        // Register writeback
                        if (rd != 5'd0) begin
                            case (opcode)
                                7'b0110111, 7'b0010111, 7'b1101111,
                                7'b1100111, 7'b0010011, 7'b0110011:
                                    regfile[rd] <= alu_res;
                                7'b0000011:
                                    regfile[rd] <= is_mmio_addr ? mmio_rdata : dmem[mem_addr_r[6:2]];
                                default: begin end
                            endcase
                        end

                        // Next PC
                        if (halted) begin
                            state <= S_IDLE;
                        end else begin
                            if (opcode == 7'b1101111) begin
                                pc <= pc + imm_j;
                            end else if (opcode == 7'b1100111) begin
                                pc <= (op_a + imm_i) & ~32'd1;
                            end else if (opcode == 7'b1100011 && take_branch) begin
                                pc <= pc + imm_b;
                            end else begin
                                pc <= pc + 32'd4;
                            end
                            state <= S_FETCH;
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
