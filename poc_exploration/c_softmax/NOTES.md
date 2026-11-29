# Topic C: Softmax Hardware Accelerator (LUT vs PWL exp) — PoC Notes

## 1. 架構圖與共用管線

```mermaid
flowchart LR
  IN["Signed Q8.8 x_in<br/>(N=16..64)"] --> S1["Pass 1: ST_LOAD<br/>Buffer x_buf + Find x_max"]
  S1 --> S2["Pass 2: ST_EXP (1-stage pipe)<br/>17b diff = x_i - x_max<br/>Clip [-8, 0] -> exp_unit (LUT / PWL)<br/>Store e_buf + Accum 24b sum_exp"]
  S2 --> S3["Pass 3: ST_NORM<br/>Shared 16-cyc Restoring Divider<br/>round((e_i << 15) / sum_exp)"]
  S3 --> OUT["Unsigned Q1.15 p_out<br/>(1.0 = 32768)"]
```

### 共同條件與對照規則
- **數值規格**：輸入 signed Q8.8 (`16-bit`)、差值擴位 signed 17-bit（無溢位）、domain 固定 `[-8.0, 0.0]`（`< -8.0` 輸出 `0`，`diff == 0` 精確輸出 `32768 = 1.0`）、`exp` 與輸出皆為 unsigned Q1.15 (`16-bit`)、`sum` 為 unsigned 24-bit Q9.15。
- **嚴格控制變因**：C0（LUT-64 / LUT-256）與 C1（PWL-4 / PWL-8 / PWL-16）共用**完全相同**的 `softmax_core` 控制 FSM、buffer、max/diff/clipping、24-bit 累加器與 16-cycle restoring divider；唯一差異是 `exp_unit`。
- **係數產生**：所有 LUT 表與 PWL 段係數（least-squares fit on discrete Q8.8 grid）均由 [ref_topic_c.py](file:///home/a/dsp/poc_exploration/c_softmax/model/ref_topic_c.py) 自動產生至 [softmax_exp_pkg.sv](file:///home/a/dsp/poc_exploration/c_softmax/rtl/softmax_exp_pkg.sv)。

## 2. XSim 功能驗證與 Float64 精度掃描

- **RTL 驗證**：`TOPIC_C_SIM_PASS` — 全部 5 種組態（LUT-64, LUT-256, PWL-4, PWL-8, PWL-16）在 `N=16` 的 **110 組測試向量**（10 組 directed corner cases + 100 組 seeded random，seed=`20261129`）與各自 Python bit-accurate fixed-point model **100% bit-exact**（log: `c_softmax/reports/xsim_topic_c.log`）。
- **延遲實測（`N=16`）**：`first_out_cyc = 51` cycles（16 load + 17 exp + 18 first div）、`full_vec_cyc = 306` cycles（II = 306 cycles/vector，受共用序列除法器主導）。

### Float64 Stable Softmax 誤差表（`N = 16 / 32 / 64`，含 clipping 誤差）

| Exp Config | N=16 MAE | N=16 MaxAbsErr | N=16 MaxSumErr | N=16 Top-1 | N=64 MAE | N=64 MaxAbsErr | 達標（≤ 0.01）? |
|---|---:|---:|---:|---:|---:|---:|---|
| C0 `LUT-64` | 0.000861 | 0.015462 | 0.000214 | 100.0% | 0.000348 | 0.012273 | 否（僅 MaxAbsErr 略超） |
| **C0 `LUT-256`** | **0.000214** | **0.003830** | **0.000122** | **100.0%** | **0.000085** | **0.003148** | **是（與 PWL-16 同精度對照點）** |
| C1 `PWL-4` | 0.003116 | 0.087344 | 0.000061 | 100.0% | 0.001186 | 0.048898 | 否 |
| C1 `PWL-8` | 0.000782 | 0.019871 | 0.000061 | 100.0% | 0.000340 | 0.014380 | 否（與 LUT-64 同精度對照點） |
| **C1 `PWL-16`** | **0.000212** | **0.003839** | **0.000092** | **100.0%** | **0.000089** | **0.004429** | **是（與 LUT-256 同精度對照點）** |

> **Iso-Accuracy 配對發現**：`LUT-256` 與 `PWL-16` 在 `N=16` 上達到幾乎完全相同的精度（MAE `0.000214` vs `0.000212`、MaxAbsErr `0.003830` vs `0.003839`），兩者均遠低於 `0.01` 門檻，可直接進行嚴格同精度硬體成本比較；`LUT-64` 與 `PWL-8` 則構成第二組較粗精度對照點。

## 3. Post-Route 合成與時序結果（`xc7z020clg400-1`, 100 MHz）

| Variant / Exp Config | N=16 MaxAbsErr | LUT | FF | DSP48 | BRAM36 | WNS (ns) | TNS (ns) | Unconstrained | Timing Met (100 MHz) | Critical Path (Post-Route) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|---|
| **C0 `LUT-64`** | 0.015462 | 292 | 190 | 0 | 0.0 | +1.874 | 0.000 | 0 | **PASS** | `idx_reg[0] -> exp_val1_reg[9]` (8.12 ns: `x_buf` read + diff + 64-entry LUT) |
| **C0 `LUT-256`** | **0.003830** | **328** | **190** | **0** | **0.0** | **+1.337** | **0.000** | 0 | **PASS** | `idx_reg[1] -> exp_val1_reg[4]` (8.65 ns: `x_buf` read + diff + 256-entry LUT) |
| **C1 `PWL-8`** | 0.019871 | 335 | 190 | 1 | 0.0 | -4.848 | -75.441 | 0 | **FAIL** | `idx_reg[0] -> exp_val1_reg[6]` (14.80 ns: `x_buf` read + diff + ROM + **unpipelined DSP48 mult** + sub) |
| **C1 `PWL-16`** | **0.003839** | **345** | **190** | **1** | **0.0** | **-4.937** | **-77.261** | 0 | **FAIL** | `idx_reg[1] -> exp_val1_reg[11]` (14.88 ns: 同上，61% logic delay 落在 DSP48 組合乘減) |

> **關鍵 FPGA 架構發現（同精度 `LUT-256` vs `PWL-16`，兩者 MaxAbsErr 均為 `0.0038`）**：
> - 在 Xilinx 6-input LUT 架構（XC7Z020）上，`LUT-256` 僅比 `LUT-64` 多花 **36 LUTs**（328 vs 292），**0 DSP、0 BRAM**，且以 `+1.337 ns` 輕鬆達標 100 MHz（實測吞吐量 **326.8 kVectors/s = 5.229 MElements/s**）。
> - 反觀單週期未加 pipeline 的 `PWL-16`，在相同精度下不僅 LUT 略高（345 vs 328），還多耗 **1 顆 DSP48E1**，且因 `diff -> segment ROM -> 16×7 乘法 -> 減法飽和` 全串在同一級導致 **100 MHz timing fail（WNS = -4.937 ns，14.88 ns 關鍵路徑）**。
> - 這驗證了一個極具課程分析價值的現象：**PWL 省去的是 ROM 表大小（16 段 vs 256 點），但必須搭配額外 pipeline 暫存器切開乘加路徑（或用 shift-add 取代乘法器，如 base-2 PWL）才能在 FPGA 上發揮優勢**；直接套用通用乘法器在 6-LUT FPGA 上反而不如 256-entry 查表！

## 4. 假設檢驗、限制與下一階段研究問題

- **目前瓶頸**：目前 3-pass FSM 中，共用 16-cycle restoring divider 佔了 `N=16` 總週期的 89%（272 / 306 cycles），使吞吐量受限於 normalization 而非 `exp`。
- **下一個最小研究問題（C2 深化方向）**：
  1. **Normalization 加速**：改用 **reciprocal LUT + 乘法器**（1 週期/元素）取代 16-cycle 除法器，將 `N=16` latency 從 306 cyc 壓低至 ~55 cyc（**>5× 吞吐量提升**）。
  2. **Online Softmax / Base-2 轉換**：引入 `log2(e)` 移位加法轉換搭配單遍線上最大/累加更新，消除 `x_buf` 並對照論文架構（如 Softermax / ConSmax / Online Softmax）。
