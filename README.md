# fft1024

Xilinx Zynq를 타겟으로 한 **합성 가능한 1024-point radix-2 DIT FFT (VHDL)** 와
**자가검증 VHDL 테스트벤치**(Python / 외부 골든 데이터 의존성 없음),
그리고 알고리즘을 검증하는 데 쓰인 **VHDL과 bit-exact한 Python 미러** 한 묶음입니다.

```
입력 (자연 순서)  -->  [비트역 어드레싱으로 적재]  -->  [10단 radix-2 DIT]
                                                              |
                                                              v
                                                 출력 (자연 순서, /N 스케일)
```

---

## 빠른 시작

```bash
# 오픈소스 경로 (GHDL)
sudo apt-get install -y ghdl gtkwave       # Ubuntu/Debian
make                                        # analyze + elaborate + 테스트벤치 실행
make wave && gtkwave fft1024.vcd            # 파형

# Vivado XSIM 경로
xvhdl --2008 fft1024_pkg.vhd fft1024.vhd fft1024_tb.vhd
xelab -debug typical fft1024_tb -s fft_sim
xsim fft_sim -R

# HDL 시뮬레이터 없이 알고리즘만 검증 (bit-exact Python 미러)
python3 verify_python.py
```

`make` 실행 시 예상 출력:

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

## 디렉토리 구성

```
fft1024/
├── fft1024_pkg.vhd         # 타입, Q1.15 헬퍼, 트위들 ROM (elaboration 시점 cos/sin)
├── fft1024.vhd             # 최상위 FFT: FSM + 핑퐁 RAM + 단일 butterfly
├── fft1024_tb.vhd          # 자가검증 테스트벤치 (impulse + 단일 톤)
├── Makefile                # GHDL 타겟 (sim, wave, clean)
├── verify_python.py        # VHDL 연산을 bit-exact 재현한 Python 미러
├── README.md               # 본 문서
└── docs/
    └── design-journey.md   # deep-interview 스펙, 결정 로그, 트랜스크립트
```

---

## 설계 파라미터

| 항목                  | 값 |
|----------------------|----|
| FFT 크기             | 1024 (10 스테이지, radix-2) |
| 알고리즘             | DIT (decimation-in-time), in-place, 핑퐁 |
| 데이터 포맷          | Q1.15 signed complex (real 16-bit + imag 16-bit) |
| 트위들 포맷          | Q1.15 signed complex, 512-entry ROM |
| 스케일링             | 스테이지마다 1비트 우시프트 → 총 `/N` (= `/1024`) |
| 입력 순서            | 자연 순서 (적재 단계에서 비트역 주소로 기록) |
| 출력 순서            | 자연 순서 |
| 처리량               | 적재·언로드 구간에서 1 sample/clk |
| 프레임 지연          | load 1024 + compute ~15,400 + unload 1024 ≈ **약 17.5k 사이클** |
| Butterfly 당 사이클  | 3 (R / M / W) |
| 100 MHz 환산         | 1024-point 한 프레임당 약 175 µs |

---

## 인터페이스 (단순 valid/ready, AXI-Stream 아님)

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

동작 순서:
1. `rst` 를 몇 사이클 어서트했다가 해제.
2. `start='1'` 을 1 사이클 펄스.
3. `in_data` 에 1024 샘플을, `in_valid='1'` 과 함께 매 클록 1개씩 공급.
4. `done='1'` 을 기다림 — 그 동안 `out_data` / `out_valid` 가 1024개 bin을
   자연 순서로 스트림 출력. `out_index` 에 현재 bin 번호가 같이 나옴.

Zynq PS-DMA 연동이 필요하면 **AXI4-Stream** 셸(`tvalid` / `tready` / `tlast` /
`tdata`)을 얇게 한 겹 씌우면 됩니다. 본 스코프에서는 의도적으로 보류 (로드맵 참고).

---

## 아키텍처

### Butterfly 데이터패스 (1개 당 3 사이클)

```
사이클 R:  a_reg <- src[i]               (조합 회로로 RAM 읽기)
           b_reg <- src[j]               (조합 회로로 RAM 읽기)
           w_reg <- TWIDDLE_ROM[k*wstr]
사이클 M:  t_reg <- complex_mul(b_reg, w_reg)
사이클 W:  dst[i] <- (a_reg + t_reg) / 2
           dst[j] <- (a_reg - t_reg) / 2
```

`complex_mul` 은 `(a.re*b.re − a.im*b.im) + j(a.re*b.im + a.im*b.re)` 를 계산하고,
33비트 누산기를 산술 우시프트 15비트(Q1.30 → Q1.15)로 줄입니다.
`butt_add` / `butt_sub` 는 1비트 우시프트로 스테이지당 자릿수 증가를 흡수합니다.

### 핑퐁 저장소

| `ping` | 소스 뱅크 | 목적지 뱅크 |
|--------|-----------|-------------|
| `0`    | `ram_a`   | `ram_b`     |
| `1`    | `ram_b`   | `ram_a`     |

적재는 항상 `ram_a` 에(비트역 주소로) 기록합니다. 스테이지 0은 `ram_a` 에서 읽고,
스테이지를 넘길 때마다 ping이 토글됩니다. 10단(짝수회 토글) 이후 최종 결과는
`ram_a` 에 남아 있고, 언로드는 `ram_a` 를 자연 순서로 읽습니다.

### 스테이지별 기하 LUT (`fft1024_pkg.vhd`)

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

## 검증 상태

| 레이어            | 도구          | 상태 |
|-------------------|---------------|------|
| 알고리즘 정확성    | `verify_python.py` (bit-exact 미러) | **PASS** (impulse + 단일 톤) |
| VHDL 컴파일·시뮬레이션 | GHDL / Vivado XSIM | **로컬 미실행** (이 코드를 작성한 환경에 시뮬레이터가 없었음) — `make` 는 즉시 돌릴 수 있게 준비됨 |
| 합성              | Vivado        | **미실행** (아래는 추정치) |

### Python 미러 결과 (이미 통과)

```
=== Test 1: impulse response ===
  per-bin mag range: min=31 max=31 (expected ~32)
  Test 1: PASS
=== Test 2: single tone at bin 64 (amplitude 0.5) ===
  peak: bin=960 mag=8190 (bin 64 mag=8188)
  Test 2: PASS
OVERALL: PASS
```

이 Python 파일은 VHDL 의미를 그대로 재현했습니다 — 16비트 signed wrap-truncate,
`butt_add`/`butt_sub` 의 1비트 산술 우시프트, `complex_mul` 의 15비트 산술 우시프트,
비트역 입력 어드레싱 DIT, 핑퐁 뱅크, 동일한 LUT 까지 일치.

### 시뮬레이터 설치 후 `make` (GHDL) 가 확인해 주는 것들

- 모든 소스의 VHDL-2008 컴파일 (`--std=08`).
- 자가검증 테스트벤치가 `Test 1: PASS` / `Test 2: PASS` 출력.
- `make wave` 사용 시 VCD 덤프 → GTKWave 로 FSM, RAM read/write, butterfly
  파이프라인을 눈으로 확인.

---

## 합성 추정치 (Zynq-7020, Vivado 기본 옵션)

| 자원         | 추정 |
|--------------|------|
| LUT          | ~800 (BRAM 모드) / ~1000 (distRAM 모드) |
| FF           | ~200 |
| DSP48E1      | 4  (복소 곱셈 1회 = 4 × 16×16 signed) |
| BRAM18       | 2  (뱅크당 1, 등록형 read 일 때) |
| Fmax         | 100 MHz 무난; 등록형 RAM read 적용 시 150–200 MHz |

메모리 추론은 read 스타일에 따라 달라집니다. 현 코드는 signal array 에 대한
조합 read 라서 Vivado 가 LUTRAM 으로 떨어뜨릴 가능성이 있습니다. BRAM 추론을
강제하려면 read 경로에 파이프라인 1단을 추가하세요(`a_reg`/`b_reg` 캡처 위치를
한 사이클 늦춰 합성기가 RAM 출력 등록을 보도록).

---

## 설계 과정 (deep-interview 기반)

이 레포는 Socratic deep-interview 사이클로 범위를 잡았습니다. 핵심 결정은
세 라운드의 표적 질문으로 고정했고, 나머지는 명시적인 기본값으로 채웠습니다.
전체 트랜스크립트와 모호도 점수는 [`docs/design-journey.md`](docs/design-journey.md)
에 있습니다.

| Round | 컴포넌트  | 결정 |
|-------|-----------|------|
| 0     | Topology  | 최상위 2개: FFT Core + Testbench |
| 1     | FFT Core  | 직접 작성 (Xilinx FFT LogiCORE 래핑 X)  |
| 2     | FFT Core  | 16-bit Q1.15, 메모리 기반, 1 sample/clk |
| 3     | Testbench | 자가검증 VHDL (Python/골든파일 의존 없음) |
| ―     | 기본값    | valid/ready 인터페이스, 100 MHz, 스테이지당 `>>1` 스케일 |

타겟 플랫폼은 **Xilinx Zynq** (7-series fabric 가정).

---

## 로드맵 / 알려진 한계

- **AXI4-Stream 래퍼** — Zynq PS DMA 연동용 (초기 스코프에서 의도적 보류).
- **트렁케이션 대신 라운딩** — `butt_add` / `butt_sub` 에 `+1` 후 시프트 적용 시
  잡음 바닥이 약 1 LSB 개선.
- **블록 부동소수점 스케일링** — 고정 `>>1` 대신 블록 단위 동적 스케일링으로
  작은 신호의 SNR 향상.
- **`complex_mul` 포화** — `(−1.0)·(−1.0)` 코너 케이스 대응. Q1.15 내부 입력은
  실제로 안전하지만 외부 스트림을 받으면 필요해질 수 있음.
- **역 FFT 모드** — 트위들 켤레 + 최종 스케일링 변경.
- **Vivado XDC** — 특정 Zynq 부품용 제약 파일.

---

## 라이선스

MIT — 마음껏 쓰세요, 무보증.
