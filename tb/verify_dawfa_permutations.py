#!/usr/bin/env python3
"""
Bit-exact Python golden model of CollSwitch-RV's DA-WFA 48-bit Accumulator
and Monte Carlo numerical comparison vs. Sequential BF16, Sequential FP32,
and FP64 Exact Reference across LLM gradient/activation distributions and
random N-GPU arrival permutations!
"""
import os
import csv
import math
import struct
import random
import numpy as np

def float_to_bf16_bits(x: float) -> int:
    """IEEE-754 RNE float32 -> bf16 16-bit integer."""
    f32_bits = struct.unpack('>I', struct.pack('>f', float(x)))[0]
    exp = (f32_bits >> 23) & 0xFF
    if exp == 0:
        return 0
    if exp == 0xFF:
        return ((f32_bits >> 16) & 0x8000) | 0x7F7F
    # Round-to-nearest-even from bit 16
    lsb = (f32_bits >> 16) & 1
    rounding_bias = 0x7FFF + lsb
    rounded = f32_bits + rounding_bias
    return (rounded >> 16) & 0xFFFF

def bf16_bits_to_float(b: int) -> float:
    f32_bits = (b & 0xFFFF) << 16
    return struct.unpack('>f', struct.pack('>I', f32_bits))[0]

def bf16_add_seq(vals_bits):
    acc = 0.0
    for b in vals_bits:
        acc = bf16_bits_to_float(float_to_bf16_bits(acc + bf16_bits_to_float(b)))
    return float_to_bf16_bits(acc)

def fp32_add_seq(vals_bits):
    acc = np.float32(0.0)
    for b in vals_bits:
        acc = np.float32(acc + np.float32(bf16_bits_to_float(b)))
    return float_to_bf16_bits(float(acc))

def dawfa_reduce(vals_bits):
    """Exact bit-accurate mirror of rtl/mpre_dawfa.v!"""
    z_acc = True
    exp_acc = 0
    acc = 0  # signed 48-bit integer

    MASK48 = (1 << 48) - 1
    SIGN48 = 1 << 47

    def to_s48(v):
        v &= MASK48
        return v - (1 << 48) if (v & SIGN48) else v

    for b in vals_bits:
        s = (b >> 15) & 1
        e = (b >> 7) & 0xFF
        f = b & 0x7F
        if e == 0:
            continue
        mag = ((1 << 7) | f) << 32
        v_in = -mag if s else mag
        v_in = to_s48(v_in)

        if z_acc:
            z_acc = False
            exp_acc = e
            acc = v_in
        else:
            if exp_acc >= e:
                sh = min(exp_acc - e, 40)
                acc = to_s48(acc + (v_in >> sh))
            else:
                sh = min(e - exp_acc, 40)
                acc = to_s48((acc >> sh) + v_in)
                exp_acc = e
            if acc == 0:
                z_acc = True
                exp_acc = 0

    if z_acc or acc == 0:
        return 0
    s_out = 1 if acc < 0 else 0
    mag = (-acc) & MASK48 if s_out else (acc & MASK48)
    # 48-bit LZC
    lzc = 47 - (mag.bit_length() - 1)
    norm = (mag << lzc) & MASK48
    frac_pre = (norm >> 40) & 0x7F
    guard = (norm >> 39) & 1
    rnd_bit = (norm >> 38) & 1
    sticky = 1 if (norm & ((1 << 38) - 1)) != 0 else 0
    round_up = guard & (rnd_bit | sticky | (frac_pre & 1))
    frac_sum = frac_pre + round_up
    mant_ovf = (frac_sum >> 7) & 1
    frac_post = frac_sum & 0x7F
    exp_final = exp_acc + 8 - lzc + mant_ovf
    if exp_final <= 0:
        return (s_out << 15)
    elif exp_final >= 255:
        return (s_out << 15) | (0xFE << 7) | 0x7F
    else:
        return (s_out << 15) | (exp_final << 7) | frac_post

def run_benchmark():
    random.seed(42)
    np.random.seed(42)
    os.makedirs('/workspace/sim/results', exist_ok=True)

    # Evaluate across 3 realistic LLM collective regimes & group sizes N in {4, 8, 16}
    regimes = [
        ("Normal_Grad",       lambda n: np.random.normal(0.0, 1.0, size=n)),
        ("HeavyTail_Outlier", lambda n: np.concatenate([
            np.random.choice([-1.0, 1.0], size=2) * np.random.uniform(50.0, 500.0, size=2),
            np.random.normal(0.0, 0.25, size=n-2)
        ])),
        ("Cancel_Stress",     lambda n: np.concatenate([
            np.array([1024.0, -1024.0]),
            np.random.normal(0.0, 0.1, size=n-2)
        ])),
    ]

    summary_rows = []
    error_samples = []
    TRIALS = 2000
    PERMS  = 12

    for regime_name, gen_fn in regimes:
        for N in [4, 8, 16]:
            bf16_non_det = 0
            fp32_non_det = 0
            dawfa_non_det = 0

            bf16_rel_errs = []
            fp32_rel_errs = []
            dawfa_rel_errs = []

            for t in range(TRIALS):
                arr = gen_fn(N)
                bits = [float_to_bf16_bits(v) for v in arr]
                # Exact FP64 sum of the BF16 input operands
                exact = sum(bf16_bits_to_float(b) for b in bits)
                exact_bf16_bits = float_to_bf16_bits(exact)
                exact_bf16_val = bf16_bits_to_float(exact_bf16_bits)

                bf16_outs = set()
                fp32_outs = set()
                dawfa_outs = set()

                for _ in range(PERMS):
                    p = bits[:]
                    random.shuffle(p)
                    b_out = bf16_add_seq(p)
                    f_out = fp32_add_seq(p)
                    d_out = dawfa_reduce(p)
                    bf16_outs.add(b_out)
                    fp32_outs.add(f_out)
                    dawfa_outs.add(d_out)

                if len(bf16_outs) > 1: bf16_non_det += 1
                if len(fp32_outs) > 1: fp32_non_det += 1
                if len(dawfa_outs) > 1: dawfa_non_det += 1

                denom = max(abs(exact), 1e-12)
                b_val = bf16_bits_to_float(next(iter(bf16_outs)))
                f_val = bf16_bits_to_float(next(iter(fp32_outs)))
                d_val = bf16_bits_to_float(next(iter(dawfa_outs)))

                e_b = abs(b_val - exact) / denom
                e_f = abs(f_val - exact) / denom
                e_d = abs(d_val - exact) / denom

                bf16_rel_errs.append(e_b)
                fp32_rel_errs.append(e_f)
                dawfa_rel_errs.append(e_d)

                if t < 500 and N == 8 and regime_name == "HeavyTail_Outlier":
                    error_samples.append((e_b, e_f, e_d))

            row = {
                "regime": regime_name,
                "N": N,
                "trials": TRIALS,
                "bf16_nondet_pct": 100.0 * bf16_non_det / TRIALS,
                "fp32_nondet_pct": 100.0 * fp32_non_det / TRIALS,
                "dawfa_nondet_pct": 100.0 * dawfa_non_det / TRIALS,
                "bf16_mean_rel_err": float(np.mean(bf16_rel_errs)),
                "fp32_mean_rel_err": float(np.mean(fp32_rel_errs)),
                "dawfa_mean_rel_err": float(np.mean(dawfa_rel_errs)),
                "bf16_max_rel_err": float(np.max(bf16_rel_errs)),
                "dawfa_max_rel_err": float(np.max(dawfa_rel_errs)),
            }
            summary_rows.append(row)
            print(f"[{regime_name:18s} N={N:2d}] NonDet%: BF16={row['bf16_nondet_pct']:5.2f}%, "
                  f"FP32={row['fp32_nondet_pct']:5.2f}%, DA-WFA={row['dawfa_nondet_pct']:5.2f}% | "
                  f"MeanRelErr: BF16={row['bf16_mean_rel_err']:.3e}, DA-WFA={row['dawfa_mean_rel_err']:.3e}")

    with open('/workspace/sim/results/numerical_determinism.csv', 'w', newline='') as f:
        w = csv.DictWriter(f, fieldnames=list(summary_rows[0].keys()))
        w.writeheader()
        w.writerows(summary_rows)

    with open('/workspace/sim/results/numerical_error_samples.csv', 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(["bf16_rel_err", "fp32_rel_err", "dawfa_rel_err"])
        w.writerows(error_samples)
    print("Saved numerical determinism results to /workspace/sim/results/.")

if __name__ == "__main__":
    run_benchmark()
