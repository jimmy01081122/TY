# Research Mind Map — CollSwitch-RV

```mermaid
mindmap
  root((CollSwitch-RV<br/>Multi-GPU Chiplet Switch))
    Problem & Motivation
      AI/LLM Scale-Up Wall
        Tensor Parallelism AllReduce
        Multi-Tenant Partitioning TP=2/4/8
      Chiplet D2D Challenges
        UCIe Inter-Die Latency & Skew
        HoL Blocking on Unicast P2P Traffic
      Numerical & VLSI Tension
        FP Non-Associativity under OoO Skew
        Per-Port FP32 Area/Power Explosion
        Exclude CIM/PIM: Pure Digital VLSI
    Proposed Microarchitecture
      Split Control Plane
        Embedded RV32I Core FMC
        MMIO Collective Group Table CGT
        Dynamic Fault Bypass & Credit Tuning
      Skew-Tolerant Data Plane
        5-Port 2-VC Credit Switch
        Strict VC0 Unicast / VC1 Collective Isolation
        8-Slot Associative ST-OAT Table
        1-Cycle VC Release on Partial Fold
      Deterministic Arithmetic MP-RE
        Shared 2-Lane Pipelined Engine
        DA-WFA 48-bit Wide Fixed-Point Acc
        Single-Shot Final LZC + RNE to BF16
        Multi-Mode: BF16 / INT32 / 2xINT16 / MAX
    Verification & Evaluation
      RTL & Gate-Level Verification
        Verilator + Icarus Verilog Self-Checking TB
        Python FP32 Golden Numerical Model
        N! Permutation Bit-Exactness Proof
        Post-Route Netlist Functional Check
      Cycle-Accurate Fabric Sim
        8-GPU & 16-GPU Chiplet Topologies
        LLM AllReduce / ReduceScatter / Broadcast
        Mixed P2P + Collective HoL Study
        D2D Skew Sweep 0 to 16 Cycles
      Physical Design OpenROAD
        ASAP7 7nm FinFET PDK in Docker
        Yosys Gate-Level Synthesis
        Floorplan + Placement + CTS + Routing
        Post-Route STA / Power / Wirelength / Layout
    Paper Deliverables
      IEEE Double-Column Format
        English Paper EN PDF
        Traditional Chinese Paper ZH PDF
      Visual Evidence
        Architecture Block Diagrams
        KLayout Physical Die Shots
        Statistical Charts & Pareto Curves
        Verified IEEE/ACM References
```
