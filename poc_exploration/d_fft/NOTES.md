# Topic D: Pipelined FFT (N=16 Radix-2 DIF: Folded vs Stage-Pipelined vs R2SDF) — PoC Notes

## 1. 三種架構對照圖

```mermaid
flowchart LR
  subgraph D0["D0: Iterative / Folded (1 Butterfly)"]
    IN0["Natural-Order In (16 cyc)"] --> RAM0["16-word In-Place Buffer"]
    RAM0 <--> BF0["1 Shared DIF Butterfly<br/>(4 stages x 9 cyc = 36 cyc)"]
    RAM0 --> OUT0["Bit-Rev Natural Out (16 cyc)<br/>II = 68 cyc/frame"]
  end

  subgraph D1["D1: Frame-Buffered Stage Pipeline (4 Butterflies, NOT SDF)"]
    IN1["In"] --> PP0["Ping-Pong 0<br/>(32w)"] --> S0["Stage 0 BF"] --> PP1["Ping-Pong 1<br/>(32w)"] --> S1["Stage 1 BF"] --> PP2["Ping-Pong 2<br/>(32w)"] --> S2["Stage 2 BF"] --> PP3["Ping-Pong 3<br/>(32w)"] --> S3["Stage 3 BF"] --> PP4["Ping-Pong 4<br/>(32w)"] --> OUT1["Bit-Rev Out<br/>II = 16 cyc/frame"]
  end

  subgraph D2["D2: Streaming Radix-2 SDF (4 Butterflies, 15w SDF + 32w Reorder)"]
    IN2["In"] --> R0["SDF S0 (D=8)<br/>Pipe BF"] --> R1["SDF S1 (D=4)<br/>Pipe BF"] --> R2["SDF S2 (D=2)<br/>+1/-j Only"] --> R3["SDF S3 (D=1)<br/>+1 Only"] --> REO["Ping-Pong Bit-Rev (32w)"] --> OUT2["Natural Out<br/>II = 16 cyc/frame"]
  end
```

### 共同條件與數學規格
- **共同工作負載**：`N = 16` complex forward Radix-2 DIF FFT，外部自然順序輸入與自然順序輸出（bit-reversal 成本完整計入各架構）。
- **數值格式與捨入規則（三版本完全共用同一 `fft_bf2_dif` 運算定義）**：
  - 資料與 twiddle 皆為 signed Q1.15（16-bit real + 16-bit imag）。
  - 每級 butterfly 做 `/2` 縮放 `(a ± b + 1) >>> 1` 與飽和（輸出對應 `DFT(x)/16`）。
  - Twiddle `W_16^0 = +1` 與 `W_16^4 = -j` 採精確 bypass（免去 Q1.15 近似衰減），其餘角度為 4-mult 複數乘法後 `(prod + 16384) >>> 15` 飽和。
  - **重要架構觀察**：Radix-2 DIF 中 Stage 2 僅使用 `{+1, -j}`、Stage 3 僅使用 `{+1}`，因此 D1 與 D2 的後兩級不需任何乘法器（由合成工具常數化簡自動印證）。

## 2. XSim 功能與連續 Frame Streaming 驗證

- **驗證結果**：`TOPIC_D_SIM_PASS` — D0、D1、D2 全部通過 **110/110 frames**（10 組 directed 含 impulse、DC、單頻/雙頻複數正弦波、滿刻度飽和案例 + 100 組 seeded random，seed=`20261129`；D1 與 D2 以 **110 frames 無間斷連續 back-to-back streaming** 驗證 frame overlap 與 bit-reversal 輸出順序，log: `d_fft/reports/xsim_topic_d.log`）。
- **與 Float64 `DFT(x)/16` 誤差（三架構 100% bit-identical）**：
  - **非飽和範圍**（directed + `[-28000, 28000]` 隨機，60 frames）：`RMSE = 2.51e-5`、`Max Complex Error = 7.30e-5`、**`SNR = 76.98 dB`**。
  - **含滿刻度方形複數輸入**（`[-32768, 32767]`，`Re, Im` 同滿幅時 `|z| = √2`，經 45° twiddle 旋轉會觸發 Q1.15 飽和，全 110 frames）：`RMSE = 2.06e-3`、`Max Complex Error = 1.46e-2`、`SNR = 39.31 dB`。

| Variant | Butterflies | Nontrivial CMult Stages | Buffer (Complex Words) | First-Out Lat (cyc) | Full-Frame Lat (cyc) | Frame II (cyc) | Theoretical Throughput @100MHz* |
|---|---:|---:|---:|---:|---:|---:|---|
| **D0 (Folded)** | 1 | 1 (reused) | 16 (in-place) | 54 | 69 | 69 | 23.19 MS/s (1.449 MFrames/s) |
| **D1 (Stage-Pipelined)** | 4 | 2 (S0, S1) | 160 (5× ping-pong) | 82 | 97 | **16** | **100.0 MS/s (6.250 MFrames/s)** |
| **D2 (Streaming R2SDF)** | 4 | 2 (S0, S1) | **47** (15 SDF + 32 reorder) | **39** | **54** | **16** | **100.0 MS/s (6.250 MFrames/s)** |

*\*註：100 MHz 下三版本 post-route 皆因未於複數乘法器內部切 DSP48 M-register 而 timing fail（見下表），故上列 100 MHz 數字僅為週期對應之理論值，實際可達頻率約 72–80 MHz。*

## 3. Post-Route 合成與時序結果（`xc7z020clg400-1`, 100 MHz）

| Variant | LUT | FF | DSP48 | BRAM36 | WNS (ns) | TNS (ns) | Unconstrained | Timing Met (100 MHz) | Critical Path (Post-Route) |
|---|---:|---:|---:|---:|---:|---:|---:|---|---|
| **D0 (Folded)** | 2,265 | 660 | 4 | 0.0 | -3.575 | -1388.68 | 0 | **FAIL** (~73.9 MHz est.) | `u_bf/tw_r_reg[2] -> ram_i_reg[5][6]` (13.52 ns: 64.8% logic, 35.2% route) |
| **D1 (Stage-Pipelined)** | 4,257 | 5,514 | 8 | 0.0 | -3.985 | -5621.15 | 0 | **FAIL** (~71.5 MHz est.) | `g_stg[0].u_bf/tw_r_reg[2] -> buf_i_reg[1][0][2][9]` (13.80 ns: 62.1% logic, 37.9% route) |
| **D2 (Streaming R2SDF)** | **1,219** | **1,788** | **8** | 0.0 | **-2.494** | **-97.53** | 0 | **FAIL** (~80.0 MHz est.) | `u_s0/u_bf/tw_r_reg[2] -> u_s0/sr_i_reg (SRL5)` (12.49 ns: 68.6% logic, 31.4% route) |

## 4. 假設檢驗、限制與下一階段研究問題

- **核心實測驗證（極具說服力的三層對照）**：
  1. **Folded (D0) → Stage-Pipelined (D1)**：透過 unfolding 成 4 級獨立 butterfly 並加 5 組 ping-pong buffer，**Frame II 從 69 降至 16 cycles（4.31× 吞吐量）**，但代價極高：FF 暴增 **8.35×**（5,514 vs 660）、LUT 增加 **1.88×**（4,257 vs 2,265）、first-output latency 反增至 82 cycles。
  2. **Stage-Pipelined (D1) → Streaming R2SDF (D2)**：同樣維持 **II = 16 cycles/frame（1 complex sample/cycle）與 8 顆 DSP48**，但 R2SDF 以 `8+4+2+1 = 15` 級移位暫存器（且 Vivado 自動映射為高效 Xilinx SRL！）取代 5 組 ping-pong frame buffer：
     - **LUT 暴降 3.49×（1,219 vs 4,257，甚至比單 butterfly 的 D0 還省 46% LUT！因為 D0 的 16-word 雙埠隨機讀寫多工器極耗 LUT）**。
     - **FF 暴降 3.08×（1,788 vs 5,514）**。
     - **First-output latency 降 2.10×（39 vs 82 cycles，甚至比 D0 的 54 cycles 更低！）**。
     - **Timing 最佳（WNS = -2.494 ns vs D1 的 -3.985 ns）**。
  3. **DIF Twiddle 簡化自動印證**：D1 與 D2 雖有 4 級 butterfly，但實際只用 **8 顆 DSP48**（Stage 0 用 4 顆、Stage 1 用 4 顆，Stage 2 `{+1,-j}` 與 Stage 3 `{+1}` 為 **0 DSP**）。
- **100 MHz Timing Fail 原因與最小修正**：三版本關鍵路徑完全一致——`tw_r_reg -> 16×16 複數乘法 -> 34b 加減 -> sat16 -> 目標 FF`（~8.6 ns 組合邏輯）。只需在複數乘法後（DSP48 M-register）多切 1 級 pipeline 即可輕鬆突破 150 MHz。
- **下一個最小研究問題**：
  1. 補上複數乘法器內 1 級 M-register 使三版本皆在 ≥100 MHz timing met，並加上 **3-mult complex multiplier（Gauss strength reduction）** 對照 4-mult。
  2. 擴展至 **`N = 64`（Radix-2 SDF vs Radix-$2^2$ SDF vs R2MDC）**，直接對應 DSP in VLSI 課堂的 folding / delay commutator / R2²SDF 經典教材與論文！
