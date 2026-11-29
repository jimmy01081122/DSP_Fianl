# Topic A: Variable-Precision MAC / PE (A0 vs A1 vs A2) — PoC Notes

## 1. 架構圖與比較設計

```mermaid
flowchart LR
  subgraph A0["A0: Fixed 8x8 Parallel MAC (1 lane)"]
    A0in["Sign-ext 8b a,b"] --> A0m["8x8 Signed Mult (1-stage pipe)"] --> A0acc["32b Signed Acc<br/>1 MAC/cyc (all prec)"]
  end

  subgraph A1["A1: Bit-Serial MAC (1 lane, B cyc/MAC)"]
    A1in["a[B-1:0] LSB-first<br/>b[7:0] parallel"] --> A1sh["16b Shift-Left Reg<br/>Add bits 0..B-2, Sub MSB"] --> A1acc["32b Signed Acc<br/>INT8:8, INT4:4, INT2:2 cyc/MAC"]
  end

  subgraph A2["A2: Spatially Composable Bit-Fusion PE (16x 2b*2b Bricks)"]
    A2in["Packed 32b Bus<br/>1x8b / 4x4b / 16x2b"] --> A2br["4x4 Grid of 2b*2b Signed/Unsigned Bricks<br/>+ Dynamic Shift Weights"] --> A2red["2-Stage Reduction Adder Tree"] --> A2acc["32b Signed Acc<br/>1 / 4 / 16 MAC/cyc"]
  end
```

### 共同條件與對照規則
- **工作負載**：Signed two's-complement dot product，向量長度 `L = 16` 與 `L = 64`，支援同精度 `INT8 / INT4 / INT2`（僅在 transaction 邊界切換模式），32-bit signed accumulator 無溢位。
- **A0**：固定 8×8 平行 MAC（1 lane），低精度以 sign-extension 輸入。同時比較預設映射、`max_dsp=0`（fabric-only）與 `(* use_dsp = "yes" *)` 強制 DSP48E1 映射。
- **A1**：Activation bit-serial（LSB-first、MSB 做減法處理二補數符號位）、Weight parallel；支援 `INT8 (8 cyc/MAC)`、`INT4 (4 cyc/MAC)`、`INT2 (2 cyc/MAC)`。
- **A2（Genuine Spatial Recomposability）**：以 16 個 2b×2b 可配置符號位 bit-brick 組成 4×4 陣列，依 `prec_mode` 動態重組輸入路由與權重移位（INT8=1 lane、INT4=4 個 2×2 叢集、INT2=16 個獨立 2b×2b lane），共用同一 2 級縮減加法樹與 32-bit 累加器；所有多 lane 輸入匯流排（32-bit）、cross-lane carry 隔離與 reduction 成本均計入核心。

## 2. XSim 功能與週期實測結果

- **驗證結果**：`TOPIC_A_SIM_PASS` — A0、A1、A2 全部通過 **656/656 transactions**（每組 `(prec, L)` 包含全零、極值、正負交替、單 lane 隔離驗證、busy 期間忽略 `start`、隨機 `in_valid` stall，以及 100 組 seeded random，seed=`20261129`；log: `a_variable_precision/reports/xsim_topic_a.log`）。

| Variant | Precision | Lanes | Steady MAC/cyc | `L=16` Tx Cyc | `L=64` Tx Cyc | `L=64` Speedup vs A0 |
|---|---|---:|---:|---:|---:|---:|
| A0 (Par8) | INT8 / INT4 / INT2 | 1 | 1.00 | 18 | 66 | 1.00× |
| A1 (Bit-Serial) | INT8 | 1 | 0.125 | 129 | 513 | 0.13× |
| A1 (Bit-Serial) | INT4 | 1 | 0.25 | 65 | 257 | 0.26× |
| A1 (Bit-Serial) | INT2 | 1 | 0.50 | 33 | 129 | 0.51× |
| A2 (Composable) | INT8 | 1 | 1.00 | 19 | 67 | 0.99× |
| A2 (Composable) | INT4 | 4 | **4.00** | **7** | **19** | **3.47×** |
| A2 (Composable) | INT2 | 16 | **16.00** | **4** | **7** | **9.43×** |

## 3. Post-Route 合成、資源與時序結果（`xc7z020clg400-1`, 100 MHz）

| Variant / Mapping | LUT | FF | DSP48 | BRAM36 | WNS (ns) | TNS (ns) | Unconstrained | Timing Met | Critical Path (Post-Route) |
|---|---:|---:|---:|---:|---:|---:|---:|---|---|
| **A0** (`default`, auto-LUT) | 114 | 77 | 0 | 0.0 | +5.894 | 0.000 | 0 | PASS | `draining_reg -> in_ready` (2.60 ns, control/route) |
| **A0** (`max_dsp=0`, fabric) | 114 | 77 | 0 | 0.0 | +5.894 | 0.000 | 0 | PASS | 同上（預設即採 LUT 映射） |
| **A0** (`use_dsp="yes"`) | 22 | 29 | 2 | 0.0 | +6.071 | 0.000 | 0 | PASS | `busy_reg -> in_ready` (2.42 ns, 1 DSP 乘 + 1 DSP 累加) |
| **A1** (`default`, bit-serial) | 73 | 86 | 0 | 0.0 | +5.291 | 0.000 | 0 | PASS | `max_bit_reg -> acc_reg[29]` (4.73 ns, add/sub 控制 + 32b carry) |
| **A2** (`default`, composable) | 426 | 307 | 0 | 0.0 | +3.080 | 0.000 | 0 | PASS | `quad_sum_reg[2] -> acc_reg[29]` (6.90 ns, 4-way reduction tree + 32b acc) |
| **A2** (`max_dsp=0`, fabric) | 426 | 307 | 0 | 0.0 | +3.080 | 0.000 | 0 | PASS | 同上（2b×2b bricks 全於 LUT 實現） |

### 吞吐量與資源效率對照（100 MHz 實測達標下，穩態 `MMAC/s` 與 `MMAC/s/LUT`）

| Variant / Mapping | LUT | DSP48 | INT8 MMAC/s (MMAC/s/LUT) | INT4 MMAC/s (MMAC/s/LUT) | INT2 MMAC/s (MMAC/s/LUT) |
|---|---:|---:|---:|---:|---:|
| A0 (fabric, 1 lane) | 114 | 0 | 100.0 (0.877) | 100.0 (0.877) | 100.0 (0.877) |
| A0 (forced DSP, 1 lane) | 22 | 2 | 100.0 (4.545, +2 DSP) | 100.0 (4.545, +2 DSP) | 100.0 (4.545, +2 DSP) |
| A1 (bit-serial, 1 lane) | 73 | 0 | 12.5 (0.171) | 25.0 (0.342) | 50.0 (0.685) |
| **A2 (composable, 1/4/16 lanes)** | 426 | 0 | 100.0 (0.235) | **400.0 (0.939)** | **1600.0 (3.756)** |

## 4. 假設檢驗、限制與下一階段研究問題

- **工具映射實測觀察**：Vivado 2025.2 在預設策略下對單一 8×8 乘法器（A0）自動映射為 LUT（`0 DSP, 114 LUT`）而非 DSP48E1；透過明確加上 `(* use_dsp = "yes" *)` 才可觀察 DSP48E1 映射對照，印證計劃書「不假設屬性或工具映射一定生效」的要求。
- **關鍵架構 Trade-off**：
  1. **A1（Bit-Serial）不具單 PE 吞吐量密度優勢**：雖然節省了 36% LUT（73 vs 114 LUT），但 32-bit 累加器與移位/控制暫存器（86 FF > A0 的 77 FF）限制了面積縮減，同時吞吐量掉到 0.125×–0.5×，因此純 LUT 效率（`MMAC/s/LUT`）反而不如 A0。
  2. **A2（Spatially Composable PE）在低精度真正勝出**：代價是 **3.74× LUT（426 vs 114）**、**3.99× FF（307 vs 77）**，且關鍵路徑從 A0 的 2.60 ns 增長至 **6.90 ns（WNS=+3.08 ns，關鍵路徑落在 4-way 32-bit reduction adder tree → 32-bit accumulator）**。但在 100 MHz 達標下：
     - **INT4（4 lanes）**：steady-state `MMAC/s/LUT` 為 **0.94**（略勝 A0 的 0.88，**1.07×**）。
     - **INT2（16 lanes）**：steady-state `MMAC/s/LUT` 高達 **3.76**（為 A0 的 **4.28×**）。
- **目前限制**：A2 假設外部記憶體/緩衝能在每週期供應 32-bit packed activation/weight（4× 於 A0 的 8-bit 介面）；若外部頻寬受限，低精度吞吐量會被記憶體頻寬卡住。
- **下一個最小研究問題**：擴充為 **4×4 A2 PE 陣列 + DSP48E1 SIMD INT4/INT8 packing 對照**，評估在真實片上頻寬與 220 顆 DSP48E1 預算下，Bit-Fusion fabric 重組 vs DSP48 packing 的交叉點。
