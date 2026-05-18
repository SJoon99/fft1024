--------------------------------------------------------------------------------
-- fft1024_pkg.vhd
-- 1024-point radix-2 DIT FFT, Q1.15 complex datapath.
-- Package: types, twiddle ROM, complex arithmetic helpers.
--
-- Conventions:
--   * Input  order: NATURAL  (testbench feeds x[0], x[1], ..., x[1023])
--   * Stored order: BIT-REVERSED (load writes to ram[bitrev(n)])
--   * Output order: NATURAL  (DIT with bit-reversed storage gives natural out)
--   * Scaling: per-stage right-shift by 1  => overall divide by N (=1024)
--   * Fixed point: Q1.15 signed, range approximately [-1, +1)
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

package fft1024_pkg is

    constant N_FFT      : integer := 1024;
    constant N_LOG2     : integer := 10;
    constant DATA_W     : integer := 16;
    constant N_TWIDDLE  : integer := N_FFT / 2;  -- 512

    type complex_t is record
        re : signed(DATA_W-1 downto 0);
        im : signed(DATA_W-1 downto 0);
    end record;

    constant COMPLEX_ZERO : complex_t := (re => (others => '0'),
                                          im => (others => '0'));

    type complex_array_t is array (natural range <>) of complex_t;

    -- ROM of W_N^k = cos(-2*pi*k/N) + j*sin(-2*pi*k/N), Q1.15
    function build_twiddle_rom return complex_array_t;
    constant TWIDDLE_ROM : complex_array_t(0 to N_TWIDDLE-1) := build_twiddle_rom;

    -- Per-stage geometry LUTs for DIT radix-2 (stage index 0..9)
    type int_lut_t is array (0 to N_LOG2-1) of integer;
    constant HALF_LUT  : int_lut_t := (  1,   2,   4,   8,  16,  32,  64, 128, 256, 512);
    constant BLKSZ_LUT : int_lut_t := (  2,   4,   8,  16,  32,  64, 128, 256, 512,1024);
    constant NBLK_LUT  : int_lut_t := (512, 256, 128,  64,  32,  16,   8,   4,   2,   1);
    constant WSTR_LUT  : int_lut_t := (512, 256, 128,  64,  32,  16,   8,   4,   2,   1);

    -- 10-bit bit reversal
    function bitrev10(x : unsigned(N_LOG2-1 downto 0)) return unsigned;

    -- Butterfly half-results, already /2 to prevent overflow per stage.
    function butt_add(a, b : complex_t) return complex_t;  -- (a + b)/2
    function butt_sub(a, b : complex_t) return complex_t;  -- (a - b)/2

    -- Complex multiply, Q1.15 x Q1.15 -> Q1.15 (arithmetic shift truncation).
    function complex_mul(a, b : complex_t) return complex_t;

end package;


package body fft1024_pkg is

    function build_twiddle_rom return complex_array_t is
        variable t     : complex_array_t(0 to N_TWIDDLE-1);
        variable angle : real;
        variable c, s  : real;
        constant SCALE : real := 32767.0;
    begin
        for k in 0 to N_TWIDDLE-1 loop
            angle := -2.0 * MATH_PI * real(k) / real(N_FFT);
            c := cos(angle);
            s := sin(angle);
            t(k).re := to_signed(integer(round(c * SCALE)), DATA_W);
            t(k).im := to_signed(integer(round(s * SCALE)), DATA_W);
        end loop;
        return t;
    end function;

    function bitrev10(x : unsigned(N_LOG2-1 downto 0)) return unsigned is
        variable r : unsigned(N_LOG2-1 downto 0);
    begin
        for i in 0 to N_LOG2-1 loop
            r(i) := x(N_LOG2-1-i);
        end loop;
        return r;
    end function;

    function butt_add(a, b : complex_t) return complex_t is
        variable sr, si : signed(DATA_W downto 0);  -- 17 bits
        variable r      : complex_t;
    begin
        sr := resize(a.re, DATA_W+1) + resize(b.re, DATA_W+1);
        si := resize(a.im, DATA_W+1) + resize(b.im, DATA_W+1);
        r.re := resize(shift_right(sr, 1), DATA_W);
        r.im := resize(shift_right(si, 1), DATA_W);
        return r;
    end function;

    function butt_sub(a, b : complex_t) return complex_t is
        variable dr, di : signed(DATA_W downto 0);  -- 17 bits
        variable r      : complex_t;
    begin
        dr := resize(a.re, DATA_W+1) - resize(b.re, DATA_W+1);
        di := resize(a.im, DATA_W+1) - resize(b.im, DATA_W+1);
        r.re := resize(shift_right(dr, 1), DATA_W);
        r.im := resize(shift_right(di, 1), DATA_W);
        return r;
    end function;

    function complex_mul(a, b : complex_t) return complex_t is
        -- (a.re + j a.im) * (b.re + j b.im)
        --   = (a.re*b.re - a.im*b.im) + j(a.re*b.im + a.im*b.re)
        variable rr, ii, ri, ir : signed(2*DATA_W-1 downto 0);   -- 32-bit products
        variable re_full        : signed(2*DATA_W   downto 0);   -- 33-bit sum/diff
        variable im_full        : signed(2*DATA_W   downto 0);
        variable r              : complex_t;
        constant FRAC_SHIFT     : integer := DATA_W - 1;          -- 15 fractional bits
    begin
        rr := a.re * b.re;
        ii := a.im * b.im;
        ri := a.re * b.im;
        ir := a.im * b.re;
        re_full := resize(rr, 2*DATA_W+1) - resize(ii, 2*DATA_W+1);
        im_full := resize(ri, 2*DATA_W+1) + resize(ir, 2*DATA_W+1);
        r.re := resize(shift_right(re_full, FRAC_SHIFT), DATA_W);
        r.im := resize(shift_right(im_full, FRAC_SHIFT), DATA_W);
        return r;
    end function;

end package body;
