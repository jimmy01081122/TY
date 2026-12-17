# CollSwitch-RV Microarchitecture Specification (v1.0)

## 1. Top-Level Interfaces & Parameters
- **Switch Radix:** $P = 5$ bidirectional ports:
  - Ports `0..3`: GPU / Chiplet Die-to-Die (D2D) Links (each with credit-based flow control, 2 Virtual Channels: VC0=Unicast/P2P, VC1=Collective/Multicast).
  - Port `4`: Cascade / Inter-Switch Fabric Trunk (for hierarchical 8-GPU / 16-GPU multi-chiplet switch networks) OR Local DMA/Host link.
- **Flit Width:** 64 bits (`[63:32]` Header, `[31:0]` Payload).
- **Virtual Channels:** $V = 2$ per port (`VC0`: Unicast/P2P, `VC1`: Collective/Multicast), depth $D = 4$ flits per VC FIFO.
- **ST-OAT Capacity:** $S = 8$ associative reduction slots (parameterizable `NUM_SLOTS`), supporting up to 8 concurrent out-of-order collective transactions across up to 8 multi-tenant Collective Groups (`NUM_GROUPS = 8`).
- **MP-RE Lanes:** 2 parallel BF16/INT16 lanes (or 1 unified INT32 lane) using a 48-bit Dynamic-Anchor Wide Fixed-Point Accumulator (DA-WFA).
- **Embedded RISC-V Core:** Compact synthesizable RV32I multi-cycle Fabric Management Core (`rv32i_fmc`) with 256×32b Instruction RAM, 64×32b Data Scratchpad, and MMIO fabric configuration bus (`cgt_wr`, `route_wr`, `perf_rd`).

## 2. 64-bit Self-Describing Micro-Flit Format
| Bits | Field | Width | Description |
|---|---|---|---|
| `[63:62]` | `pkt_type` | 2 | `00`: Unicast/P2P, `01`: Collective Reduce, `10`: Multicast/Broadcast, `11`: Mgmt/Ack |
| `[61]` | `vc_id` | 1 | `0`: VC0 (Unicast/P2P), `1`: VC1 (Collective/Multicast) |
| `[60:58]` | `dst_port` | 3 | Unicast target port (`0..4`) or Collective root port |
| `[57:55]` | `src_port` | 3 | Originating port ID (`0..4`) |
| `[54:52]` | `coll_grp` | 3 | Collective Group ID (`0..7`), indexes RV32I-programmed CGT |
| `[51:50]` | `red_op` | 2 | `00`: Deterministic BF16 Sum, `01`: INT32 Sum, `10`: 2×INT16 Sum, `11`: INT32 Max |
| `[49:44]` | `tag_id` | 6 | Tensor-chunk Transaction Tag (`0..63`) |
| `[43:39]` | `mcast_mask` | 5 | Explicit output port bitmask (OR-ed / overridden by CGT) |
| `[38:32]` | `parity_seq` | 7 | `[38]` Even parity over header; `[37:32]` Sequence counter |
| `[31:0]` | `payload` | 32 | `{bf16_hi[15:0], bf16_lo[15:0]}` or `int32[31:0]` or `{int16_hi, int16_lo}` |

## 3. Submodule Specifications

### 3.1 Input Port Unit (`input_port_vc.v`)
- 2 independent synchronous FIFOs (`VC0`, `VC1`), depth 4, 64-bit wide.
- Emits 1-cycle credit return pulse (`credit_ret[1:0]`) whenever a flit pops from VC0 or VC1.
- Separate request lines:
  - VC0 requests the **5×5 Unicast/Multicast Crossbar** directly.
  - VC1 Collective Reduce flits (`pkt_type == 2'b01`) request the **ST-OAT + MP-RE Collective Engine** (releasing the input VC in 1 cycle as soon as ST-OAT accepts the operand, completely decoupling VC0 unicast traffic!).
  - VC1 Multicast flits (`pkt_type == 2'b10`) request the Crossbar with multi-port bitmask arbitration.

### 3.2 Collective Group Table (`cgt_regs.v`) — RV32I Programmable
For each of 8 Collective Groups `g in 0..7`:
- `expected_mask[4:0]`: Bitmask of ports participating in the reduction (e.g., `5'b01111` for 4 GPUs).
- `bcast_mask[4:0]`: Output port bitmask for AllReduce result distribution (or single root port for ReduceScatter/hierarchical upstream).
- `result_type[1:0]`: Emit as `2'b10` (Multicast Broadcast to `bcast_mask`) or `2'b01` (Upstream Collective to parent switch on Port 4).
- `fault_mask[4:0]`: Global port fault mask programmed by RV32I FMC for link-failure bypass.
- `active_en`: Group valid enable.
- Updated atomically via RV32I MMIO writes (`0x4000_0000`–`0x4000_00FF`).

### 3.3 Skew-Tolerant Out-of-Order Aggregation Table (`st_oat.v`)
- 8 associative slots (`SLOT_0` .. `SLOT_7`), each storing:
  - `valid` (1b)
  - `coll_grp` (3b), `tag_id` (6b), `red_op` (2b)
  - `arrived_mask` (5b) — bitvector of ports already folded into this slot
  - `exp_anchor_hi` (8b), `exp_anchor_lo` (8b) — dynamic exponent anchors for 2 BF16 lanes
  - `acc_hi` (48b signed), `acc_lo` (48b signed) — DA-WFA accumulators (for INT32 mode, `acc_lo[31:0]` holds INT32 value!)
- **Hit / Allocate Logic:**
  - Round-robin port arbiter selects 1 ready VC1 Collective input flit per cycle.
  - Associative lookup matches `(valid && coll_grp == flit.coll_grp && tag_id == flit.tag_id)`.
  - **Miss:** Allocates first free slot, initializes `arrived_mask = (1 << src_port)`, initializes `acc` and `exp_anchor` directly from incoming operand (1-cycle accept!). If `arrived_mask == expected_mask`, immediately marks slot ready for emit.
  - **Hit:** Dispatches `(slot_state, incoming_payload, red_op)` into **MP-RE**, updates `arrived_mask |= (1 << src_port)`.
  - **Completion:** When `arrived_mask == expected_mask`, slot enters **Final-Emit** state, invokes **Single-Shot DA-WFA Normalizer/RNE** (for BF16), pushes completed output flit into the **Collective Output Injection Queue** targeting the crossbar with `bcast_mask`, and frees the slot!

### 3.4 Shared Pipelined Deterministic MP-RE (`mpre_dawfa.v`)
- **BF16 Format:** `sign[15]`, `exp[14:7]` (bias 127), `frac[6:0]` (8-bit significand `{1'b1, frac}` for normals, zero for `exp==0`).
- **DA-WFA Representation (48-bit signed fixed-point, Q8.39 / Q9.38):**
  - Let the anchor exponent be $E_a \in [0, 255]$.
  - A BF16 normal operand with sign $s$, exponent $E$, and 8-bit significand $M = \{1, f_6\dots f_0\}$ represents $(-1)^s \cdot M \cdot 2^{E - 7}$.
  - In our 48-bit signed fixed-point accumulator `acc[47:0]`, bit `39` represents $2^{E_a}$ (specifically, `M` placed at bits `[39:32]` represents $M \cdot 2^{-7} \cdot 2^{E_a} = 1.\text{frac} \times 2^{E_a}$, leaving **8 signed headroom/guard bits** `[47:40]` for up to 128 summed participants without overflow, and **32 fractional alignment bits** `[31:0]` below bit 32!).
  - **Update Rule (Order-Invariant!):**
    - On first operand (`init`): `exp_anchor = E_in`; `val_fixed = sign ? -({8'd0, M_in, 32'd0}) : ({8'd0, M_in, 32'd0})`.
    - On subsequent operand:
      - If `E_in == exp_anchor`: `acc_next = acc + val_fixed`, `exp_next = exp_anchor`.
      - If `E_in < exp_anchor`: `shift = exp_anchor - E_in`. Right-shift `val_fixed` arithmetically by `min(shift, 40)` and add to `acc`.
      - If `E_in > exp_anchor`: `shift = E_in - exp_anchor`. Right-shift `acc` arithmetically by `min(shift, 40)` and add `val_fixed`; `exp_next = E_in`.
    - **Theorem (Bit-Exact Order Invariance):** For any finite set of BF16 operands $\{x_1, \dots, x_k\}$ ($k \le 128$) whose exponent span satisfies $\max_i E_i - \min_i E_i \le 32$, NO nonzero bit is ever shifted past bit 0, and integer two's-complement addition is strictly associative and commutative; therefore the final `(exp_anchor, acc)` and hence the final rounded BF16 result are **100% bit-identical across all $k!$ arrival permutations**!
  - **Single-Shot Final Normalization + IEEE-754 RNE (`dawfa_to_bf16`):**
    - Executed ONLY once per completed reduction!
    - Takes `abs_acc = acc[47] ? -acc : acc`, computes 48-bit Leading-Zero Count (`lzc`), adjusts exponent `E_out = exp_anchor + (8 - lzc)`, extracts top 8 significand bits + guard/round/sticky bits for exact IEEE-754 Round-to-Nearest-Even (RNE), handles underflow/zero/overflow saturation cleanly!
- **Integer / SIMD Modes (reusing the same adder):**
  - `red_op == 2'b01`: 32-bit signed INT32 sum.
  - `red_op == 2'b10`: 2×16-bit signed INT16 SIMD sum.
  - `red_op == 2'b11`: 32-bit signed INT32 max.

### 3.5 Crossbar & Arbiters (`switch_crossbar.v`)
- 6-input (5 ports VC0/MC + 1 Collective Injection Queue) × 5-output non-blocking crossbar.
- Round-robin output arbiters with credit-availability gating (`downstream_credits[out_port][vc] > 0`).
- Multicast support: A collective result flit with `bcast_mask` forks simultaneously to all credit-available target ports (tracking remaining `pending_mask` across cycles if any output port is temporarily backpressured, guaranteeing lossless multicast without deadlock!).

### 3.6 Embedded RV32I Fabric Management Core (`rv32i_fmc.v`)
- Compact, 100% synthesizable multi-cycle RV32I processor supporting the complete RV32I base integer instruction set (`LUI, AUIPC, JAL, JALR, BEQ/BNE/BLT/BGE/BLTU/BGEU, LW/SW, ADDI/SLTI/XORI/ORI/ANDI/SLLI/SRLI/SRAI, ADD/SUB/SLL/SLT/SLTU/XOR/SRL/SRA/OR/AND`).
- 32×32-bit register file (`x0` hardwired to 0), 64×32-bit instruction ROM/RAM (loadable via host config port), 32×32-bit data scratchpad RAM.
- Memory-Mapped I/O (`0x4000_0000` space):
  - `0x4000_0000 + 4*g`: CGT entry `g` (`{active_en, result_type, bcast_mask, expected_mask}`)
  - `0x4000_0020`: Global `fault_mask` & `ctrl_reg`
  - `0x4000_0040`: Telemetry counters (`unicast_flits_cnt`, `coll_ops_completed_cnt`, `oat_occupancy_max`, `stall_cycles_cnt`)
  - Enables autonomous firmware routines for dynamic multi-tenant group re-partitioning, health monitoring, and link-fault isolation!
