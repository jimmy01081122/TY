# ADR-001: Research Topic Selection & Core Microarchitecture

- **Date:** 2026-12-17
- **Status:** Accepted
- **Context:** Designing a top-university graduate thesis / IEEE tier-2 conference (ASP-DAC / DATE / ICCD / NOCS / IEEE TVLSI) VLSI & Computer Architecture research paper with full Gate-Level + Placement + Routing implementation in open-source Dockerized EDA tools, strictly excluding CIM/PIM.

## Decision
We select **`CollSwitch-RV`**: *A RISC-V-Managed, Skew-Tolerant Deterministic In-Network Collective Switch for Multi-GPU Chiplet Fabrics*, combining:
1. **Multi-GPU Scale-Up Switch (NVSwitch / NVLink-SHARP-class collective offload)**
2. **Chiplet Die-to-Die (UCIe-class) Skew-Tolerant NoC with VC0/VC1 isolation & ST-OAT**
3. **Deterministic Mixed-Precision Shared Reduction Engine (DA-WFA 48-bit accumulator + Single-Shot LZC/RNE for BF16/INT32/INT16)**
4. **Embedded RV32I Fabric Management Core (FMC)** for zero-bubble dynamic multi-tenant collective partitioning and D2D fault bypass.

## Alternatives Considered & Rejected
- **Monolithic RISC-V Manycore without Collective Switch:** Well-trodden (OpenPiton/FlooNoC), weaker differentiation against NVSwitch scale-up problem.
- **CIM/PIM In-Switch SRAM Computing:** Explicitly excluded by project constraint #3.
- **Full 279-bit Kulisch Superaccumulator per Slot:** Prohibitive flip-flop area for multi-slot out-of-order switch tables; DA-WFA 48-bit achieves exact permutation invariance across 9.6 orders of magnitude ($\Delta E \le 32$) at ~6× lower register footprint.
- **Per-Port Dedicated FP32 Reduction Units:** Causes severe routing congestion and area overhead; we retain this variant as an explicit VLSI ablation baseline (`perport_fp32_switch_top`) to prove the PPA benefit of our shared DA-WFA engine.

## Consequences
- Every architectural claim is directly verifiable via (a) cycle-accurate RTL + Gate-Level verification, (b) Python FP32 golden permutation-invariance proofs, (c) multi-chiplet 8-GPU/16-GPU system simulations, and (d) full ASAP7 7nm OpenROAD Synthesis + Placement + CTS + Routing PPA extraction.
