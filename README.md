# RV32I 5-Stage Pipelined RISC-V Processor Core

[![CI](https://img.shields.io/badge/CI-Verilator%20%7C%20Icarus%20%7C%20Yosys-brightgreen)](.github/workflows/ci.yml)
[![ISA](https://img.shields.io/badge/ISA-RISC--V%20RV32I-blue)](rtl/rv32i_pkg.vh)
[![Lint](https://img.shields.io/badge/Verilator%20-Wall-0%20warnings-success)](#verification--synthesis-results)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

A clean, synthesizable **5-stage pipelined RISC-V (RV32I) processor core** written in modular Verilog, engineered with full data forwarding, load-use hazard stalling, a **64-entry 2-bit saturating Branch History Table (BHT) + Branch Target Buffer (BTB)**, byte-strobe Load/Store Unit, and hardware performance counters (`cycles`, `instret`, `stalls`, `branches`, `mispredicts`).

## Microarchitecture

```mermaid
flowchart LR
    IF["IF Stage<br/>PC + 64-Entry BHT/BTB"] --> ID["ID Stage<br/>RV32I Decoder + RegFile<br/>(WB-to-ID Bypass)"]
    ID --> EX["EX Stage<br/>32-bit ALU + Branch Unit<br/>+ EX/MEM & MEM/WB Fwd"]
    EX --> MEM["MEM Stage<br/>LSU (LB/LH/LW/LBU/LHU<br/>SB/SH/SW) + Byte Strobes"]
    MEM --> WB["WB Stage<br/>Writeback Mux +<br/>Perf Counters"]
    EX -. "Mispredict Redirect /<br/>BHT+BTB Update" .-> IF
    EX -. "Load-Use Stall / Flush" .-> ID
```

## Key Engineering Highlights
- **Full RV32I Base Integer ISA**: R/I/S/B/U/J formats, `LUI`, `AUIPC`, `JAL`, `JALR`, all 6 signed/unsigned branches, arithmetic/logical shifts (`SRA`/`SRL`/`SLL`), and sub-word loads/stores (`LB`/`LH`/`LW`/`LBU`/`LHU`/`SB`/`SH`/`SW`).
- **Hazard Resolution**: Priority EX-to-EX and MEM-to-EX forwarding (including `JAL`/`JALR` link-address forwarding), WB-to-ID internal register file bypass, single-cycle load-use hazard stall insertion, and synchronous EX-stage misprediction flushes.
- **Dynamic Branch Prediction**: 64-entry 2-bit saturating counter BHT paired with a tag-checked direct-mapped BTB, achieving **95.4% branch prediction accuracy** and **0.961 IPC** on loop-intensive workloads.
- **Golden ISS Co-Verification**: Custom Python RV32I assembler and ISA reference simulator (`scripts/rv32_verify.py`) verifying bit-exact register (`x1..x31`), data memory, and MMIO signature equivalence across **6 directed + 25 constrained-random programs**.

## Verification & Synthesis Results

| Metric / Benchmark | Verified Result | Tool / Method |
|---|---|---|
| Static Lint (`verilator --lint-only -Wall`) | **0 warnings, 0 errors** | Verilator 5.006 |
| Directed + Random Regression | **31 / 31 PASS** (3,166 retired instrs) | Icarus Verilog 11.0 + Python ISS |
| Loop Benchmark (`directed_branch_loop_64`) | **0.961 IPC**, **95.4% BP accuracy** | Hardware Perf Counters |
| Fibonacci (`directed_fibonacci_20`) | **0.949 IPC**, **85.7% BP accuracy** | Hardware Perf Counters |
| Logic Synthesis (`rv32i_core`) | **23,385 cells**, **5,585 FFs**, **0 latches** | Yosys 0.23 (`check -assert`) |

## Quickstart
```bash
make lint    # Run Verilator -Wall static lint
make sim     # Run 31-suite RTL vs Python Golden ISS co-verification
make synth   # Run Yosys synthesis & latch-free verification
make all     # Run full lint + simulation + synthesis pipeline
```

## Repository Structure
- `rtl/` — Synthesizable Verilog RTL (`rv32i_core.v`, `rv32i_alu.v`, `rv32i_regfile.v`, `rv32i_branch_pred.v`, `rv32i_hazard_unit.v`, `rv32i_lsu.v`, `rv32i_soc_top.v`)
- `tb/` — Self-checking SoC testbench (`tb_rv32i_soc.v`)
- `scripts/` — RV32I assembler, golden ISS, and co-verification regression suite (`rv32_verify.py`)
- `synth/` — Yosys synthesis script (`synth.ys`)
- `docs/` — Microarchitecture specification (`architecture.md`)
