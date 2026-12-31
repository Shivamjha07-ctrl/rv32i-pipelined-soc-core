# RV32I Core Microarchitecture Specification

## Pipeline Stages
1. **IF (Instruction Fetch)**: Drives `imem_addr = pc`, queries the 64-entry BHT/BTB in parallel, and selects `pc_next` in strict priority order: `ex_redirect > stall_if > if_pred_taken > pc + 4`.
2. **ID (Instruction Decode)**: Decodes RV32I opcodes, generates sign-extended I/S/B/U/J immediates, and reads `rs1`/`rs2` from `rv32i_regfile` with internal WB-to-ID write-first bypass.
3. **EX (Execute)**: Resolves EX/MEM and MEM/WB data forwarding (including `pc+4` link forwarding for `JAL`/`JALR`), executes ALU operations and branch comparisons, resolves mispredictions, and updates the BHT/BTB.
4. **MEM (Memory Access)**: Generates aligned byte-enable strobes (`wstrb[3:0]`) and performs sign/zero extension for sub-word loads (`LB/LH/LBU/LHU`).
5. **WB (Writeback)**: Commits ALU, load, or link (`pc+4`) results to `x1..x31` and increments retired instruction performance counters.

## Memory Map (`rv32i_soc_top`)
- `0x0000_0000 – 0x0000_0FFF`: 4 KB Instruction ROM / Data SRAM
- `0x0000_FFF0`: MMIO Halt & Test Signature Register (writing terminates simulation and latches signature)
