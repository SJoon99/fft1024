--------------------------------------------------------------------------------
-- fft1024.vhd
-- 1024-point radix-2 DIT FFT, memory-based, 1 butterfly unit.
--
-- Architecture summary:
--   * Two banks of complex_t[1024] (ping-pong) -- inferred as BRAM/distRAM.
--   * Load phase: 1024 cycles, writes input samples in bit-reversed addressing.
--   * Compute phase: 10 stages x 512 butterflies, each butterfly = 3 cycles
--     (R = fetch a, b, w; M = b*w; W = a+/-t, writeback). ~15360 cycles.
--   * Unload phase: 1024 cycles, natural-order stream out.
--
-- Latency (per frame at 100 MHz):
--   load 1024 + compute ~15400 + unload 1024 ~ 17500 cycles ~= 175 us.
--
-- Interface: simple valid/ready handshake (not AXI-Stream).  Wrap in an
-- AXI-Stream shell if integrating with Zynq PS DMA.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.fft1024_pkg.all;

entity fft1024 is
    port (
        clk       : in  std_logic;
        rst       : in  std_logic;                              -- synchronous, active-high
        -- control
        start     : in  std_logic;                              -- pulse 1 cycle to begin a new frame
        done      : out std_logic;                              -- pulses 1 cycle after unload completes
        -- input stream (natural order, 1024 samples after start)
        in_data   : in  complex_t;
        in_valid  : in  std_logic;
        in_ready  : out std_logic;
        -- output stream (natural order, 1024 bins)
        out_data  : out complex_t;
        out_valid : out std_logic;
        out_index : out unsigned(N_LOG2-1 downto 0)
    );
end entity;

architecture rtl of fft1024 is

    type state_t is (S_IDLE, S_LOAD, S_BF_R, S_BF_M, S_BF_W, S_UNLOAD, S_DONE);
    signal state : state_t := S_IDLE;

    -- Two memory banks (signal arrays).  Vivado infers BRAM when access pattern
    -- is regular; for this combinational read style it may infer distributed RAM.
    signal ram_a : complex_array_t(0 to N_FFT-1) := (others => COMPLEX_ZERO);
    signal ram_b : complex_array_t(0 to N_FFT-1) := (others => COMPLEX_ZERO);

    -- ping = '0': src = ram_a, dst = ram_b
    -- ping = '1': src = ram_b, dst = ram_a
    signal ping : std_logic := '0';

    -- counters
    signal stage      : integer range 0 to N_LOG2-1 := 0;
    signal block_idx  : integer range 0 to N_FFT/2-1 := 0;
    signal k_idx      : integer range 0 to N_FFT/2-1 := 0;
    signal load_cnt   : integer range 0 to N_FFT-1   := 0;
    signal unload_cnt : integer range 0 to N_FFT-1   := 0;

    -- pipeline regs between R -> M -> W
    signal a_reg : complex_t := COMPLEX_ZERO;
    signal b_reg : complex_t := COMPLEX_ZERO;
    signal w_reg : complex_t := COMPLEX_ZERO;
    signal t_reg : complex_t := COMPLEX_ZERO;

begin

    in_ready <= '1' when state = S_LOAD else '0';

    process(clk)
        variable half_v, blksz_v, nblk_v, wstr_v : integer;
        variable i_v, j_v, w_v                   : integer;
        variable load_addr                       : integer;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state      <= S_IDLE;
                ping       <= '0';
                stage      <= 0;
                block_idx  <= 0;
                k_idx      <= 0;
                load_cnt   <= 0;
                unload_cnt <= 0;
                done       <= '0';
                out_valid  <= '0';
                out_index  <= (others => '0');
            else
                -- defaults
                done      <= '0';
                out_valid <= '0';

                case state is

                    when S_IDLE =>
                        if start = '1' then
                            state    <= S_LOAD;
                            load_cnt <= 0;
                            ping     <= '0';
                        end if;

                    when S_LOAD =>
                        if in_valid = '1' then
                            -- DIT requires bit-reversed input storage.
                            load_addr := to_integer(
                                bitrev10(to_unsigned(load_cnt, N_LOG2)));
                            ram_a(load_addr) <= in_data;
                            if load_cnt = N_FFT-1 then
                                load_cnt  <= 0;
                                state     <= S_BF_R;
                                stage     <= 0;
                                block_idx <= 0;
                                k_idx     <= 0;
                            else
                                load_cnt <= load_cnt + 1;
                            end if;
                        end if;

                    when S_BF_R =>
                        -- fetch a, b, twiddle for this butterfly
                        half_v  := HALF_LUT(stage);
                        blksz_v := BLKSZ_LUT(stage);
                        wstr_v  := WSTR_LUT(stage);
                        i_v := block_idx * blksz_v + k_idx;
                        j_v := i_v + half_v;
                        w_v := k_idx * wstr_v;
                        if ping = '0' then
                            a_reg <= ram_a(i_v);
                            b_reg <= ram_a(j_v);
                        else
                            a_reg <= ram_b(i_v);
                            b_reg <= ram_b(j_v);
                        end if;
                        w_reg <= TWIDDLE_ROM(w_v);
                        state <= S_BF_M;

                    when S_BF_M =>
                        -- t = b * w   (Q1.15 complex multiply)
                        t_reg <= complex_mul(b_reg, w_reg);
                        state <= S_BF_W;

                    when S_BF_W =>
                        -- DIT butterfly:
                        --   out_i = (a + t) / 2
                        --   out_j = (a - t) / 2
                        half_v  := HALF_LUT(stage);
                        blksz_v := BLKSZ_LUT(stage);
                        nblk_v  := NBLK_LUT(stage);
                        i_v := block_idx * blksz_v + k_idx;
                        j_v := i_v + half_v;
                        if ping = '0' then
                            ram_b(i_v) <= butt_add(a_reg, t_reg);
                            ram_b(j_v) <= butt_sub(a_reg, t_reg);
                        else
                            ram_a(i_v) <= butt_add(a_reg, t_reg);
                            ram_a(j_v) <= butt_sub(a_reg, t_reg);
                        end if;

                        -- advance (k, block, stage) counters
                        if k_idx = half_v - 1 then
                            k_idx <= 0;
                            if block_idx = nblk_v - 1 then
                                block_idx <= 0;
                                if stage = N_LOG2 - 1 then
                                    state      <= S_UNLOAD;
                                    unload_cnt <= 0;
                                else
                                    stage <= stage + 1;
                                    ping  <= not ping;
                                    state <= S_BF_R;
                                end if;
                            else
                                block_idx <= block_idx + 1;
                                state     <= S_BF_R;
                            end if;
                        else
                            k_idx <= k_idx + 1;
                            state <= S_BF_R;
                        end if;

                    when S_UNLOAD =>
                        -- After stage 9 (odd, ping=1), final data is in ram_a.
                        -- After stage 9 (even mapping, ping=0), final data is in ram_b.
                        -- Since stage 9 is the 10th stage starting at ping=0 and
                        -- toggling each stage transition, ping during stage 9 is 1.
                        if ping = '0' then
                            out_data <= ram_b(unload_cnt);
                        else
                            out_data <= ram_a(unload_cnt);
                        end if;
                        out_valid <= '1';
                        out_index <= to_unsigned(unload_cnt, N_LOG2);
                        if unload_cnt = N_FFT-1 then
                            unload_cnt <= 0;
                            state      <= S_DONE;
                        else
                            unload_cnt <= unload_cnt + 1;
                        end if;

                    when S_DONE =>
                        done  <= '1';
                        state <= S_IDLE;

                end case;
            end if;
        end if;
    end process;

end architecture;
