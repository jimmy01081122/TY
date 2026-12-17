# CollSwitch-RV: A RISC-V-Managed, Skew-Tolerant Deterministic In-Network Collective Switch for Multi-GPU Chiplet Fabrics

> Open-source VLSI & Computer Architecture Research Project targeting IEEE Tier-2 Conference / Top-University Graduate Thesis standards (ASP-DAC / DATE / ICCD / NOCS / IEEE TVLSI).

## Research Overview
**CollSwitch-RV** is a pure-digital, open-source VLSI switch microarchitecture (zero CIM/PIM) that unifies four key scale-up architecture domains:
1. **Multi-GPU Scale-Up Switch (NVSwitch / NVLink-SHARP-like In-Network Reduction)**
2. **Chiplet Die-to-Die (D2D) Skew-Tolerant NoC Architecture**
3. **Deterministic Mixed-Precision Arithmetic (Dynamic-Anchor Wide Fixed-Point Accumulator for BF16/INT32/INT16)**
4. **Embedded RISC-V (RV32I) Split-Plane Fabric Management Core**

All EDA, RTL simulation, cycle-accurate network simulation, plotting, and IEEE LaTeX compilation tools are **100% open-source and strictly containerized via Docker**.

## Repository Structure
- `docker/` — Reproducible Dockerfiles (`sim`, `tex`) and OpenROAD-flow-scripts (`openroad/orfs`) runners.
- `docs/` — Research thought process log (`research_log.md`), Architectural Decision Records (`adr/`), Mind Maps (`mindmap.md`, `mindmap.dot`), and Microarchitecture Specification (`architecture_spec.md`).
- `rtl/` — Synthesizable Verilog/SystemVerilog RTL for `CollSwitch-RV`, `Baseline-VC-Switch`, and `PerPort-FP-Switch` ablation baselines.
- `tb/` — Self-checking RTL & Gate-Level testbenches + Python FP32 golden numerical verifier.
- `sim/` — Cycle-accurate 8-GPU & 16-GPU multi-chiplet scale-up fabric simulator (LLM AllReduce / ReduceScatter / Broadcast + mixed P2P traffic + UCIe D2D skew models).
- `pnr/` — OpenROAD-flow-scripts (ASAP7 7nm PDK) RTL-to-GDSII physical implementation configs, post-route STA/Area/Power/Wirelength reports, and KLayout layout visualizations.
- `scripts/` — Data aggregation, statistical plotting, block diagram, and mind map rendering scripts.
- `paper/en/` — IEEE double-column English paper (`main.tex`, `references.bib`, compiled PDF).
- `paper/zh/` — IEEE double-column Traditional Chinese paper (`main.tex`, `references.bib`, compiled PDF).
