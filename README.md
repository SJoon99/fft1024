# fft1024

Synthesizable **1024-point radix-2 DIT FFT in VHDL** for Xilinx Zynq, with a
**self-checking VHDL testbench** (no Python or external golden data required)
and a **bit-exact Python mirror** used to verify the algorithm.

```
input (natural)  -->  [bit-reverse load]  -->  [10 stages of radix-2 DIT]
                                                     |
                                                     v
                                            output (natural, /N scaled)
```

---

## Quick start

```bash
# Open-source path (GHDL)
sudo apt-get install -y ghdl gtkwave   # Ubuntu/Debian
make                                    # analyze + elaborate + run TB
make wave && gtkwave fft1024.vcd        # waveform

# Vivado XSIM path
xvhdl --2008 fft1024_pkg.vhd fft1024.vhd fft1024_tb.vhd
xelab -debug typical fft1024_tb -s fft_sim
xsim fft_sim -R

# Verify algorithm without any HDL simulator (bit-exact Python mirror)
python3 verify_python.py
```

Expected `make` output:

```
=== Test 1: impulse response ===
  per-bin mag range: min=31 max=31 (expected ~32)
  Test 1: PASS
=== Test 2: single tone at bin 64 (amplitude 0.5) ===
  peak: bin=64 mag=8188 (expected bin 64 or 960, mag ~ 8000)
  Test 2: PASS
=== Simulation finished ===
```

---

## Repository layout

```
fft1024/
├── fft1024_pkg.vhd         # types, Q1.15 helpers, twiddle ROM (cos/sin @ elab)
├── fft1024.vhd             # top FFT: FSM + ping-pong RAM + 1 butterfly
├── fft1024_tb.vhd          # self-checking testbench (impulse + single-tone)
├── Makefile                # GHDL targets (sim, wave, clean)
├── verify_python.py        # bit-exact Python mirror of the VHDL math
├── README.md               # this file
└── docs/
    └── design-journey.md   # deep-interview spec, decisions, transcript
```

---

## Design parameters

| Parameter            | Value |
|----------------------|-------|
| FFT size             | 1024 (10 stages, radix-2) |
| Algorithm            | DIT (decimation-in-time), in-place, ping-pong |
| Data format          | Q1.15 signed complex (16-bit real + 16-bit imag) |
| Twiddle format       | Q1.15 signed complex, 512-entry ROM |
| Scaling              | Per-stage right shift by 1 → total `/N` (i.e. `/1024`) |
| Input order          | natural (bit-reversed write-side) |
| Output order         | natural |
| Throughput           | 1 sample/clk during load and unload |
| Latency per frame    | load 1024 + compute ~15,400 + unload 1024 ≈ **17.5 k cycles** |
| Cycles per butterfly | 3 (R / M / W) |
| At 100 MHz           | ~175 µs per 1024-point frame |

---

## Interface (simple valid/ready, NOT AXI-Stream)

```
                +---------------------------+
   clk     ---->|                           |---->  done
   rst     ---->|         fft1024           |
   start   ---->|                           |---->  out_data    (complex_t)
                |                           |---->  out_valid
   in_data ---->|                           |---->  out_index   (0..1023)
   in_valid--->>|                           |
   in_ready<<---|                           |
                +---------------------------+
```

Operation:
1. Assert `rst` for a few cycles, then deassert.
2. Pulse `start='1'` for one cycle.
3. Drive 1024 samples on `in_data` with `in_valid='1'` (one sample/clock).
4. Wait for `done='1'`; meanwhile `out_data` / `out_valid` stream 1024 bins in
   natural order. `out_index` indicates the current bin.

For Zynq PS-DMA integration, wrap with a thin **AXI4-Stream** shim
(`tvalid` / `tready` / `tlast` / `tdata`). Deferred — see roadmap.

---

## Architecture

### Datapath (per butterfly, 3 cycles)

```
Cycle R:  a_reg <- src[i]               (combinational read)
          b_reg <- src[j]               (combinational read)
          w_reg <- TWIDDLE_ROM[k*wstr]
Cycle M:  t_reg <- complex_mul(b_reg, w_reg)
Cycle W:  dst[i] <- (a_reg + t_reg) / 2
          dst[j] <- (a_reg - t_reg) / 2
```

`complex_mul` performs `(a.re*b.re − a.im*b.im) + j(a.re*b.im + a.im*b.re)`,
then arithmetic-shifts the 33-bit accumulator right by 15 (Q1.30 → Q1.15).
`butt_add` / `butt_sub` shift right by 1 to budget for per-stage growth.

### Ping-pong storage

| `ping` | source bank | dest bank |
|--------|-------------|-----------|
| `0`    | `ram_a`     | `ram_b`   |
| `1`    | `ram_b`     | `ram_a`   |

Load always writes to `ram_a` (at bit-reversed addresses). Stage 0 reads from
`ram_a`. After each stage the ping flag toggles. After 10 stages (even count)
the result lives in `ram_a`, which the unload phase reads in natural order.

### Per-stage geometry LUTs (in `fft1024_pkg.vhd`)

| stage | half | block size | num blocks | twiddle stride |
|-------|------|------------|------------|----------------|
| 0     | 1    | 2          | 512        | 512            |
| 1     | 2    | 4          | 256        | 256            |
| 2     | 4    | 8          | 128        | 128            |
| 3     | 8    | 16         | 64         | 64             |
| 4     | 16   | 32         | 32         | 32             |
| 5     | 32   | 64         | 16         | 16             |
| 6     | 64   | 128        | 8          | 8              |
| 7     | 128  | 256        | 4          | 4              |
| 8     | 256  | 512        | 2          | 2              |
| 9     | 512  | 1024       | 1          | 1              |

---

## Verification status

| Layer                 | Tool          | Status |
|-----------------------|---------------|--------|
| Algorithm correctness | `verify_python.py` (bit-exact mirror) | **PASS** (impulse + single-tone) |
| VHDL compile + sim    | GHDL / Vivado XSIM | **Not run locally** (simulator not installed in the dev env where this was authored) — `make` is wired up and ready |
| Synthesis             | Vivado        | **Not run** (ballpark estimates below) |

### Python mirror (already passed)

```
=== Test 1: impulse response ===
  per-bin mag range: min=31 max=31 (expected ~32)
  Test 1: PASS
=== Test 2: single tone at bin 64 (amplitude 0.5) ===
  peak: bin=960 mag=8190 (bin 64 mag=8188)
  Test 2: PASS
OVERALL: PASS
```

The Python file mirrors the VHDL semantics exactly: 16-bit signed wrap-
truncate, arithmetic shift-right by 1 in `butt_add` / `butt_sub`, arithmetic
shift-right by 15 in `complex_mul`, DIT with bit-reversed input addressing,
ping-pong banks, the same LUTs.

### What `make` (GHDL) checks once a simulator is installed

- VHDL-2008 compile of all sources (`--std=08`).
- Self-checking testbench prints `Test 1: PASS` and `Test 2: PASS`.
- VCD dump (with `make wave`) for GTKWave inspection of the FSM,
  RAM reads/writes, and butterfly pipeline.

---

## Synthesis notes (Zynq-7020, Vivado defaults)

| Resource     | Estimate |
|--------------|----------|
| LUTs         | ~800 (BRAM mode) / ~1000 (distRAM mode) |
| FFs          | ~200     |
| DSP48E1      | 4        (one complex multiply = 4 × 16×16 signed) |
| BRAM18       | 2        (one per bank, if registered read) |
| Fmax         | 100 MHz comfortable; 150–200 MHz with registered RAM reads |

Memory inference depends on the read style. The current code uses
combinational reads from signal arrays; to force BRAM inference in Vivado,
add one pipeline stage on the read path (move `a_reg`/`b_reg` capture so
the synth tool sees a registered RAM output).

---

## Design journey (deep-interview-driven)

This repo was scoped through a Socratic deep-interview cycle. Three rounds of
targeted questions locked the load-bearing decisions; the rest were filled in
with explicit defaults. Full transcript + ambiguity scoring lives in
[`docs/design-journey.md`](docs/design-journey.md).

| Round | Component | Decision                                              |
|-------|-----------|-------------------------------------------------------|
| 0     | Topology  | 2 top-level components: FFT Core + Testbench          |
| 1     | FFT Core  | Custom radix-2 RTL (no Xilinx FFT LogiCORE wrapper)   |
| 2     | FFT Core  | 16-bit Q1.15, memory-based, 1 sample/clk              |
| 3     | Testbench | Self-checking VHDL (no Python/golden-data dependency) |
| ―     | defaults  | valid/ready interface, 100 MHz, per-stage `>>1` scaling |

Target platform was stated as **Xilinx Zynq** (7-series fabric assumed).

---

## Roadmap / known limitations

- **AXI4-Stream wrapper** for Zynq PS DMA (deferred from initial scope).
- **Rounding instead of truncation** in `butt_add` / `butt_sub` for ~1 LSB
  better noise floor (adds `+1` before shift).
- **Block-floating-point scaling** instead of fixed `>>1` per stage, for
  better SNR on small signals.
- **Saturation** in `complex_mul` for the `(−1.0)·(−1.0)` corner — Q1.15
  inputs keep it safe in practice, but external streams may need it.
- **Inverse FFT** mode (twiddle conjugate + final scaling change).
- **Vivado XDC** constraints for a specific Zynq part.

---

## License

MIT — do what you want, no warranty.
