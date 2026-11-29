#!/usr/bin/env python3
"""Bit-accurate reference model and test vector generator for Topic B (4x4 Systolic OS vs WS)."""
import os
import random

SEED = 20261129
SHAPES = [
    (4, 4, 4),
    (4, 4, 16),
    (8, 8, 8),
    (2, 4, 8),
]


def matmul_ref(A, B, M, N, K):
    C = [[0] * N for _ in range(M)]
    for i in range(M):
        for j in range(N):
            s = 0
            for k in range(K):
                s += A[i][k] * B[k][j]
            C[i][j] = s
    return C


def generate_vectors(out_path: str, n_random: int = 100):
    rng = random.Random(SEED)
    cases = []

    for (M, N, K) in SHAPES:
        directed = [
            ([[0] * K for _ in range(M)], [[0] * N for _ in range(K)]),
            ([[-128] * K for _ in range(M)], [[-128] * N for _ in range(K)]),
            ([[127] * K for _ in range(M)], [[-128] * N for _ in range(K)]),
            ([[1 if i == k else 0 for k in range(K)] for i in range(M)],
             [[(k * 7 + j * 3 - 20) for j in range(N)] for k in range(K)]),
            ([[((i * 13 + k * 5) % 256) - 128 for k in range(K)] for i in range(M)],
             [[((k * 11 + j * 17) % 256) - 128 for j in range(N)] for k in range(K)]),
        ]
        for A, B in directed:
            cases.append((M, N, K, A, B, matmul_ref(A, B, M, N, K)))

        for _ in range(n_random):
            A = [[rng.randint(-128, 127) for _ in range(K)] for _ in range(M)]
            B = [[rng.randint(-128, 127) for _ in range(N)] for _ in range(K)]
            cases.append((M, N, K, A, B, matmul_ref(A, B, M, N, K)))

    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(f"{len(cases)}\n")
        for M, N, K, A, B, C in cases:
            f.write(f"{M} {N} {K}\n")
            for i in range(M):
                f.write(" ".join(str(x) for x in A[i]) + "\n")
            for k in range(K):
                f.write(" ".join(str(x) for x in B[k]) + "\n")
            for i in range(M):
                f.write(" ".join(str(x) for x in C[i]) + "\n")

    print(f"[ref_topic_b] Generated {len(cases)} matrix test cases across {len(SHAPES)} shapes -> {out_path}")
    return len(cases)


if __name__ == "__main__":
    base = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    generate_vectors(os.path.join(base, "tb", "vectors_b.txt"), n_random=100)
