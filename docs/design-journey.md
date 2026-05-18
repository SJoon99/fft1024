# Deep Interview Spec: 1024-point FFT in VHDL (with self-checking testbench)

## Metadata
- Interview ID: fft1024-vhdl-2026-05-16
- Rounds: 3 (early exit at user's request)
- Final Ambiguity Score: ~40% (threshold 20% not met)
- Type: greenfield
- Generated: 2026-05-17
- Threshold: 0.20
- Initial Context Summarized: no
- Status: BELOW_THRESHOLD_EARLY_EXIT — user explicitly requested file delivery
- Output directory: `/tmp/fft1024/`

## Clarity Breakdown
| Dimension        | Score | Weight | Weighted |
|------------------|-------|--------|----------|
| Goal Clarity     | 0.70  | 0.40   | 0.28     |
| Constraint Clarity | 0.55| 0.30   | 0.165    |
| Success Criteria | 0.50  | 0.30   | 0.15     |
| **Total Clarity** |      |        | **0.595** |
| **Ambiguity**     |      |        | **0.405** |

## Topology
| Component           | Status | Description                              | Coverage Note |
|---------------------|--------|------------------------------------------|---------------|
| FFT Core            | active | Synthesizable 1024-pt radix-2 DIT FFT    | `fft1024_pkg.vhd` + `fft1024.vhd` |
| Simulator/Testbench | active | Self-checking VHDL testbench, no Python  | `fft1024_tb.vhd` + `Makefile` |

## Goal
Deliver a synthesizable VHDL implementation of a 1024-point complex FFT and a
self-checking VHDL testbench under `/tmp/fft1024/`. The FFT must run on a Xilinx
Zynq fabric without depending on Xilinx FFT LogiCORE. The testbench must verify
correctness using only VHDL (no Python or external golden-data files).

## Constraints
- Target FPGA: Xilinx Zynq (7-series fabric assumed; Vivado synthesis flow).
- Data path: Q1.15 signed complex, 16-bit real + 16-bit imaginary.
- Architecture: memory-based with one reused radix-2 butterfly (NOT pipelined).
- Throughput: 1 sample/clock during load and unload phases.
- Scaling: per-stage right-shift-by-1 (total `/N` = `/1024`).
- Twiddle: 512-entry ROM, computed at elaboration via `ieee.math_real`.
- Interface: simple valid/ready handshake; AXI-Stream wrapper deferred.
- Simulator: VHDL-2008, GHDL primary, Vivado XSIM secondary.

## Non-Goals
- AXI4-Stream / AXI4-Lite wrappers (defer to Zynq integration phase).
- Floating-point or block-floating-point modes.
- Multi-channel / batch FFT.
- Inverse FFT (would require minor changes: conjugate twiddle or output scaling).
- Synthesis constraints / `.xdc` files for a specific Zynq part.
- Bitstream generation.

## Acceptance Criteria
- [x] All five deliverables exist under `/tmp/fft1024/`
      (`fft1024_pkg.vhd`, `fft1024.vhd`, `fft1024_tb.vhd`, `Makefile`, `README.md`).
- [ ] `make` (GHDL VHDL-2008) compiles all sources without errors.
- [ ] `make` runs the testbench and prints `Test 1: PASS` for the impulse test.
- [ ] `make` prints `Test 2: PASS` for the single-tone test (peak at bin 64 or 960).
- [ ] FFT module is synthesizable in Vivado for a Zynq-7000 part
      (~800 LUTs, ~4 DSP48, ~2 BRAM18 expected — not validated in this spec).

## Assumptions Exposed & Resolved
| Assumption | Challenge | Resolution |
|------------|-----------|------------|
| Custom RTL vs. wrap LogiCORE | Round 1 | Custom radix-2 DIT RTL |
| Data path width and architecture | Round 2 | 16-bit Q1.15, memory-based, 1 sample/clk |
| Verification approach (VHDL vs. Python golden) | Round 3 | Self-contained VHDL TB (no Python) |
| Interface protocol (AXI-Stream vs valid/ready) | Inferred default | Simple valid/ready; AXI shim deferred |
| Per-stage scaling | Inferred default | Right-shift-by-1 per stage; output = `DFT/N` |
| Output bin order | Inferred default | Natural order (bit-reversal at load via DIT) |
| Clock target | Inferred default | 100 MHz fabric clock |
| Acceptance tolerance for impulse | Inferred default | |re|+|im| in [12, 60] per bin |
| Acceptance for single tone | Inferred default | Peak bin ∈ {64, 960}, peak |mag| > 4000 |

## Technical Context
- Build: GHDL VHDL-2008 (`--std=08 --ieee=synopsys`). Falls back to Vivado XSIM
  with `xvhdl --2008` + `xelab` + `xsim`.
- Simulator stop time default: 2 ms (covers both tests with 100 MHz clock).
- Latency per frame: load 1024 + compute ~15,400 + unload 1024 ≈ 17,500 cycles
  ≈ 175 µs at 100 MHz.

## Ontology (Key Entities)
| Entity         | Type        | Fields                              | Relationships |
|----------------|-------------|-------------------------------------|---------------|
| `complex_t`    | core type   | re : signed(15..0), im : signed(15..0) | Used by all modules |
| `TWIDDLE_ROM`  | constant    | 512 complex_t entries               | Read by FFT core |
| `ram_a/ram_b`  | core state  | 1024 complex_t each (ping-pong)     | Internal to FFT core |
| Butterfly      | operator    | `(a, b, w) → (a+b·w, a−b·w) / 2`    | Invoked per stage |
| FFT Core       | top entity  | clk, rst, start/done, valid/ready   | Wraps RAM + butterfly + FSM |
| Testbench      | top entity  | drives DUT, captures `captured[]`    | Verifies impulse + tone |
| Zynq target    | external    | Vivado, 7-series fabric             | Synthesis context |

## Ontology Convergence
| Round | Entities | New | Changed | Stable | Stability |
|-------|----------|-----|---------|--------|-----------|
| 0     | 2 (FFT Core, Testbench) | 2 | 0 | 0 | N/A |
| 1     | 5 (+ Butterfly, Twiddle ROM, Zynq) | 3 | 0 | 2 | 40% |
| 2     | 7 (+ BRAM, Q1.15) | 2 | 0 | 5 | 71% |
| 3     | 7 (same) | 0 | 0 | 7 | 100% |

## Interview Transcript
<details>
<summary>Round 0..3 (early exit)</summary>

### Round 0 — Topology
**Q:** 2-component topology (FFT Core + Testbench), 맞나요?
**A:** "자이링스의 JYNQ를 사용할거야" — implicit acceptance of 2-component shape, target = Xilinx Zynq.

### Round 1 — FFT Core / Goal Clarity
**Q:** 직접 작성 vs Xilinx FFT LogiCORE 래핑 vs 하이브리드?
**A:** 직접 작성 (Custom radix-2 DIT RTL).
**Ambiguity:** 75.5%

### Round 2 — FFT Core / Constraints
**Q:** 데이터 폭/아키텍처/처리량 프로파일?
**A:** 16-bit 고정소수, 메모리 기반, 1 sample/clk.
**Ambiguity:** 70.5%

### Round 3 — Testbench / Success Criteria
**Q:** 자극+골든+허용오차+시뮬레이터 프로파일?
**A:** "VHDL로 작성해줘" → 해석: 자가검증 VHDL 테스트벤치 (Python/외부 의존성 없음).
**Ambiguity:** ~40.5% (threshold 20% not met)

### Early exit
User: "마저 진행해보줘 / 1024fft 결과와 파일을 받고 싶어 하시던데"
Decision: exit interview, write deliverables and spec with stated defaults for
unresolved items.
</details>
