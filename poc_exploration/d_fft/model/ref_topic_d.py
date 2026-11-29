#!/usr/bin/env python3
"""Bit-accurate fixed-point Q1.15 and float64 reference model + test vector generator
for Topic D (N=16 Radix-2 DIF FFT: D0 Folded, D1 Stage-Pipelined, D2 Streaming R2SDF).

Formats & Rules (shared identically across D0, D1, D2):
  - Complex samples: signed Q1.15 real & imag ([-32768, 32767], value = raw / 32768.0)
  - Per-stage /2 scaling in DIF butterfly -> output matches DFT(x) / 16
  - Rounding: (x + 1) >> 1 for /2; (prod + 16384) >> 15 for Q2.30 -> Q1.15, with saturation to [-32768, 32767]
  - Twiddle W_16^k = cos(2*pi*k/16) - j*sin(2*pi*k/16):
      k=0 (+1+0j): exact bypass
      k=4 (0-1j):  exact -j bypass (im, -re) with -(-32768) saturated to 32767
      other k:     signed Q1.15 round(32768 * W_16^k)
  - Natural-order input and natural-order output (bit-reversal included inside each RTL core)
"""
import cmath
import math
import os
import random

SEED = 20261129
N = 16


def sat16(v: int) -> int:
    if v > 32767:
        return 32767
    if v < -32768:
        return -32768
    return v


def twiddle_q15(k: int):
    ang = -2.0 * math.pi * k / float(N)
    wr = sat16(int(round(32768.0 * math.cos(ang))))
    wi = sat16(int(round(32768.0 * math.sin(ang))))
    return wr, wi


TWIDDLES = [twiddle_q15(k) for k in range(N // 2)]


def bf2_dif_fixed(ar: int, ai: int, br: int, bi: int, tw_k: int):
    sr = sat16((ar + br + 1) >> 1)
    si = sat16((ai + bi + 1) >> 1)
    dr = sat16((ar - br + 1) >> 1)
    di = sat16((ai - bi + 1) >> 1)
    if tw_k == 0:
        qr, qi = dr, di
    elif tw_k == 4:
        qr = di
        qi = sat16(-dr)
    else:
        wr, wi = TWIDDLES[tw_k]
        pr = dr * wr - di * wi
        pi = dr * wi + di * wr
        qr = sat16((pr + 16384) >> 15)
        qi = sat16((pi + 16384) >> 15)
    return sr, si, qr, qi


def bitrev4(x: int) -> int:
    return ((x & 1) << 3) | ((x & 2) << 1) | ((x & 4) >> 1) | ((x & 8) >> 3)


def fft16_dif_fixed(samples):
    """samples: list of 16 (re, im) signed Q1.15 tuples in natural order.
    Returns 16 (re, im) signed Q1.15 tuples in natural order."""
    buf = list(samples)
    for s in range(4):
        half = 8 >> s
        step = half << 1
        nxt = [None] * N
        for base in range(0, N, step):
            for j in range(half):
                tw_k = j << s
                ar, ai = buf[base + j]
                br, bi = buf[base + j + half]
                sr, si, qr, qi = bf2_dif_fixed(ar, ai, br, bi, tw_k)
                nxt[base + j] = (sr, si)
                nxt[base + j + half] = (qr, qi)
        buf = nxt
    # Bit-reverse to natural order
    return [buf[bitrev4(i)] for i in range(N)]


def dft16_float64_scaled(samples):
    """Exact float64 DFT(x) / 16 in natural order."""
    xs = [complex(r / 32768.0, im / 32768.0) for (r, im) in samples]
    out = []
    for k in range(N):
        acc = 0j
        for n in range(N):
            acc += xs[n] * cmath.exp(-2j * math.pi * k * n / float(N))
        out.append(acc / float(N))
    return out


def generate_frames(n_random: int = 100):
    rng = random.Random(SEED)
    frames = []

    # 1. Impulse at n=0 (amplitude 0.5 and near full-scale)
    frames.append([(16384, 0)] + [(0, 0)] * (N - 1))
    frames.append([(32767, 0)] + [(0, 0)] * (N - 1))
    # 2. DC positive, negative, complex full-scale (tests saturation boundaries)
    frames.append([(16384, 0)] * N)
    frames.append([(-32768, 0)] * N)
    frames.append([(32767, -32768)] * N)
    # 3. Single complex tone (k=3, k=5)
    for ktone in (3, 5):
        fr = []
        for n in range(N):
            ang = 2.0 * math.pi * ktone * n / float(N)
            fr.append((sat16(int(round(24000 * math.cos(ang)))),
                       sat16(int(round(24000 * math.sin(ang))))))
        frames.append(fr)
    # 4. Dual tone (k=1 + k=6)
    fr = []
    for n in range(N):
        a1 = 2.0 * math.pi * 1 * n / float(N)
        a2 = 2.0 * math.pi * 6 * n / float(N)
        r = 12000 * math.cos(a1) + 12000 * math.cos(a2)
        im = 12000 * math.sin(a1) - 12000 * math.sin(a2)
        fr.append((sat16(int(round(r))), sat16(int(round(im)))))
    frames.append(fr)
    # 5. Alternating +/- full-scale (Nyquist tone k=8, tests diff saturation)
    frames.append([((32767 if n % 2 == 0 else -32768), (-32768 if n % 2 == 0 else 32767)) for n in range(N)])
    # 6. All zeros
    frames.append([(0, 0)] * N)

    # 7. Seeded random frames (within [-28000, 28000] and full [-32768, 32767])
    for idx in range(n_random):
        lim = 28000 if idx < n_random // 2 else 32767
        lo = -28000 if idx < n_random // 2 else -32768
        frames.append([(rng.randint(lo, lim), rng.randint(lo, lim)) for _ in range(N)])

    return frames


def main():
    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    frames = generate_frames(n_random=100)

    # Evaluate float64 error metrics
    sq_err_sum = 0.0
    sig_pow_sum = 0.0
    max_abs_err = 0.0
    n_pts = 0

    tb_path = os.path.join(base, "tb", "vectors_d_n16.txt")
    os.makedirs(os.path.dirname(tb_path), exist_ok=True)
    with open(tb_path, "w", encoding="utf-8") as f:
        f.write(f"{len(frames)}\n")
        for fr in frames:
            fix_out = fft16_dif_fixed(fr)
            flt_out = dft16_float64_scaled(fr)
            for (r, im) in fr:
                f.write(f"{r} {im}\n")
            for (r, im) in fix_out:
                f.write(f"{r} {im}\n")
            for (r, im), zref in zip(fix_out, flt_out):
                zfix = complex(r / 32768.0, im / 32768.0)
                err = abs(zfix - zref)
                if err > max_abs_err:
                    max_abs_err = err
                sq_err_sum += err * err
                sig_pow_sum += abs(zref) ** 2
                n_pts += 1

    rmse = math.sqrt(sq_err_sum / n_pts)
    snr_db = 10.0 * math.log10(sig_pow_sum / sq_err_sum) if sq_err_sum > 0 else float("inf")
    print(f"[ref_topic_d] Twiddles Q1.15: {TWIDDLES}")
    print(f"[ref_topic_d] Generated {len(frames)} frames (N=16, seed={SEED}) -> {tb_path}")
    print(f"[ref_topic_d] Float64 golden error: max_complex_err={max_abs_err:.6e}, rmse={rmse:.6e}, snr_db={snr_db:.2f} dB")


if __name__ == "__main__":
    main()
