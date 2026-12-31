#!/usr/bin/env python3
"""
RV32I Assembler, Golden Instruction Set Simulator (ISS), and Co-Verification Suite.
Compiles directed + constrained-random RV32I programs, executes them on both the
Python golden ISS and the Icarus Verilog RTL simulation, and checks bit-exact
register, memory, and MMIO signature equivalence.
"""
import os
import random
import subprocess
import sys
import tempfile

MMIO_HALT_ADDR = 0x0000FFF0


# =============================================================================
# RV32I Instruction Encoders
# =============================================================================
def mask(val, bits):
    return val & ((1 << bits) - 1)


def enc_r(funct7, rs2, rs1, funct3, rd, opcode=0x33):
    return ((mask(funct7, 7) << 25) | (mask(rs2, 5) << 20) |
            (mask(rs1, 5) << 15) | (mask(funct3, 3) << 12) |
            (mask(rd, 5) << 7) | mask(opcode, 7))


def enc_i(imm, rs1, funct3, rd, opcode=0x13):
    return ((mask(imm, 12) << 20) | (mask(rs1, 5) << 15) |
            (mask(funct3, 3) << 12) | (mask(rd, 5) << 7) | mask(opcode, 7))


def enc_s(imm, rs2, rs1, funct3, opcode=0x23):
    im = mask(imm, 12)
    return (((im >> 5) << 25) | (mask(rs2, 5) << 20) | (mask(rs1, 5) << 15) |
            (mask(funct3, 3) << 12) | ((im & 0x1F) << 7) | mask(opcode, 7))


def enc_b(imm, rs2, rs1, funct3, opcode=0x63):
    im = mask(imm, 13)
    b12 = (im >> 12) & 1
    b10_5 = (im >> 5) & 0x3F
    b4_1 = (im >> 1) & 0xF
    b11 = (im >> 11) & 1
    return ((b12 << 31) | (b10_5 << 25) | (mask(rs2, 5) << 20) |
            (mask(rs1, 5) << 15) | (mask(funct3, 3) << 12) |
            (b4_1 << 8) | (b11 << 7) | mask(opcode, 7))


def enc_u(imm20, rd, opcode):
    return (mask(imm20, 20) << 12) | (mask(rd, 5) << 7) | mask(opcode, 7)


def enc_j(imm, rd, opcode=0x6F):
    im = mask(imm, 21)
    b20 = (im >> 20) & 1
    b10_1 = (im >> 1) & 0x3FF
    b11 = (im >> 11) & 1
    b19_12 = (im >> 12) & 0xFF
    return ((b20 << 31) | (b10_1 << 21) | (b11 << 20) |
            (b19_12 << 12) | (mask(rd, 5) << 7) | mask(opcode, 7))


# Shorthand ISA helpers
ADD   = lambda rd, r1, r2: enc_r(0x00, r2, r1, 0, rd)
SUB   = lambda rd, r1, r2: enc_r(0x20, r2, r1, 0, rd)
SLL   = lambda rd, r1, r2: enc_r(0x00, r2, r1, 1, rd)
SLT   = lambda rd, r1, r2: enc_r(0x00, r2, r1, 2, rd)
SLTU  = lambda rd, r1, r2: enc_r(0x00, r2, r1, 3, rd)
XOR   = lambda rd, r1, r2: enc_r(0x00, r2, r1, 4, rd)
SRL   = lambda rd, r1, r2: enc_r(0x00, r2, r1, 5, rd)
SRA   = lambda rd, r1, r2: enc_r(0x20, r2, r1, 5, rd)
OR    = lambda rd, r1, r2: enc_r(0x00, r2, r1, 6, rd)
AND   = lambda rd, r1, r2: enc_r(0x00, r2, r1, 7, rd)

ADDI  = lambda rd, r1, imm: enc_i(imm, r1, 0, rd, 0x13)
SLTI  = lambda rd, r1, imm: enc_i(imm, r1, 2, rd, 0x13)
SLTIU = lambda rd, r1, imm: enc_i(imm, r1, 3, rd, 0x13)
XORI  = lambda rd, r1, imm: enc_i(imm, r1, 4, rd, 0x13)
ORI   = lambda rd, r1, imm: enc_i(imm, r1, 6, rd, 0x13)
ANDI  = lambda rd, r1, imm: enc_i(imm, r1, 7, rd, 0x13)
SLLI  = lambda rd, r1, sh:  enc_i(sh & 0x1F, r1, 1, rd, 0x13)
SRLI  = lambda rd, r1, sh:  enc_i(sh & 0x1F, r1, 5, rd, 0x13)
SRAI  = lambda rd, r1, sh:  enc_i((0x20 << 5) | (sh & 0x1F), r1, 5, rd, 0x13)

LB    = lambda rd, r1, imm: enc_i(imm, r1, 0, rd, 0x03)
LH    = lambda rd, r1, imm: enc_i(imm, r1, 1, rd, 0x03)
LW    = lambda rd, r1, imm: enc_i(imm, r1, 2, rd, 0x03)
LBU   = lambda rd, r1, imm: enc_i(imm, r1, 4, rd, 0x03)
LHU   = lambda rd, r1, imm: enc_i(imm, r1, 5, rd, 0x03)

SB    = lambda r2, r1, imm: enc_s(imm, r2, r1, 0, 0x23)
SH    = lambda r2, r1, imm: enc_s(imm, r2, r1, 1, 0x23)
SW    = lambda r2, r1, imm: enc_s(imm, r2, r1, 2, 0x23)

BEQ   = lambda r1, r2, imm: enc_b(imm, r2, r1, 0, 0x63)
BNE   = lambda r1, r2, imm: enc_b(imm, r2, r1, 1, 0x63)
BLT   = lambda r1, r2, imm: enc_b(imm, r2, r1, 4, 0x63)
BGE   = lambda r1, r2, imm: enc_b(imm, r2, r1, 5, 0x63)
BLTU  = lambda r1, r2, imm: enc_b(imm, r2, r1, 6, 0x63)
BGEU  = lambda r1, r2, imm: enc_b(imm, r2, r1, 7, 0x63)

LUI   = lambda rd, imm20:   enc_u(imm20, rd, 0x37)
AUIPC = lambda rd, imm20:   enc_u(imm20, rd, 0x17)
JAL   = lambda rd, imm:     enc_j(imm, rd, 0x6F)
JALR  = lambda rd, r1, imm: enc_i(imm, r1, 0, rd, 0x67)
NOP   = lambda:             ADDI(0, 0, 0)


def halt_sequence(sig_reg):
    """Write sig_reg to MMIO_HALT_ADDR (0x0000_FFF0) and spin."""
    return [
        LUI(31, 0x00010),       # x31 = 0x0001_0000
        SW(sig_reg, 31, -16),   # [0x0000_FFF0] = x[sig_reg]
        JAL(0, 0),              # Infinite halt loop
    ]


# =============================================================================
# Golden RV32I Instruction Set Simulator (ISS)
# =============================================================================
def sext(val, bits):
    val &= (1 << bits) - 1
    if val & (1 << (bits - 1)):
        val -= (1 << bits)
    return val


def run_golden_iss(prog, max_steps=20000):
    regs = [0] * 32
    dmem = [0] * 1024
    pc = 0
    halted = False
    sig = 0

    for _ in range(max_steps):
        idx = (pc >> 2) & 0x3FF
        ins = prog[idx] if idx < len(prog) else 0x00000013
        op = ins & 0x7F
        rd = (ins >> 7) & 0x1F
        f3 = (ins >> 12) & 0x7
        r1 = (ins >> 15) & 0x1F
        r2 = (ins >> 20) & 0x1F
        f7 = (ins >> 25) & 0x7F

        imm_i = sext(ins >> 20, 12)
        imm_s = sext(((ins >> 25) << 5) | ((ins >> 7) & 0x1F), 12)
        imm_b = sext((((ins >> 31) & 1) << 12) | (((ins >> 7) & 1) << 11) |
                     (((ins >> 25) & 0x3F) << 5) | (((ins >> 8) & 0xF) << 1), 13)
        imm_u = ins & 0xFFFFF000
        imm_j = sext((((ins >> 31) & 1) << 20) | (((ins >> 12) & 0xFF) << 12) |
                     (((ins >> 20) & 1) << 11) | (((ins >> 21) & 0x3FF) << 1), 21)

        next_pc = (pc + 4) & 0xFFFFFFFF
        v1 = regs[r1]
        v2 = regs[r2]
        s1 = sext(v1, 32)
        s2 = sext(v2, 32)

        if op == 0x37:  # LUI
            regs[rd] = imm_u & 0xFFFFFFFF
        elif op == 0x17:  # AUIPC
            regs[rd] = (pc + imm_u) & 0xFFFFFFFF
        elif op == 0x6F:  # JAL
            regs[rd] = next_pc
            next_pc = (pc + imm_j) & 0xFFFFFFFF
        elif op == 0x67:  # JALR
            regs[rd] = next_pc
            next_pc = (v1 + imm_i) & 0xFFFFFFFE
        elif op == 0x63:  # BRANCH
            taken = (
                (f3 == 0 and v1 == v2) or
                (f3 == 1 and v1 != v2) or
                (f3 == 4 and s1 < s2) or
                (f3 == 5 and s1 >= s2) or
                (f3 == 6 and v1 < v2) or
                (f3 == 7 and v1 >= v2)
            )
            if taken:
                next_pc = (pc + imm_b) & 0xFFFFFFFF
        elif op == 0x03:  # LOAD
            addr = (v1 + imm_i) & 0xFFFFFFFF
            w = sig if addr == MMIO_HALT_ADDR else dmem[(addr >> 2) & 0x3FF]
            bo = addr & 3
            byte_val = (w >> (bo * 8)) & 0xFF
            half_val = (w >> (16 if (bo & 2) else 0)) & 0xFFFF
            if f3 == 0:
                regs[rd] = sext(byte_val, 8) & 0xFFFFFFFF
            elif f3 == 1:
                regs[rd] = sext(half_val, 16) & 0xFFFFFFFF
            elif f3 == 2:
                regs[rd] = w
            elif f3 == 4:
                regs[rd] = byte_val
            elif f3 == 5:
                regs[rd] = half_val
        elif op == 0x23:  # STORE
            addr = (v1 + imm_s) & 0xFFFFFFFF
            if addr == MMIO_HALT_ADDR:
                halted = True
                sig = v2
                regs[0] = 0
                break
            widx = (addr >> 2) & 0x3FF
            bo = addr & 3
            w = dmem[widx]
            if f3 == 0:  # SB
                w = (w & ~(0xFF << (bo * 8))) | ((v2 & 0xFF) << (bo * 8))
            elif f3 == 1:  # SH
                sh = 16 if (bo & 2) else 0
                w = (w & ~(0xFFFF << sh)) | ((v2 & 0xFFFF) << sh)
            elif f3 == 2:  # SW
                w = v2 & 0xFFFFFFFF
            dmem[widx] = w
        elif op == 0x13:  # ALUI
            sh = imm_i & 0x1F
            if f3 == 0:
                regs[rd] = (v1 + imm_i) & 0xFFFFFFFF
            elif f3 == 2:
                regs[rd] = 1 if s1 < imm_i else 0
            elif f3 == 3:
                regs[rd] = 1 if v1 < (imm_i & 0xFFFFFFFF) else 0
            elif f3 == 4:
                regs[rd] = (v1 ^ (imm_i & 0xFFFFFFFF)) & 0xFFFFFFFF
            elif f3 == 6:
                regs[rd] = (v1 | (imm_i & 0xFFFFFFFF)) & 0xFFFFFFFF
            elif f3 == 7:
                regs[rd] = (v1 & (imm_i & 0xFFFFFFFF)) & 0xFFFFFFFF
            elif f3 == 1:
                regs[rd] = (v1 << sh) & 0xFFFFFFFF
            elif f3 == 5:
                regs[rd] = ((s1 >> sh) & 0xFFFFFFFF) if (f7 & 0x20) else ((v1 >> sh) & 0xFFFFFFFF)
        elif op == 0x33:  # ALU
            sh = v2 & 0x1F
            if f3 == 0:
                regs[rd] = ((v1 - v2) if (f7 & 0x20) else (v1 + v2)) & 0xFFFFFFFF
            elif f3 == 1:
                regs[rd] = (v1 << sh) & 0xFFFFFFFF
            elif f3 == 2:
                regs[rd] = 1 if s1 < s2 else 0
            elif f3 == 3:
                regs[rd] = 1 if v1 < v2 else 0
            elif f3 == 4:
                regs[rd] = (v1 ^ v2) & 0xFFFFFFFF
            elif f3 == 5:
                regs[rd] = ((s1 >> sh) & 0xFFFFFFFF) if (f7 & 0x20) else ((v1 >> sh) & 0xFFFFFFFF)
            elif f3 == 6:
                regs[rd] = (v1 | v2) & 0xFFFFFFFF
            elif f3 == 7:
                regs[rd] = (v1 & v2) & 0xFFFFFFFF

        regs[0] = 0
        pc = next_pc

    return halted, sig, regs, dmem


# =============================================================================
# Directed Test Suite
# =============================================================================
def prog_fibonacci():
    """Compute F(20) = 6765 iteratively and store sequence in DMEM."""
    p = [
        ADDI(1, 0, 0),       # x1 = a = 0
        ADDI(2, 0, 1),       # x2 = b = 1
        ADDI(3, 0, 20),      # x3 = n = 20
        ADDI(4, 0, 0),       # x4 = i = 0
        ADDI(5, 0, 0),       # x5 = mem ptr = 0
        # loop (PC=20):
        SW(1, 5, 0),         # mem[i] = a
        ADD(6, 1, 2),        # next = a + b
        ADDI(1, 2, 0),       # a = b
        ADDI(2, 6, 0),       # b = next
        ADDI(5, 5, 4),       # ptr += 4
        ADDI(4, 4, 1),       # i += 1
        BLT(4, 3, -24),      # if i < 20 goto loop (PC=20)
        SW(1, 5, 0),         # store F(20)
    ] + halt_sequence(1)
    return p


def prog_hazard_forwarding():
    """Torture test: back-to-back EX-EX, MEM-EX, WB-ID forwarding & load-use stalls."""
    p = [
        ADDI(1, 0, 10),
        ADD(2, 1, 1),        # EX-EX fwd -> 20
        ADD(3, 2, 1),        # EX-EX (x2) + MEM-EX (x1) -> 30
        ADD(4, 3, 2),        # EX-EX (x3) + MEM-EX (x2) -> 50
        SUB(5, 4, 1),        # EX-EX (x4) + WB-ID (x1) -> 40
        SW(5, 0, 0),         # Store forwarded x5=40 to DMEM[0]
        LW(6, 0, 0),         # Load x6=40
        ADD(7, 6, 5),        # Load-use hazard on x6! -> 80
        SW(7, 0, 4),         # Store forwarded x7=80 to DMEM[1]
        LW(8, 0, 4),         # Load x8=80
        SUB(9, 8, 6),        # Load-use hazard on x8! -> 40
        XOR(10, 9, 7),       # 40 ^ 80 = 120
        SLLI(11, 10, 3),     # 960
        SRAI(12, 11, 2),     # 240
        ADDI(13, 0, -16),    # -16
        SRAI(14, 13, 2),     # -4 (arithmetic shift preserves sign)
        SRLI(15, 13, 28),    # 15 (logical shift zero-fills)
        ADD(16, 12, 14),     # 236
        ADD(16, 16, 15),     # 251
    ] + halt_sequence(16)
    return p


def prog_load_store_subword():
    """Verify LB/LH/LW/LBU/LHU and SB/SH/SW across all byte offsets & sign extensions."""
    p = [
        LUI(1, 0xDEADB),
        ORI(1, 1, 0x0EF),    # x1 = 0xDEADB0EF
        SW(1, 0, 0),
        LB(2, 0, 0),         # 0xFFFFFFEF
        LBU(3, 0, 0),        # 0x000000EF
        LB(4, 0, 1),         # 0xFFFFFFB0
        LBU(5, 0, 1),        # 0x000000B0
        LH(6, 0, 0),         # 0xFFFFB0EF
        LHU(7, 0, 0),        # 0x0000B0EF
        LH(8, 0, 2),         # 0xFFFFDEAD
        LHU(9, 0, 2),        # 0x0000DEAD
        ADDI(10, 0, 0x5A),
        SB(10, 0, 4),        # DMEM[1] byte 0 = 0x5A
        ADDI(11, 0, 0x7F),
        SB(11, 0, 5),        # DMEM[1] byte 1 = 0x7F
        LUI(12, 0x00001),
        ADDI(12, 12, 0x234),
        SH(12, 0, 6),        # DMEM[1] upper half = 0x1234
        LW(13, 0, 4),        # Expected 0x12347F5A
        XOR(14, 13, 6),
    ] + halt_sequence(14)
    return p


def prog_jal_jalr_calls():
    """Test JAL/JALR subroutine call/return, AUIPC, and JAL link forwarding."""
    p = [
        ADDI(10, 0, 7),      # 0: arg a0 = 7
        ADDI(11, 0, 13),     # 4: arg a1 = 13
        JAL(1, 20),          # 8: call add_double at PC=28; x1 = 12
        ADD(12, 10, 1),      # 12: verify x1 (ra) + returned a0
        AUIPC(13, 0),        # 16: x13 = 16
        ADD(14, 12, 13),     # 20: final sig
        JAL(0, 20),          # 24: jump to halt at PC=44
        # add_double (PC=28): returns (a0 + a1) * 2
        ADD(10, 10, 11),     # 28: a0 = 20
        SLLI(10, 10, 1),     # 32: a0 = 40
        JALR(0, 1, 0),       # 36: return to x1 (PC=12)
        NOP(),               # 40
    ] + halt_sequence(14)    # 44
    return p


def prog_bubble_sort():
    """Sort an 8-element signed array in DMEM using nested branches (branch predictor stress)."""
    vals = [42, -7, 19, 0, 105, -33, 8, 19]
    p = []
    # Store initial array into DMEM[0..7]
    for idx, v in enumerate(vals):
        p.append(ADDI(1, 0, v))
        p.append(SW(1, 0, idx * 4))
    # Outer loop: x2 = i (0..6), x3 = 7
    p.append(ADDI(2, 0, 0))
    p.append(ADDI(3, 0, 7))
    outer_pc = len(p) * 4
    p.append(ADDI(4, 0, 0))          # j = 0
    p.append(SUB(5, 3, 2))           # limit = 7 - i
    inner_pc = len(p) * 4
    p.append(SLLI(6, 4, 2))          # addr = j * 4
    p.append(LW(7, 6, 0))            # a = arr[j]
    p.append(LW(8, 6, 4))            # b = arr[j+1]
    p.append(BGE(8, 7, 12))          # if b >= a, skip swap (skip 2 stores -> +12)
    p.append(SW(8, 6, 0))            # arr[j] = b
    p.append(SW(7, 6, 4))            # arr[j+1] = a
    p.append(ADDI(4, 4, 1))          # j++
    p.append(BLT(4, 5, inner_pc - len(p) * 4))
    p.append(ADDI(2, 2, 1))          # i++
    p.append(BLT(2, 3, outer_pc - len(p) * 4))
    # Checksum of sorted array
    p.append(LW(10, 0, 0))           # min = -33
    p.append(LW(11, 0, 28))          # max = 105
    p.append(ADD(12, 10, 11))        # 72
    p += halt_sequence(12)
    return p


def prog_branch_loop_bp():
    """64-iteration loop to measure 2-bit BHT + BTB branch prediction accuracy."""
    p = [
        ADDI(1, 0, 0),       # sum = 0
        ADDI(2, 0, 1),       # i = 1
        ADDI(3, 0, 65),      # limit = 65
        # loop (PC=12):
        ADD(1, 1, 2),        # sum += i
        ADDI(2, 2, 1),       # i++
        BNE(2, 3, -8),       # branch back to PC=12
    ] + halt_sequence(1)     # expected sum = 64*65/2 = 2080
    return p


def prog_random(seed, n_ins=80):
    """Generate a constrained-random RV32I ALU/MEM/forward-branch program."""
    rng = random.Random(seed)
    p = []
    # Seed registers x1..x8 with random immediates
    for r in range(1, 9):
        p.append(ADDI(r, 0, rng.randint(-512, 511)))

    alu_ops = [ADD, SUB, SLL, SLT, SLTU, XOR, SRL, SRA, OR, AND]
    alui_ops = [ADDI, SLTI, SLTIU, XORI, ORI, ANDI]
    shift_ops = [SLLI, SRLI, SRAI]

    i = 0
    while i < n_ins:
        kind = rng.choice(["alu", "alui", "shift", "mem", "branch"])
        rd = rng.randint(1, 15)
        r1 = rng.randint(0, 15)
        r2 = rng.randint(0, 15)
        if kind == "alu":
            p.append(rng.choice(alu_ops)(rd, r1, r2))
        elif kind == "alui":
            p.append(rng.choice(alui_ops)(rd, r1, rng.randint(-256, 255)))
        elif kind == "shift":
            p.append(rng.choice(shift_ops)(rd, r1, rng.randint(0, 31)))
        elif kind == "mem":
            slot = rng.randint(0, 15) * 4
            if rng.random() < 0.5:
                p.append(SW(r2, 0, slot))
            else:
                p.append(LW(rd, 0, slot))
        else:
            # Forward-only branch (+8 bytes, skipping 1 instruction) to guarantee termination
            br = rng.choice([BEQ, BNE, BLT, BGE, BLTU, BGEU])
            p.append(br(r1, r2, 8))
            p.append(ADD(rd, r1, r2))
            i += 1
        i += 1

    # Fold x1..x15 into x20 for final signature
    p.append(ADDI(20, 0, 0))
    for r in range(1, 16):
        p.append(XOR(20, 20, r))
    p += halt_sequence(20)
    return p


# =============================================================================
# Runner
# =============================================================================
def run_rtl(sim_bin, prog, vcd_path=None):
    with tempfile.NamedTemporaryFile("w", suffix=".hex", delete=False) as tf:
        for w in prog:
            tf.write(f"{w & 0xFFFFFFFF:08x}\n")
        hex_path = tf.name
    try:
        cmd = ["vvp", sim_bin, f"+HEX={hex_path}", "+MAX_CYCLES=20000"]
        if vcd_path:
            cmd.append(f"+VCD={vcd_path}")
        res = subprocess.run(cmd, capture_output=True, text=True, check=True)
    finally:
        os.unlink(hex_path)

    status = None
    sig = 0
    perf = {}
    regs = [0] * 32
    dmem = [0] * 32
    for line in res.stdout.splitlines():
        if line.startswith("STATUS="):
            status = line.split("=", 1)[1].strip()
        elif line.startswith("SIG="):
            sig = int(line.split("=", 1)[1].strip(), 16)
        elif line.startswith("PERF "):
            for tok in line.split()[1:]:
                k, v = tok.split("=")
                perf[k] = int(v)
        elif line.startswith("REG x"):
            lhs, rhs = line[5:].split("=")
            regs[int(lhs)] = int(rhs, 16)
        elif line.startswith("MEM "):
            lhs, rhs = line[4:].split("=")
            dmem[int(lhs)] = int(rhs, 16)
    return status, sig, perf, regs, dmem


def main():
    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    rtl_dir = os.path.join(repo_root, "rtl")
    tb_file = os.path.join(repo_root, "tb", "tb_rv32i_soc.v")
    sim_bin = os.path.join(repo_root, "sim_rv32i.vvp")

    rtl_files = [
        "rv32i_alu.v", "rv32i_regfile.v", "rv32i_branch_pred.v",
        "rv32i_hazard_unit.v", "rv32i_lsu.v", "rv32i_core.v", "rv32i_soc_top.v"
    ]
    cmd = ["iverilog", "-g2012", "-Wall", "-I", rtl_dir, "-o", sim_bin, tb_file] + \
          [os.path.join(rtl_dir, f) for f in rtl_files]
    subprocess.run(cmd, check=True)

    tests = [
        ("directed_fibonacci_20", prog_fibonacci()),
        ("directed_hazard_forwarding", prog_hazard_forwarding()),
        ("directed_load_store_subword", prog_load_store_subword()),
        ("directed_jal_jalr_calls", prog_jal_jalr_calls()),
        ("directed_bubble_sort_8", prog_bubble_sort()),
        ("directed_branch_loop_64", prog_branch_loop_bp()),
    ]
    for s in range(1, 26):
        tests.append((f"random_fuzzer_seed_{s:02d}", prog_random(seed=1000 + s)))

    passed = 0
    total_cycles = 0
    total_instret = 0
    total_branches = 0
    total_mispred = 0

    print(f"{'Test Name':<30} {'Status':<8} {'Cycles':>7} {'Instret':>8} {'IPC':>6} {'BP Acc':>8}")
    print("-" * 74)
    for name, prog in tests:
        g_halt, g_sig, g_regs, g_dmem = run_golden_iss(prog)
        r_status, r_sig, perf, r_regs, r_dmem = run_rtl(sim_bin, prog)

        ok = (
            g_halt and (r_status == "HALTED") and
            (g_sig == r_sig) and
            all(g_regs[i] == r_regs[i] for i in range(1, 32)) and
            all(g_dmem[i] == r_dmem[i] for i in range(32))
        )
        if not ok:
            print(f"FAIL: {name}")
            print(f"  Golden halt={g_halt} sig={g_sig:08x} | RTL status={r_status} sig={r_sig:08x}")
            for i in range(1, 32):
                if g_regs[i] != r_regs[i]:
                    print(f"  REG x{i}: golden={g_regs[i]:08x} rtl={r_regs[i]:08x}")
            for i in range(32):
                if g_dmem[i] != r_dmem[i]:
                    print(f"  MEM[{i}]: golden={g_dmem[i]:08x} rtl={r_dmem[i]:08x}")
            sys.exit(1)

        cyc = perf.get("cycles", 1)
        ins = perf.get("instret", 0)
        br = perf.get("branches", 0)
        mp = perf.get("mispredicts", 0)
        ipc = ins / cyc if cyc else 0.0
        bp_acc = (100.0 * (br - mp) / br) if br else 100.0
        if name.startswith("directed_"):
            print(f"{name:<30} {'PASS':<8} {cyc:>7} {ins:>8} {ipc:>6.3f} {bp_acc:>7.1f}%")
        passed += 1
        total_cycles += cyc
        total_instret += ins
        total_branches += br
        total_mispred += mp

    if os.path.exists(sim_bin):
        os.unlink(sim_bin)

    print("-" * 74)
    print(f"ALL {passed}/{len(tests)} TESTS PASSED (6 directed + 25 constrained-random RV32I programs)")
    print(f"Aggregate: cycles={total_cycles}, instret={total_instret}, "
          f"avg_IPC={total_instret/total_cycles:.3f}, "
          f"overall_BP_acc={100.0*(total_branches-total_mispred)/max(1,total_branches):.2f}%")


if __name__ == "__main__":
    main()
