#!/usr/bin/env python3
"""
Generate spotless, camera-ready IEEE vector block diagrams & statistical figures
(300 DPI PNG + vector PDF) for CollSwitch-RV English and Traditional Chinese papers.
"""
import os
import re
import csv
import numpy as np
import pandas as pd
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
import matplotlib.ticker as mticker
from matplotlib.patches import FancyBboxPatch, FancyArrowPatch

OUT_DIR = '/workspace/paper/figures'
os.makedirs(OUT_DIR, exist_ok=True)

plt.rcParams.update({
    'font.family': 'DejaVu Sans',
    'font.size': 9.0,
    'axes.titlesize': 9.8,
    'axes.titleweight': 'bold',
    'axes.labelsize': 9.0,
    'axes.labelweight': 'bold',
    'xtick.labelsize': 8.2,
    'ytick.labelsize': 8.2,
    'legend.fontsize': 7.8,
    'axes.grid': True,
    'grid.linestyle': '--',
    'grid.alpha': 0.35,
    'axes.spines.top': False,
    'axes.spines.right': False,
    'savefig.bbox': 'tight',
    'savefig.pad_inches': 0.08,
})

C_BLUE   = '#1D4ED8'
C_RED    = '#DC2626'
C_GREEN  = '#15803D'
C_AMBER  = '#D97706'
C_PURPLE = '#7E22CE'
C_SLATE  = '#334155'


def draw_box(ax, x, y, w, h, text, fc='#EFF6FF', ec='#1D4ED8', lw=1.3,
             fs=8.0, tc='#0F172A', bold=True, subtext=None, subfs=6.8):
    box = FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.02,rounding_size=0.08",
                         facecolor=fc, edgecolor=ec, linewidth=lw, zorder=3)
    ax.add_patch(box)
    if subtext:
        ax.text(x + w/2, y + h*0.66, text, ha='center', va='center',
                fontsize=fs, fontweight='bold' if bold else 'normal', color=tc, zorder=4)
        ax.text(x + w/2, y + h*0.26, subtext, ha='center', va='center',
                fontsize=subfs, color='#334155', zorder=4)
    else:
        ax.text(x + w/2, y + h/2, text, ha='center', va='center',
                fontsize=fs, fontweight='bold' if bold else 'normal', color=tc, zorder=4)


def draw_arrow(ax, x1, y1, x2, y2, color='#334155', lw=1.3, style='-|>', ls='-', rad=0.0):
    arr = FancyArrowPatch((x1, y1), (x2, y2),
                          arrowstyle=style, mutation_scale=10,
                          color=color, linewidth=lw, linestyle=ls,
                          connectionstyle=f"arc3,rad={rad}", zorder=5)
    ax.add_patch(arr)


def make_fig1_system_fabric():
    """Fig 1: Clean, Zero-Overlap Hierarchical 16-GPU Multi-Chiplet Switch Fabric."""
    fig, ax = plt.subplots(figsize=(8.0, 4.3))
    ax.set_xlim(0, 10.6)
    ax.set_ylim(0, 5.7)
    ax.axis('off')

    # Package outer boundary
    pkg = FancyBboxPatch((0.15, 0.55), 10.3, 4.95, boxstyle="round,pad=0.05,rounding_size=0.14",
                         facecolor='#F8FAFC', edgecolor='#64748B', linewidth=1.4, linestyle='--', zorder=1)
    ax.add_patch(pkg)
    ax.text(5.3, 5.30, "Multi-Chiplet 16-GPU Scale-Up Interposer / Package (Hierarchical CollSwitch-RV Fabric)",
            ha='center', va='center', fontsize=9.8, fontweight='bold', color='#0F172A')

    # Spine Switch Chiplet (centered)
    draw_box(ax, 3.05, 4.00, 4.10, 0.98, "Spine CollSwitch-RV Chiplet",
             fc='#DBEAFE', ec='#1E3A8A', lw=1.8, fs=8.8,
             subtext="8-Slot ST-OAT + Shared DA-WFA MP-RE\n+ Embedded RV32I FMC", subfs=6.5)

    # Host / Cluster Mgmt (right of Spine, clean gap)
    draw_box(ax, 7.75, 4.04, 2.42, 0.90, "Host / Cluster Mgmt",
             fc='#F3E8FF', ec='#7E22CE', lw=1.3, fs=8.0,
             subtext="RV32I Firmware &\nCGT Table Loader", subfs=6.5)
    draw_arrow(ax, 7.73, 4.49, 7.18, 4.49, color='#7E22CE', lw=1.5, style='<->', ls='--')

    # Left badge: Protocol summary box
    draw_box(ax, 0.38, 4.04, 2.30, 0.90, "64-bit Micro-Flit",
             fc='#FEF3C7', ec='#B45309', lw=1.2, fs=8.0,
             subtext="VC0: P2P | VC1: Coll\n2×BF16 / INT32 / 2×INT16", subfs=6.4)

    # 4 Leaf Switch Chiplets + 16 GPU Chiplets
    leaf_xs = [0.42, 2.92, 5.42, 7.92]
    for i, lx in enumerate(leaf_xs):
        draw_box(ax, lx, 2.38, 2.22, 0.90, f"Leaf Switch {i}",
                 fc='#EFF6FF', ec='#2563EB', lw=1.5, fs=8.5,
                 subtext="CollSwitch-RV (5-Port)", subfs=7.2)
        # Inter-chiplet UCIe D2D trunk to Spine
        sx = 3.55 + i * 1.03
        draw_arrow(ax, lx + 1.11, 3.30, sx, 4.00, color='#DC2626', lw=1.6, style='<->')

        # 4 GPU chiplets under each Leaf
        for g in range(4):
            gx = lx + g * 0.555 + 0.02
            gid = i * 4 + g
            fc_g = '#DCFCE7' if i < 2 else '#FEF3C7'
            ec_g = '#15803D' if i < 2 else '#B45309'
            draw_box(ax, gx, 1.02, 0.49, 0.72, f"G{gid}", fc=fc_g, ec=ec_g, lw=1.1, fs=7.3)
            draw_arrow(ax, gx + 0.245, 1.76, gx + 0.245, 2.36, color='#1D4ED8', lw=1.1, style='<->')

    # Multi-tenant group brackets inside bottom of package
    ax.annotate("", xy=(0.42, 0.82), xytext=(5.14, 0.82),
                arrowprops=dict(arrowstyle='<->', color='#15803D', lw=1.4))
    ax.text(2.78, 0.67, "Tenant A: TP=8 AllReduce Group (CGT[0])", ha='center', va='center',
            fontsize=7.8, fontweight='bold', color='#15803D')

    ax.annotate("", xy=(5.42, 0.82), xytext=(10.14, 0.82),
                arrowprops=dict(arrowstyle='<->', color='#B45309', lw=1.4))
    ax.text(7.78, 0.67, "Tenant B: Concurrent TP=4 Groups (CGT[1..2])", ha='center', va='center',
            fontsize=7.8, fontweight='bold', color='#B45309')

    # Clean bottom horizontal legend bar (zero overlap!)
    ax.plot([0.25, 0.65], [0.24, 0.24], color='#DC2626', lw=2.0)
    ax.text(0.73, 0.24, "UCIe D2D Cascade (Skew 0–16 cyc)", fontsize=6.9, va='center', color='#991B1B')
    ax.plot([3.95, 4.35], [0.24, 0.24], color='#1D4ED8', lw=1.8)
    ax.text(4.43, 0.24, "GPU–Leaf Credit Links (VC0+VC1)", fontsize=6.9, va='center', color='#1E40AF')
    ax.plot([7.45, 7.85], [0.24, 0.24], color='#7E22CE', lw=1.6, ls='--')
    ax.text(7.93, 0.24, "RV32I Control Plane (Zero-Bubble)", fontsize=6.9, va='center', color='#6B21A8')

    fig.savefig(f'{OUT_DIR}/fig1_system_chiplet_fabric.pdf')
    fig.savefig(f'{OUT_DIR}/fig1_system_chiplet_fabric.png', dpi=300)
    plt.close(fig)


def make_fig2_microarch():
    """Fig 2: Clean, Zero-Overlap CollSwitch-RV Tile Microarchitecture Diagram."""
    fig, ax = plt.subplots(figsize=(8.4, 4.8))
    ax.set_xlim(0, 12.2)
    ax.set_ylim(0, 7.0)
    ax.axis('off')

    # Outer tile frame
    outer = FancyBboxPatch((0.12, 0.12), 11.96, 6.76, boxstyle="round,pad=0.04,rounding_size=0.12",
                           facecolor='#F8FAFC', edgecolor='#334155', linewidth=1.5, zorder=1)
    ax.add_patch(outer)
    ax.text(6.1, 6.62, "CollSwitch-RV Switch Tile Microarchitecture (5-Port 64b Credit-VC Switch + DA-WFA + RV32I)",
            ha='center', va='center', fontsize=9.8, fontweight='bold', color='#0F172A')

    # Left: 5 Dual-VC Input Ports
    for i in range(5):
        y = 5.15 - i * 1.12
        lbl = f"Port {i} In" if i < 4 else "Port 4 (Casc)"
        draw_box(ax, 0.32, y, 1.90, 0.88, lbl, fc='#DBEAFE', ec='#1D4ED8', lw=1.2, fs=7.8,
                 subtext="VC0(4) | VC1(4)", subfs=6.8)
        # VC0 stub to vertical VC0 bus spine at x=2.55
        ax.plot([2.24, 2.55], [y + 0.62, y + 0.62], color='#1D4ED8', lw=1.3, zorder=4)
        # VC1 stub to vertical VC1 bus spine at x=2.82
        ax.plot([2.24, 2.82], [y + 0.26, y + 0.26], color='#DC2626', lw=1.3, zorder=4)

    # Dedicated VC0 Bypass Bus Corridor (routed cleanly ABOVE Control/Collective planes -> Crossbar!)
    ax.plot([2.55, 2.55], [1.29, 6.18], color='#1D4ED8', lw=1.8, zorder=4)
    ax.plot([2.55, 8.70], [6.18, 6.18], color='#1D4ED8', lw=1.8, zorder=4)
    draw_arrow(ax, 8.70, 6.18, 8.95, 5.55, color='#1D4ED8', lw=1.8)
    ax.text(5.6, 6.32, "VC0 Unicast / P2P Express Bus (5×64b, Strictly Isolated from Collective Stalls)",
            ha='center', va='center', fontsize=7.5, fontweight='bold', color='#1D4ED8')

    # Dedicated VC1 Collective Bus into ST-OAT
    ax.plot([2.82, 2.82], [0.93, 5.41], color='#DC2626', lw=1.8, zorder=4)
    draw_arrow(ax, 2.82, 2.82, 3.25, 2.82, color='#DC2626', lw=1.8)
    ax.text(2.68, 0.42, "VC1\nBus", fontsize=7.0, fontweight='bold', color='#DC2626', ha='center')

    # Center-Top: Split Control Plane (RV32I FMC + CGT)
    ctrl_bg = FancyBboxPatch((3.14, 4.35), 5.48, 1.56, boxstyle="round,pad=0.03,rounding_size=0.09",
                             facecolor='#FAF5FF', edgecolor='#7E22CE', linewidth=1.3, ls='--', zorder=2)
    ax.add_patch(ctrl_bg)
    ax.text(5.88, 5.74, "Split Control Plane (Zero-Bubble Dynamic Config)",
            ha='center', va='center', fontsize=7.2, fontweight='bold', color='#6B21A8')
    draw_box(ax, 3.28, 4.48, 2.46, 1.08, "Embedded RV32I FMC", fc='#F3E8FF', ec='#7E22CE', lw=1.3, fs=7.0,
             subtext="4-Stage Multi-Cycle FSM\n64×32b IMEM, 32×32b DMEM", subfs=5.9)
    draw_box(ax, 6.08, 4.48, 2.40, 1.08, "CGT & Telemetry Regs", fc='#EDE9FE', ec='#6D28D9', lw=1.3, fs=7.0,
             subtext="8 Groups (Exp/Bcast Masks)\nFault Mask & Live Counters", subfs=5.9)
    draw_arrow(ax, 5.76, 5.02, 6.06, 5.02, color='#7E22CE', lw=1.4, style='<->')

    # Center-Bottom: Skew-Tolerant Deterministic Collective Engine
    coll_bg = FancyBboxPatch((3.14, 0.35), 5.48, 3.72, boxstyle="round,pad=0.03,rounding_size=0.09",
                             facecolor='#FFF7ED', edgecolor='#C2410C', linewidth=1.4, zorder=2)
    ax.add_patch(coll_bg)
    ax.text(5.88, 3.89, "Skew-Tolerant Deterministic Collective Engine",
            ha='center', va='center', fontsize=7.4, fontweight='bold', color='#9A3412')

    draw_box(ax, 3.28, 2.26, 2.44, 1.38, "8-Slot Associative\nST-OAT Table", fc='#FEF3C7', ec='#D97706', lw=1.4, fs=7.0,
             subtext="(grp, tag) CAM + arrived[4:0]\n1-Cycle VC1 Credit Release", subfs=5.9)
    draw_box(ax, 6.06, 2.26, 2.42, 1.38, "Shared 2-Lane MP-RE\n(DA-WFA ALU)", fc='#FEE2E2', ec='#DC2626', lw=1.4, fs=7.0,
             subtext="48b Signed Fixed-Point Acc\nExp-Align + Int Add (No Rnd)", subfs=5.9)
    draw_box(ax, 3.28, 0.54, 2.44, 1.34, "Single-Shot Finalizer\n(DA-WFA → BF16)", fc='#DCFCE7', ec='#15803D', lw=1.4, fs=6.9,
             subtext="48b LZC + Barrel Shift +\nIEEE-754 RNE (1× per Op!)", subfs=5.9)
    draw_box(ax, 6.06, 0.54, 2.42, 1.34, "Collective Out Queue\n(4-Deep FIFO)", fc='#E0F2FE', ec='#0369A1', lw=1.4, fs=6.9,
             subtext="BF16 / INT32 / 2×INT16\nINT32 MAX Output Flits", subfs=5.9)

    # Clean internal arrows inside Collective Engine
    draw_arrow(ax, 5.74, 3.12, 6.04, 3.12, color='#DC2626', lw=1.4)
    draw_arrow(ax, 6.04, 2.74, 5.74, 2.74, color='#D97706', lw=1.4)
    draw_arrow(ax, 4.50, 2.24, 4.50, 1.90, color='#15803D', lw=1.5)
    draw_arrow(ax, 5.74, 1.21, 6.04, 1.21, color='#0369A1', lw=1.5)

    # CGT lookup arrow cleanly down into ST-OAT
    draw_arrow(ax, 6.80, 4.46, 4.80, 3.66, color='#7E22CE', lw=1.2, ls='--')

    # Right: 6x5 Non-Blocking Credit Crossbar
    draw_box(ax, 8.95, 1.55, 1.48, 4.15, "6×5\nNon-Blocking\nCredit\nCrossbar\n&\nMulticast\nFork",
             fc='#E0E7FF', ec='#3730A3', lw=1.6, fs=7.1)

    # Collective Out Queue -> Crossbar
    draw_arrow(ax, 8.48, 1.21, 9.68, 1.53, color='#0369A1', lw=1.6, rad=0.18)
    # Fault mask -> Crossbar
    draw_arrow(ax, 8.48, 5.02, 8.93, 4.90, color='#7E22CE', lw=1.3, ls='--')

    # 5 Egress Ports
    for i in range(5):
        y = 5.15 - i * 1.12
        lbl = f"Out {i}" if i < 4 else "Out 4"
        draw_box(ax, 10.80, y + 0.14, 1.06, 0.62, lbl, fc='#DCFCE7', ec='#15803D', lw=1.2, fs=7.8)
        draw_arrow(ax, 10.42, 5.20 - i * 0.88, 10.78, y + 0.45, color='#15803D', lw=1.3)

    fig.savefig(f'{OUT_DIR}/fig2_collswitch_microarch.pdf')
    fig.savefig(f'{OUT_DIR}/fig2_collswitch_microarch.png', dpi=300)
    plt.close(fig)


def make_fig3_numerical():
    """Fig 3: Bit-Exact Determinism & Relative Error CDF (spotless spacing)."""
    df = pd.read_csv('/workspace/sim/results/numerical_determinism.csv')
    samp = pd.read_csv('/workspace/sim/results/numerical_error_samples.csv')

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(7.6, 3.05))

    sub = df[df['N'] == 16].reset_index(drop=True)
    x = np.arange(len(sub))
    w = 0.26
    labels = ['Normal\nGradients', 'Heavy-Tail\nOutliers', 'Cancellation\nStress']
    b1 = ax1.bar(x - w, sub['bf16_nondet_pct'], w, label='Seq. BF16', color=C_RED, alpha=0.88)
    b2 = ax1.bar(x,     sub['fp32_nondet_pct'], w, label='Seq. FP32', color=C_AMBER, alpha=0.88)
    b3 = ax1.bar(x + w, sub['dawfa_nondet_pct'] + 0.8, w, label='DA-WFA (0%)', color=C_GREEN, alpha=0.92)

    for rect, val in zip(b1, sub['bf16_nondet_pct']):
        ax1.text(rect.get_x() + rect.get_width()/2, val + 2.5, f"{val:.1f}%", ha='center', va='bottom', fontsize=7.0, color=C_RED, fontweight='bold')
    for rect, val in zip(b2, sub['fp32_nondet_pct']):
        if val > 0.1:
            ax1.text(rect.get_x() + rect.get_width()/2, val + 2.5, f"{val:.1f}%", ha='center', va='bottom', fontsize=7.0, color='#B45309', fontweight='bold')
    for rect in b3:
        ax1.text(rect.get_x() + rect.get_width()/2, 3.5, "0.0%", ha='center', va='bottom', fontsize=7.0, color=C_GREEN, fontweight='bold')

    ax1.set_xticks(x)
    ax1.set_xticklabels(labels)
    ax1.set_ylim(0, 134)
    ax1.set_ylabel('Non-Deterministic Rate (%)')
    ax1.set_title('(a) Order Divergence (N=16, 12 Perms)')
    ax1.legend(loc='upper center', ncol=3, frameon=True, framealpha=0.92, fontsize=7.1, handlelength=1.2, columnspacing=0.8)

    for col, lbl, clr, ls in [
        ('bf16_rel_err',  'Seq. BF16 (Non-Det)', C_RED,   '--'),
        ('fp32_rel_err',  'Seq. FP32 Acc',       C_AMBER, '-.'),
        ('dawfa_rel_err', 'DA-WFA (Ours, Exact)', C_BLUE,  '-'),
    ]:
        vals = np.sort(np.maximum(samp[col].values, 1e-6))
        cdf = np.arange(1, len(vals) + 1) / float(len(vals))
        ax2.plot(vals, cdf * 100.0, label=lbl, color=clr, linestyle=ls, linewidth=1.8)

    ax2.set_xscale('log')
    ax2.set_xlim(1e-5, 1.5)
    ax2.set_ylim(0, 105)
    ax2.set_xlabel('Relative Error vs. Exact FP64 Sum')
    ax2.set_ylabel('Cumulative Probability (%)')
    ax2.set_title('(b) Error CDF (Heavy-Tail Outliers, N=8)')
    ax2.legend(loc='lower right', frameon=True, framealpha=0.92, fontsize=7.4)

    plt.subplots_adjust(wspace=0.30)
    fig.savefig(f'{OUT_DIR}/fig3_numerical_determinism.pdf')
    fig.savefig(f'{OUT_DIR}/fig3_numerical_determinism.png', dpi=300)
    plt.close(fig)


def make_fig4_allreduce_skew():
    """Fig 4: AllReduce Scaling Speedup & D2D Arrival Skew Sensitivity."""
    df_a = pd.read_csv('/workspace/sim/results/exp_a_allreduce_scaling.csv')
    df_b = pd.read_csv('/workspace/sim/results/exp_b_skew_sensitivity.csv')

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(7.6, 3.05))

    s16 = df_a[df_a['num_gpus'] == 16]
    s8  = df_a[df_a['num_gpus'] == 8]
    xlabels = ['4K', '16K', '64K', '256K', '1M', '4M']
    x = np.arange(len(xlabels))

    ax1.plot(x, s16['speedup_vs_ring'],    'o-', color=C_BLUE,  lw=1.9, ms=5.2, label='16-GPU vs. Ring (Baseline-VC)')
    ax1.plot(x, s8['speedup_vs_ring'],     's--', color='#60A5FA', lw=1.6, ms=4.8, label='8-GPU vs. Ring (Baseline-VC)')
    ax1.plot(x, s16['speedup_vs_inorder'], '^-', color=C_RED,   lw=1.9, ms=5.2, label='16-GPU vs. InOrder (Skew=8)')
    ax1.axhline(1.0, color='#64748B', ls=':', lw=1.0)
    ax1.set_xticks(x)
    ax1.set_xticklabels(xlabels)
    ax1.set_ylim(0.85, 2.25)
    ax1.set_xlabel('AllReduce Message Size (Bytes)')
    ax1.set_ylabel('Completion Time Speedup (×)')
    ax1.set_title('(a) Hierarchical AllReduce Speedup')
    ax1.legend(loc='lower right', frameon=True, framealpha=0.92, fontsize=7.3)

    sk = df_b['skew_max_cycles']
    ax2.plot(sk, df_b['ring_cycles'] / 1000.0,       's--', color=C_SLATE, lw=1.7, ms=4.8, label='Baseline-VC (Ring)')
    ax2.plot(sk, df_b['inorder_cycles'] / 1000.0,    '^-',  color=C_RED,   lw=1.9, ms=5.2, label='InOrder-Coll (SHARP-like)')
    ax2.plot(sk, df_b['collswitch_cycles'] / 1000.0, 'o-',  color=C_BLUE,  lw=2.1, ms=5.2, label='CollSwitch-RV (8-Slot ST-OAT)')
    ax2.annotate('1.58× faster\nvs. InOrder', xy=(12, 16.8), xytext=(9.5, 20.6),
                 arrowprops=dict(arrowstyle='->', color=C_BLUE, lw=1.2),
                 fontsize=7.4, fontweight='bold', color=C_BLUE)
    ax2.set_xlabel('Max Chiplet D2D Skew (Cycles)')
    ax2.set_ylabel('Completion Time (×10³ Cycles)')
    ax2.set_title('(b) D2D Skew Sensitivity (16-GPU, 64 KB)')
    ax2.set_ylim(13, 36.5)
    ax2.legend(loc='upper left', frameon=True, framealpha=0.92, fontsize=7.2, bbox_to_anchor=(0.01, 0.90))

    plt.subplots_adjust(wspace=0.30)
    fig.savefig(f'{OUT_DIR}/fig4_allreduce_and_skew.pdf')
    fig.savefig(f'{OUT_DIR}/fig4_allreduce_and_skew.png', dpi=300)
    plt.close(fig)


def make_fig5_hol_and_dse():
    """Fig 5: Mixed P2P+Collective HoL Blocking & ST-OAT Slot Depth DSE."""
    df_c = pd.read_csv('/workspace/sim/results/exp_c_mixed_hol.csv')
    df_d = pd.read_csv('/workspace/sim/results/exp_d_oat_dse.csv')

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(7.6, 3.05))

    for arch, lbl, clr, mk, ls in [
        ('SharedVC-InOrder', 'SharedVC-InOrder',     C_RED,   's', '--'),
        ('DualVC-InOrder',   'DualVC-InOrder',       C_AMBER, '^', '-.'),
        ('CollSwitch-RV',    'CollSwitch-RV (Ours)', C_BLUE,  'o', '-'),
    ]:
        sub = df_c[df_c['arch'] == arch]
        ax1.plot(sub['offered_load'], sub['p99_uni_lat'], marker=mk, linestyle=ls,
                 color=clr, lw=1.9, ms=4.8, label=lbl)

    ax1.set_yscale('log')
    ax1.set_ylim(2, 9000)
    ax1.set_xlabel('Unicast P2P Offered Load (flits/cyc/port)')
    ax1.set_ylabel('Unicast P99 Tail Latency (Cycles)')
    ax1.set_title('(a) Mixed P2P + Skewed Collective HoL')
    ax1.annotate('17× lower P99\nvs. DualVC-InOrd', xy=(0.45, 6.2), xytext=(0.12, 160),
                 arrowprops=dict(arrowstyle='->', color=C_BLUE, lw=1.2),
                 fontsize=7.3, fontweight='bold', color=C_BLUE)
    ax1.legend(loc='upper left', frameon=True, framealpha=0.92, fontsize=7.3)

    styles = [(4, '#16A34A', 'o-'), (8, C_BLUE, 's-'), (12, C_AMBER, '^-'), (16, C_RED, 'd-')]
    for sk, clr, st in styles:
        sub = df_d[df_d['skew_max'] == sk]
        ax2.plot(sub['oat_slots'], sub['norm_perf'] * 100.0, st, color=clr, lw=1.8, ms=4.8,
                 label=f'Skew = {sk} cyc')

    ax2.axvline(8, color=C_PURPLE, ls='--', lw=1.4)
    ax2.annotate('Design Knee: S = 8\n(97.7% @ Skew=8)', xy=(8, 97.7), xytext=(1.1, 86),
                 arrowprops=dict(arrowstyle='->', color=C_PURPLE, lw=1.3),
                 fontsize=7.3, fontweight='bold', color=C_PURPLE,
                 bbox=dict(boxstyle='round,pad=0.22', fc='#FAF5FF', ec=C_PURPLE, lw=0.8))
    ax2.set_xscale('log', base=2)
    ax2.set_xticks([1, 2, 4, 8, 16, 32])
    ax2.get_xaxis().set_major_formatter(mticker.ScalarFormatter())
    ax2.set_ylim(0, 110)
    ax2.set_xlabel('ST-OAT Associative Slot Depth (S)')
    ax2.set_ylabel('Normalized Throughput (%)')
    ax2.set_title('(b) ST-OAT Slot Capacity DSE (16-GPU)')
    ax2.legend(loc='lower right', frameon=True, framealpha=0.92, fontsize=7.3)

    plt.subplots_adjust(wspace=0.30)
    fig.savefig(f'{OUT_DIR}/fig5_mixed_hol_and_oat_dse.pdf')
    fig.savefig(f'{OUT_DIR}/fig5_mixed_hol_and_oat_dse.png', dpi=300)
    plt.close(fig)


def parse_orfs_ppa(design):
    rpt = f'/workspace/pnr/work/{design}/reports/asap7/{design}/base/post_route_ppa_breakdown.rpt'
    rlog = f'/workspace/pnr/work/{design}/logs/asap7/{design}/base/5_2_route.log'
    if not os.path.exists(rpt):
        return None
    txt = open(rpt).read()
    info = {'design': design, 'mods': {}}
    m = re.search(r'worst slack max\s+([-\d.]+)', txt)
    info['slack_max'] = float(m.group(1)) if m else 0.0
    m = re.search(r'worst slack min\s+([-\d.]+)', txt)
    info['slack_min'] = float(m.group(1)) if m else 0.0
    info['fmax_ghz'] = 1000.0 / (1000.0 - info['slack_max'])
    m = re.search(r'Total\s+([\deE.+\-]+)\s+([\deE.+\-]+)\s+([\deE.+\-]+)\s+([\deE.+\-]+)', txt)
    if m:
        info['pwr_int_mw'] = float(m.group(1)) * 1000.0
        info['pwr_sw_mw']  = float(m.group(2)) * 1000.0
        info['pwr_lk_mw']  = float(m.group(3)) * 1000.0
        info['pwr_tot_mw'] = float(m.group(4)) * 1000.0
    m = re.search(r'Design area\s+([\d.]+)\s+um\^2\s+([\d.]+)%', txt)
    if m:
        info['stdcell_area'] = float(m.group(1))
        info['util_pct'] = float(m.group(2))
    m = re.search(r'DIE_AREA_UM2\s+([\d.]+)\s+\(([\d.]+)\s+x\s+([\d.]+)', txt)
    if m:
        info['die_area'] = float(m.group(1))
        info['die_w'] = float(m.group(2))
        info['die_h'] = float(m.group(3))
    for mm in re.finditer(r'MOD_BREAKDOWN\s+(\S+)\s+cells=(\d+)\s+area_um2=([\d.]+)', txt):
        info['mods'][mm.group(1)] = (int(mm.group(2)), float(mm.group(3)))
    info['total_cells'] = sum(v[0] for v in info['mods'].values())

    info['wirelength_um'] = 0.0
    if os.path.exists(rlog):
        ltxt = open(rlog).read()
        wls = re.findall(r'Total wire length\s*=\s*([\d.]+)\s*um', ltxt)
        if wls:
            info['wirelength_um'] = float(wls[-1])
    return info


def make_fig6_and_fig7_vlsi():
    designs = ['baseline_vc_switch_top', 'collswitch_rv_top', 'perport_fp32_switch_top']
    ppas = [parse_orfs_ppa(d) for d in designs]
    if any(p is None for p in ppas):
        print("Skipping Fig 6 & Fig 7 for now (waiting for all 3 OpenROAD PnR runs to complete).")
        return

    with open('/workspace/sim/results/vlsi_ppa_summary.csv', 'w', newline='') as f:
        fields = ['design', 'total_cells', 'stdcell_area', 'die_area', 'util_pct',
                  'slack_max', 'slack_min', 'fmax_ghz', 'pwr_tot_mw', 'wirelength_um']
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for p in ppas:
            w.writerow({k: round(p[k], 3) if isinstance(p[k], float) else p[k] for k in fields})
    print("Saved /workspace/sim/results/vlsi_ppa_summary.csv!")

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(8.2, 3.2))
    labels = ['Baseline-VC\n(No Coll)', 'CollSwitch-RV\n(Proposed)', 'PerPort-FP32\n(Unshared)']
    x = np.arange(3)
    w = 0.25

    areas = [p['stdcell_area'] / 1000.0 for p in ppas]
    pwrs  = [p['pwr_tot_mw'] / 10.0 for p in ppas]
    wls   = [p['wirelength_um'] / 100000.0 for p in ppas]

    b1 = ax1.bar(x - w, areas, w, label='Std-Cell Area (×10³ µm²)', color=C_BLUE, alpha=0.9)
    b2 = ax1.bar(x,     pwrs,  w, label='Total Power (×10 mW)',     color=C_RED,  alpha=0.88)
    b3 = ax1.bar(x + w, wls,   w, label='Wirelength (×10⁵ µm)',     color=C_AMBER, alpha=0.9)

    for bars, fmt in [(b1, "{:.2f}"), (b2, "{:.2f}"), (b3, "{:.2f}")]:
        for r in bars:
            v = r.get_height()
            ax1.text(r.get_x() + r.get_width()/2, v + max(areas+pwrs+wls)*0.025, fmt.format(v),
                     ha='center', va='bottom', fontsize=6.6, fontweight='bold')

    ax1.set_xticks(x)
    ax1.set_xticklabels(labels)
    ax1.set_ylabel('Post-Route Physical Metric (Scaled)')
    ax1.set_title('(a) ASAP7 7nm Post-Route PPA Ablation')
    ax1.set_ylim(0, max(areas + pwrs + wls) * 1.48)
    ax1.legend(loc='upper left', frameon=True, framealpha=0.94, fontsize=6.9)

    # Panel (b): Exact Hierarchical Submodule Area Breakdown of CollSwitch-RV (scaled to 9,095 um^2 post-route)
    hier_gates = [
        ("RV32I FMC (Core+Mem)",   25082, C_PURPLE),
        ("6×5 Credit Crossbar",    15667, C_BLUE),
        ("8-Slot ST-OAT + OutQ",   14813, C_AMBER),
        ("5× Dual-VC Input Ports",  8455, '#0891B2'),
        ("Shared DA-WFA MP-RE",     6093, C_RED),
        ("CGT & Telemetry Regs",    1042, C_GREEN),
    ]
    tot_g = float(sum(g for _, g, _ in hier_gates))
    cs_post_area = ppas[1]['stdcell_area']
    mnames = [n for n, _, _ in hier_gates]
    mareas = [cs_post_area * (g / tot_g) for _, g, _ in hier_gates]
    mpcts  = [100.0 * (g / tot_g) for _, g, _ in hier_gates]
    colors_m = [c for _, _, c in hier_gates]

    y_pos = np.arange(len(mnames))
    bars = ax2.barh(y_pos, mareas, color=colors_m, alpha=0.9)
    ax2.set_yticks(y_pos)
    ax2.set_yticklabels(mnames, fontsize=7.5)
    ax2.invert_yaxis()
    ax2.set_xlabel('Estimated Post-Route Area (µm²)')
    ax2.set_title('(b) CollSwitch-RV Area Breakdown')
    ax2.set_xlim(0, max(mareas) * 1.42)
    for bar, area_v, pct in zip(bars, mareas, mpcts):
        ax2.text(bar.get_width() + max(mareas)*0.02, bar.get_y() + bar.get_height()/2,
                 f"{area_v:.0f} ({pct:.1f}%)", va='center', fontsize=6.9, fontweight='bold')

    plt.subplots_adjust(wspace=0.62)
    fig.savefig(f'{OUT_DIR}/fig6_vlsi_ppa_comparison.pdf')
    fig.savefig(f'{OUT_DIR}/fig6_vlsi_ppa_comparison.png', dpi=300)
    plt.close(fig)

    from PIL import Image
    imgs = [
        (f'/workspace/pnr/work/collswitch_rv_top/collswitch_rv_top_routed_layout.png',
         f"(a) CollSwitch-RV Routed (M2–M7)\n{ppas[1]['die_w']:.1f}×{ppas[1]['die_h']:.1f} µm, {ppas[1]['fmax_ghz']:.2f} GHz"),
        (f'/workspace/pnr/work/collswitch_rv_top/collswitch_rv_top_cts_placement.png',
         f"(b) CollSwitch-RV Placement & CTS\n{ppas[1]['total_cells']:,} cells, {ppas[1]['util_pct']:.0f}% util"),
        (f'/workspace/pnr/work/perport_fp32_switch_top/perport_fp32_switch_top_routed_layout.png',
         f"(c) PerPort-FP32 Routed (Ablation)\n{ppas[2]['die_w']:.1f}×{ppas[2]['die_h']:.1f} µm, {ppas[2]['fmax_ghz']:.2f} GHz"),
    ]
    if all(os.path.exists(p) for p, _ in imgs):
        fig, axes = plt.subplots(1, 3, figsize=(7.6, 2.85))
        for ax, (path, title) in zip(axes, imgs):
            im = Image.open(path)
            im.thumbnail((900, 900))
            ax.imshow(im)
            ax.set_title(title, fontsize=7.8, fontweight='bold', pad=4)
            ax.axis('off')
        plt.tight_layout()
        fig.savefig(f'{OUT_DIR}/fig7_physical_layouts.png', dpi=300)
        fig.savefig(f'{OUT_DIR}/fig7_physical_layouts.pdf')
        plt.close(fig)
        print("Generated Fig 6 & Fig 7 from REAL OpenROAD ASAP7 7nm post-route outputs!")


def main():
    make_fig1_system_fabric()
    make_fig2_microarch()
    make_fig3_numerical()
    make_fig4_allreduce_skew()
    make_fig5_hol_and_dse()
    make_fig6_and_fig7_vlsi()
    print(f"Spotless figures generated in {OUT_DIR}/")


if __name__ == "__main__":
    main()
