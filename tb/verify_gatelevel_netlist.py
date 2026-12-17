#!/usr/bin/env python3
"""
Analyze post-route Gate-Level Verilog netlists (6_final.v) and LEC logs
from OpenROAD ASAP7 7nm to summarize cell-type composition and formal
equivalence status across Baseline-VC, CollSwitch-RV, and PerPort-FP32.
"""
import os
import re
from collections import Counter

DESIGNS = ['baseline_vc_switch_top', 'collswitch_rv_top', 'perport_fp32_switch_top']

def analyze_design(d):
    net = f'/workspace/pnr/work/{d}/results/asap7/{d}/base/6_final.v'
    lec = f'/workspace/pnr/work/{d}/logs/asap7/{d}/base/6_final_lec.log'
    if not os.path.exists(net):
        print(f"[{d}] 6_final.v not ready yet.")
        return
    txt = open(net).read()
    # Match ASAP7 standard cell instantiations: e.g., DFFHQNx1_ASAP7_75t_R, NAND2x1_ASAP7_75t_R
    cells = re.findall(r'\b([A-Za-z][A-Za-z0-9_]+_ASAP7_75t_R)\s+', txt)
    cats = Counter()
    for c in cells:
        if c.startswith(('FILLER', 'TAPCELL', 'DECAP')):
            continue
        elif c.startswith(('DFF', 'SDFF', 'ICG', 'DLL')):
            cats['Sequential (DFF/ICG)'] += 1
        elif c.startswith(('INV', 'BUF', 'HB')):
            cats['Buffers/Inverters'] += 1
        elif c.startswith(('AO', 'OA', 'MAJ', 'FA', 'HA')):
            cats['Complex AOI/OAI/Add'] += 1
        else:
            cats['Basic Logic (NAND/NOR/XOR)'] += 1
    tot = sum(cats.values())
    lec_ok = "UNKNOWN"
    if os.path.exists(lec):
        ltxt = open(lec).read()
        if "passed lec test" in ltxt.lower() or "equivalence successfully proven" in ltxt.lower():
            lec_ok = "PASSED"
    print(f"=== {d} (Active Gate-Level Cells: {tot:,} | Final LEC: {lec_ok}) ===")
    for k, v in cats.most_common():
        print(f"  {k:28s}: {v:6,d} ({100.0*v/max(1,tot):5.1f}%)")

if __name__ == "__main__":
    for d in DESIGNS:
        analyze_design(d)
