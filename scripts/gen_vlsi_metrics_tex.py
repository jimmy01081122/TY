#!/usr/bin/env python3
"""
Parse OpenROAD ASAP7 7nm post-route reports for Baseline-VC, CollSwitch-RV,
and PerPort-FP32, and write exact, consistent LaTeX macros into
/workspace/paper/vlsi_metrics.tex shared by both EN and ZH IEEE papers!
"""
import os
import sys
import re
from scripts.gen_diagrams_and_plots import parse_orfs_ppa, make_fig6_and_fig7_vlsi

def fmt_int(n):
    return f"{int(round(n)):,}".replace(",", "{,}")

def main():
    designs = ['baseline_vc_switch_top', 'collswitch_rv_top', 'perport_fp32_switch_top']
    ppas = {}
    for d in designs:
        p = parse_orfs_ppa(d)
        if p is None:
            print(f"ERROR: Missing post-route report for {d}", file=sys.stderr)
            sys.exit(1)
        ppas[d] = p
        print(f"[{d:25s}] cells={p['total_cells']:6d} stdArea={p['stdcell_area']:8.1f} um2 "
              f"die={p['die_w']:.1f}x{p['die_h']:.1f} um util={p['util_pct']:.1f}% "
              f"Fmax={p['fmax_ghz']:.3f} GHz Pwr={p['pwr_tot_mw']:.2f} mW WL={p['wirelength_um']/1000.0:.1f} mm")

    b = ppas['baseline_vc_switch_top']
    c = ppas['collswitch_rv_top']
    f = ppas['perport_fp32_switch_top']

    # Effective energy per byte at Fmax (5 bidirectional 64-bit ports = 40 B/cycle peak,
    # or 5 x 4 B payload = 20 B/cycle payload): compute using payload bandwidth 20 B/cycle * Fmax!
    # Energy (pJ/B) = Power (mW = pJ/ns) / (BW_GBps = 20 * Fmax_GHz)
    cs_bw_gbps = 20.0 * c['fmax_ghz']
    cs_epb = c['pwr_tot_mw'] / cs_bw_gbps

    fmax_ratio_vs_fp = c['fmax_ghz'] / max(0.01, f['fmax_ghz'])
    area_ratio_vs_fp = c['stdcell_area'] / max(1.0, f['stdcell_area'])
    pwr_ratio_vs_fp  = c['pwr_tot_mw'] / max(0.01, f['pwr_tot_mw'])

    tex = f"""% Auto-generated from real OpenROAD ASAP7 7nm post-route reports
\\newcommand{{\\baseCells}}{{{fmt_int(b['total_cells'])}}}
\\newcommand{{\\baseStdArea}}{{{fmt_int(b['stdcell_area'])}}}
\\newcommand{{\\baseDieArea}}{{{fmt_int(b['die_area'])}}}
\\newcommand{{\\baseDieDim}}{{{b['die_w']:.1f} \\times {b['die_h']:.1f}}}
\\newcommand{{\\baseUtil}}{{{b['util_pct']:.1f}}}
\\newcommand{{\\baseFmax}}{{{b['fmax_ghz']:.2f}}}
\\newcommand{{\\basePower}}{{{b['pwr_tot_mw']:.1f}}}
\\newcommand{{\\baseWL}}{{{b['wirelength_um']/1000.0:.1f}}}

\\newcommand{{\\csCells}}{{{fmt_int(c['total_cells'])}}}
\\newcommand{{\\csStdArea}}{{{fmt_int(c['stdcell_area'])}}}
\\newcommand{{\\csDieArea}}{{{fmt_int(c['die_area'])}}}
\\newcommand{{\\csDieDim}}{{{c['die_w']:.1f} \\times {c['die_h']:.1f}}}
\\newcommand{{\\csUtil}}{{{c['util_pct']:.1f}}}
\\newcommand{{\\csFmax}}{{{c['fmax_ghz']:.2f}}}
\\newcommand{{\\csPower}}{{{c['pwr_tot_mw']:.1f}}}
\\newcommand{{\\csWL}}{{{c['wirelength_um']/1000.0:.1f}}}
\\newcommand{{\\csEnergyPerByte}}{{{cs_epb:.2f}}}
\\newcommand{{\\csAreaRatioVsFP}}{{{area_ratio_vs_fp:.2f}}}
\\newcommand{{\\csFmaxRatioVsFP}}{{{fmax_ratio_vs_fp:.2f}}}
\\newcommand{{\\csPowerRatioVsFP}}{{{pwr_ratio_vs_fp:.2f}}}

\\newcommand{{\\fpCells}}{{{fmt_int(f['total_cells'])}}}
\\newcommand{{\\fpStdArea}}{{{fmt_int(f['stdcell_area'])}}}
\\newcommand{{\\fpDieArea}}{{{fmt_int(f['die_area'])}}}
\\newcommand{{\\fpDieDim}}{{{f['die_w']:.1f} \\times {f['die_h']:.1f}}}
\\newcommand{{\\fpUtil}}{{{f['util_pct']:.1f}}}
\\newcommand{{\\fpFmax}}{{{f['fmax_ghz']:.2f}}}
\\newcommand{{\\fpPower}}{{{f['pwr_tot_mw']:.1f}}}
\\newcommand{{\\fpWL}}{{{f['wirelength_um']/1000.0:.1f}}}
"""
    with open('/workspace/paper/vlsi_metrics.tex', 'w') as fp:
        fp.write(tex)
    print("Updated /workspace/paper/vlsi_metrics.tex!")

    # Also regenerate Fig 6 & Fig 7 from real post-route databases!
    make_fig6_and_fig7_vlsi()

if __name__ == "__main__":
    sys.path.insert(0, '/workspace')
    main()
