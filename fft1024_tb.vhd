--------------------------------------------------------------------------------
-- fft1024_tb.vhd
-- Self-checking VHDL testbench for fft1024.
-- No Python/external golden file -- stimuli and reference checks are inline.
--
-- Tests:
--   1) Impulse response   : x[0] = +max, x[n>0] = 0   =>  flat magnitude X[k]
--   2) Single tone        : x[n] = 0.5 * cos(2*pi*64*n/1024)
--                                                     =>  peak at bin 64 or 960
--
-- Each test ends with a PASS/FAIL line. Simulation exits via `sim_end`.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use std.textio.all;

use work.fft1024_pkg.all;

entity fft1024_tb is
end entity;

architecture sim of fft1024_tb is

    constant CLK_PERIOD : time := 10 ns;   -- 100 MHz

    signal clk       : std_logic := '0';
    signal rst       : std_logic := '1';
    signal start     : std_logic := '0';
    signal done      : std_logic;
    signal in_data   : complex_t := COMPLEX_ZERO;
    signal in_valid  : std_logic := '0';
    signal in_ready  : std_logic;
    signal out_data  : complex_t;
    signal out_valid : std_logic;
    signal out_index : unsigned(N_LOG2-1 downto 0);

    signal sim_end : boolean := false;

    -- Captured outputs
    signal captured : complex_array_t(0 to N_FFT-1) := (others => COMPLEX_ZERO);

    function iabs(x : signed) return integer is
        variable v : integer;
    begin
        v := to_integer(x);
        if v < 0 then
            return -v;
        else
            return v;
        end if;
    end function;

    -- Manhattan magnitude |re| + |im| -- cheap and good enough for verification.
    function mag(c : complex_t) return integer is
    begin
        return iabs(c.re) + iabs(c.im);
    end function;

begin

    -- Free-running clock
    clk_gen : process
    begin
        while not sim_end loop
            clk <= '0';
            wait for CLK_PERIOD/2;
            clk <= '1';
            wait for CLK_PERIOD/2;
        end loop;
        wait;
    end process;

    -- DUT
    dut : entity work.fft1024
        port map (
            clk       => clk,
            rst       => rst,
            start     => start,
            done      => done,
            in_data   => in_data,
            in_valid  => in_valid,
            in_ready  => in_ready,
            out_data  => out_data,
            out_valid => out_valid,
            out_index => out_index
        );

    -- Streaming capture
    capture : process(clk)
    begin
        if rising_edge(clk) then
            if out_valid = '1' then
                captured(to_integer(out_index)) <= out_data;
            end if;
        end if;
    end process;

    -- Stimulus + checks
    stim : process

        variable l        : line;
        variable fails    : integer;
        variable peak_idx : integer;
        variable peak_mag : integer;
        variable m_val    : integer;
        variable mn, mx   : integer;
        variable input_arr: complex_array_t(0 to N_FFT-1);

        procedure run_frame is
        begin
            -- pulse start, then stream 1024 samples
            start <= '1';
            wait until rising_edge(clk);
            start <= '0';
            for n in 0 to N_FFT-1 loop
                wait until rising_edge(clk);
                in_valid <= '1';
                in_data  <= input_arr(n);
            end loop;
            wait until rising_edge(clk);
            in_valid <= '0';
            in_data  <= COMPLEX_ZERO;
            -- wait for unload to complete
            wait until done = '1';
            wait until rising_edge(clk);
        end procedure;

    begin
        -- reset for 5 cycles
        rst <= '1';
        wait for 5 * CLK_PERIOD;
        wait until rising_edge(clk);
        rst <= '0';
        wait until rising_edge(clk);

        ----------------------------------------------------------------
        -- Test 1: impulse response
        ----------------------------------------------------------------
        write(l, string'("=== Test 1: impulse response ==="));
        writeline(output, l);

        for n in 0 to N_FFT-1 loop
            if n = 0 then
                input_arr(n) := (re => to_signed(32767, DATA_W),
                                 im => (others => '0'));
            else
                input_arr(n) := COMPLEX_ZERO;
            end if;
        end loop;

        run_frame;

        -- For impulse 32767 at n=0 and per-stage /2 truncation, each bin should
        -- be approximately 32767 / 2^10 = 31..32 (real part), imag ~ 0.
        -- mag = |re|+|im| -> expected ~32, accept wide [12, 60] to tolerate
        -- accumulated truncation noise across 10 stages.
        fails := 0;
        mn := 1000000;
        mx := 0;
        for k in 0 to N_FFT-1 loop
            m_val := mag(captured(k));
            if m_val < mn then mn := m_val; end if;
            if m_val > mx then mx := m_val; end if;
            if m_val < 12 or m_val > 60 then
                fails := fails + 1;
            end if;
        end loop;

        write(l, string'("  per-bin mag range: min="));
        write(l, mn);
        write(l, string'(" max="));
        write(l, mx);
        write(l, string'(" (expected ~32)"));
        writeline(output, l);

        write(l, string'("  first 8 bins: "));
        for k in 0 to 7 loop
            write(l, string'("X["));
            write(l, k);
            write(l, string'("]=("));
            write(l, to_integer(captured(k).re));
            write(l, string'(","));
            write(l, to_integer(captured(k).im));
            write(l, string'(") "));
        end loop;
        writeline(output, l);

        if fails = 0 then
            write(l, string'("  Test 1: PASS"));
        else
            write(l, string'("  Test 1: FAIL ("));
            write(l, fails);
            write(l, string'(" bins out of tolerance)"));
        end if;
        writeline(output, l);

        ----------------------------------------------------------------
        -- Test 2: single tone at bin 64
        ----------------------------------------------------------------
        write(l, string'("=== Test 2: single tone at bin 64 (amplitude 0.5) ==="));
        writeline(output, l);

        for n in 0 to N_FFT-1 loop
            input_arr(n) := (
                re => to_signed(integer(round(16384.0 *
                       cos(2.0 * MATH_PI * 64.0 * real(n) / real(N_FFT)))),
                       DATA_W),
                im => (others => '0'));
        end loop;

        run_frame;

        peak_idx := 0;
        peak_mag := 0;
        for k in 0 to N_FFT-1 loop
            m_val := mag(captured(k));
            if m_val > peak_mag then
                peak_mag := m_val;
                peak_idx := k;
            end if;
        end loop;

        write(l, string'("  peak: bin="));
        write(l, peak_idx);
        write(l, string'(" mag="));
        write(l, peak_mag);
        write(l, string'(" (expected bin 64 or 960, mag ~ 8000)"));
        writeline(output, l);

        write(l, string'("  bins 62-66: "));
        for k in 62 to 66 loop
            write(l, string'("X["));
            write(l, k);
            write(l, string'("]=("));
            write(l, to_integer(captured(k).re));
            write(l, string'(","));
            write(l, to_integer(captured(k).im));
            write(l, string'(") "));
        end loop;
        writeline(output, l);

        if (peak_idx = 64 or peak_idx = 960) and peak_mag > 4000 then
            write(l, string'("  Test 2: PASS"));
        else
            write(l, string'("  Test 2: FAIL (peak misplaced or too small)"));
        end if;
        writeline(output, l);

        ----------------------------------------------------------------
        write(l, string'("=== Simulation finished ==="));
        writeline(output, l);

        sim_end <= true;
        wait;
    end process;

end architecture;
