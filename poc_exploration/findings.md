# DSP in VLSI Design — FPGA PoC 探路總結報告 (`findings.md`)

**實驗環境**：`Vivado v2025.2 (64-bit)` + `XSim 2025.2`（`D:\AMD\2025.2\Vivado`），目標晶片 `xc7z020clg400-1`（PYNQ-Z2），統一 OOC 100 MHz（10 ns）時脈約束與 `0.5 ns` I/O delay，所有實驗均為 `unconstrained_paths = 0`。  
**完成範圍**：P0（環境與 Git 版控）+ P1（四題完整 Python bit-accurate / float64 reference 與 XSim 自檢驗證）+ P2（四題共 **16 組** core-only OOC synthesis + opt + place + route 完整報表與統一 `summary.csv`）。P3（PYNQ-Z2 實體上板）依排程留待選題確認後針對選定題目執行，全部標記為 `NOT_RUN`。

---

## 1. 四題總覽比較表（依計劃書 Section 5 格式）

| Topic | Baseline | Alternative | 功能/合成/P&R/上板狀態 | 可比較的實測差異 | 主要風險 | 下一個最小實驗 | 建議方向 |
|---|---|---|---|---|---|---|---|
| **A** | **A0** 8×8 Parallel MAC（default LUT / forced DSP） | **A1** Bit-Serial MAC + **A2** Spatially Composable Bit-Fusion PE | Sim: **PASS** (656/656)<br/>Synth: **PASS**<br/>P&R @100MHz: **PASS** (全 6 組 timing met)<br/>Board: `NOT_RUN` | • A1 省 36% LUT（73 vs 114）但吞吐量降 2–8×，`MMAC/s/LUT` 反輸 A0<br/>• **A2（426 LUT, 0 DSP, WNS +3.08ns）**在 INT4 達 **4×**（`0.939 vs 0.877 MMAC/s/LUT`）、INT2 達 **16×**（**4.28×** `MMAC/s/LUT`）<br/>• A0 強制 `use_dsp` 降至 22 LUT + 2 DSP（+6.07 ns） | 單 PE 實驗假設每週期可供應 32-bit packed bus；在 FPGA 上若對照 DSP48E1 SIMD packing，fabric Bit-Fusion 優勢可能縮小 | 擴至 4×4 A2 陣列並對照 Xilinx DSP48E1 INT4/INT8 SIMD packing | **Implementation** 或 **Survey + Impl** |
| **B** | **B0** 4×4 Output Stationary (OS) Systolic Array | **B1** 4×4 Weight Stationary (WS) Systolic Array（含/不含跨 M-tile retention） | Sim: **PASS** (420/420)<br/>Synth: **PASS**<br/>P&R @100MHz: **FAIL** (B0 WNS -1.077ns, B1 WNS -0.570ns)<br/>Board: `NOT_RUN` | • `(4,4,4)` 兩者無差異（皆 15 cyc, 26.7% util）<br/>• **`(4,4,16)`**：OS 快 **2.22×**（27 vs 60 cyc），`buf_C` 流量 16 vs 112<br/>• **`(8,8,8)`**：WS+retain 追平週期（76 vs 76），**權重讀砍半（64 vs 128）**但 `buf_C` 流量 3×（192 vs 64）；WS 無 retain 掉至 120 cyc（1.58× 慢）<br/>• 面積：OS 5,233 LUT vs WS 5,570 LUT（+6.4%） | 128-entry FF `buf_A` 組合讀出多工器造成 100 MHz timing fail（~90–95 MHz）；片上模擬未反映真實 DDR 頻寬 | 在 `buf_A`/`buf_B` 邊界加 1 級 skew register 達標 100 MHz，並掃 `M/K` crossover 與 double-buffered preload | **Survey + Impl**（架構分析故事極強） |
| **C** | **C0** LUT Softmax（LUT-64 / LUT-256 + 共用 restoring divider） | **C1** PWL Softmax（PWL-4/8/16 + 同共用 divider） | Sim: **PASS** (110/110)<br/>Synth: **PASS**<br/>P&R @100MHz: **C0 PASS** (+1.34ns) / **C1 FAIL** (-4.94ns)<br/>Board: `NOT_RUN` | • **嚴格同精度對照點**：`LUT-256` 與 `PWL-16` 在 N=16 幾乎同誤差（MAE `0.000214` vs `0.000212`、MaxAbsErr `0.00383` vs `0.00384`，遠低於 0.01）<br/>• 在 6-LUT FPGA 上 **`LUT-256` 完勝未切管線的 `PWL-16`**：328 vs 345 LUT、**0 vs 1 DSP**、**+1.34 vs -4.94 ns WNS** | 共用 16-cyc 除法器佔總延遲 89%（272/306 cyc）；未切管線 PWL 的單週期 DSP 乘減鏈達 14.88 ns | ① PWL 補 1 級乘加管線或改 base-2 shift-add；② 以 reciprocal LUT 取代序列除法器；③ 推進 online softmax | **Survey + Impl**（最易對照近代 Transformer 論文） |
| **D** | **D0** Folded N=16 Radix-2 DIF FFT（1 BF, 16w RAM） | **D1** Stage-Pipelined（4 BF, 160w ping-pong）+ **D2** Streaming R2SDF（4 BF, 15w SDF + 32w reorder） | Sim: **PASS** (110/110 連續 frame)<br/>Synth: **PASS**<br/>P&R @100MHz: **FAIL** (D0 -3.58ns, D1 -3.99ns, D2 -2.49ns)<br/>Board: `NOT_RUN` | • **D0 → D1**：II 從 69 降至 16 cyc（**4.31×** 吞吐），但 FF 暴增 **8.35×**（5,514 vs 660）、LUT 增 1.88×（4,257 vs 2,265）<br/>• **D1 → D2 (R2SDF)**：同維持 **II=16（1 sample/cyc）與 8 DSP**，但 **LUT 暴降 3.49×（1,219，甚至比 D0 省 46%！）**、**FF 降 3.08×（1,788）**、**首輸出延遲降 2.10×（39 vs 82 cyc）**、WNS 最佳（-2.49 ns）<br/>• 非飽和 SNR = **76.98 dB**（三架構 bit-identical） | 複數乘法器未切內部 DSP48 M-register，造成三版本在 100 MHz 下皆差 2.5–4.0 ns（實約 72–80 MHz）；目前僅 N=16 | ① 在 `fft_bf2_dif_pipe` 補 1 級 M-register 達標 >150 MHz；② 擴至 **N=64** 比較 **R2SDF vs R2²SDF vs R2MDC** 與 3-mult strength reduction | **Implementation（首推）** 或 **Survey + Impl** |

---

## 2. 各題最具代表性的兩組對照證據與來源

### Topic A (`a_variable_precision/results.csv`, `a_variable_precision/NOTES.md`)
1. **Fabric-only 同平台對照（L=64, 100 MHz timing met）**：`A0 (a0_dsp)` = `114 LUT, 77 FF, 0 DSP, WNS +5.894 ns`, 66 cyc（`0.877 MMAC/s/LUT`） vs **`A2 (a2_dsp)`** = `426 LUT, 307 FF, 0 DSP, WNS +3.080 ns`, INT4 19 cyc（`0.939 MMAC/s/LUT`, 3.47× speedup）、INT2 7 cyc（**`3.756 MMAC/s/LUT`, 4.28× 效率**）。
2. **Bit-Serial vs Forced-DSP 對照**：`A1 (a1_default)` = `73 LUT, 86 FF, 0 DSP, WNS +5.291 ns`（INT8 513 cyc, `0.171 MMAC/s/LUT`） vs `A0 (a0_forced_dsp)` = `22 LUT, 29 FF, 2 DSP, WNS +6.071 ns`。

### Topic B (`b_systolic_dataflow/results.csv`, `b_systolic_dataflow/metrics.csv`, `b_systolic_dataflow/NOTES.md`)
1. **深 K 工作負載 `(4,4,16)`**：`B0_OS` = `27 total cyc (59.3% total PE util), buf_c R/W = 0/16` vs `B1_WS_retain` = `60 total cyc (26.7% total PE util), preload = 16 cyc, buf_c R/W = 48/64`（OS 快 2.22×、partial sum 流量少 7×）。
2. **多 Tile 均衡工作負載 `(8,8,8)`**：`B0_OS` = `76 cyc, buf_b_r = 128, buf_c R/W = 0/64`（5,233 LUT, WNS -1.077 ns） vs `B1_WS_retain` = `76 cyc, buf_b_r = 64, buf_c R/W = 64/128`（5,570 LUT, WNS -0.570 ns） vs `B1_WS_noretain` = `120 cyc, buf_b_r = 128`（跨 M-tile retention 直接節省 37% 總週期與 50% 權重讀取）。

### Topic C (`c_softmax/results.csv`, `c_softmax/metrics.csv`, `c_softmax/NOTES.md`)
1. **高精度同誤差配對（N=16, MaxAbsErr ≈ 0.0038）**：`C0_lut256` = `MAE 0.000214, MaxAbsErr 0.003830, 328 LUT, 190 FF, 0 DSP, WNS +1.337 ns (MET)` vs `C1_pwl16` = `MAE 0.000212, MaxAbsErr 0.003839, 345 LUT, 190 FF, 1 DSP, WNS -4.937 ns (FAIL)`。
2. **粗精度同誤差配對（N=16, MaxAbsErr ≈ 0.015–0.020）**：`C0_lut64` = `MAE 0.000861, 292 LUT, 0 DSP, WNS +1.874 ns (MET)` vs `C1_pwl8` = `MAE 0.000782, 335 LUT, 1 DSP, WNS -4.848 ns (FAIL)`。

### Topic D (`d_fft/results.csv`, `d_fft/metrics.csv`, `d_fft/NOTES.md`)
1. **Folded vs Stage-Pipelined（N=16, 相同 Q1.15 精度 SNR 76.98 dB）**：`D0_folded` = `2,265 LUT, 660 FF, 4 DSP, II = 69 cyc, first_out = 54 cyc, WNS -3.575 ns` vs `D1_stage_pipe` = `4,257 LUT, 5,514 FF, 8 DSP, II = 16 cyc, first_out = 82 cyc, WNS -3.985 ns`。
2. **Stage-Pipelined vs Streaming R2SDF（同為 II = 16 cyc/frame, 1 sample/cyc）**：`D1_stage_pipe` = `4,257 LUT, 5,514 FF, 8 DSP, first_out = 82 cyc` vs **`D2_r2sdf`** = **`1,219 LUT (-71.4%), 1,788 FF (-67.6%), 8 DSP, first_out = 39 cyc (-52.4%), WNS -2.494 ns`**。

---

## 3. 工程面評分與選題建議（依計劃書 Section 6 權重，僅供決策參考）

> 評分尺度 1–5 分（附信心程度），權重：實作可行性 30% / 架構比較空間 30% / 課程技術關聯 20% / 研究延伸與工作量 20%。

| Topic | 實作可行性 (30%) | 架構比較空間 (30%) | 課程技術關聯 (20%) | 研究延伸與工作量 (20%) | 加權總分 | 信心 |
|---|---:|---:|---:|---:|---:|---|
| **D. Pipelined FFT** | **4.5** | **5.0** | **5.0** | **4.5** | **4.75** | High |
| **B. Systolic Dataflow** | **4.5** | **4.5** | **5.0** | **4.5** | **4.60** | High |
| **C. Softmax Accelerator** | **4.5** | **4.5** | **4.0** | **4.5** | **4.40** | High |
| **A. Variable-Precision MAC/PE** | **5.0** | **4.0** | **4.0** | **3.5** | **4.20** | High |

### 三種路線工程建議（對應 `term_project.pdf` 規定）
1. **最適合純 Implementation（或以 Implementation 為主軸）**：**Topic D（Pipelined FFT：Folded → Stage-Pipelined → R2SDF → R2²SDF / R2MDC）**
   - 理由：實測數據層次最震撼（R2SDF 在 1 sample/cycle 下比 Stage-Pipelined 省 71% LUT、68% FF、52% 延遲，甚至比單 butterfly Folded 省 46% LUT！），且 100% 正統對齊 Shao-Yi Chien 老師 *DSP in VLSI Design* 的 **folding / unfolding / pipelining / delay commutator / strength reduction (3-mult)** 課程核心，4 週內擴展到 `N=64` + 修正 M-reg pipeline + R2²SDF 幾乎零風險，10 分鐘簡報圖表清晰有力。
2. **最適合 Survey + Implementation 混合方向（最推薦的綜合冠軍候選）**：**Topic D** 或 **Topic B（Systolic Array Dataflow）** 或 **Topic C（Softmax Accelerator）**
   - **若偏好經典 VLSI/DSP 教科書架構分析**：選 **Topic D**（對照 He & Torkelson R2²SDF、MDC、folded FFT 等經典論文 + 自己實測 `N=16/64` 四架構）或 **Topic B**（對照 Eyeriss RS / TPU WS / OS 論文 + 實測 `M/K` crossover、buffer traffic 與 double-buffered preload）。
   - **若偏好當代 AI/Transformer 熱門題目**：選 **Topic C（Softmax）**（對照 3+ 篇近年硬體 Softmax 論文：LUT vs PWL vs Base-2/Online Softmax，並用 PoC 已發現的「6-LUT FPGA 上未切管線 PWL 反輸 LUT-256」作為切入點，接著實作 pipelined PWL / shift-add base-2 / online softmax 驗證改進！）。
3. **最適合純 Survey（文獻充足性待 survey session 確認）**：**Topic A（Variable-Precision / Bit-Fusion / Bit-Serial AI Accelerators）** 或 **Topic C（Hardware Softmax for Transformers）**
   - 理由：Topic A 在單 PE 層級的 FPGA 實驗較容易受 DSP48E1 硬體原語主導，完整展示 Bit-Fusion / Stripes / Loom / Pragmatic 等架構差異往往需要完整陣列與多層 SRAM 系統模型，因此若組員偏向文獻架構分析，Topic A 非常適合以 Survey 為主（輔以本次 PoC 的 A0/A1/A2 數據作為實作佐證）。
