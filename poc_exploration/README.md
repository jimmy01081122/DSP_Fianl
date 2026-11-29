# DSP in VLSI Design — FPGA PoC Exploration

工作目錄：`/home/a/dsp`  
遠端倉庫：`git@github.com:jimmy01081122/DSP_Fianl.git`

## 1. 已驗證實驗環境（P0）

| 項目 | 實測結果 |
|---|---|
| Host OS / WSL | Windows + WSL2 (`Ubuntu 22.04`, kernel `6.18.58.1-microsoft-standard-WSL2`) |
| Host RAM / Disk | 15.7 GB total RAM（WSL 分配 14 GB）；`C:` 可用 ~57 GB、`D:` 可用 ~170 GB |
| Vivado | `Vivado v2025.2 (64-bit)`（SW Build 6299465），安裝於 `D:\AMD\2025.2\Vivado`（唯讀執行） |
| 目標 Part | `xc7z020clg400-1`（PYNQ-Z2）— 已驗證支援合成、opt、place、route |
| Board Preset | 內建 board store 尚無 `*pynq*` preset；後續上板建立 Zynq PS BD 時將直接套用 PYNQ-Z2 PS7 參數或匯入 board files |
| 模擬器 | Vivado XSim 2025.2（`xvlog`/`xelab`/`xsim`）已驗證通過；另裝有 Icarus Verilog 11.0（`iverilog`/`vvp`） |
| Python | WSL `Python 3.10.12`（純標準函式庫即可執行 bit-accurate reference 與 float64 golden，不依賴外部套件） |

## 2. Vivado 安全呼叫機制

參考 `VIVADO_LAUNCH.md` 的跨環境經驗並針對本機調整：
- **Staging 於原生 NTFS**：`poc_exploration/common/run_xsim.sh` 與 `run_vivado.sh` 會將待跑 RTL/Tcl 複製到 `C:\Users\jimmy\dsp_vivado_tmp\` 執行，避免 UNC 路徑警告與 WSL 9P I/O 問題，且不寫入 `D:\AMD`。
- **Stdin 與工作目錄修正**：從 WSL 呼叫 `cmd.exe` / `powershell.exe` 必先 `cd /mnt/c` 並重定向 `< /dev/null`，避免卡住。
- **單例保護**：`run_vivado.sh` 透過 `/tmp/dsp_vivado.lock` 與 Windows `Get-Process vivado` 雙重檢查，確保本機 16 GB RAM 環境下一次只執行一個 Vivado。
- **回傳報表**：只將小型文字報表（`.rpt` / `.log`）與上板產物（`.bit` / `.hwh`）複製回 `/home/a/dsp`，大型中間檔留在 `C:\Users\jimmy\dsp_vivado_tmp\`。

## 3. 目錄結構

```text
poc_exploration/
  README.md
  common/
    run_xsim.sh
    run_vivado.sh
  a_variable_precision/
  b_systolic_dataflow/
  c_softmax/
  d_fft/
  summary.csv
  findings.md
```
