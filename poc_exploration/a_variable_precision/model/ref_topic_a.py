#!/usr/bin/env python3
"""Bit-accurate reference model and test vector generator for Topic A (Variable-Precision MAC/PE)."""
import os
import random

SEED = 20261129
PREC_RANGES = {
    0: (-128, 127, 8),  # INT8
    1: (-8, 7, 4),      # INT4
    2: (-2, 1, 2),      # INT2
}


def mask_twos(val: int, bits: int) -> int:
    return val & ((1 << bits) - 1)


def dot_ref(a_vec, b_vec):
    return sum(a * b for a, b in zip(a_vec, b_vec))


def generate_vectors(out_path: str, n_random: int = 100):
    rng = random.Random(SEED)
    cases = []

    for prec in (0, 1, 2):
        lo, hi, bits = PREC_RANGES[prec]
        for vec_len in (16, 64):
            # Directed corner cases
            directed = [
                ([0] * vec_len, [0] * vec_len),
                ([lo] * vec_len, [lo] * vec_len),
                ([hi] * vec_len, [hi] * vec_len),
                ([lo] * vec_len, [hi] * vec_len),
                ([hi] * vec_len, [lo] * vec_len),
                ([lo if i % 2 == 0 else hi for i in range(vec_len)],
                 [hi if i % 2 == 0 else lo for i in range(vec_len)]),
            ]
            # Per-lane isolation check for INT4 (4 lanes) and INT2 (16 lanes)
            lanes = {0: 1, 1: 4, 2: 16}[prec]
            if lanes > 1 and vec_len == 16:
                for lane in range(lanes):
                    av = [0] * vec_len
                    bv = [0] * vec_len
                    av[lane] = lo
                    bv[lane] = hi if (lane % 2 == 0) else lo
                    directed.append((av, bv))

            for av, bv in directed:
                cases.append((prec, vec_len, av, bv, dot_ref(av, bv)))

            # Seeded random cases
            for _ in range(n_random):
                av = [rng.randint(lo, hi) for _ in range(vec_len)]
                bv = [rng.randint(lo, hi) for _ in range(vec_len)]
                cases.append((prec, vec_len, av, bv, dot_ref(av, bv)))

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    # Format:
    # Line 1: total_cases
    # For each case:
    #   prec vec_len expected_signed32
    #   vec_len lines of "a_signed b_signed"
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(f"{len(cases)}\n")
        for prec, vec_len, av, bv, exp in cases:
            f.write(f"{prec} {vec_len} {exp}\n")
            for a, b in zip(av, bv):
                f.write(f"{a} {b}\n")
    print(f"[ref_topic_a] Generated {len(cases)} test transactions (seed={SEED}) -> {out_path}")
    return len(cases)


if __name__ == "__main__":
    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    generate_vectors(os.path.join(base, "tb", "vectors_a.txt"), n_random=100)
