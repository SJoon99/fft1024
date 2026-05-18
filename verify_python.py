#!/usr/bin/env python3
"""
Bit-exact Python mirror of the VHDL fft1024 algorithm.

Same Q1.15 fixed-point semantics:
  - signed 16-bit re/im
  - butt_add/butt_sub: 17-bit add/sub then arithmetic shift right by 1
  - complex_mul: 32-bit products, 33-bit add/sub, arithmetic shift right by 15
  - DIT radix-2 with bit-reversed input addressing, ping-pong banks
  - 10 stages

If this script's results match what fft1024_tb.vhd expects to print,
the VHDL math is correct (modulo VHDL syntax, which GHDL would catch).
"""
import math


N = 1024
LOG2N = 10
W = 16
FRAC = W - 1  # 15


def sat16(x):
    """Wrap-truncate to signed 16-bit (no saturation, matches VHDL truncation)."""
    x &= 0xFFFF
    if x & 0x8000:
        x -= 0x10000
    return x


def asr(x, n):
    """Arithmetic shift right, preserves sign."""
    return x >> n if x >= 0 else -((-x + (1 << n) - 1) >> n)
    # Note: Python's >> on negatives is arithmetic; but to match VHDL exact
    # truncate-toward-minus-inf behavior of shift_right(signed), use plain >>.


def asr_v(x, n):
    """Matches VHDL `shift_right(signed, n)`: arithmetic, floors toward -inf."""
    return x >> n  # Python's >> on negative ints already floors toward -inf


def trunc_to(x, bits):
    """Truncate signed integer to `bits` bits (wrap)."""
    mask = (1 << bits) - 1
    x &= mask
    sign_bit = 1 << (bits - 1)
    if x & sign_bit:
        x -= (1 << bits)
    return x


def butt_add(a, b):
    sr = a[0] + b[0]  # 17-bit
    si = a[1] + b[1]
    return (trunc_to(asr_v(sr, 1), W), trunc_to(asr_v(si, 1), W))


def butt_sub(a, b):
    dr = a[0] - b[0]
    di = a[1] - b[1]
    return (trunc_to(asr_v(dr, 1), W), trunc_to(asr_v(di, 1), W))


def complex_mul(a, b):
    rr = a[0] * b[0]
    ii = a[1] * b[1]
    ri = a[0] * b[1]
    ir = a[1] * b[0]
    re_full = rr - ii
    im_full = ri + ir
    return (trunc_to(asr_v(re_full, FRAC), W),
            trunc_to(asr_v(im_full, FRAC), W))


def build_twiddle():
    rom = []
    for k in range(N // 2):
        ang = -2.0 * math.pi * k / N
        c = round(math.cos(ang) * 32767.0)
        s = round(math.sin(ang) * 32767.0)
        rom.append((trunc_to(c, W), trunc_to(s, W)))
    return rom


def bitrev10(x):
    r = 0
    for i in range(LOG2N):
        if x & (1 << i):
            r |= (1 << (LOG2N - 1 - i))
    return r


HALF_LUT  = [1, 2, 4, 8, 16, 32, 64, 128, 256, 512]
BLKSZ_LUT = [2, 4, 8, 16, 32, 64, 128, 256, 512, 1024]
NBLK_LUT  = [512, 256, 128, 64, 32, 16, 8, 4, 2, 1]
WSTR_LUT  = [512, 256, 128, 64, 32, 16, 8, 4, 2, 1]


def fft1024(input_natural):
    """Mirror of the VHDL FSM, but flat (no per-cycle delays)."""
    twiddle = build_twiddle()

    # load: write to bit-reversed addresses
    ram_a = [(0, 0)] * N
    ram_b = [(0, 0)] * N
    for n, s in enumerate(input_natural):
        ram_a[bitrev10(n)] = s

    src, dst = ram_a, ram_b
    for stage in range(LOG2N):
        half = HALF_LUT[stage]
        blksz = BLKSZ_LUT[stage]
        nblk = NBLK_LUT[stage]
        wstr = WSTR_LUT[stage]
        for block in range(nblk):
            for k in range(half):
                i = block * blksz + k
                j = i + half
                w_addr = k * wstr
                a = src[i]
                b = src[j]
                w = twiddle[w_addr]
                t = complex_mul(b, w)
                dst[i] = butt_add(a, t)
                dst[j] = butt_sub(a, t)
        src, dst = dst, src
    return src  # final data


def mag(c):
    return abs(c[0]) + abs(c[1])


def test_impulse():
    print("=== Test 1: impulse response ===")
    x = [(0, 0)] * N
    x[0] = (32767, 0)
    y = fft1024(x)
    mags = [mag(c) for c in y]
    mn, mx = min(mags), max(mags)
    fails = sum(1 for m in mags if m < 12 or m > 60)
    print(f"  per-bin mag range: min={mn} max={mx} (expected ~32)")
    print(f"  first 8 bins: " +
          " ".join(f"X[{k}]=({y[k][0]},{y[k][1]})" for k in range(8)))
    print(f"  Test 1: {'PASS' if fails == 0 else f'FAIL ({fails} out of tolerance)'}")
    return fails == 0


def test_single_tone():
    print("=== Test 2: single tone at bin 64 (amplitude 0.5) ===")
    x = []
    for n in range(N):
        v = round(16384.0 * math.cos(2.0 * math.pi * 64.0 * n / N))
        x.append((trunc_to(v, W), 0))
    y = fft1024(x)
    mags = [mag(c) for c in y]
    peak_mag = max(mags)
    peak_idx = mags.index(peak_mag)
    print(f"  peak: bin={peak_idx} mag={peak_mag} (expected bin 64 or 960, mag ~ 8000)")
    print(f"  bins 62-66: " +
          " ".join(f"X[{k}]=({y[k][0]},{y[k][1]})" for k in range(62, 67)))
    ok = (peak_idx in (64, 960)) and peak_mag > 4000
    print(f"  Test 2: {'PASS' if ok else 'FAIL'}")
    return ok


if __name__ == "__main__":
    ok1 = test_impulse()
    ok2 = test_single_tone()
    print("=== Simulation finished ===")
    print(f"OVERALL: {'PASS' if ok1 and ok2 else 'FAIL'}")
