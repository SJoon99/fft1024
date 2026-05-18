# Deep Interview 스펙: 1024-point FFT VHDL (자가검증 테스트벤치 포함)

## 메타데이터
- Interview ID: fft1024-vhdl-2026-05-16
- 진행 라운드 수: 3 (사용자 요청에 의한 조기 종료)
- 최종 모호도(Ambiguity): 약 40% (임계값 20% 미달)
- 프로젝트 타입: greenfield
- 작성 시각: 2026-05-17
- 임계값(threshold): 0.20
- 초기 컨텍스트 요약 여부: 아니오
- 상태: BELOW_THRESHOLD_EARLY_EXIT — 사용자가 파일 산출을 명시적으로 요청
- 산출 디렉토리: `/tmp/fft1024/` (이후 https://github.com/SJoon99/fft1024 로 푸시)

## 모호도(Clarity) 분해
| 차원                  | 점수  | 가중치 | 가중치 적용 |
|----------------------|-------|--------|-------------|
| Goal Clarity         | 0.70  | 0.40   | 0.28        |
| Constraint Clarity   | 0.55  | 0.30   | 0.165       |
| Success Criteria     | 0.50  | 0.30   | 0.15        |
| **총 명료도(Clarity)** |       |        | **0.595**   |
| **모호도(Ambiguity)** |       |        | **0.405**   |

## 토폴로지(Topology)
| 컴포넌트            | 상태   | 설명                                         | 커버리지 노트 |
|--------------------|--------|----------------------------------------------|---------------|
| FFT Core           | active | 합성 가능한 1024-pt radix-2 DIT FFT          | `fft1024_pkg.vhd` + `fft1024.vhd` |
| Simulator/Testbench| active | 자가검증 VHDL 테스트벤치, Python 비의존     | `fft1024_tb.vhd` + `Makefile` |

## 목표(Goal)
`/tmp/fft1024/` 아래에 1024-point 복소 FFT 의 합성 가능한 VHDL 구현과
자가검증 VHDL 테스트벤치를 함께 내놓는다. FFT는 Xilinx Zynq fabric 에서 동작해야 하며,
**Xilinx FFT LogiCORE** 에 의존하지 않는다. 테스트벤치는 오직 VHDL 만으로 정합성을
검증한다 (Python 이나 외부 골든 데이터 불필요).

## 제약(Constraints)
- 타겟 FPGA: Xilinx Zynq (7-series fabric 가정, Vivado 합성 플로우).
- 데이터패스: Q1.15 signed complex, real 16-bit + imag 16-bit.
- 아키텍처: 메모리 기반, butterfly 1개를 재사용 (파이프라인 아님).
- 처리량: load 및 unload 구간에서 1 sample/clock.
- 스케일링: 스테이지마다 1비트 우시프트 (전체 `/N` = `/1024`).
- 트위들: 512-entry ROM, `ieee.math_real` 로 elaboration 시점 계산.
- 인터페이스: 단순 valid/ready 핸드셰이크. AXI-Stream 래퍼는 추후.
- 시뮬레이터: VHDL-2008, GHDL 우선, Vivado XSIM 호환.

## 비목표(Non-Goals)
- AXI4-Stream / AXI4-Lite 래퍼 (Zynq 통합 단계로 미룸).
- 부동소수점 또는 블록 부동소수점 모드.
- 다채널 / 배치 FFT.
- 역 FFT (트위들 켤레와 출력 스케일 변경으로 작은 수정 필요).
- 특정 Zynq 부품용 합성 제약 / `.xdc` 파일.
- 비트스트림 생성.

## 합격 기준(Acceptance Criteria)
- [x] 5종 산출물이 `/tmp/fft1024/` 에 모두 존재
      (`fft1024_pkg.vhd`, `fft1024.vhd`, `fft1024_tb.vhd`, `Makefile`, `README.md`).
- [ ] `make` (GHDL VHDL-2008) 가 오류 없이 컴파일.
- [ ] `make` 가 테스트벤치를 실행하고 impulse 테스트에서 `Test 1: PASS` 출력.
- [ ] `make` 가 단일 톤 테스트에서 `Test 2: PASS` 출력 (peak가 bin 64 또는 960).
- [ ] FFT 모듈이 Vivado 에서 Zynq-7000 부품으로 합성 가능
      (~800 LUT, ~4 DSP48, ~2 BRAM18 예상 — 본 스펙에서 검증하지 않음).

## 노출 및 해소된 가정(Assumptions Exposed & Resolved)
| 가정                          | 도전 시점           | 해소 |
|------------------------------|---------------------|------|
| 직접 작성 vs LogiCORE 래핑    | Round 1             | 직접 작성 (Custom radix-2 DIT RTL) |
| 데이터패스 폭과 아키텍처      | Round 2             | 16-bit Q1.15, 메모리 기반, 1 sample/clk |
| 검증 방식 (VHDL vs Python 골든) | Round 3           | 자가검증 VHDL TB (Python 비의존) |
| 인터페이스 (AXI-Stream vs valid/ready) | 기본값으로 추론 | 단순 valid/ready, AXI 셸은 미룸 |
| 스테이지별 스케일링            | 기본값으로 추론     | 스테이지마다 `>>1`, 출력 = `DFT/N` |
| 출력 bin 순서                  | 기본값으로 추론     | 자연 순서 (DIT 적재 시점에 비트역 어드레싱) |
| 클럭 목표                      | 기본값으로 추론     | 100 MHz fabric clock |
| impulse 합격 허용오차           | 기본값으로 추론     | 각 bin `|re|+|im|` ∈ [12, 60] |
| 단일 톤 합격 기준               | 기본값으로 추론     | peak bin ∈ {64, 960}, peak `|mag|` > 4000 |

## 기술적 컨텍스트(Technical Context)
- 빌드: GHDL VHDL-2008 (`--std=08 --ieee=synopsys`). Vivado XSIM 대체는
  `xvhdl --2008` + `xelab` + `xsim`.
- 시뮬레이션 stop time 기본 2 ms (100 MHz 클럭에서 두 테스트 모두 충분히 커버).
- 프레임당 지연: load 1024 + compute ~15,400 + unload 1024 ≈ 17,500 사이클
  ≈ 100 MHz 에서 175 µs.

## 온톨로지(Key Entities)
| Entity         | 타입         | 필드                                       | 관계 |
|----------------|--------------|--------------------------------------------|------|
| `complex_t`    | 핵심 타입    | re : signed(15..0), im : signed(15..0)     | 모든 모듈에서 사용 |
| `TWIDDLE_ROM`  | 상수         | 512개 complex_t 항목                       | FFT core 가 읽음 |
| `ram_a/ram_b`  | 핵심 상태    | 각 1024개 complex_t (핑퐁)                 | FFT core 내부 |
| Butterfly      | 연산         | `(a, b, w) → (a+b·w, a−b·w) / 2`           | 스테이지마다 호출 |
| FFT Core       | 최상위 엔티티 | clk, rst, start/done, valid/ready          | RAM + butterfly + FSM 캡슐화 |
| Testbench      | 최상위 엔티티 | DUT 구동, `captured[]` 캡처                | impulse + tone 검증 |
| Zynq target    | 외부         | Vivado, 7-series fabric                    | 합성 컨텍스트 |

## 온톨로지 수렴(Ontology Convergence)
| Round | 엔티티 수 | 신규 | 변경 | 안정 | 안정성 |
|-------|----------|------|------|------|--------|
| 0     | 2 (FFT Core, Testbench)        | 2 | 0 | 0 | N/A |
| 1     | 5 (+ Butterfly, Twiddle ROM, Zynq) | 3 | 0 | 2 | 40% |
| 2     | 7 (+ BRAM, Q1.15)               | 2 | 0 | 5 | 71% |
| 3     | 7 (동일)                         | 0 | 0 | 7 | 100% |

## 인터뷰 트랜스크립트
<details>
<summary>Round 0..3 (조기 종료)</summary>

### Round 0 — 토폴로지
**Q:** 2개 구성요소 토폴로지(FFT Core + Testbench), 맞나요?
**A:** "자이링스의 JYNQ를 사용할거야" — 2-component 형태는 묵시적 수용,
타겟 = Xilinx Zynq.

### Round 1 — FFT Core / Goal Clarity
**Q:** 직접 작성 vs Xilinx FFT LogiCORE 래핑 vs 하이브리드?
**A:** 직접 작성 (Custom radix-2 DIT RTL).
**Ambiguity:** 75.5%

### Round 2 — FFT Core / Constraints
**Q:** 데이터 폭 / 아키텍처 / 처리량 프로파일?
**A:** 16-bit 고정소수, 메모리 기반, 1 sample/clk.
**Ambiguity:** 70.5%

### Round 3 — Testbench / Success Criteria
**Q:** 자극 + 골든 + 허용오차 + 시뮬레이터 프로파일?
**A:** "VHDL로 작성해줘" → 해석: 자가검증 VHDL 테스트벤치 (Python / 외부 의존성 없음).
**Ambiguity:** 약 40.5% (임계값 20% 미달)

### 조기 종료
사용자: "마저 진행해보줘 / 1024fft 결과와 파일을 받고 싶어 하시던데"
결정: 인터뷰를 종료하고, 미해소 항목은 본 스펙에 명시한 기본값으로 채워
산출물과 스펙을 함께 내놓음.
</details>
