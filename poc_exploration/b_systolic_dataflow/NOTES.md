# Topic B: Systolic Array Dataflow (4×4 OS vs 4×4 WS) — PoC Notes

## 1. 架構圖與資料流比較

```mermaid
flowchart LR
  subgraph B0["B0: 4x4 Output Stationary (OS)"]
    direction TB
    A0["Skewed A (West -> East)"] --> PE0["4x4 PE Mesh<br/>Stationary INT32 acc[r][c]"]
    B0in["Skewed B (North -> South)"] --> PE0
    PE0 --> D0["Row-wise Drain (4 cyc/tile) -> buf_C"]
  end

  subgraph B1["B1: 4x4 Weight Stationary (WS)"]
    direction TB
    W1["Preload B (North -> South, 4 cyc/tile)"] --> PE1["4x4 PE Mesh<br/>Stationary INT8 w[k][c]"]
    A1["Skewed A (West -> East)"] --> PE1
    P1["Skewed psum_in (0 or buf_C)"] --> PE1
    PE1 --> D1["Deskewed psum_out -> buf_C (accum across K-tiles)"]
  end
```

### 共同條件與對照規則
- **工作負載**：`C = A × B`，`A/B` 為 signed INT8、`C` 為 signed INT32，無 bias/activation。
- **硬體對齊**：固定 **4×4 = 16 個 PE**，相同 INT8×INT8+INT32 MAC 能力、相同 `buf_A`/`buf_B`/`buf_C` 片上 tile buffer 介面、相同 100 MHz (`10 ns`) OOC 時脈約束與 `xc7z020clg400-1`。
- **測試矩陣形狀**：`(4,4,4)`、`(4,4,16)`、`(8,8,8)`、`(2,4,8)`，每組形狀皆跑 5 組 directed corners + 100 組 seeded random（共 **420 組矩陣**，seed=`20261129`）。
- **計數驗證**：以硬體 RTL counter 實測 `total_cycles`、`compute_cycles`、`preload_cycles`、`drain_cycles`、`valid_macs`（每組均驗證精確等於 `M×N×K`）、`buf_a_reads`、`buf_b_reads`、`buf_c_reads`、`buf_c_writes` 與 `pe_link_transfers`。

## 2. 排程與資料重用分析

| 項目 | B0 (Output Stationary) | B1 (Weight Stationary) |
|---|---|---|
| **PE 內駐留資料** | INT32 累加器 `acc[r][c]`（跨整個 `K` 維度駐留） | INT8 權重 `w[k_loc][c]`（跨 `M` 維度駐留） |
| **外層 Tiling 順序** | `(m_tile, n_tile)`；單 tile 掃過完整 `K` | `(k_tile, n_tile)`；`cfg_retain_w=1` 時單次載入權重掃過完整 `M` |
| **Preload / Drain** | `preload = 0`；每 `(m,n)` tile 結束 drain 4 cyc + clear 1 cyc | 每 `(k,n)` tile preload 4 cyc；deskew 額外 1 cyc 尾段寫回 |
| **Partial Sum 流量** | `buf_c_reads = 0`，`buf_c_writes = M×N`（最低） | `K > 4` 時需跨 K-tile 讀寫 `buf_C` 累加 |
| **Weight 流量** | `buf_b_reads = K×N×ceil(M/4)`（每 M-tile 重讀 B） | `cfg_retain_w=1` 時 `buf_b_reads = K×N`（權重只讀一次） |

## 3. XSim 功能與 RTL 計數實測結果

- **驗證結果**：`TOPIC_B_SIM_PASS` — B0_OS **420/420**、B1_WS_retain **420/420**、B1_WS_noretain (`M=8`) **105/105** 全部 bit-exact（log: `b_systolic_dataflow/reports/xsim_topic_b.log`）。

| Shape `(M,N,K)` | Variant | Total Cyc | Compute Cyc | Preload | Drain | Valid MACs | PE Util (Compute) | PE Util (Total) | `buf_A` R | `buf_B` R | `buf_C` R/W | Inter-PE Xfer |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `(4,4,4)` | B0 OS | 15 | 10 | 0 | 4 | 64 | 40.0% | 26.7% | 16 | 16 | 0 / 16 | 96 |
| `(4,4,4)` | B1 WS (retain) | 15 | 10 | 4 | 1 | 64 | 40.0% | 26.7% | 16 | 16 | 0 / 16 | 120 |
| `(4,4,16)` | B0 OS | 27 | 22 | 0 | 4 | 256 | **72.7%** | **59.3%** | 64 | 64 | **0 / 16** | 384 |
| `(4,4,16)` | B1 WS (retain) | 60 | 40 | 16 | 4 | 256 | 40.0% | 26.7% | 64 | 64 | **48 / 64** | 576 |
| `(8,8,8)` | B0 OS | 76 | 56 | 0 | 16 | 512 | 57.1% | 42.1% | 128 | **128** | **0 / 64** | 768 |
| `(8,8,8)` | B1 WS (retain) | 76 | 56 | 16 | 4 | 512 | 57.1% | 42.1% | 128 | **64** | **64 / 128** | 960 |
| `(8,8,8)` | B1 WS (no-retain) | 120 | 80 | 32 | 8 | 512 | 40.0% | 26.7% | 128 | 128 | 64 / 128 | 1152 |
| `(2,4,8)` | B0 OS | 19 | 14 | 0 | 4 | 64 | 28.6% | 21.1% | 16 | 32 | 0 / 8 | 144 |
| `(2,4,8)` | B1 WS (retain) | 26 | 16 | 8 | 2 | 64 | 25.0% | 15.4% | 16 | 32 | 8 / 16 | 192 |

## 4. Post-Route 合成與時序結果（`xc7z020clg400-1`, 100 MHz）

| Variant | LUT | FF | DSP48 | BRAM36 | WNS (ns) | TNS (ns) | Unconstrained | Timing Met (100 MHz) | Critical Path (Post-Route) |
|---|---:|---:|---:|---:|---:|---:|---:|---|---|
| **B0 (4×4 OS)** | 5,233 | 2,955 | 0 | 0.0 | -1.077 | -66.773 | 0 | **FAIL** (~90.3 MHz est.) | `t_step_reg[3] -> g_row[2].g_col[0].u_pe/acc_out_reg[29]` (11.06 ns: 40.5% logic, 59.5% route) |
| **B1 (4×4 WS)** | 5,570 | 3,052 | 0 | 0.0 | -0.570 | -13.859 | 0 | **FAIL** (~94.6 MHz est.) | `t_step_reg[1] -> g_row[2].g_col[0].u_pe/psum_out_reg[29]` (10.55 ns: 41.5% logic, 58.5% route) |

> **重要實作觀察**：
> 1. **為何兩者皆為 `0 DSP`**：與 Topic A 相同，Vivado 2025.2 預設將 8×8 INT8 乘法器映射為 LUT 而非 DSP48E1，使 16 顆 PE + 3 個片上 FF buffer 合計使用約 5.2k–5.6k LUT（佔 XC7Z020 的 ~10%）。
> 2. **B1 (WS) 面積略高（+6.4% LUT, +3.3% FF）**：來自於跨 PE 傳遞 32-bit `psum`（對比 OS 傳遞 8-bit `B`）、權重 preload mux 與跨 K-tile 讀寫 `buf_C` 的控制邏輯。
> 3. **100 MHz Timing Fail 原因（保留實測，不以 100 MHz 虛報吞吐量）**：關鍵路徑完全一致——皆為 `t_step` 驅動 128-entry FF `buf_A` 組合讀出多工器（~6 ns routing）串接至邊界 PE 的 8×8 乘法與 32-bit 加法器。只需在 `buf_A`/`buf_B` 讀出端加一級邊界暫存器（skew register）或改用 BRAM/Distributed RAM 同步讀出即可輕鬆滿足 100 MHz。

## 5. 假設檢驗、限制與下一階段研究問題

- **核心發現**：
  1. `(4,4,4)` 單 tile 完全看不出 OS/WS 差異（兩者皆 15 cycles、26.7% 利用率），證實計劃書對 toy workload 的風險判斷。
  2. **深 `K`、小 `M`（`(4,4,16)`）**：OS 壓倒性勝出（27 vs 60 cycles，**2.22× 更快**，總利用率 59.3% vs 26.7%，且 `buf_C` 流量從 112 降到 16）。
  3. **多 tile 均衡矩陣（`(8,8,8)`）**：WS 啟用跨 M-tile weight retention 後總週期追平 OS（76 vs 76 cycles），並將 **`buf_B`（weight）讀取砍半（64 vs 128）**，代價是 `buf_C`（INT32 partial sum）讀寫增為 **3×（192 vs 64）**；若未啟用跨 M-tile retention，WS 會掉到 120 cycles（1.58× 慢於 OS）。
  4. **小 batch / 瘦矩陣（`(2,4,8)`）**：兩者皆受限於 PE 空間閒置（OS 21.1%、WS 15.4%），但 OS 省去 8 cycles weight preload 仍快 1.37×。
- **目前限制**：目前採片上 tile buffer（`buf_A`/`buf_B`/`buf_C`）量測 SRAM 存取次數，尚未接外部 DDR/AXI DMA，因此數據代表片上 buffer 流量而非 DDR 頻寬。
- **下一個最小研究問題**：針對大 `M`（如 `M=16, 32`）加入 **double-buffered weight preload（隱藏 preload 延遲）** 與 **參數化陣列大小（2×2 / 4×4 / 8×8）**，量化 OS/WS 的交叉點（crossover `M/K` ratio）。
