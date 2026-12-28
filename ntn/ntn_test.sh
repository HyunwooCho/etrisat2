#!/bin/bash
# =============================================================================
# ntn_test.sh — NT 그룹(NR-NTN 단독, 재생형 LEO, RedCap 미적용) 시험 (OAI rfsim + T-tracer)
#        ./ntn_test.sh init [ref.conf]       BL gnb.conf·ue.conf → gnb_ntn.conf·ue_ntn.conf (NTN 블록 추가, 처음 한 번)
#        ./ntn_test.sh scan [out_dir]        OAI 소스 정적 점검 → nt_code_scan.md·tsv (코드 리뷰 TC 근거, root 불필요)
#   sudo ./ntn_test.sh check                 도구·환경·입력 파일·NTN 설정 점검
#   sudo ./ntn_test.sh run [n1 .. n9]        회차 실행 (생략 시 전부). 끝나면 post·observe·scan·summary·bundle 자동
#   sudo ./ntn_test.sh post <run_dir>        T 기록(.raw) → Wireshark용 pcap·텍스트
#   sudo ./ntn_test.sh observe <run_dir>     관측 정리 (nt_observations.md, obs/)
#        ./ntn_test.sh summary <run_dir>     NT 항목별 결과표 (nt_summary.txt) + 대시보드 데이터 (nt_dash.json)
#   sudo ./ntn_test.sh bundle <run_dir>      업로드 묶음 (<run_dir>/<이름>_upload.tar.gz)
#        ./ntn_test.sh pack [out.tar.gz]     재현 패키지 (스크립트·conf·xml·README, OAI 코드·패치 제외)
#        ./ntn_test.sh help [n1..n9|env]     사용법, 회차별 상세, 설정 변수
#   sudo ./ntn_test.sh cn5g up|down|status|init   코어망 컨테이너 (docker compose)
#
# 시험 대상은 베이스라인 셀(BL gnb.conf)에 NTN 블록만 더한 셀이다(재생형: gNB가 위성에 실림, feeder link = N2/N3).
# service link 지연·Doppler는 rfsim 채널 모델 SAT_LEO_REGEN(원 궤도 600 km, UE 북극 고정)이 만들고,
# gNB는 그 궤도로 SIB19 ephemeris·epochTime을 프레임마다 갱신한다. feeder link 지연·단절은 n5에서 tc netem으로 준다.
# rfsim은 UE 연결마다 궤도를 앙각 0°(RTT 18.89 ms)부터 다시 시작한다(simulator.cpp의 start_TS 대입, apply_channelmod.c).
# 그래서 rfsim 시험 Koffset은 20(0° RTT 19 + 여유 1)이고, 설계값 14(EN-03)는 계산과 n7 스윕(14·18·19)으로 검증한다.
# OAI 소스 상태는 판단하지 않고 기록만 한다(커밋, 수정 파일 수, 수정이 있으면 oai.diff).
#
# 회차
#   n1  NT-00~05, 08, 09  SIB19 방송·생애주기: UE 연결 전 N1_PRE → UE 연결 중 N1_HOLD → UE 연결 종료 뒤 N1_POST.
#                         SIB1 SI 일정, SIB19 송출 주기·디코딩 오류·필드, 궤도 정합(위치·속도 자체 계산), 양자화, valueTag·P-RNTI
#   n2  NT-10, 13, 23~29 (+BL 대조)      반복 접속 N2_CYCLES회 (앞 N2_DEBUG_CYCLES회 MAC debug).
#                         RA 단계별 슬롯, Koffset 반영(DCI k + Koffset), TA 명령, RRC·NAS·PDU 세션, 해제
#   n3  NT-14~22          HARQ·L2 부하: UDP·TCP 포화 트래픽, HARQ 프로세스 분포, RLC·PDCP 타이머 vs. RTT
#                         n3b: gNBs 블록에 N3B_MACRLC(기본 32 HARQ) 추가 사본으로 반복 (OAI에 해당 키가 있을 때만)
#                         n3c: gNBs 블록에 N3C_GNB(disable_harq = 1) 사본으로 반복 → NT-17·18·37
#                         n3d: n3c 사본 + MAC debug, UDP DL만 → 피드백 끈 HARQ 번호의 즉시 해제(NT-17). 부분 비활성은 훅(OAI_TEST_HARQ_FB_MASK)이 있을 때
#                         n3a·n3c: 부하 동안 gNB 메모리(VmRSS) 1 s마다 기록 → 피드백 끈 구성의 메모리 누수 여부(NT-17)
#   n4  NT-11, 14         패스 전체: 연결 하나를 패스 끝(무선 약 771 s)까지 유지하며 앙각별 지연·Doppler·ping, Koffset 고정 여부
#                         (재접속하면 궤도가 0°로 돌아가므로 재접속 반복으로는 패스를 훑을 수 없음)
#   n4e NT-10             UE 위치 오차(position0 y + N4E_POS_ERR_M) 사본으로 패스 전체 + MAC debug → 사전 보정 오차가 변할 때 폐루프 TA 추종
#   n5  NT-30, 31         feeder link: N2/N3 추가 지연 단계(FEEDER_DELAYS)별 NG Setup·등록·PDU 세션,
#                         단절(FEEDER_OUTAGES s) 중 gNB 생존·복구 후 재개,
#                         긴 단절(n5c, SCTP가 연결을 끊을 때까지) 뒤 NG Setup 재수립·UE 정리 (FEEDER_LONG=0이면 생략)
#   n6  NT-06             T430 만료·회복: UE가 SIB19를 무시(ntn_hooks.sh의 t430 훅) 또는 gNB SIB19 송출 차단(OAI_TEST_SIB19_CUT_* 훅).
#                         훅이 있는 빌드에서만
#   n7  NT-07, 25         Koffset 스윕(KOFFSET_SWEEP): 값마다 MAC debug로 DCI k·실제 슬롯 전수 대조, RAR→Msg3
#   n8  NT-21, 18         PDCP 순서 맞춤 (UE RLC가 DL PDU를 버림). ntn_hooks.sh의 pdcp 훅 필요
#                         n8f: HARQ 피드백 끈 사본 + 같은 버림 → HARQ 없이 RLC AM이 손실을 복구하는지 (NT-18)
#   n9  NT-04 ②          통상 SI 변경: gNB가 무선 N9_CHANGE_AFTER s에 SIB2를 바꿈(훅 OAI_TEST_SIB2_CHANGE_AFTER) → valueTag·변경 통지·UE 재획득
#
# 시험용 훅 (OAI 소스에 넣는 진단 코드, 커밋·push하지 않음): 스크립트 옆의 ntn_hooks.sh(공용 ../common/oai_hooks.sh -g ntn 바로가기)와 훅 패치로 넣고 뺀다
#   ntn_t430.patch (n6, UE)   ntn_pdcp.patch (n8, gNB·UE)   — ./ntn_hooks.sh apply t430 pdcp | revert | status [-q] | list
#   ntn_harqmask.patch (n3d, gNB)   ntn_sib2chg.patch (n9, gNB)   — ./ntn_hooks.sh apply harqmask sib2chg 뒤 gNB 다시 빌드
#   넣거나 뺀 뒤 OAI를 다시 빌드해야 함. 회차 시행 여부는 실행 파일 기준으로 정함(소스에만 있으면 경고하고 생략).
#   check가 ntn_hooks.sh status를 보여 주고, run은 상태를 run.env(<훅 이름>_hooks, bin_hooks)에 남긴다
#
# NT-01~09는 opt pcap·T 기록 + tshark, gNB 로그 전수 추출, 자체 궤도·양자화 계산으로 판정한다.
#
# 파일 (CONF_DIR, 기본: 스크립트 위치)
#   gnb_ntn.conf      gNB (BL gnb.conf + NTN 블록). init으로 만들거나 직접 준비
#   ue_ntn.conf       NTN UE (BL ue.conf + position0 + 채널 모델, IMSI는 BL과 같은 …036)
#   uecap.xml         UE capability (BL과 같은 파일)
#   gnb.conf, ue.conf BL 원본 (init 입력, check의 BL 대조)
# UE 배치: 네트워크 네임스페이스 nt_u(10.233.1.0/24). iptables는 건드리지 않으며 종료 시 삭제한다.
# 설정은 아래 기본값을 쓰고, 같은 이름의 환경변수나 -c <env 파일>(없으면 스크립트 옆 ntn.env)로 덮어쓴다.
#   sudo N2_CYCLES=5 ./ntn_test.sh run n2
# =============================================================================
set -u

REAL_USER=${SUDO_USER:-${USER:-$(id -un)}}
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)

ORIG_PWD=$PWD
SCRIPT_DIR=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
ENV_SNAP=$(export -p)   # 명령행·환경변수로 준 값이 env 파일보다 우선하도록, 읽은 뒤 되돌림 (예: sudo CYCLES=5 ./스크립트 run)
if [[ "${1:-}" == "-c" ]]; then
  [[ -f "${2:-}" ]] || { echo "설정 파일 없음: ${2:-}" >&2; exit 1; }
  # shellcheck disable=SC1090
  source "$2"; SITE_ENV=$2; shift 2
elif [[ -f $SCRIPT_DIR/ntn.env ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/ntn.env"; SITE_ENV=$SCRIPT_DIR/ntn.env
fi
eval "$ENV_SNAP" 2>/dev/null; unset ENV_SNAP
SITE_ENV=${SITE_ENV:-}

# ------------------------------- 설정 ----------------------------------------
OAI_DIR=${OAI_DIR:-$REAL_HOME/openairinterface5g}
BUILD_DIR=${BUILD_DIR:-$OAI_DIR/cmake_targets/ran_build/build}
CONF_DIR=${CONF_DIR:-$SCRIPT_DIR}
GNB_CONF=${GNB_CONF:-$CONF_DIR/gnb_ntn.conf}
UE_CONF=${UE_CONF:-$CONF_DIR/ue_ntn.conf}
UECAP=${UECAP:-$CONF_DIR/uecap.xml}
BL_GNB_CONF=${BL_GNB_CONF:-$CONF_DIR/gnb.conf}     # init 입력, check의 BL 대조
BL_UE_CONF=${BL_UE_CONF:-$CONF_DIR/ue.conf}
NTN_REF_CONF=${NTN_REF_CONF:-}                     # init: NTN 줄을 옮겨 올 참조 gNB conf (예: OAI 예제 NTN conf)
OUT_ROOT=${OUT_ROOT:-$CONF_DIR/runs}

# 시나리오와 NTN 값: 우리 설계 결정(DC-03~06)과 EN-03_Orbit_Expectation.xlsx에서 온다 (외부 conf 값을 그대로 쓰지 않음)
#   DC-06 고도 600 km [TBC], 유효 최소 앙각 10°  → EN-03 RTT 최대 12.89 ms → 필요 Koffset 13 + 여유 1 = 14 (DC-04)
#   ta-Common·drift·driftVariant 0 (재생형),  DC-03 K_mac 0 (kmac 미설정)
#   rfsim SAT_LEO_REGEN은 UE 북극 고정의 천정 통과 패스를 그리고, UE 연결마다 앙각 0°(RTT 18.89 ms)부터 다시 시작한다.
#   → 모든 접속이 앙각 0°에서 일어나므로 rfsim 시험 Koffset = ceil(18.89) + 여유 1 = 20.
#     설계값 14는 rfsim에서 앙각 7.75° 미만(연결 후 무선 106 s)을 덮지 못함. 14로 접속이 되는지는 n7 스윕이 실측(경계 18·19 포함)
NTN_ALT_KM=${NTN_ALT_KM:-600}                # DC-06 공칭 고도 (rfsim 모델 고도와 같아야 함, check로 확인)
NTN_MIN_ELEV=${NTN_MIN_ELEV:-10}             # DC-06 유효 최소 앙각
NTN_KOFFSET_MARGIN=${NTN_KOFFSET_MARGIN:-1}  # DC-04 여유 (slot)
NTN_KOFFSET=${NTN_KOFFSET:-20}               # cellSpecificKoffset_r17 rfsim 시험값 (15 kHz slot = ms). 설계값 14는 conf_check·summary가 산식으로 계산
NTN_TA_COMMON=${NTN_TA_COMMON:-0}
NTN_TA_DRIFT=${NTN_TA_DRIFT:-0}
NTN_POSVEL=${NTN_POSVEL:-"0 -2163827 4912142 0 115277 50780"}   # SIB19 단위(위치 1.3 m, 속도 0.06 m/s). 채널 모델이 곧 덮어씀
NTN_CHAN_TYPE=${NTN_CHAN_TYPE:-SAT_LEO_REGEN}
NTN_NOISE_DB=${NTN_NOISE_DB:--100}           # 무잡음에 가까운 값 (DC-09: PHY 이상 채널 가정)

# BL과 같은 UE 옵션 + NTN UE 동기 옵션
UE_OPTS=${UE_OPTS:-"-C 2184200000 --CO -190000000 -r 52 --numerology 0 --band 256 --ue-scan-carrier"}
UE_NTN_OPTS=${UE_NTN_OPTS-"--rfsimulator.options chanmod --time-sync-I 0.1 --ntn-initial-time-drift -23 --initial-fo 50332 --cont-fo-comp 3"}
#   --initial-fo 50332: rfsim 모델(apply_channelmod.c 상수·식)의 앙각 0° DL Doppler, DL 2184.2 MHz
#   --ntn-initial-time-drift -23: 같은 모델의 앙각 0° 단방향 지연 변화율 −23.04 µs/s
#   --rfsimulator.options chanmod: UE 채널 모델은 명령행으로 켬. ue conf에 rfsimulator 블록을 두면 명령행 serveraddr가 무시되고
#   127.0.0.1로 접속함 (nt_20261110_162222 실측) → ue conf에는 channelmod 블록만 둠
LOG_OPTS=${LOG_OPTS:-"--log_config.global_log_options level,nocolor,time"}
GNB_EXTRA=${GNB_EXTRA:-""}
UE_EXTRA=${UE_EXTRA:-""}
MAC_DEBUG_OPTS=${MAC_DEBUG_OPTS:-"--log_config.nr_mac_log_level debug"}
UE_PCAP=${UE_PCAP:-1}                        # UE MAC pcap (--opt.type pcap): UE가 받은 SIB19 디코딩
GNB_OPT_PCAP=${GNB_OPT_PCAP:-1}              # n1·n4 gNB MAC pcap (--opt.type pcap): 송출한 SIB19 전부 (주기·내용)

# T-tracer (BL과 동일)
USE_T=${USE_T:-1}
T_DB=${T_DB:-$OAI_DIR/common/utils/T/T_messages.txt}
TRACER_DIR=${TRACER_DIR:-$OAI_DIR/common/utils/T/tracer}
GNB_T_PORT=${GNB_T_PORT:-2021}
UE_T_PORT=${UE_T_PORT:-2023}
RECORD_EXTRA=${RECORD_EXTRA-"-ON -off HEAVY -off LEGACY -off VCD -off GRAPHIC -on WIRESHARK -on MAC"}
TEXTLOG_ARGS=${TEXTLOG_ARGS-"-ON -full"}
REPLAY_PORT=${REPLAY_PORT:-2031}
WS_UDP_PORT=${WS_UDP_PORT:-9999}
WS_HEUR=${WS_HEUR:-mac_nr_udp}
AUTO_BUNDLE=${AUTO_BUNDLE:-1}
UPLOAD_BUNDLE=${UPLOAD_BUNDLE:-0}            # 1이면 run 끝에 업로드 묶음(<run>_upload.tar.gz)도 만듦. 대시보드는 *_dash.json만 있으면 됨 → 필요할 때 bundle <결과 디렉터리>
CLEAN_RAW=${CLEAN_RAW:-0}

# 시간 (wall 초). 채널 모델을 켜면 rfsim은 약 2배속 (무선 1 s ≈ wall 0.49 s, nt_20261110 실측)
GNB_READY_TIMEOUT=${GNB_READY_TIMEOUT:-90}
ATTACH_TIMEOUT=${ATTACH_TIMEOUT:-90}
RELEASE_TIMEOUT=${RELEASE_TIMEOUT:-20}
HOLD_SEC=${HOLD_SEC:-3}
IDLE_GAP=${IDLE_GAP:-3}

# 회차 구성
PHASES_DEFAULT=${PHASES_DEFAULT:-"n1 n2 n3 n4 n5 n6 n7 n8 n9"}   # n6·n8·n9는 훅이 없는 빌드면 자동 생략. NT-08(kmac 미송출)은 n1의 SIB19로 판정
N8_DROP=${N8_DROP:-50:1000}                   # n8 순서 맞춤: UE RLC가 DL 데이터 PDU(1000 B 이상)를 50번째마다 버림 (ntn_hooks.sh pdcp 훅)
N8_UDP_BW=${N8_UDP_BW:-10M}                   # n8 순서 맞춤 UDP DL 부하 (n3 회차의 포화 부하 N3_UDP_DL_BW보다 낮게: 혼잡 손실과 섞이지 않게)
N8_TIME=${N8_TIME:-20}                        # n8 각 부하 시간 (s)
LOAD_VALIDITY=${LOAD_VALIDITY-30}             # n3·n8 부하 회차만 ntn-UlSyncValidityDuration을 이 값(s)으로 바꾼 사본 사용. DL 포화 시 SI 슬롯 충돌로 SIB19 재획득이 막혀 T430이 만료되는 현상(별도 기록)이 부하 결과를 가리지 않게. 빈 값이면 gnb_ntn.conf 그대로
N8F=${N8F:-1}                                 # n8f (NT-18): HARQ 피드백 끈 사본(N3C_GNB)으로 같은 PDU 버림 시험. 0이면 생략
N3D_TIME=${N3D_TIME:-10}                      # n3d (NT-17): 피드백 끈 사본 + MAC debug, UDP DL 포화 시간 (s). 0이면 n3d 생략
N3D_FB_MASK=${N3D_FB_MASK-"FF000000"}         # n3d 부분 비활성 비트맵 (32비트 hex, 왼쪽 비트 = HARQ 0번). 기본 = 0~7번 끔·8~15번 켬 (n3d 구성의 DL HARQ는 16개라 16번 이상 비트는 무의미). 훅 OAI_TEST_HARQ_FB_MASK가 있을 때만, 빈 값이면 전부 끔
N3D_DEBUG=${N3D_DEBUG:-0}                     # n3d에 gNB MAC debug를 켤지 (기본 끔: 로그 부하로 gNB가 느려져 연결이 끊김. 끄면 T 기록의 HARQ 번호로 분석)
RSS_SAMPLE=${RSS_SAMPLE:-1}                   # n3 부하 동안 gNB VmRSS 1 s 간격 기록 (NT-17 메모리 누수)
N4E_POS_ERR_M=${N4E_POS_ERR_M--500}          # n4e (NT-10): UE conf position0 y에 더할 오차 (m). rfsim 위성 모델의 UE는 북극 고정이라 사전 보정만 어긋남. 빈 값이면 생략
                                              # 음수 = UE가 늦게 도착하는 쪽. +3000 m는 약 20 µs 일찍 도착 → gNB가 2칸 옆 순환 이동으로 검출(RAPID 불일치)해 접속 실패.
                                              # gNB PRACH 검출은 늦은 도착(0 ~ Ncs)만 받으므로, 일찍 도착하는 쪽은 작은 값도 실패함
N9_CHANGE_AFTER=${N9_CHANGE_AFTER:-60}        # n9 (NT-04 ②): 첫 SIB1 송출 뒤 SIB2 q-Hyst를 바꿀 무선 시각 (s, 첫 other-SI 스케줄 기준). UE가 붙은 뒤가 되도록
N9_HOLD=${N9_HOLD:-60}                        # n9: UE 접속 뒤 관찰 시간 (wall s, 변경 시점 포함)
N1_PRE=${N1_PRE:-20}                         # n1 UE 접속 전 gNB 단독 (wall s)
N1_HOLD=${N1_HOLD:-60}                       # n1 접속 후 유지 (SIB19 수집)
N1_POST=${N1_POST:-20}                       # n1 UE 종료 뒤
KOFFSET_SWEEP=${KOFFSET_SWEEP:-"$(seq -s ' ' 10 20) 40"}  # n7 (모든 접속이 앙각 0°, RTT 18.89 ms): 10~20을 1씩 + 40. 10~12는 상향 시점 불가(예상된 실패), 16~19는 SI 기동 순서 오류 재현, 40은 큰 offset(k2 + Koffset 46 슬롯)으로 롤오버를 넘는 스케줄 확인(NT-14)
                                                      #     14 설계값(EN-03) · 10 설계값보다 작은 값 (SIB19 수신 여부로 원인 구분)
                                                      #     K1·k2 최소값 덕에 RTT보다 작은 Koffset도 될 수 있어 실제 경계는 실측으로 정함
N7_TIME=${N7_TIME:-10}                       # n7 값마다 UDP UL·DL 시간 (grant 표본)
UE_SIB1_WAIT=${UE_SIB1_WAIT:-10}             # UE 동기(UE synchronized!) 뒤 이 시간(wall s) 안에 SIB1이 없으면 UE 정지로 보고 다시 띄움
UE_STUCK_RETRY=${UE_STUCK_RETRY:-3}          # 그 재기동 최대 횟수 (회차마다). 재기동한 회차는 cycles.csv 비고에 ue_retry=N
N7_ATTACH_TIMEOUT=${N7_ATTACH_TIMEOUT:-30}  # Koffset 사본(n7 전부, n4의 기본 외 값)의 UE 접속 최대 대기 시간 (wall s).
                                             #   OAI UE는 RA가 실패하면 다시 시도하지 않음(nt_20261111 실측) → 오래 기다려도 붙지 않음.
                                             #   붙는 값은 w35~w49 모두 4.1 s 안(전체 회차 최대 7.1 s) → 30 s. 2026.w49까지의 비교 실행은 90
N2_CYCLES=${N2_CYCLES:-10}
N2_DEBUG_CYCLES=${N2_DEBUG_CYCLES:-2}        # 앞 N회 MAC debug (DCI k·Koffset, TA 명령). 0이면 안 함
N2_DATA_CYCLES=${N2_DATA_CYCLES-"1"}        # iperf UDP를 할 회차 (ping은 매 회차)
N3_TIME=${N3_TIME:-20}
N3_UDP_DL_BW=${N3_UDP_DL_BW:-40M}            # 10 MHz 셀 상한(약 40~50 Mbps 무선 시간)보다 크게 → 포화
N3_UDP_UL_BW=${N3_UDP_UL_BW:-40M}
N3_TCP=${N3_TCP:-1}
N3B_MACRLC=${N3B_MACRLC-"num_dlharq = 32; num_ulharq = 32;"}   # 빈 값이면 n3b 생략
N3C_GNB=${N3C_GNB-"disable_harq = 1;"}            # n3c: gNBs 블록에 넣을 HARQ 피드백 끄기 (gnb_config.c GNB_DISABLE_HARQ, Rel-17 UE 전용). 빈 값이면 n3c 생략
N4_WALL=${N4_WALL:-900}                      # n4 연결 유지 최대 wall 시간 (패스 끝 표지가 먼저 오면 그때 끝냄)
N4_END_T=${N4_END_T:-380}                    # n4 종료 궤도 시각 (s, gNB 로그 'Satellite orbit: time'). 패스는 −385.7 ~ +385.7 s, 끝나면 모델이 패스 처음부터 반복
N4_PING_INT=${N4_PING_INT:-1}                # n4 연속 ping 간격 (s)
N4_KOFFSETS=${N4_KOFFSETS:-"20"}             # n4를 돌릴 Koffset 값들. gnb_ntn.conf 값은 그 conf로, 나머지는 사본으로 (예: "20 14")
FEEDER_DELAYS=${FEEDER_DELAYS:-"0 20 50 100 200 400"}   # N2/N3 추가 RTT (ms): 5GC → gNB 방향에 netem 지연
FEEDER_DESIGN_RTT=${FEEDER_DESIGN_RTT:-30}    # 설계 feeder link RTT 상한 (ms, NT-30 합격 범위)
FEEDER_OUTAGES=${FEEDER_OUTAGES:-"10 60"}     # 단절 시간 (wall s, SCTP는 실시간으로 동작)
FEEDER_RECOVER=${FEEDER_RECOVER:-30}          # 복구 후 관찰 (wall s)
FEEDER_CONTAINERS=${FEEDER_CONTAINERS:-"oai-amf oai-upf"}
FEEDER_LONG=${FEEDER_LONG:-1}                 # 긴 단절 n5c (1: 시행, 0: 생략). SCTP가 연결을 끊을 때까지 단절 → 약 8~14분
FEEDER_LONG_MAX=${FEEDER_LONG_MAX:-}          # 긴 단절 상한 (wall s). 비우면 net.sctp.* 값으로 계산한 SCTP 끊김 예상 범위의 상한 + 60
FEEDER_LONG_HOLD=${FEEDER_LONG_HOLD:-30}      # SCTP 끊김을 본 뒤 단절을 더 유지하는 시간 (s)
FEEDER_LONG_RECOVER=${FEEDER_LONG_RECOVER:-90} # 복구 뒤 NG Setup 재수립을 기다리는 시간 (s)
N6_CUT_AFTER=${N6_CUT_AFTER:-30}              # n6: 첫 SI 스케줄 뒤 차단 시작 (훅 단위 그대로)
N6_CUT_COUNTS=${N6_CUT_COUNTS:-"40 75"}       # n6 gNB 훅: 차단할 SIB19 개수 (160 ms 단위). validity보다 길어야 만료 (5 s → 35↑, 10 s → 70↑)
N6_UE_DROP=${N6_UE_DROP:-"30:15"}             # n6 UE 훅: SIB19 무시 "<시작>:<길이>" (무선 s, UE의 첫 SIB19 기준). 길이 > validity여야 만료
N6_MODES=${N6_MODES:-"default resume ra"}     # n6 UE 훅: 회복 방식 (default=원래 동작, resume=38.321 5.2a 상향 재개, ra=C-RNTI RA)
N6_OBSERVE=${N6_OBSERVE:-40}                  # n6: SIB19 무시 구간이 끝난 뒤 관찰 (wall s). gNB UL failure 해제(무선 30 s ≈ wall 15 s)를 포함하도록

# 데이터
DN_IP=${DN_IP:-192.168.70.135}
DN_CONTAINER=${DN_CONTAINER:-oai-ext-dn}
UE_TUN=${UE_TUN:-oaitun_ue1}
PING_COUNT=${PING_COUNT:-20}
IPERF_TIME=${IPERF_TIME:-10}
IPERF_UDP_BW=${IPERF_UDP_BW:-2M}
IPERF_PORT=${IPERF_PORT:-5213}               # 기존 iperf3 서버(5201)·RC(5211·5212)와 겹치지 않는 포트

# 캡처
CAPTURE_PCAP=${CAPTURE_PCAP:-1}
CN_IF=${CN_IF:-demo-oai}
MYSQL_CONTAINER=${MYSQL_CONTAINER:-mysql}
MYSQL_PASS=${MYSQL_PASS:-linux}
CN5G_DIR=${CN5G_DIR:-$REAL_HOME/oai-cn5g-fed/docker-compose}
CN5G_COMPOSE=${CN5G_COMPOSE:-docker-compose-basic-nrf.yaml}

NS_NAME=nt_u; NS_NET=233
conf_imsi() { grep -vE '^[[:space:]]*#' "$1" 2>/dev/null | grep -oE 'imsi[[:space:]]*=[[:space:]]*"[0-9]+"' | head -1 | grep -oE '[0-9]+'; }
# -----------------------------------------------------------------------------

RECORD=$TRACER_DIR/record
TEXTLOG=$TRACER_DIR/textlog
MACPDU=$TRACER_DIR/macpdu2wireshark
REPLAY=$TRACER_DIR/replay

pkt_count() {
  if command -v capinfos >/dev/null; then capinfos -c -M "$1" 2>/dev/null | awk -F: '/Number of packets/{gsub(/ /,"",$2); print $2+0}'
  elif command -v tshark >/dev/null; then tshark -r "$1" 2>/dev/null | wc -l
  else tcpdump -q -r "$1" 2>/dev/null | wc -l; fi
}

PIDS=()
log()  {
  local m; m="$(date +%H:%M:%S) $*"
  if [[ -n "${RUN_DIR:-}" && -d "$RUN_DIR" ]]; then echo "$m" | tee -a "$RUN_DIR/runner.log" >&2; else echo "$m" >&2; fi
}
die()  { log "ERROR: $*"; progress failed "" "$*"; exit 1; }
LOG_ONCE_SH=${SCRIPT_DIR%/*}/common/log_once.sh   # 같은 알림은 두 번째부터 짧게 (log_once, log_once_summary)
if [[ -f $LOG_ONCE_SH ]]; then source "$LOG_ONCE_SH"; else log_once() { log "$2"; }; log_once_summary() { :; }; fi
# 진행 상황 (웹 화면이 읽음): <run_dir>/progress.json — state running|analyzing|post|done|failed|stopped, 지금 회차, 끝난 회차
PROGRESS_PHASES=""; PROGRESS_DONE=""
progress() {  # progress <state> [회차] [메모]
  [[ -n ${RUN_DIR:-} && -d ${RUN_DIR:-/nonexistent} ]] || return 0
  local note=${3:-}; note=${note//\\/\\\\}; note=${note//\"/\\\"}
  printf '{"state":"%s","phase":"%s","phases":"%s","done":"%s","note":"%s","t":%s}\n' \
    "$1" "${2:-}" "$PROGRESS_PHASES" "${PROGRESS_DONE# }" "${note:0:300}" "$(date +%s)" >"$RUN_DIR/.progress.tmp" && mv -f "$RUN_DIR/.progress.tmp" "$RUN_DIR/progress.json"
  # 단계가 바뀔 때마다 시각을 남김 (웹이 지난 실행들의 단계별 소요 시간으로 예상 종료 시각을 계산)
  if [[ "$1 ${2:-}" != "${_PROG_KEY:-}" ]]; then _PROG_KEY="$1 ${2:-}"; printf '%s\t%s\t%s\n' "$(date +%s)" "$1" "${2:-}" >>"$RUN_DIR/progress.log"; fi
}
PHASE_ANALYSIS=${PHASE_ANALYSIS:-1}   # 1이면 회차가 끝날 때마다(gNB·UE 정지 상태) 그 회차 기록을 변환·관측·판정 → 중간 결과. 시험 트래픽과 겹치지 않음
phase_analysis() {  # phase_analysis <회차>
  (( PHASE_ANALYSIS )) || return 0
  local t0=$SECONDS
  progress analyzing "$1"
  log "$1 회차 중간 분석 (기록 변환·관측·판정, 다음 회차는 끝난 뒤 시작)"
  ( cmd_post "$RUN_DIR"; cmd_observe "$RUN_DIR"; SUMMARY_PHASES="$PROGRESS_DONE" SUMMARY_PARTIAL="${PROGRESS_DONE# } 회차까지" cmd_summary "$RUN_DIR" ) \
    >>"$RUN_DIR/phase_analysis.log" 2>&1 || log "[경고] 중간 분석 실패 → phase_analysis.log (시험은 계속)"
  log "$1 회차 중간 분석 끝 ($((SECONDS - t0)) s) → nt_dash.json 갱신"
}

now()  { date +%s.%N; }
sub()  { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.3f", b-a}'; }
need_root() { [[ $EUID -eq 0 ]] || die "sudo로 실행하세요 (ip netns, tc, docker, tcpdump 필요)"; }
t_opts() { (( USE_T )) && printf -- '--T_stdout 2 --T_port %s' "$1"; }
cnt() { local c; c=$(grep -c -- "$2" "$1" 2>/dev/null); echo "${c:-0}"; }
cnt_e() { local c; c=$(grep -c -E -- "$2" "$1" 2>/dev/null); echo "${c:-0}"; }
# SIB19 기대 수신 건수: UE 로그만으로 계산 (분석 단계 불필요). 출력 "최소 최대 무선s sib19_timer_ms", 근거 없으면 빈 줄.
#   무선 시간 = 첫 SIB19 수신 ~ 마지막 "Satellite orbit: time" 줄 (궤도 시각 = 무선 시각, wall은 그 사이를 보간)
#   UE는 sib19_timer(validity/2)가 끝날 때마다 다시 받으므로: 최대 = 1 + T/주기 (즉시 수신),
#   최소 = 1 + T/(주기+0.16 s) (매번 SI 주기 160 ms를 기다린 경우). 최소보다 적으면 재획득이 늦거나 빠진 것.
sib19_expect() {
  python3 - "$1" <<'PY' 2>/dev/null
import bisect, re, sys
W, R, S, tm, D = [], [], [], None, []
for l in open(sys.argv[1], errors="replace"):
    m = re.match(r"(\d+\.\d+) ", l)
    if not m: continue
    t = float(m.group(1))
    o = re.search(r"Satellite orbits?: time (-?\d+(?:\.\d+)?) s", l)
    if o: W.append(t); R.append(float(o.group(1))); continue   # 궤도 시각(무선 s). n4처럼 패스 끝에서 패스 처음으로 돌아갈 수 있음
    if "Found SIB19" in l: S.append(t)
    if "dropped [test" in l:   # 진단 훅이 버린 SIB19는 수신으로 치지 않고, 그 구간은 기대값 계산에서 뺌
        D.append(t)
        if S: S.pop()
    k = re.search(r"sib19_timer:(\d+) ms", l)
    if k: tm = int(k.group(1))
if len(W) < 2 or not S or not tm: sys.exit()
# 궤도 시각이 패스 처음으로 돌아가면(패스 반복) 그대로 빼면 안 되므로, 이웃한 줄 사이의 양의 증가분만 누적한 무선 시각으로 바꾼다
C = [0.0]
for a_, b_ in zip(R, R[1:]): C.append(C[-1] + (b_ - a_ if 0 < b_ - a_ < 30 else 1.0))   # 패스 반복·건너뜀 구간은 궤도 줄 간격(무선 1 s)으로
R = C
def radio(t):
    i = min(max(bisect.bisect_left(W, t), 1), len(W) - 1); a, b = i - 1, i
    return R[a] + (R[b] - R[a]) * (t - W[a]) / (W[b] - W[a]) if W[b] > W[a] else R[a]
T = R[-1] - radio(S[0]); p = tm / 1000; drop = 0.0
if D:   # 무시 구간: 무시 직전 마지막 수신 ~ 무시 뒤 첫 수신 (그 사이 재획득 주기는 돌지 않음)
    before = max([x for x in S if x < D[0]], default=D[0]); after = min([x for x in S if x > D[-1]], default=D[-1])
    drop = radio(after) - radio(before); T -= drop
if T > 0: print(1 + int(T // (p + 0.16)), 1 + int(T // p), f"{T:.0f}", tm, f"{drop:.0f}")
PY
}
cnt_from() { local c; c=$(tail -n +"$(( $2 + 1 ))" "$1" 2>/dev/null | grep -c -E -- "$3"); echo "${c:-0}"; }
lines() { wc -l <"$1" 2>/dev/null || echo 0; }
uptime_s() { cut -d' ' -f1 /proc/uptime; }   # OAI 로그 time 옵션과 같은 시계
# 시험 PC CPU 상태: 다른 프로그램이 CPU를 쓰면 rfsim 배속·처리율이 달라지므로 회차·부하마다 기록
cpu_snap() { awk '/^cpu /{t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6; exit}' /proc/stat; }   # "전체 idle" (jiffies, guest 제외)
cpu_busy() {  # cpu_busy "<cpu_snap 시작>" "<cpu_snap 끝>" → 그 사이 CPU 사용률 % (전체 코어 평균)
  [[ -n $1 && -n $2 ]] || { echo NA; return; }
  awk -v a="$1" -v b="$2" 'BEGIN{split(a,x," "); split(b,y," "); dt=y[1]-x[1]; di=y[2]-x[2]; if (dt>0) printf "%.0f", 100*(dt-di)/dt; else print "NA"}'
}
load1() { cut -d' ' -f1 /proc/loadavg; }   # 1분 평균 부하 (실행 대기 프로세스 수)
NCPU=$(nproc 2>/dev/null || echo "?")
in_list() { [[ "$2" == "all" ]] && return 0; local x; for x in $2; do [[ "$x" == "$1" ]] && return 0; done; return 1; }

start_record() {  # start_record <port> <out.raw> [<netns>]
  local port=$1 out=$2 ns=${3:-} i pid pre=()
  [[ -n $ns ]] && pre=(ip netns exec "$ns")
  for i in $(seq 1 30); do
    # shellcheck disable=SC2086
    "${pre[@]}" "$RECORD" -d "$T_DB" -ip 127.0.0.1 -p "$port" -o "$out" $RECORD_EXTRA >"$out.log" 2>&1 &
    pid=$!; sleep 1
    if kill -0 "$pid" 2>/dev/null; then echo "$pid"; return 0; fi
  done
  return 1
}

stop_pid() {  # stop_pid <pid> <signal> <timeout>
  local pid=$1 sig=${2:-INT} to=${3:-10} i
  [[ -z $pid ]] && return 0
  kill -0 "$pid" 2>/dev/null || return 0
  kill -s "$sig" "$pid" 2>/dev/null
  for i in $(seq 1 $((to * 5))); do kill -0 "$pid" 2>/dev/null || return 0; sleep 0.2; done
  kill -9 "$pid" 2>/dev/null; return 1
}

wait_log() {  # wait_log <file> <pattern> <timeout> [<min_count>]
  local f=$1 pat=$2 to=$3 min=${4:-1} end
  end=$(( $(date +%s) + to ))
  while (( $(date +%s) < end )); do
    (( $(cnt "$f" "$pat") >= min )) && return 0
    sleep 0.2
  done
  return 1
}

# ---------------------------- 네임스페이스 -----------------------------------
ns_up() {
  ip netns list 2>/dev/null | grep -qw "$NS_NAME" && ns_down
  ip netns add "$NS_NAME" || die "netns 생성 실패: $NS_NAME"
  ip link add ntv-u type veth peer name ntu-u
  ip link set ntu-u netns "$NS_NAME"
  ip addr add "10.$NS_NET.1.100/24" dev ntv-u; ip link set ntv-u up
  ip netns exec "$NS_NAME" ip link set lo up
  ip netns exec "$NS_NAME" ip addr add "10.$NS_NET.1.1/24" dev ntu-u
  ip netns exec "$NS_NAME" ip link set ntu-u up
}
ns_down() { ip link delete ntv-u 2>/dev/null; ip netns delete "$NS_NAME" 2>/dev/null; return 0; }

iperf_server() {  # iperf_server start|stop — 이 스크립트가 띄운 포트만 다룬다
  if [[ $1 == start ]]; then
    iperf_server stop
    docker exec -d "$DN_CONTAINER" iperf3 -s -J -p "$IPERF_PORT" >/dev/null 2>&1 || log "[경고] $DN_CONTAINER iperf3 -p $IPERF_PORT 기동 실패"
    sleep 1
  else
    docker exec "$DN_CONTAINER" sh -c "for q in \$(pidof iperf3); do
        tr '\\0' ' ' </proc/\$q/cmdline | grep -qE -- '-p $IPERF_PORT( |\$)' && kill \$q; done" >/dev/null 2>&1
  fi
  return 0
}

# ------------------------- feeder link (tc netem) -----------------------------
# 재생형에서 feeder link = gNB(호스트)와 5GC(컨테이너) 사이의 N2(SCTP)·N3(GTP-U).
# 지연: 5GC 컨테이너(AMF·UPF) 안에서 gNB 주소로 가는 패킷에만 netem 지연 → 추가 RTT = 설정값.
#       캡처(CN_IF)는 gNB 쪽에서 본 시각과 같다 (gNB 송신은 즉시, 응답은 지연 뒤 도착).
# 단절: 위 + 호스트 CN_IF 송신(gNB → 5GC)에도 100% 손실.
GNB_N2_IP=""
gnb_n2_ip() {  # gNB conf의 NG 주소 (없으면 CN_IF 주소)
  local ip
  ip=$(grep -vE '^[[:space:]]*#' "$GNB_CONF" 2>/dev/null | grep -m1 -E 'GNB_IPV4_ADDRESS_FOR_NG_AMF|GNB_IPV4_ADDRESS_FOR_NGU' \
       | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | head -1)
  [[ -z $ip ]] && ip=$(ip -4 -o addr show "$CN_IF" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)
  echo "$ip"
}
cpid() { docker inspect -f '{{.State.Pid}}' "$1" 2>/dev/null; }
sctp_abort_est() {  # 하트비트만 오갈 때 SCTP(리눅스 커널)가 연결을 끊기까지 예상 시간 (s): "중앙값 파라미터…lo=하한 hi=상한"
  # 리눅스 동작: 하트비트 타이머 = RTO ± RTO/2 (+ hb_interval, 단 경로가 PF 상태면 안 더함). 응답이 없을 때마다 오류 1 → RTO 두 배(상한 rto_max)
  #   오류 > pf_retrans(기본 0)면 PF(잠재 장애) → hb_interval 없이 RTO 간격으로 재시도, 오류 > path_max_retrans(기본 5)면 INACTIVE → 다시 hb_interval + RTO
  #   오류가 association_max_retrans(기본 10)에 이르면 그다음 타이머에서 연결 끊음. 단절 시작 ~ 첫 하트비트는 0 ~ (hb_interval + RTO) 사이(위상)
  local hb rmin rmax amr pmr pfe pfr e rto h c lo hi
  hb=$(sysctl -n net.sctp.hb_interval 2>/dev/null || echo 30000); rmin=$(sysctl -n net.sctp.rto_min 2>/dev/null || echo 1000)
  rmax=$(sysctl -n net.sctp.rto_max 2>/dev/null || echo 60000); amr=$(sysctl -n net.sctp.association_max_retrans 2>/dev/null || echo 10)
  pmr=$(sysctl -n net.sctp.path_max_retrans 2>/dev/null || echo 5); pfe=$(sysctl -n net.sctp.pf_enable 2>/dev/null || echo 1)
  pfr=$(sysctl -n net.sctp.pf_retrans 2>/dev/null || echo 0)
  rto=$rmin
  c=$(( (hb + rto) / 2 + hb + rto )); lo=$(( hb + rto / 2 )); hi=$(( 2 * (hb + rto) + rto ))   # 위상 + 첫 하트비트 타이머
  for (( e = 1; e <= amr; e++ )); do
    rto=$(( rto * 2 )); (( rto > rmax )) && rto=$rmax
    h=$hb; (( e <= pmr && pfe && e > pfr )) && h=0
    c=$(( c + h + rto )); lo=$(( lo + h + rto / 2 )); hi=$(( hi + h + rto * 3 / 2 ))
  done
  echo "$(( c / 1000 )) hb=$hb rto_min=$rmin rto_max=$rmax amr=$amr pmr=$pmr pf=$pfe pfr=$pfr lo=$(( lo / 1000 )) hi=$(( hi / 1000 ))"
}
ngap_assoc() {  # 호스트(gNB)의 NGAP SCTP 연결 수 (상대 포트 38412)
  awk 'NR > 1 && ($12 == 38412 || $13 == 38412)' /proc/net/sctp/assocs 2>/dev/null | wc -l
}
feeder_clear() {
  local c p
  for c in $FEEDER_CONTAINERS; do
    p=$(cpid "$c"); [[ -n $p && $p != 0 ]] && nsenter -t "$p" -n tc qdisc del dev eth0 root >/dev/null 2>&1
  done
  tc qdisc del dev "$CN_IF" root >/dev/null 2>&1
  return 0
}
feeder_set() {  # feeder_set <추가 RTT ms> [loss %]
  local d=$1 loss=${2:-0} c p ok=0
  feeder_clear
  [[ $d == 0 && $loss == 0 ]] && return 0
  [[ -z $GNB_N2_IP ]] && GNB_N2_IP=$(gnb_n2_ip)
  for c in $FEEDER_CONTAINERS; do
    p=$(cpid "$c")
    [[ -z $p || $p == 0 ]] && { log "  [경고] 컨테이너 $c PID 없음 → 지연 미적용"; continue; }
    nsenter -t "$p" -n tc qdisc add dev eth0 root handle 1: prio bands 3 priomap 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1 >/dev/null 2>&1
    nsenter -t "$p" -n tc qdisc add dev eth0 parent 1:3 handle 30: netem delay "${d}ms" $( (( loss > 0 )) && echo "loss ${loss}%") >/dev/null 2>&1
    if nsenter -t "$p" -n tc filter add dev eth0 parent 1:0 protocol ip u32 match ip dst "$GNB_N2_IP/32" flowid 1:3 >/dev/null 2>&1; then ok=$((ok + 1))
    else log "  [경고] $c netem 필터 실패 (tc·sch_netem 확인)"; fi
  done
  if (( loss > 0 )); then
    tc qdisc add dev "$CN_IF" root netem loss "${loss}%" >/dev/null 2>&1 || log "  [경고] $CN_IF netem loss 실패"
  fi
  echo "$(uptime_s) feeder rtt_add=${d} loss=${loss} containers_ok=${ok}" >>"$RUN_DIR/feeder_marks.txt"
  return 0
}

RUN_STAGE=""; CUR_PHASE=""; DONE_PHASES=""; RUN_PHASES=""; EXIT_DONE=0
POST_STEPS="post observe scan summary$( (( UPLOAD_BUNDLE )) && echo " bundle")"
post_desc() { case $1 in post) echo "pcap 변환";; observe) echo "관측 정리";; scan) echo "OAI 소스 정적 검색";; summary) echo "판정표";; bundle) echo "업로드 묶음";; esac; }

phase_head() { log ""; log "=== $*"; }   # 회차 머리글: 앞에 빈 줄

resume_hint() {  # run이 끝나지 못했을 때: 어디서 멈췄고 무엇을 이어서 하면 되는지
  [[ -n ${RUN_DIR:-} && -d ${RUN_DIR:-/nonexistent} && -n $RUN_STAGE && $RUN_STAGE != done ]] || return 0
  local rel me st left="" p started=0
  rel=$(realpath --relative-to="$ORIG_PWD" "$RUN_DIR" 2>/dev/null || echo "$RUN_DIR")
  me=$(realpath --relative-to="$ORIG_PWD" "$SCRIPT_DIR/$(basename "$0")" 2>/dev/null || echo "$0"); [[ $me == */* ]] || me=./$me
  echo
  echo "================ 실행이 끝나지 않음 ================"
  if [[ $RUN_STAGE == phases ]]; then
    for p in $RUN_PHASES; do [[ " $DONE_PHASES " == *" $p "* || $p == "$CUR_PHASE" ]] || left+=" $p"; done
    echo "멈춘 곳: ${CUR_PHASE:-?} 회차 도중 (끝난 회차:${DONE_PHASES:- 없음})"
    echo "1) 끝난 회차 결과 정리 (이 디렉터리, 후처리 $(wc -w <<<"$POST_STEPS")단계):"
    for st in $POST_STEPS; do echo "     $( [[ $st == summary || $st == scan ]] && echo "" || echo "sudo ")$me $st $rel     # $(post_desc "$st")"; done
    echo "2) 멈춘 회차와 남은 회차는 새로 실행: sudo $me run ${CUR_PHASE}${left}"
  else
    echo "멈춘 곳: 후처리 $RUN_STAGE ($(post_desc "$RUN_STAGE")) — 회차는 모두 끝남"
    echo "이어서 (이 단계부터):"
    for st in $POST_STEPS; do
      [[ $st == "$RUN_STAGE" ]] && started=1
      (( started )) && echo "     $( [[ $st == summary || $st == scan ]] && echo "" || echo "sudo ")$me $st $rel     # $(post_desc "$st")"
    done
  fi
  echo "===================================================="
}

on_exit() {
  (( EXIT_DONE )) && return 0; EXIT_DONE=1
  cleanup
  [[ $RUN_STAGE == done || -z $RUN_STAGE ]] || progress stopped "$CUR_PHASE" "중지됨 (${RUN_STAGE})"
  resume_hint
}

cleanup() {
  local p
  for p in "${PIDS[@]+"${PIDS[@]}"}"; do stop_pid "$p" INT 5 >/dev/null; done
  PIDS=()
  [[ $EUID -eq 0 ]] && { feeder_clear; ns_down; iperf_server stop; }
  [[ -n "${RUN_DIR:-}" && -d "$RUN_DIR" ]] && chown -R "$REAL_USER": "$RUN_DIR" 2>/dev/null
}

# -------------------------------- gNB ----------------------------------------
GPID=""; GREC=""; GNB_LOG=""; GNB_NAME=""; GNB_T0=""
start_gnb() {  # start_gnb <이름> <conf> <추가 옵션> [<환경변수 "K=V K=V">] [<NGSetup timeout>]
  local name=$1 conf=$2 extra=$3 envs=${4:-} to=${5:-$GNB_READY_TIMEOUT} pc=""
  GNB_NAME=$name; GNB_LOG=$RUN_DIR/$name.log
  case $name in gnb_n1|gnb_n4|gnb_n4k*|gnb_n8|gnb_n9) (( GNB_OPT_PCAP )) && pc="--opt.type pcap --opt.path $RUN_DIR/${name}_opt.pcap" ;; esac
  log "[$name] gNB 기동 ($(basename "$conf")${extra:+, $extra}${envs:+, 환경 $envs})"
  GNB_T0=$(now)
  # shellcheck disable=SC2046,SC2086
  env $envs "$BUILD_DIR/nr-softmodem" -O "$conf" --rfsim $(t_opts "$GNB_T_PORT") $LOG_OPTS $GNB_EXTRA $pc $extra >"$GNB_LOG" 2>&1 &
  GPID=$!; PIDS+=("$GPID"); GREC=""
  if (( USE_T )); then
    GREC=$(start_record "$GNB_T_PORT" "$RUN_DIR/$name.raw") || die "gNB T record 연결 실패"
    PIDS+=("$GREC")
  fi
  local ok=1 ngs
  wait_log "$GNB_LOG" "Received NGSetupResponse" "$to" || ok=0
  ngs=$( (( ok )) && sub "$GNB_T0" "$(now)" || echo NA)
  # NTN 설정 적용 확인 (로그 문구는 OAI 버전마다 다를 수 있어 경고만)
  local sib19 chan
  # 채널 모델은 NGSetup 뒤 RU 시작 때 할당됨 (실측: NGSetupResponse 약 70 ms 뒤) → 최대 10 s 기다린 뒤 셈
  local cpat="Random channel .* activated|Model rfsimu_channel_ue[0-9]+ type SAT_LEO[A-Z_]* allocated" e10=$(( $(date +%s) + 10 ))
  while (( $(cnt_e "$GNB_LOG" "$cpat") == 0 && $(date +%s) < e10 )); do sleep 0.2; done
  sib19=$(cnt "$GNB_LOG" "activate SIB19"); chan=$(cnt_e "$GNB_LOG" "$cpat")
  echo "$name,$(basename "$conf"),$ok,$ngs,$sib19,$chan,${envs:-},$(uptime_s)" >>"$RUN_DIR/gnb_runs.csv"
  (( ok )) || { log "  NGSetup 실패 (${to}s)"; return 1; }
  (( sib19 )) || log_once gnb_nosib19 "  [경고] gNB 로그에 'activate SIB19' 없음 → conf의 du_sibs 확인"
  (( chan )) || log_once gnb_nochan "  [경고] gNB 로그에 채널 모델 활성 표지 없음 → rfsimulator options·channelmod 확인"
  log "[$name] gNB 준비 완료 (기동 ~ NGSetup 응답 ${ngs} s, SIB19 활성 $( (( sib19 )) && echo OK || echo 없음), rfsim 위성 채널 모델 준비 $( (( chan )) && echo OK || echo 없음))"
  sleep 2
}
stop_gnb() {
  log "[$GNB_NAME] gNB 정지"
  stop_pid "$GPID" INT 20 >/dev/null
  [[ -n $GREC ]] && stop_pid "$GREC" INT 5 >/dev/null
  sleep 3
  local f; for f in "$RUN_DIR"/nr*_stats.log; do [[ -f $f ]] && mv "$f" "$RUN_DIR/${GNB_NAME}_$(basename "$f")"; done
}
gnb_alive() { kill -0 "$GPID" 2>/dev/null; }
RSSPID=""
rss_start() {  # rss_start <tag> — gNB VmRSS(kB)를 1 s마다 data_<tag>_rss.txt에 'uptime kB'로 기록 (NT-17 메모리 누수)
  (( RSS_SAMPLE )) || return 0
  local f=$RUN_DIR/data_${1}_rss.txt p=$GPID
  ( while kill -0 "$p" 2>/dev/null; do echo "$(uptime_s) $(awk '/^VmRSS:/{print $2}' "/proc/$p/status" 2>/dev/null)"; sleep 1; done ) >"$f" 2>/dev/null &
  RSSPID=$!; PIDS+=("$RSSPID")
}
rss_stop() { [[ -n $RSSPID ]] && { kill "$RSSPID" 2>/dev/null; wait "$RSSPID" 2>/dev/null; RSSPID=""; }; return 0; }

# -------------------------------- UE -----------------------------------------
UPID=""; URPID=""; ULOG=""; UL0=0; UIP=""; URNTI=""; UT0=""; UTIP=""; UTAG=""
start_ue() {  # start_ue <tag> [UE 추가 옵션]
  local tag=$1 extra=${2:-} pc=""
  [[ ${UE_RESTARTING:-0} == 1 ]] || UE_RETRY=0
  UEXTRA=$extra
  UTAG=$tag; ULOG=$RUN_DIR/ue_${tag}.log; UL0=$(lines "$GNB_LOG"); UIP=""; URNTI=""; UTIP=""
  (( UE_PCAP )) && pc="--opt.type pcap --opt.path $RUN_DIR/ue_${tag}_mac.pcap"
  log "[ue_$tag] UE 기동 ($(basename "$UE_CONF"), $(basename "$UECAP")${extra:+, 추가 옵션:$extra}${UE_ENV:+, 환경 $UE_ENV})"
  UT0=$(now); UCPU0=$(cpu_snap)
  # shellcheck disable=SC2086
  # shellcheck disable=SC2086
  ip netns exec "$NS_NAME" env ${UE_ENV:-} "$BUILD_DIR/nr-uesoftmodem" -O "$UE_CONF" --rfsim --rfsimulator.serveraddr "10.$NS_NET.1.100" \
    $UE_OPTS $UE_NTN_OPTS --uecap_file "$UECAP" $(t_opts "$UE_T_PORT") $LOG_OPTS $UE_EXTRA $pc $extra >"$ULOG" 2>&1 &
  UPID=$!; PIDS+=("$UPID"); URPID=""; disown "$UPID" 2>/dev/null   # kill 때 bash 'Killed' 알림 숨김
  if (( USE_T )); then
    URPID=$(start_record "$UE_T_PORT" "$RUN_DIR/ue_${tag}.raw" "$NS_NAME") || log_once ue_trec "  [경고] UE T record 연결 실패"
    [[ -n $URPID ]] && PIDS+=("$URPID")
  fi
}

ue_stuck_restart() {  # 동기 뒤 SIB1을 못 읽고 멈춘 UE를 다시 띄움 (OAI nrUE 간헐 현상: 동기 직후 슬롯 정렬 어긋남)
  local rx hs
  rx=$(grep -m1 -oE "rx_offset [0-9]+" "$ULOG" | awk '{print $2}'); hs=$(grep -m1 -oE "hw_slot_offset [0-9]+" "$ULOG" | awk '{print $2}')
  UE_RETRY=$(( ${UE_RETRY:-0} + 1 ))
  log "  [경고] UE 동기 뒤 ${UE_SIB1_WAIT}s 동안 SIB1 없음 (rx_offset ${rx:-?}, hw_slot_offset ${hs:-?}) → UE 재기동 ${UE_RETRY}/${UE_STUCK_RETRY}"
  stop_pid "$UPID" INT 5 >/dev/null || true
  [[ -n ${URPID:-} ]] && stop_pid "$URPID" INT 5 >/dev/null
  mv -f "$ULOG" "${ULOG%.log}.stuck${UE_RETRY}.log" 2>/dev/null
  sleep 2
  UE_RESTARTING=1; start_ue "$UTAG" "$UEXTRA"; UE_RESTARTING=0
}

wait_attach() {  # wait_attach <timeout> → 0 성공
  local to=$1 end ip tsync=""
  end=$(( $(date +%s) + to ))
  while (( $(date +%s) < end )); do
    kill -0 "$UPID" 2>/dev/null || { log "  UE 프로세스 종료됨 ($ULOG)"; return 1; }
    if [[ -z $tsync ]] && grep -q "UE synchronized!" "$ULOG" 2>/dev/null; then tsync=$(date +%s); fi
    if [[ -n $tsync ]] && (( $(date +%s) - tsync >= UE_SIB1_WAIT )) && ! grep -q "SIB1 decoded" "$ULOG" 2>/dev/null \
       && (( ${UE_RETRY:-0} < UE_STUCK_RETRY )); then
      ue_stuck_restart; tsync=""; end=$(( $(date +%s) + to )); continue
    fi
    if grep -q -E "bringing TUN $UE_TUN up|TUN Interface $UE_TUN successfully configured" "$ULOG" 2>/dev/null; then
      ip=$(ip netns exec "$NS_NAME" ip -4 -o addr show "$UE_TUN" 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
      if [[ -n $ip ]]; then
        UIP=$ip; UTIP=$(now)
        ip netns exec "$NS_NAME" ip route replace "$DN_IP/32" dev "$UE_TUN" 2>/dev/null
        URNTI=$(tail -n +"$(( UL0 + 1 ))" "$GNB_LOG" | grep -oE "Adding new UE context with RNTI 0x[0-9a-f]+" | tail -1 | grep -oE "[0-9a-f]+$")
        log "  접속 성공 ip=$ip rnti=${URNTI:-?}: UE 기동 → IP 할당 ($(sub "$UT0" "$UTIP") s, wall)"
        return 0
      fi
    fi
    sleep 0.2
  done
  log "  접속 안 됨 (timeout ${to}s)"
  return 1
}

ue_ping() {  # ue_ping <count> <out> → "손실% 평균ms"
  local f=$2
  # -D: 줄마다 시각(epoch) → 지연 급증·손실 시점을 UE·gNB 로그와 맞출 수 있음, -O: 응답 없는 순번도 남김
  ip netns exec "$NS_NAME" ping -D -O -I "$UE_TUN" -c "$1" -i 0.2 -W 5 "$DN_IP" >"$f" 2>&1
  echo "epoch_uptime_offset $(awk -v d="$(date +%s.%N)" -v u="$(uptime_s)" 'BEGIN{printf "%.3f", d-u}')" >>"$f"   # 로그 시계(uptime) = epoch − 이 값
  echo "$(grep -oE '[0-9.]+% packet loss' "$f" | cut -d% -f1) $(grep -oE '= [0-9.]+/[0-9.]+' "$f" | cut -d/ -f2)"
}

ue_iperf() {  # ue_iperf <out.json> <iperf3 옵션...>
  local out=$1 i; shift
  for i in 1 2 3; do
    ip netns exec "$NS_NAME" timeout $(( ${IPERF_T:-$IPERF_TIME} + 30 )) iperf3 -c "$DN_IP" -B "$UIP" -p "$IPERF_PORT" -J "$@" >"$out" 2>&1
    grep -q '"error"' "$out" || { sleep 2; return 0; }
    # 상향이 끊긴 UE(gNB UL Failure)라면 재시도해도 소용없음 → 원인을 남기고 중단 (재시도마다 최대 IPERF_T+30 s 낭비 방지)
    if [[ -n ${GNB_LOG:-} && -n ${UL0:-} ]] && (( $(cnt_from "$GNB_LOG" "$UL0" "Detected UL Failure") > 0 )); then
      log "  iperf 중단 ($(grep -o '"error":[^,}]*' "$out" | head -1)): gNB UL Failure 감지, UE T430 만료 $(cnt "${ULOG:-/dev/null}" "T430 expired")건 → 재시도 생략"
      return 1
    fi
    log "  iperf 재시도 $i ($(grep -o '"error":[^,}]*' "$out" | head -1))"; sleep 3
  done
}

# 해제 + 회차 지표 한 줄 (cycles.csv)
stop_ue() {  # stop_ue <phase> <attach_ok> [<비고>]
  local ph=$1 ok=$2 note=${3:-} rel=0 rm0 t_rel t_rm=""
  (( ${UE_RETRY:-0} > 0 )) && note="${note:+$note;}ue_retry=$UE_RETRY"
  rm0=$(cnt "$GNB_LOG" "Remove UE context")
  local rm_pre; rm_pre=$(cnt_from "$GNB_LOG" "$UL0" "Remove UE context")   # UE 기동 뒤 gNB가 이미 해제했는가 (UL failure 해제 등)
  (( ok && rm_pre > 0 )) && note="${note:+$note;}gnb_released_early"
  t_rel=$(now)
  local ucpu uload; ucpu=$(cpu_busy "${UCPU0:-}" "$(cpu_snap)"); uload=$(load1)   # UE 기동 ~ 정지 구간
  log "[ue_$UTAG] UE 정지 (SIGINT) | 시험 PC CPU 사용률 ${ucpu}% (UE 기동 ~ 정지 평균, 코어 ${NCPU}개), loadavg ${uload}"
  stop_pid "$UPID" INT 15 || log_once ue_kill "  [경고] UE가 SIGINT로 끝나지 않아 KILL"
  local cfail; cfail=$(cnt_e "$ULOG" "connect\(\) to .* failed")
  if (( ! ok && cfail > 3 )); then
    log "  [경고] UE가 rfsim 서버에 연결하지 못함 ($(grep -m1 -oE 'Trying to connect to [0-9.:]+' "$ULOG" 2>/dev/null), 실패 ${cfail}회) → ue conf의 rfsimulator 블록·serveraddr 확인"
  elif (( ok )) && (( $(cnt_e "$ULOG" "Model rfsimu_channel_enB[0-9]+ type SAT_LEO|Random channel .* activated") == 0 )); then
    log_once ue_nochan "  [경고] UE 로그에 채널 모델 표지 없음 → UE_NTN_OPTS의 --rfsimulator.options chanmod·ue conf channelmod 확인"
  fi
  if (( ok && rm_pre > 0 )); then rel=1   # 해제 시간(relt)은 UE 정지 기준이 아니므로 NA
  elif (( ok )) && wait_log "$GNB_LOG" "Remove UE context" "$RELEASE_TIMEOUT" $((rm0 + 1)); then rel=1; t_rm=$(now); fi
  [[ -n $URPID ]] && stop_pid "$URPID" INT 5 >/dev/null
  local l0=$UL0 l1 u=$ULOG
  l1=$(lines "$GNB_LOG")
  local ra_try cr_fail t300 rarw sync_fail t430 sib19 ctx_add ctx_rm ta_cmd ulf ex="-" a w
  ra_try=$(cnt "$u" "Initialization of 4-Step CBRA"); cr_fail=$(cnt "$u" "Contention resolution failed")
  t300=$(cnt_e "$u" "T300 expired|T300 timer expired"); sync_fail=$(cnt "$u" "synch Failed")
  # OAI UE는 RAR 창(ra-ResponseWindow) 타이머가 끝날 때만 "RAR reception failed"를 남긴다 (nr_rar_not_successful,
  # 호출처는 update_mac_dl_timers 하나). RAR 미검출·RAPID 불일치도 창이 끝나야 이 줄이 되므로, 이 줄 = RAR 창 만료 = 프리앰블 재전송 1회.
  local rarx ra_ok; rarx=$(cnt "$u" "RAR reception failed"); rarw=$rarx; ra_ok=$(cnt "$u" "RA procedure succeeded")
  # T430: 만료 줄만 (SIB19마다 찍히는 "val430 … T430:5000 ms"는 제외). SIB19: 진단 훅이 버린 것(dropped [test)은 빼고 실제 처리한 것만
  t430=$(cnt "$u" "T430 expired"); sib19=$(( $(cnt "$u" "Found SIB19") - $(cnt "$u" "dropped \[test") ))
  local smin="" smax="" srad="" stm="" sdrop="" sxs=""
  read -r smin smax srad stm sdrop <<<"$(sib19_expect "$u")"
  if [[ -n $smax ]]; then
    sxs=" (기대 $( [[ $smin == "$smax" ]] && echo "${smin}" || echo "${smin}~${smax}")건)"   # 계산: UE 연결 시간(무선) − SIB19 무시 구간 ÷ 재획득 주기 (sib19_expect)
    (( sib19 < smin )) && sxs+=" ↓ 재획득 지연·누락"
  fi
  ctx_add=$(cnt_from "$GNB_LOG" "$l0" "Adding new UE context"); ctx_rm=$(cnt_from "$GNB_LOG" "$l0" "Remove UE context")
  ta_cmd=$(cnt_from "$GNB_LOG" "$l0" "[Tt]iming [Aa]dvance|TA command|ta_update")
  ulf=$(cnt_from "$GNB_LOG" "$l0" "UL [Ff]ailure|ul_failure")
  a=$(grep -m1 -oE "Assertion (\(.*\)|\`.*') failed" "$u" 2>/dev/null)
  w=$(grep -m1 -oE "In [a-zA-Z_0-9]+\(\) [^ ]+:[0-9]+" "$u" 2>/dev/null | sed -E 's#.*/##')
  [[ -n $a ]] && ex="ABORT ${a} @ ${w}"; ex=${ex//,/;}
  local att=NA relt=NA; (( ok )) && att=$(sub "$UT0" "$UTIP"); [[ -n $t_rm ]] && relt=$(sub "$t_rel" "$t_rm")
  # HARQ: 이번 UE RNTI의 gNB 통계 마지막 값
  local harq
  harq=$(tail -n +"$((l0 + 1))" "$GNB_LOG" | head -n $((l1 - l0)) | python3 -c '
import sys, re
rnti = sys.argv[1] if len(sys.argv) > 1 else ""; last = {}
for l in sys.stdin:
    m = re.search(r"UE ([0-9a-f]+): (dlsch|ulsch)_rounds (\d+)/(\d+)/(\d+)/(\d+), (?:dlsch|ulsch)_errors (\d+)", l)
    if m and (not rnti or m.group(1) == rnti): last[m.group(2)] = [int(x) for x in m.group(3, 4, 5, 6, 7)]
out = []
for k in ("dlsch", "ulsch"):
    v = last.get(k)
    out += [str(v[0]), str(v[1] + v[2] + v[3]), str(v[4])] if v else ["NA", "NA", "NA"]
print(",".join(out))' "${URNTI:-}")
  echo "$ph,$UTAG,${URNTI:-NA},$ok,$att,$rel,$relt,$ra_try,$cr_fail,$rarw,$t300,$sync_fail,$t430,$sib19,$ctx_add,$ctx_rm,$ta_cmd,$ulf,$GNB_NAME,$l0,$l1,$(awk -v t="$UT0" 'BEGIN{printf "%.3f", t}'),${UIP:-NA},$harq,$ex,${note//,/;},$rarx,$ra_ok,$smin,$smax,$ucpu,$uload" \
    >>"$RUN_DIR/cycles.csv"
  if [[ $ex != "-" ]]; then log "  UE 중단: $ex"
  else
    local relmsg ramsg
    if (( ! ok )); then relmsg="해당 없음: 접속 안 됨"
    elif (( rm_pre > 0 )); then relmsg="gNB 선해제: UE 정지 전에 gNB가 UE context 삭제"
    elif (( rel )); then relmsg="확인: UE 정지 → gNB UE context 삭제 (${relt} s, wall)"
    else relmsg="미확인: UE 정지 뒤 ${RELEASE_TIMEOUT} s (wall) 안에 gNB UE context 삭제 없음"; fi
    if (( ra_try == 0 )); then
      ramsg="RA 시작 안 함 ($( (( sib19 == 0 )) && echo "SIB19를 못 받아 접속 절차 전" || echo "프리앰블 송신 없음"))"
    else
      ramsg="RA 절차 ${ra_try}건 (성공 ${ra_ok}건), RAR 창 만료 ${rarx}건 (= 프리앰블 재전송), CR 실패 ${cr_fail}건"
    fi
    log "  해제 ${relmsg}"
    log "    RA: ${ramsg}"
    log "    타이머 만료: T300 ${t300}건, T430 ${t430}건"
    log "    SIB19 수신 ${sib19}건${sxs}"
  fi
}

# 한 번: 기동 → 접속 → ping(+iperf) → 유지 → 해제
one_cycle() {  # one_cycle <phase> <tag> [data 0|1] [<비고>]
  local ph=$1 tag=$2 data=${3:-0} note=${4:-} ok=0 r
  start_ue "$tag"
  wait_attach "$ATTACH_TIMEOUT" && ok=1
  if (( ok )); then
    r=$(ue_ping "$PING_COUNT" "$RUN_DIR/data_${tag}_ping.txt"); log "  ping 손실 ${r% *}%, 평균 ${r#* } ms (wall)"
    if (( data )); then
      local m=$RUN_DIR/data_${tag}_marks.txt c0   # 결과 파일 이름(data_<tag>_ul·dl.json)은 summary가 읽으므로 그대로
      log "  UDP UL: ${IPERF_UDP_BW}bit/s로 ${IPERF_TIME} s 송신 (wall, 데이터 경로 확인용 소량 부하)"
      echo "udp_ul_start $(uptime_s)" >>"$m"; c0=$(cpu_snap); ue_iperf "$RUN_DIR/data_${tag}_ul.json" -t "$IPERF_TIME" -u -b "$IPERF_UDP_BW"
      echo "udp_ul_end $(uptime_s)" >>"$m"; iperf_result "$tag" udp_ul "$c0" ul
      log "  UDP DL: ${IPERF_UDP_BW}bit/s로 ${IPERF_TIME} s 송신 (wall, 데이터 경로 확인용 소량 부하)"
      echo "udp_dl_start $(uptime_s)" >>"$m"; c0=$(cpu_snap); ue_iperf "$RUN_DIR/data_${tag}_dl.json" -t "$IPERF_TIME" -u -b "$IPERF_UDP_BW" -R
      echo "udp_dl_end $(uptime_s)" >>"$m"; iperf_result "$tag" udp_dl "$c0" dl
    fi
    sleep "$HOLD_SEC"
  fi
  stop_ue "$ph" "$ok" "$note"
  sleep "$IDLE_GAP"
  return $(( ok ? 0 : 1 ))
}

# ------------------------------ 소스 표지 -------------------------------------
src_has() {  # src_has <고정 문자열> — OAI 소스(C)에 문자열이 있으면 0
  grep -rqsF --include=*.c --include=*.h -- "$1" "$OAI_DIR/openair2" "$OAI_DIR/openair1" "$OAI_DIR/radio" "$OAI_DIR/nfapi" "$OAI_DIR/executables" 2>/dev/null
}
ue_help() {  # nr-uesoftmodem --help 출력 (한 번만 실행해 재사용 — 실행 파일 기동이 느려 옵션마다 부르면 check가 늦어짐)
  [[ -n ${UE_HELP_TXT+x} ]] || UE_HELP_TXT=$(timeout -k 2 20 "$BUILD_DIR/nr-uesoftmodem" --help </dev/null 2>&1)   # 입력은 /dev/null (터미널·파이프와 분리)
}   # 쓰는 쪽: ue_help; grep … <<<"$UE_HELP_TXT" (파이프 왼쪽에 두면 하위 셸이라 값이 남지 않음)
bin_has() {  # bin_has <실행 파일 이름> <고정 문자열> — 빌드된 실행 파일에 문자열이 있으면 0 (getenv 이름·로그 문자열)
  grep -aqF -- "$2" "$BUILD_DIR/$1" 2>/dev/null
}

# ------------------------------ 시험용 훅 -------------------------------------
HOOK_TOOL=$SCRIPT_DIR/ntn_hooks.sh   # 훅 패치: ntn_t430.patch(n6), ntn_pdcp.patch(n8). 명령: apply <이름> | revert | status [-q] | list
HOOK_NAMES="OAI_TEST_SIB19_CUT_AFTER OAI_TEST_UE_SIB19_DROP OAI_TEST_UE_ULSYNC_RECOVERY OAI_TEST_RLC_RX_DROP OAI_TEST_PDCP_COUNT_START OAI_TEST_HARQ_FB_MASK OAI_TEST_SIB2_CHANGE_AFTER"
hook_tool() {  # hook_tool <인자...> — ntn_hooks.sh 실행 (sudo 아래면 ntn_hooks.sh가 원래 사용자로 다시 실행). 없으면 9
  [[ -x $HOOK_TOOL ]] || return 9
  OAI_DIR=$OAI_DIR BUILD_DIR=$BUILD_DIR "$HOOK_TOOL" "$@"
}
hook_ready() {  # hook_ready <훅 문자열> <실행 파일...> — 실행할 빌드 모두에 훅이 있으면 0. 소스와 다르면 경고
  local h=$1 b miss=""; shift
  for b in "$@"; do bin_has "$b" "$h" || miss+=" $b"; done
  if [[ -n $miss ]]; then
    src_has "$h" && log "  [경고] $h: 소스에는 있으나 실행 파일에 없음 (${miss# }) → 다시 빌드 필요 (훅 스크립트 status로 확인)"
    return 1
  fi
  src_has "$h" || log "  [경고] $h: 실행 파일에는 있으나 소스에는 없음 (revert 뒤 다시 빌드하지 않음) → 실행 파일 기준으로 진행"
  return 0
}
conf_key_known() {  # conf_key_known <키> — gNB conf 파라미터 정의 문자열("키")이 소스에 있으면 0
  grep -rqsF --include=*.h --include=*.c -- "\"$1\"" "$OAI_DIR/openair2/GNB_APP" "$OAI_DIR/openair2/LAYER2" "$OAI_DIR/common" 2>/dev/null
}

# ------------------------------- 회차 ----------------------------------------
make_variants() {  # make_variants <회차 목록> — 회차에 필요한 사본만 실행 디렉터리에 만든다
  local ph=" $* " k
  GNB_HARQ32=""; N3B_SKIP=""; GNB_NOHARQ=""; N3C_SKIP=""; UE_POSERR=""; LOAD_BASE=$GNB_CONF
  if [[ ( $ph == *" n3 "* || $ph == *" n8 "* ) && -n $LOAD_VALIDITY ]]; then   # 부하 회차 공통 바탕: validity만 바꾼 사본
    LOAD_BASE=$RUN_DIR/gnb_ntn_val$(printf '%03d' "$LOAD_VALIDITY").conf
    python3 - "$GNB_CONF" "$LOAD_BASE" "$LOAD_VALIDITY" <<'PY' || { log "[경고] validity 사본 생성 실패 (ntn-UlSyncValidityDuration 줄 확인) → 부하 회차도 gnb_ntn.conf 그대로"; LOAD_BASE=$GNB_CONF; }
import re, sys
s = open(sys.argv[1]).read()
s, n = re.subn(r"(?m)^([ \t]*[\w-]*UlSyncValidity[\w-]*[ \t]*=[ \t]*)\d+[^\n]*",
               r"\g<1>" + sys.argv[3] + ";  # [ntn_test.sh 파생 사본] 부하 회차: validity " + sys.argv[3] + " s (SI 슬롯 충돌로 T430이 부하 결과를 가리지 않게)", s, count=1)
if n != 1: sys.exit("UlSyncValidity 줄 없음")
open(sys.argv[2], "w").write(s)
PY
    [[ $LOAD_BASE != "$GNB_CONF" ]] && echo "load_validity=$LOAD_VALIDITY" >>"$RUN_DIR/run.env"
  fi
  if [[ ( $ph == *" n3 "* || ( $ph == *" n8 "* && $N8F == 1 ) ) && -n $N3C_GNB ]]; then   # n3c·n3d·n8f가 같은 사본을 씀
    local miss3=""
    for k in $(grep -oE '[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=' <<<"$N3C_GNB" | tr -d ' ='); do conf_key_known "$k" || miss3+=" $k"; done
    if [[ -n $miss3 ]]; then
      N3C_SKIP="OAI 소스에 conf 키 없음 (${miss3# })"; echo "n3c_skip=no_key:${miss3# }" >>"$RUN_DIR/run.env"
    else
      GNB_NOHARQ=$RUN_DIR/gnb_ntn_noharq.conf
      python3 - "$LOAD_BASE" "$GNB_NOHARQ" "$N3C_GNB" <<'PY' || die "n3c 사본 생성 실패 (gNBs 블록 확인)"
import re, sys
s = open(sys.argv[1]).read(); add = sys.argv[3].strip()
PAT = r"\n[ \t]*gNBs\s*=\s*\(\s*\{"
if not re.search(PAT, s): sys.exit("gNBs 블록 없음")
for kv in re.findall(r"([A-Za-z_]\w*)\s*=", add):
    s = re.sub(r"\n[ \t]*" + kv + r"[ \t]*=[^;\n]*;[^\n]*", "", s)
m = re.search(PAT, s)
ins = "\n    # [ntn_test.sh 파생 사본] n3c: " + add + "\n    " + "\n    ".join(x.strip() + ";" for x in add.split(";") if x.strip()) + "\n"
open(sys.argv[2], "w").write(s[:m.end()] + ins + s[m.end():])
PY
    fi
  fi
  if [[ $ph == *" n3 "* && -n $N3B_MACRLC ]]; then
    local miss=""
    for k in $(grep -oE '[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=' <<<"$N3B_MACRLC" | tr -d ' ='); do conf_key_known "$k" || miss+=" $k"; done
    if [[ -n $miss ]]; then
      N3B_SKIP="OAI 소스에 conf 키 없음 (${miss# })"   # 생략 안내는 n3 회차에서
      echo "n3b_skip=no_key:${miss# }" >>"$RUN_DIR/run.env"
    else
      GNB_HARQ32=$RUN_DIR/gnb_ntn_harq32.conf
      python3 - "$LOAD_BASE" "$GNB_HARQ32" "$N3B_MACRLC" <<'PY' || die "n3b 사본 생성 실패 (gNBs 블록 확인)"
import re, sys
s = open(sys.argv[1]).read(); add = sys.argv[3].strip()
# num_dlharq·num_ulharq는 gNBs 블록에서 읽음 (gnb_config.c 1557: GNBParamList). MACRLCs에 넣으면 무시되어 n16 그대로
PAT = r"\n[ \t]*gNBs\s*=\s*\(\s*\{"
m = re.search(PAT, s)
if not m: sys.exit("gNBs 블록 없음")
for kv in re.findall(r"([A-Za-z_]\w*)\s*=", add):   # 같은 키가 이미 있으면 지움 (사본만)
    s = re.sub(r"\n[ \t]*" + kv + r"[ \t]*=[^;\n]*;[^\n]*", "", s)
m = re.search(PAT, s)
ins = "\n    # [ntn_test.sh 파생 사본] n3b: " + add + "\n    " + "\n    ".join(x.strip() + ";" for x in add.split(";") if x.strip()) + "\n"
s = s[:m.end()] + ins + s[m.end():]
open(sys.argv[2], "w").write(s)
PY
    fi
  fi
  if [[ $ph == *" n4 "* && -n $N4E_POS_ERR_M ]]; then   # n4e: UE 사전 보정만 어긋나게 (rfsim 위성 모델의 UE 위치는 북극 고정, ue conf와 무관)
    UE_POSERR=$RUN_DIR/ue_ntn_poserr.conf
    python3 - "$UE_CONF" "$UE_POSERR" "$N4E_POS_ERR_M" <<'PY' || { log "[경고] n4e UE 사본 생성 실패 (ue conf의 position0 블록 확인) → n4e 생략"; UE_POSERR=""; }
import re, sys
s = open(sys.argv[1]).read(); d = float(sys.argv[3])
m = re.search(r"position0\s*=\s*\{(.*?)\}", s, re.S)
if not m: sys.exit("position0 블록 없음")
b = m.group(1); m2 = re.search(r"(\by\s*=\s*)(-?[\d.eE+]+)", b)
if not m2: sys.exit("position0.y 없음")
nb = b[:m2.start()] + m2.group(1) + f"{float(m2.group(2)) + d:.1f}" + b[m2.end():]
s = s[:m.start()] + f"# [ntn_test.sh 파생 사본] n4e: position0 y + {d:g} m (UE 사전 보정 오차 주입)\n" + s[m.start():m.start(1)] + nb + s[m.end(1):]
open(sys.argv[2], "w").write(s)
PY
  fi
  local kl="" k
  [[ $ph == *" n7 "* ]] && kl+=" $KOFFSET_SWEEP"
  [[ $ph == *" n4 "* ]] && for k in $N4_KOFFSETS; do [[ $k == "$(conf_koffset "$GNB_CONF")" ]] || kl+=" $k"; done
  for k in $kl; do   # Koffset 값만 다른 사본
    [[ -n ${KOFF_CONF[$k]:-} ]] && continue
    KOFF_CONF[$k]=$RUN_DIR/gnb_ntn_k$(printf '%03d' "$k").conf
    python3 - "$GNB_CONF" "${KOFF_CONF[$k]}" "$k" <<'PY' || die "Koffset $k 사본 생성 실패 (gnb_ntn.conf의 cellSpecificKoffset 줄 확인)"
import re, sys
s = open(sys.argv[1]).read()
s, n = re.subn(r"(?m)^([ \t]*cellSpecificKoffset[\w-]*[ \t]*=[ \t]*)\d+[^\n]*", r"\g<1>" + sys.argv[3] + ";  # [ntn_test.sh 파생 사본] Koffset " + sys.argv[3], s, count=1)
if n != 1: sys.exit("cellSpecificKoffset 줄 없음")
open(sys.argv[2], "w").write(s)
PY
  done
  return 0
}
declare -A KOFF_CONF
conf_koffset() { grep -vE '^[[:space:]]*#' "$1" 2>/dev/null | grep -oE 'cellSpecificKoffset[A-Za-z0-9_-]*[[:space:]]*=[[:space:]]*[0-9]+' | head -1 | grep -oE '[0-9]+$'; }

fname() {
  local f=$1 b; b=$(basename "$f")
  local vb=""; [[ -n ${LOAD_BASE:-} && $LOAD_BASE != "$GNB_CONF" ]] && vb=", validity ${LOAD_VALIDITY} s"
  if [[ $f == "${GNB_HARQ32:-}" ]]; then echo "$b ($(basename "$GNB_CONF") 파생 사본: gNBs 블록에 $N3B_MACRLC$vb)"
  elif [[ $f == "${GNB_NOHARQ:-}" ]]; then echo "$b ($(basename "$GNB_CONF") 파생 사본: gNBs 블록에 $N3C_GNB$vb)"
  elif [[ -n $vb && $f == "$LOAD_BASE" ]]; then echo "$b ($(basename "$GNB_CONF") 파생 사본: ntn-UlSyncValidityDuration $LOAD_VALIDITY s, 부하 회차용)"
  elif [[ $f == "${UE_POSERR:-}" ]]; then echo "$b ($(basename "$UE_CONF") 파생 사본: position0 y + ${N4E_POS_ERR_M} m)"
  elif [[ $b == gnb_ntn_k[0-9]*.conf ]]; then echo "$b ($(basename "$GNB_CONF") 파생 사본: cellSpecificKoffset $(conf_koffset "$GNB_CONF") → $((10#${b//[!0-9]/})))"
  else echo "$b"; fi
}
uses() {
  local x who files f out
  log "  사용 파일:"
  for x in "$@"; do
    who=${x%%|*}; files=${x#*|}; out=""
    for f in $files; do out+="${out:+ + }$(fname "$f")"; done
    log "    $who: $out"
  done
}

phase_n1() {  # NT-00~05, 08, 09 — SIB19 방송과 생애주기
  phase_head "n1 (NT-00~05, 08, 09): SIB19 방송·생애주기 (UE 연결 전 ${N1_PRE} s → UE 연결 중 ${N1_HOLD} s → UE 연결 종료 뒤 ${N1_POST} s, wall)"
  uses "gNB|$GNB_CONF" "UE|$UE_CONF $UECAP"
  local m=$RUN_DIR/data_n1_marks.txt ok=0
  start_gnb gnb_n1 "$GNB_CONF" "" || die "gNB NGSetup 실패 ($GNB_LOG)"
  echo "gnb_ready $(date +%s.%N)" >>"$m"
  log "  UE 연결 전 ${N1_PRE} s (wall) 모니터링: gNB 단독 SIB19 송출"; sleep "$N1_PRE"
  echo "ue_start $(date +%s.%N)" >>"$m"
  start_ue n1
  wait_attach "$ATTACH_TIMEOUT" && ok=1
  echo "ue_attached $(date +%s.%N)" >>"$m"
  if (( ok )); then
    ue_ping "$PING_COUNT" "$RUN_DIR/data_n1_ping.txt" >/dev/null
    log "  UE 연결 중 ${N1_HOLD} s (wall) 모니터링: UE가 받은 SIB19 수집"; sleep "$N1_HOLD"
  fi
  echo "ue_stop $(date +%s.%N)" >>"$m"
  stop_ue n1 "$ok"
  echo "ue_stopped $(date +%s.%N)" >>"$m"
  log "  UE 연결 종료 뒤 ${N1_POST} s (wall) 모니터링: SIB19 epoch·위치 고정 여부"; sleep "$N1_POST"
  stop_gnb; sleep "$IDLE_GAP"
}

phase_n2() {  # NT-10, 13, 23~29 — 반복 접속 (BL 절차를 NTN 셀에서)
  phase_head "n2 (NT-10, 13, 23~29): 반복 접속 ${N2_CYCLES}회 (MAC debug 앞 ${N2_DEBUG_CYCLES}회, iperf 회차: ${N2_DATA_CYCLES:-없음})"
  uses "gNB|$GNB_CONF" "UE|$UE_CONF $UECAP"
  [[ -n $N2_DATA_CYCLES ]] && iperf_server start
  local n first=1 nd tag
  if (( N2_DEBUG_CYCLES > 0 )); then
    start_gnb gnb_n2dbg "$GNB_CONF" "$MAC_DEBUG_OPTS" || die "gNB NGSetup 실패"
    for n in $(seq 1 "$(( N2_DEBUG_CYCLES < N2_CYCLES ? N2_DEBUG_CYCLES : N2_CYCLES ))"); do
      gnb_alive || die "gNB가 종료됨 ($GNB_LOG)"
      tag=$(printf 'n2c%02d' "$n"); one_cycle n2 "$tag" "$(in_list "$n" "$N2_DATA_CYCLES" && echo 1 || echo 0)" "debug"
    done
    nd=$(grep -c "\[DLSCH/PDSCH/PUCCH\]" "$GNB_LOG"); log "  gNB DL 스케줄링 기록 (MAC debug, PDSCH 슬롯 → HARQ-ACK 슬롯): ${nd}줄"
    (( nd == 0 )) && log_once mac_dl0 "  [경고] gNB DL 스케줄링 기록 0줄 → MAC_DEBUG_OPTS 확인 (현재: $MAC_DEBUG_OPTS)"
    stop_gnb; sleep "$IDLE_GAP"; first=$(( N2_DEBUG_CYCLES + 1 ))
  fi
  if (( first <= N2_CYCLES )); then
    start_gnb gnb_n2 "$GNB_CONF" "" || die "gNB NGSetup 실패"
    for n in $(seq "$first" "$N2_CYCLES"); do
      gnb_alive || die "gNB가 종료됨 ($GNB_LOG)"
      tag=$(printf 'n2c%02d' "$n"); one_cycle n2 "$tag" "$(in_list "$n" "$N2_DATA_CYCLES" && echo 1 || echo 0)"
    done
    stop_gnb; sleep "$IDLE_GAP"
  fi
  iperf_server stop
}

iperf_result() {  # iperf_result <tag> <udp_dl|udp_ul|tcp_dl|tcp_ul> <cpu_snap 시작> [<JSON 이름, 기본 = 종류>] — 끝난 부하 하나의 결과를 바로 출력 (n2·n3)
  local c l; c=$(cpu_busy "$3" "$(cpu_snap)"); l=$(load1)
  echo "${2}_cpu $c $l" >>"$RUN_DIR/data_${1}_marks.txt"
  python3 - "$RUN_DIR" "$1" "$2" "$c" "$l" "$NCPU" "${4:-$2}" <<'PY' | while IFS= read -r l; do log "    $l"; done
import json, sys
d, t, k, cpu, la, nc, jf = sys.argv[1:8]
pc = f" | 시험 PC CPU 사용률 {cpu}% (이 부하 구간 평균, 코어 {nc}개), loadavg {la}"
try:
    e = json.load(open(f"{d}/data_{t}_{jf}.json"))["end"]
    if k.startswith("udp"):
        s = e["sum"]; print(f"→ 결과: {s['bits_per_second']/1e6:.2f} Mbps (wall), 손실 {s['lost_percent']:.2f}%{pc}")
    else:
        print(f"→ 결과: {e['sum_received']['bits_per_second']/1e6:.2f} Mbps (wall), TCP 재전송 {e['sum_sent'].get('retransmits', 'NA')}회{pc}")
except Exception:
    print(f"→ 결과 없음 (iperf3 JSON 없음 또는 중단){pc}")
PY
}
n3_load() {  # n3_load <tag> — 포화 트래픽 (UDP DL, UDP UL, TCP DL, TCP UL)
  local t=$1
  local m=$RUN_DIR/data_${t}_marks.txt   # 같은 local 줄에서는 앞 변수가 아직 비어 있음 (set -u에서 unbound)
  local IPERF_T=$N3_TIME c0
  ulf_stop() { (( $(cnt_from "$GNB_LOG" "$UL0" "Detected UL Failure") > 0 )) && { log "  [경고] gNB UL Failure 감지 → 남은 부하 생략 (T430 만료 여부는 UE 로그)"; echo "ul_failure_abort $(uptime_s)" >>"$m"; }; }
  log "  UDP DL: ${N3_UDP_DL_BW}bit/s로 ${N3_TIME} s 송신 (보내는 속도 고정, 손실률 측정)"; echo "udp_dl_start $(uptime_s)" >>"$m"; c0=$(cpu_snap)
  ue_iperf "$RUN_DIR/data_${t}_udp_dl.json" -t "$N3_TIME" -u -b "$N3_UDP_DL_BW" -R; echo "udp_dl_end $(uptime_s)" >>"$m"; iperf_result "$t" udp_dl "$c0"
  ulf_stop && return 0
  log "  UDP UL: ${N3_UDP_UL_BW}bit/s로 ${N3_TIME} s 송신 (보내는 속도 고정, 손실률 측정)"; echo "udp_ul_start $(uptime_s)" >>"$m"; c0=$(cpu_snap)
  ue_iperf "$RUN_DIR/data_${t}_udp_ul.json" -t "$N3_TIME" -u -b "$N3_UDP_UL_BW"; echo "udp_ul_end $(uptime_s)" >>"$m"; iperf_result "$t" udp_ul "$c0"
  ulf_stop && return 0
  if (( N3_TCP )); then
    log "  TCP DL: ${N3_TIME} s, 속도 제한 없음 (TCP 혼잡 제어가 정하는 최대 처리율·재전송 측정)"
    echo "tcp_dl_start $(uptime_s)" >>"$m"; c0=$(cpu_snap); ue_iperf "$RUN_DIR/data_${t}_tcp_dl.json" -t "$N3_TIME" -R --get-server-output; echo "tcp_dl_end $(uptime_s)" >>"$m"; iperf_result "$t" tcp_dl "$c0"
    ulf_stop && return 0
    log "  TCP UL: ${N3_TIME} s, 속도 제한 없음 (TCP 혼잡 제어가 정하는 최대 처리율·재전송 측정)"
    echo "tcp_ul_start $(uptime_s)" >>"$m"; c0=$(cpu_snap); ue_iperf "$RUN_DIR/data_${t}_tcp_ul.json" -t "$N3_TIME"; echo "tcp_ul_end $(uptime_s)" >>"$m"; iperf_result "$t" tcp_ul "$c0"
  fi
}

phase_n3() {  # NT-14~22 — HARQ·L2 부하
  local v conf tag ok
  iperf_server start
  local what
  local gx genv
  for v in n3a n3b n3c n3d; do
    gx=""; genv=""
    if [[ $v == n3d ]]; then
      [[ -z $GNB_NOHARQ || $N3D_TIME == 0 ]] && { phase_head "n3d (NT-17): 피드백 끈 HARQ 번호의 즉시 해제 — 생략: ${N3C_SKIP:-N3C_GNB 비어 있음 또는 N3D_TIME=0}"; continue; }
      conf=$GNB_NOHARQ; (( N3D_DEBUG )) && gx=$MAC_DEBUG_OPTS
      if [[ -n $N3D_FB_MASK ]] && hook_ready OAI_TEST_HARQ_FB_MASK nr-softmodem; then
        genv="OAI_TEST_HARQ_FB_MASK=$N3D_FB_MASK"; echo "n3d_mask=$N3D_FB_MASK" >>"$RUN_DIR/run.env"
      else echo "n3d_mask=all" >>"$RUN_DIR/run.env"; fi
      phase_head "n3d (NT-17): 피드백 끈 사본$( (( N3D_DEBUG )) && echo " + MAC debug"), UDP DL ${N3D_TIME} s → 피드백 끈 번호를 결과 시점 전에 다시 쓰는지(즉시 해제)$( [[ -n $genv ]] && echo ", 부분 비활성 $N3D_FB_MASK" || echo ", 전부 끔 (부분 비활성 훅 없음)")"
      uses "gNB|$conf" "UE|$UE_CONF $UECAP"
      start_gnb gnb_n3d "$conf" "$gx" "$genv" || { log "  [경고] gNB NGSetup 실패 → n3d 생략"; stop_gnb; continue; }
      tag=n3d; ok=0
      start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
      if (( ok )); then
        local IPERF_T=$N3D_TIME c0 m3=$RUN_DIR/data_n3d_marks.txt
        rss_start "$tag"
        log "  UDP DL: ${N3_UDP_DL_BW}bit/s로 ${N3D_TIME} s 송신 (HARQ 번호가 모자라도록 포화)"; echo "udp_dl_start $(uptime_s)" >>"$m3"; c0=$(cpu_snap)
        ue_iperf "$RUN_DIR/data_${tag}_udp_dl.json" -t "$N3D_TIME" -u -b "$N3_UDP_DL_BW" -R; echo "udp_dl_end $(uptime_s)" >>"$m3"; iperf_result "$tag" udp_dl "$c0"
        rss_stop; sleep "$HOLD_SEC"
      fi
      stop_ue n3d "$ok" "fb_mask=${genv:+${genv#*=}}${genv:-all}"
      stop_gnb; sleep "$IDLE_GAP"
      continue
    fi
    if [[ $v == n3a ]]; then conf=$LOAD_BASE; what="(NT-14~22): HARQ·L2 부하, 기본 HARQ 16"
    elif [[ $v == n3b ]]; then
      [[ -z $GNB_HARQ32 ]] && { phase_head "n3b (NT-15, 16): HARQ 32 사본으로 HARQ·L2 부하 — 생략: ${N3B_SKIP:-N3B_MACRLC 비어 있음}"; continue; }
      conf=$GNB_HARQ32; what="(NT-14~22): HARQ·L2 부하, HARQ 32 사본"
    else
      [[ -z $GNB_NOHARQ ]] && { phase_head "n3c (NT-17, 18, 37): HARQ 피드백 끈 사본 — 생략: ${N3C_SKIP:-N3C_GNB 비어 있음}"; continue; }
      conf=$GNB_NOHARQ; what="(NT-17, 18, 37): HARQ 피드백 끈 사본 ($N3C_GNB)"
    fi
    phase_head "$v $what (UDP DL ${N3_UDP_DL_BW}bit/s·UL ${N3_UDP_UL_BW}bit/s 고정 송신$( (( N3_TCP )) && echo ", TCP 제한 없음"), 각 ${N3_TIME} s)"
    uses "gNB|$conf" "UE|$UE_CONF $UECAP"
    start_gnb "gnb_$v" "$conf" "" || { log "  [경고] gNB NGSetup 실패 → $v 생략"; stop_gnb; continue; }
    tag=$v; ok=0
    start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
    if (( ok )); then
      ue_ping "$PING_COUNT" "$RUN_DIR/data_${tag}_ping.txt" >/dev/null
      rss_start "$tag"; n3_load "$tag"; rss_stop; sleep "$HOLD_SEC"
    fi
    stop_ue "$v" "$ok"
    gnb_alive || log "  [경고] gNB가 종료됨 ($GNB_LOG)"
    stop_gnb; sleep "$IDLE_GAP"
  done
  iperf_server stop
}

phase_n4() {  # NT-11, 14 — 연결 하나로 패스 전체 유지 (rfsim은 연결마다 앙각 0°부터 시작하므로 재접속으로는 패스를 훑을 수 없음)
  local base k
  base=$(conf_koffset "$GNB_CONF")
  for k in $N4_KOFFSETS; do
    if [[ $k == "$base" ]]; then n4_pass "" "$GNB_CONF" "$ATTACH_TIMEOUT" "$k"
    else n4_pass "k$(printf '%03d' "$k")" "${KOFF_CONF[$k]}" "$N7_ATTACH_TIMEOUT" "$k"; fi
  done
  if [[ -n ${UE_POSERR:-} ]]; then   # NT-10: 사전 보정 오차가 패스 동안 변할 때 폐루프 TA가 따라가는지 (MAC debug로 TA 잔차·명령 기록)
    n4_pass e "$GNB_CONF" "$ATTACH_TIMEOUT" "$base" "$MAC_DEBUG_OPTS" "$UE_POSERR" n4e "NT-10: UE 위치 오차 y + ${N4E_POS_ERR_M} m, MAC debug"
  elif [[ -n $N4E_POS_ERR_M ]]; then
    phase_head "n4e (NT-10): 위치 오차 패스 — 생략: UE 사본(ue_ntn_poserr.conf)을 만들지 못함"
  fi
}

n4_pass() {  # n4_pass <접미사 ("" 또는 k014, e)> <conf> <접속 대기 s> <Koffset> [<gNB 추가 옵션>] [<UE conf>] [<회차 이름, 기본 n4>] [<머리글 TC>]
  local sfx=$1 conf=$2 ato=$3 kv=$4 tag="n4${1}" g="gnb_n4${1}" gx=${5:-} uconf=${6:-$UE_CONF} phl=${7:-n4} what=${8:-NT-11, 14} uc0=$UE_CONF
  phase_head "n4${sfx} (${what}): Koffset $kv, 패스(pass, 위성 1회 통과) 전체를 연결 하나로 유지 (궤도 시각 ${N4_END_T} s 또는 wall ${N4_WALL} s까지, ping ${N4_PING_INT} s 간격, UE 접속 최대 대기 ${ato} s)"
  uses "gNB|$conf" "UE|$uconf $UECAP"
  local m=$RUN_DIR/data_${tag}_marks.txt ok=0 pp="" end ot last=-1000
  start_gnb "$g" "$conf" "$gx" || { log "  [경고] gNB NGSetup 실패 → Koffset $kv n4${sfx} 생략"; stop_gnb; return 0; }
  UE_CONF=$uconf
  start_ue "$tag"
  wait_attach "$ato" && ok=1
  echo "clock $(date +%s.%N) $(uptime_s)" >>"$m"
  if (( ok )); then
    # -D: 응답마다 epoch 시각, -O: 응답 없는 순번도 기록 (앙각별 손실 집계)
    ip netns exec "$NS_NAME" ping -I "$UE_TUN" -D -O -i "$N4_PING_INT" -W 2 "$DN_IP" >"$RUN_DIR/data_${tag}_ping_cont.txt" 2>&1 &
    pp=$!; PIDS+=("$pp")
    end=$(( $(date +%s) + N4_WALL ))
    while (( $(date +%s) < end )); do
      gnb_alive || { log "  [경고] gNB가 종료됨 ($GNB_LOG)"; break; }
      kill -0 "$UPID" 2>/dev/null || { log "  [경고] UE가 종료됨 ($ULOG)"; break; }
      ot=$(tail -n 3000 "$GNB_LOG" | grep -a -E "Satellite orbits?: time" | tail -1 | grep -oE 'time -?[0-9.]+' | awk '{print $2}')
      if [[ -n $ot ]]; then
        if awk -v a="$ot" -v b="$last" 'BEGIN{exit !(a < b - 1)}'; then
          log "  위성 패스 반복 감지: rfsim 위성 모델의 궤도 시각 (${last} s → ${ot} s)"
          log "  → 연결 유지를 끝내고 지금까지의 기록으로 n4를 마침 (패스 반복 뒤 구간은 판정에서 뺌)"; break; fi
        if awk -v a="$ot" -v e="$N4_END_T" 'BEGIN{exit !(a >= e)}'; then last=$ot; log "  패스 끝 도달: 궤도 시각 ${ot} s ≥ 종료 기준 ${N4_END_T} s"; break; fi
        last=$ot
      fi
      sleep 1   # rfsim은 실제보다 약 2배 빨라 1 s(wall) 간격이면 궤도 시각 약 2 s마다 확인 → 종료 기준(N4_END_T)을 패스 반복 전에 잡음
    done
    stop_pid "$pp" INT 5 >/dev/null
    log "  유지 종료: 마지막 확인 궤도 시각 ${last} s (패스 −385.7 ~ +385.7 s, 0 s = 머리 위)$( (( $(date +%s) >= end )) && echo ", wall ${N4_WALL} s 도달 → N4_WALL을 늘리면 패스 끝까지 감")"
  fi
  echo "clock_end $(date +%s.%N) $(uptime_s)" >>"$m"
  stop_ue "$phl" "$ok" "pass_hold;koffset=${kv};orbit_end=${last}$( [[ $phl == n4e ]] && echo ";poserr_y=${N4E_POS_ERR_M}")"
  UE_CONF=$uc0
  stop_gnb; sleep "$IDLE_GAP"
}

phase_n5() {  # NT-30, 31 — feeder link 지연·단절
  command -v tc >/dev/null && command -v nsenter >/dev/null || { log "[경고] tc 또는 nsenter 없음 → n5 생략"; return 0; }
  GNB_N2_IP=$(gnb_n2_ip)
  phase_head "n5a (NT-30): feeder link 추가 RTT 단계 ${FEEDER_DELAYS} ms (5GC → gNB $GNB_N2_IP 방향 netem, 컨테이너: $FEEDER_CONTAINERS)"
  uses "gNB|$GNB_CONF" "UE|$UE_CONF $UECAP"
  local d to
  for d in $FEEDER_DELAYS; do
    log "--- n5a$(printf '%03d' "$d"): feeder 추가 RTT ${d} ms"
    feeder_set "$d"
    to=$(( GNB_READY_TIMEOUT + d / 10 ))
    if start_gnb "gnb_n5a$(printf '%03d' "$d")" "$GNB_CONF" "" "" "$to"; then
      one_cycle n5a "n5a$(printf '%03d' "$d")" 0 "rtt_add=$d" || true
    else
      log "  추가 RTT ${d} ms: NG Setup 실패"
      echo "n5a,n5a$(printf '%03d' "$d"),NA,0,NA,0,NA,0,0,0,0,0,0,0,0,0,0,0,gnb_n5a$(printf '%03d' "$d"),0,0,$(date +%s.%N),NA,NA,NA,NA,NA,NA,NA,-,rtt_add=$d;ngsetup_fail,NA,NA,NA,NA,NA,NA" >>"$RUN_DIR/cycles.csv"
    fi
    stop_gnb; feeder_clear; sleep "$IDLE_GAP"
  done

  phase_head "n5b (NT-31): feeder link 단절 ${FEEDER_OUTAGES} s (wall), 단절마다 기존 UE 통신 복구 확인(${FEEDER_RECOVER}s 관찰)과 새 UE 접속 확인(태그 끝 new)"
  feeder_clear
  start_gnb gnb_n5b "$GNB_CONF" "" "" || { log "  [경고] gNB NGSetup 실패 → n5b 생략"; return 0; }
  local o ok l0 ng0 pp t_cut t_rest alive ng1 sctp rm ploss reok tag
  for o in $FEEDER_OUTAGES; do
    tag=n5b$(printf '%03d' "$o"); ok=0
    log "--- $tag: 기존 UE 연결 중 feeder 단절 ${o} s → 복구 뒤 같은 UE로 통신 확인"
    start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
    if (( ! ok )); then stop_ue n5b 0 "outage=$o;attach_fail"; continue; fi
    l0=$(lines "$GNB_LOG"); ng0=$(cnt "$GNB_LOG" "Received NGSetupResponse")
    ip netns exec "$NS_NAME" ping -I "$UE_TUN" -i 0.5 -W 2 -D -w $(( o + FEEDER_RECOVER + 5 )) "$DN_IP" >"$RUN_DIR/data_${tag}_ping_cont.txt" 2>&1 &
    pp=$!
    sleep 3
    log "  단절 ${o}s 시작"; t_cut=$(now); feeder_set 0 100
    sleep "$o"
    feeder_clear; t_rest=$(now); log "  복구, ${FEEDER_RECOVER}s 관찰"
    sleep "$FEEDER_RECOVER"
    wait "$pp" 2>/dev/null
    alive=0; gnb_alive && alive=1
    ng1=$(cnt "$GNB_LOG" "Received NGSetupResponse")
    sctp=$(cnt_from "$GNB_LOG" "$l0" "[Ss][Cc][Tt][Pp].*([Ss]hutdown|[Aa]bort|[Ll]ost|[Ff]ail|COMM_LOST|[Rr]estart)|[Aa]ssociation.*(lost|down|abort)")
    rm=$(cnt_from "$GNB_LOG" "$l0" "Remove UE context")
    ploss=$(ue_ping 10 "$RUN_DIR/data_${tag}_ping_after.txt"); ploss=${ploss% *}
    log "  gNB 생존 $alive, NG Setup 재수립 $((ng1 - ng0)), SCTP 표지 $sctp, UE context 삭제 $rm, 복구 후 ping 손실 ${ploss:-NA}%"
    stop_ue n5b "$ok" "outage=$o"
    reok=0
    if (( alive )); then log "--- ${tag}new: 단절 ${o} s 복구 뒤 새 UE 접속 확인"; one_cycle n5b "${tag}new" 0 "after_outage=$o" && reok=1; fi
    echo "$o,$(sub "$t_cut" "$t_rest"),$alive,$((ng1 - ng0)),$sctp,$rm,${ploss:-NA},$reok,$tag" >>"$RUN_DIR/feeder_outage.csv"
    (( alive )) || { log "  [경고] gNB가 종료됨 → 남은 단절 시험 생략"; break; }
  done
  stop_gnb; feeder_clear; sleep "$IDLE_GAP"
  (( FEEDER_LONG )) && n5c_long
  return 0
}

n5c_long() {  # NT-31 긴 단절: SCTP가 NGAP 연결을 끊을 때까지 단절 → 복구 뒤 NG Setup 재수립·기존 UE 처리·새 UE 접속
  local est par mx tag=n5c ok=0 a0 l0 u0 ng0 ng1 pp t_cut u_cut t_rest tl="" tl_src="" el t_ng="" alive sctp rm rel ploss reok
  local t_die="" ex="" lt
  local lo hi
  read -r est par <<<"$(sctp_abort_est)"
  lo=${par##*lo=}; lo=${lo%% *}; hi=${par##*hi=}; hi=${hi%% *}
  mx=${FEEDER_LONG_MAX:-$(( hi + 60 ))}
  phase_head "n5c (NT-31): 긴 feeder 단절 — SCTP가 연결을 끊을 때까지 (예상 ${est} s, 범위 ${lo}~${hi} s: ${par% lo=*}, 상한 ${mx} s) → 복구 뒤 NG Setup 재수립·UE 정리 확인"
  start_gnb gnb_n5c "$GNB_CONF" "" "" || { log "  [경고] gNB NGSetup 실패 → n5c 생략"; return 0; }
  start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
  if (( ! ok )); then stop_ue n5c 0 "long_outage;attach_fail"; stop_gnb; return 0; fi
  a0=$(ngap_assoc); l0=$(lines "$GNB_LOG"); u0=$(lines "$ULOG"); ng0=$(cnt "$GNB_LOG" "Received NGSetupResponse")
  ip netns exec "$NS_NAME" ping -I "$UE_TUN" -i 1 -W 2 -D -w $(( mx + FEEDER_LONG_RECOVER + 10 )) "$DN_IP" >"$RUN_DIR/data_${tag}_ping_cont.txt" 2>&1 &
  pp=$!
  sleep 3
  log "  단절 시작 (gNB의 NGAP SCTP 연결 ${a0}개), 5 s마다 SCTP 연결·gNB 생존 확인"; t_cut=$(now); u_cut=$(uptime_s); feeder_set 0 100
  el=0
  while (( el < mx )); do
    sleep 5; el=$(( el + 5 ))
    gnb_alive || { t_die=$(sub "$t_cut" "$(now)"); log "  [경고] gNB 종료됨 (단절 ${t_die} s 확인, 직전 확인 $(( el - 5 )) s에는 생존)"; break; }
    if [[ -z $tl ]] && (( $(ngap_assoc) < a0 )); then tl=$(sub "$t_cut" "$(now)"); tl_src=assoc; log "  SCTP 연결 끊김: 단절 ${tl} s (예상 ${est} s, 범위 ${lo}~${hi} s) → ${FEEDER_LONG_HOLD} s 더 유지"; fi
    [[ -n $tl ]] && (( el >= ${tl%.*} + FEEDER_LONG_HOLD )) && break
  done
  # SCTP 끊김 시각은 gNB 로그의 COMM_LOST(OAI 로그 시각 = /proc/uptime)가 더 정확: gNB가 끊김 처리 중 종료하면 연결 수 확인으로는 볼 수 없음
  lt=$(tail -n +"$(( l0 + 1 ))" "$GNB_LOG" 2>/dev/null | grep -m1 -E "SCTP_COMM_LOST" | awk '{print $1}')
  if [[ -n $lt ]]; then
    lt=$(sub "$u_cut" "$lt")
    if [[ -z $tl ]]; then log "  SCTP 연결 끊김 (gNB 로그 COMM_LOST): 단절 ${lt} s (예상 ${est} s, 범위 ${lo}~${hi} s)"; else log "  gNB 로그 COMM_LOST: 단절 ${lt} s (연결 수 확인 ${tl} s)"; fi
    tl=$lt; tl_src=log
  fi
  if [[ -n $t_die ]]; then   # 종료 원인: assertion·segfault 등 첫 줄과 그 위치 줄
    ex=$(tail -n +"$(( l0 + 1 ))" "$GNB_LOG" 2>/dev/null | grep -m1 -A1 -E "Assertion|Segmentation fault|Exiting execution" | tr -s ' \n,' ' ' | sed 's/ $//')
    log "  gNB 종료 원인 (로그): ${ex:-찾지 못함}"
  elif [[ -z $tl ]]; then
    log "  상한 ${mx} s까지 SCTP 연결이 끊기지 않음"
  fi
  feeder_clear; t_rest=$(now); log "  복구 (단절 $(sub "$t_cut" "$t_rest") s), NG Setup 재수립 최대 ${FEEDER_LONG_RECOVER} s 대기"
  el=0
  while (( el < FEEDER_LONG_RECOVER )); do
    gnb_alive || break
    if (( $(cnt "$GNB_LOG" "Received NGSetupResponse") > ng0 )); then t_ng=$(sub "$t_rest" "$(now)"); break; fi
    sleep 2; el=$(( el + 2 ))
  done
  alive=0; gnb_alive && alive=1
  ng1=$(cnt "$GNB_LOG" "Received NGSetupResponse")
  sctp=$(cnt_from "$GNB_LOG" "$l0" "[Ss][Cc][Tt][Pp].*([Ss]hutdown|[Aa]bort|[Ll]ost|[Ff]ail|COMM_LOST|[Rr]estart)|[Aa]ssociation.*(lost|down|abort)")
  rm=$(cnt_from "$GNB_LOG" "$l0" "Remove UE context"); rel=$(cnt_from "$ULOG" "$u0" "RRCRelease")
  kill "$pp" 2>/dev/null; wait "$pp" 2>/dev/null
  ploss=$(ue_ping 10 "$RUN_DIR/data_${tag}_ping_after.txt"); ploss=${ploss% *}
  log "  gNB 생존 $alive, SCTP 끊김 ${tl:-없음} s, NG Setup 재수립 $((ng1 - ng0))회 (복구 뒤 ${t_ng:-없음} s), SCTP 표지 $sctp, UE context 삭제 $rm, UE RRCRelease 수신 $rel, 기존 UE ping 손실 ${ploss:-NA}%"
  stop_ue n5c "$ok" "long_outage"
  reok=NA   # gNB가 죽었으면 시도하지 않음 (실패가 아니라 미시행)
  if (( alive )); then reok=0; log "--- ${tag}new: 긴 단절 복구 뒤 새 UE 접속 확인"; one_cycle n5c "${tag}new" 0 "after_long_outage" && reok=1
  else log "  gNB 종료 → 복구 뒤 확인(NG Setup 재수립·기존 UE·새 UE 접속) 생략"; fi
  echo "$tag,$est,${par// /;},$mx,$(sub "$t_cut" "$t_rest"),${tl:-NA},$alive,$((ng1 - ng0)),${t_ng:-NA},$sctp,$rm,$rel,${ploss:-NA},$reok,${t_die:-NA},${tl_src:-NA},${ex:-NA}" >>"$RUN_DIR/feeder_long.csv"
  stop_gnb; feeder_clear; sleep "$IDLE_GAP"
}

phase_n6() {  # NT-06 — T430 만료 동작 (UE 훅: UE가 SIB19 무시 / gNB 훅: SIB19 송출 차단). 실행 파일 기준
  if hook_ready OAI_TEST_UE_SIB19_DROP nr-uesoftmodem; then n6_ue; return 0; fi
  if ! hook_ready OAI_TEST_SIB19_CUT_AFTER nr-softmodem; then
    phase_head "n6 (NT-06): ntn-UlSyncValidityDuration 만료 동작 — 생략: SIB19 차단 훅이 빌드에 없음 (UE: ./ntn_hooks.sh apply t430 → UE 다시 빌드, gNB: OAI_TEST_SIB19_CUT_*)"
    echo "n6_skip=no_hook" >>"$RUN_DIR/run.env"; return 0
  fi
  local c ok tag hold
  phase_head "n6 (NT-06): ntn-UlSyncValidityDuration 만료 동작, SIB19 송출 차단 ${N6_CUT_COUNTS}개 (첫 SI 스케줄 ${N6_CUT_AFTER} 뒤)"
  for c in $N6_CUT_COUNTS; do
    tag=n6s$(printf '%03d' "$c"); ok=0
    log "--- $tag: SIB19 ${c}개 차단"
    start_gnb "gnb_$tag" "$GNB_CONF" "" "OAI_TEST_SIB19_CUT_AFTER=$N6_CUT_AFTER OAI_TEST_SIB19_CUT_COUNT=$c" || { stop_gnb; continue; }
    start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
    hold=$(( N6_CUT_AFTER + 40 )); log "  차단 전후 관찰 ${hold}s"; sleep "$hold"
    stop_ue n6 "$ok" "cut=$c"
    stop_gnb; sleep "$IDLE_GAP"
  done
}

n6_ue() {  # n6, UE 훅: gNB는 SIB19를 그대로 보내고 UE RRC가 일정 구간 무시 → T430 만료 → 회복 방식별 결과
  local modes=$N6_MODES m tag ok hold val dur ppid off csv=$RUN_DIR/n6_recovery.csv
  hook_ready OAI_TEST_UE_ULSYNC_RECOVERY nr-uesoftmodem || { log "  [경고] 회복 방식 훅(OAI_TEST_UE_ULSYNC_RECOVERY) 없음 → default만"; modes=default; }
  val=$(grep -vE '^[[:space:]]*#' "$GNB_CONF" | grep -oE 'ntn[-_]UlSyncValidityDuration[A-Za-z0-9_-]*[[:space:]]*=[[:space:]]*[0-9]+' | head -1 | grep -oE '[0-9]+$')
  dur=${N6_UE_DROP#*:}
  phase_head "n6 (NT-06): T430 만료 뒤 회복 — UE가 SIB19 무시 ${N6_UE_DROP} (무선 s, 시작:길이), 회복 방식 ${modes}, validity 설정값 ${val:-?}"
  [[ -n $val ]] && (( dur <= val )) && log "  [경고] 무시 길이 ${dur}s ≤ validity 설정값 ${val} → T430이 만료되지 않을 수 있음 (conf 값이 enum 인덱스이면 무시)"
  [[ -f $csv ]] || echo "tag,mode,drop,t430,ulsync,ulsync_msg,sib19_after,ra_init,ra_ok,gnb_ul_failure,gnb_release,ping_last_before,ping_first_after,ping_gap_s,sr_fail,gnb_crnti_ra" >"$csv"
  for m in $modes; do
    tag=n6${m:0:3}; ok=0; off=0
    log "--- $tag: 회복 방식 $m"
    start_gnb "gnb_$tag" "$GNB_CONF" "" || { stop_gnb; continue; }
    UE_ENV="OAI_TEST_UE_SIB19_DROP=$N6_UE_DROP"; [[ $m != default ]] && UE_ENV+=" OAI_TEST_UE_ULSYNC_RECOVERY=$m"
    start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
    if (( ok )); then
      off=$(awk -v d="$(date +%s.%N)" -v u="$(uptime_s)" 'BEGIN{printf "%.3f", d-u}')   # ping -D(epoch) → 로그 시계(uptime)
      ip netns exec "$NS_NAME" ping -D -I "$UE_TUN" -i 0.2 -W 1 "$DN_IP" >"$RUN_DIR/data_${tag}_ping.txt" 2>&1 &
      ppid=$!
      hold=$(( (${N6_UE_DROP%%:*} + dur) * 10 / 15 + N6_OBSERVE ))   # 무선 → wall (부하 없음 약 2배속, 여유 1.5)
      log "  SIB19 무시 구간 전후 관찰 ${hold}s (연속 ping 0.2 s)"; sleep "$hold"
      kill "$ppid" 2>/dev/null; wait "$ppid" 2>/dev/null
    fi
    stop_ue n6 "$ok" "mode=$m;drop=$N6_UE_DROP"
    UE_ENV=""
    python3 - "$ULOG" "$GNB_LOG" "$UL0" "$RUN_DIR/data_${tag}_ping.txt" "${off:-0}" "$tag" "$m" "$N6_UE_DROP" >>"$csv" <<'PY'
import re, sys
ulog, glog, l0, ping, off, tag, mode, drop = sys.argv[1:9]
off = float(off)
def ts(l):
    m = re.match(r"(\d+\.\d+) ", l); return float(m.group(1)) if m else None
U = [l for l in open(ulog, errors="replace")]
G = [l for i, l in enumerate(open(glog, errors="replace")) if i >= int(l0)]
def first(lines, pat, after=None):
    for l in lines:
        t = ts(l)
        if t is not None and (after is None or t > after) and re.search(pat, l): return t, l
    return None, ""
t430, _ = first(U, r"T430 expired")
uls, ul_l = first(U, r"UL SYNC obtained", t430)
# 만료 뒤 실제로 처리된 첫 SIB19 = UL 동기 획득 표지 시각 (진단 훅이 버린 SIB19는 "Found SIB19" 뒤 "dropped"가 붙음)
sib = uls
if sib is None and t430:
    for i, l in enumerate(U):
        t = ts(l)
        if t and t > t430 and "Found SIB19" in l and not any("dropped [test" in x for x in U[i + 1:i + 3]): sib = t; break
rai, _ = first(U, r"Initialization of \d-Step (CBRA|CFRA)", t430)
rok, _ = first(U, r"RA procedure succeeded", t430)
gulf, _ = first(G, r"Detected UL Failure", t430 - 1 if t430 else None)
grel, _ = first(G, r"request release after UL failure", t430)   # UL failure 타이머에 의한 해제만 (시험 끝의 정상 해제 제외)
srf, _ = first(U, r"SR not served", t430)
gcr, _ = first(G, r"RA with C-RNTI \S+ complete", t430)
pt = []
try:
    for l in open(ping, errors="replace"):
        m = re.match(r"\[(\d+\.\d+)\].*bytes from", l)
        if m: pt.append(float(m.group(1)) - off)
except OSError: pass
lb = max([t for t in pt if t430 and t <= t430], default=None)
fa = min([t for t in pt if t430 and t > t430], default=None)
gap = f"{fa - lb:.2f}" if lb and fa else ("NA" if not t430 else "no_recovery")
msg = re.sub(r".*UL SYNC obtained \S+ \S+ ", "", ul_l.strip()).replace(",", ";")[:80]
f = lambda x: f"{x:.3f}" if x else ""
print(",".join([tag, mode, drop, f(t430), f(uls), msg, f(sib), f(rai), f(rok), f(gulf), f(grel), f(lb), f(fa), gap, f(srf), f(gcr)]))
PY
    log "  $(tail -1 "$csv" | awk -F, '{printf "T430 만료 %s, SIB19 재수신 %s, SR 한도 도달 %s, RA 개시 %s, RA 성공 %s, gNB UL Failure %s, gNB C-RNTI RA %s, UL failure 해제 %s, %s", ($4?"있음":"없음"), ($7?"있음":"없음"), ($15?"있음":"없음"), ($8?"있음":"없음"), ($9?"있음":"없음"), ($10?"있음":"없음"), ($16?"있음":"없음"), ($11?"있음":"없음"), ($14 ~ /^[0-9.]+$/ ? "ping 무응답 " $14 " s 뒤 회복" : ($14 == "NA" ? "ping 판정 불가 (T430 만료 없음)" : "ping 회복 없음 (만료 뒤 응답 0건)"))}')"
    stop_gnb; sleep "$IDLE_GAP"
  done
}

phase_n8() {  # NT-21 — PDCP 순서 맞춤 (RLC PDU 버림 주입, ntn_hooks.sh pdcp 훅). 실행 파일 기준
  local csv=$RUN_DIR/n8_result.csv ok tag drops
  if ! hook_ready OAI_TEST_RLC_RX_DROP nr-uesoftmodem; then   # UE에만 걺
    phase_head "n8 (NT-21): PDCP 순서 맞춤 — 생략: 훅이 빌드에 없음 (./ntn_hooks.sh apply pdcp → OAI 다시 빌드, 확인: ./ntn_hooks.sh status pdcp)"
    echo "n8_skip=no_hook" >>"$RUN_DIR/run.env"; return 0
  fi
  phase_head "n8 (NT-21, 18): PDCP 순서 맞춤 (UE RLC가 DL 데이터 PDU를 버림 $N8_DROP)$( (( N8F )) && echo ", 이어서 n8f: HARQ 피드백 끈 사본으로 같은 버림")"
  [[ -f $csv ]] || echo "tag,kind,attach_ok,drops,udp_mbps,lost_pct,lost_pkts,packets,out_of_order,count_start,key_refresh,gnb_alive" >"$csv"
  iperf_server start
  n8_res() {  # n8_res <tag> <kind> <ok> <drops> <count_start> <key_refresh> <gnb_alive>
    python3 - "$RUN_DIR/data_$1_udp_dl.json" "$@" >>"$csv" <<'PY'
import json, sys
f, tag, kind, ok, drops, c0, kr, ga = sys.argv[1:9]
try:
    e = json.load(open(f))["end"]; s_ = e["sum"]
    ooo = s_.get("out_of_order")
    if ooo is None: ooo = sum(x.get("udp", {}).get("out_of_order", 0) for x in e.get("streams", []))
    v = [f"{s_['bits_per_second'] / 1e6:.2f}", f"{s_['lost_percent']:.3f}", str(s_.get("lost_packets", "")), str(s_.get("packets", "")), str(ooo)]
except Exception:
    v = ["", "", "", "", ""]
print(",".join([tag, kind, ok, drops] + v + [c0, kr, ga]))
PY
  }
  tag=n8r; ok=0
  log "--- $tag: 순서 맞춤 — UE RLC가 DL 데이터 PDU 버림 (OAI_TEST_RLC_RX_DROP=$N8_DROP)"
  uses "gNB|$LOAD_BASE" "UE|$UE_CONF $UECAP"
  if start_gnb "gnb_$tag" "$LOAD_BASE" ""; then
    UE_ENV="OAI_TEST_RLC_RX_DROP=$N8_DROP"; start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
    if (( ok )); then
      log "  UDP DL: ${N8_UDP_BW}bit/s로 ${N8_TIME} s 송신 (버린 PDU를 RLC 재전송·PDCP 순서 맞춤이 메우는지)"
      ue_iperf "$RUN_DIR/data_${tag}_udp_dl.json" -t "$N8_TIME" -u -b "$N8_UDP_BW" -R
    fi
    drops=$(grep -c "OAI_TEST_RLC_RX_DROP: dropped" "$ULOG" 2>/dev/null || true)
    stop_ue n8 "$ok" "rlc_drop=$N8_DROP"; UE_ENV=""
    n8_res "$tag" reorder "$ok" "${drops:-0}" "" "" "$(gnb_alive && echo 1 || echo 0)"
    log "  $(tail -1 "$csv" | awk -F, '{printf "→ 결과: RLC가 버린 PDU %s개, UDP DL %s Mbps (wall), 손실 %s%%, 순서 뒤바뀜 %s개", $4, $5, $6, $9}')"
  fi
  stop_gnb; sleep "$IDLE_GAP"
  if (( N8F )) && [[ -n ${GNB_NOHARQ:-} ]]; then   # NT-18: HARQ 재전송이 없을 때 RLC AM이 손실을 복구하는가 (HARQ가 메워 줄 수 없게 피드백을 끈 사본)
    tag=n8f; ok=0
    log "--- $tag: HARQ 피드백 끔($N3C_GNB) + UE RLC가 DL 데이터 PDU 버림 (OAI_TEST_RLC_RX_DROP=$N8_DROP) → RLC AM 재전송만으로 복구되는지 (NT-18)"
    uses "gNB|$GNB_NOHARQ" "UE|$UE_CONF $UECAP"
    if start_gnb "gnb_$tag" "$GNB_NOHARQ" ""; then
      UE_ENV="OAI_TEST_RLC_RX_DROP=$N8_DROP"; start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
      if (( ok )); then
        log "  UDP DL: ${N8_UDP_BW}bit/s로 ${N8_TIME} s 송신 (HARQ 재전송 없이 버린 PDU를 RLC 재전송이 메우는지)"
        ue_iperf "$RUN_DIR/data_${tag}_udp_dl.json" -t "$N8_TIME" -u -b "$N8_UDP_BW" -R
      fi
      drops=$(grep -c "OAI_TEST_RLC_RX_DROP: dropped" "$ULOG" 2>/dev/null || true)
      stop_ue n8 "$ok" "rlc_drop=$N8_DROP;noharq"; UE_ENV=""
      n8_res "$tag" noharq_reorder "$ok" "${drops:-0}" "" "" "$(gnb_alive && echo 1 || echo 0)"
      log "  $(tail -1 "$csv" | awk -F, '{printf "→ 결과: RLC가 버린 PDU %s개, UDP DL %s Mbps (wall), 손실 %s%%, 순서 뒤바뀜 %s개", $4, $5, $6, $9}'), UE RLC 최대 재전송 $(cnt "$ULOG" "RLC reached max retransmissions")회, RRC 재수립 $(cnt "$ULOG" "Received RRCReestablishment")회"
    fi
    stop_gnb; sleep "$IDLE_GAP"
  elif (( N8F )); then
    log "--- n8f (NT-18) 생략: 피드백 끈 사본 없음 (${N3C_SKIP:-N3C_GNB 비어 있음})"
  fi
  iperf_server stop
}

phase_n9() {  # NT-04 ② — 통상 SI 변경: gNB 훅이 SIB2를 바꿈 → SIB1 valueTag·Short Message·UE SI 재획득 (gNB opt pcap·UE pcap)
  if ! hook_ready OAI_TEST_SIB2_CHANGE_AFTER nr-softmodem; then
    phase_head "n9 (NT-04 ②): 통상 SI 변경 — 생략: SIB2 변경 훅(OAI_TEST_SIB2_CHANGE_AFTER)이 빌드에 없음 (./ntn_hooks.sh apply sib2chg → gNB 다시 빌드)"
    echo "n9_skip=no_hook" >>"$RUN_DIR/run.env"; return 0
  fi
  local tag=n9 ok=0 m=$RUN_DIR/data_n9_marks.txt
  phase_head "n9 (NT-04 ②): 통상 SI 변경 — gNB가 첫 SIB1 뒤 무선 ${N9_CHANGE_AFTER} s에 SIB2를 바꿈, UE 접속 뒤 ${N9_HOLD} s (wall) 관찰"
  uses "gNB|$GNB_CONF" "UE|$UE_CONF $UECAP"
  start_gnb gnb_n9 "$GNB_CONF" "" "OAI_TEST_SIB2_CHANGE_AFTER=$N9_CHANGE_AFTER" || { log "  [경고] gNB NGSetup 실패 → n9 생략"; stop_gnb; return 0; }
  start_ue "$tag"; wait_attach "$ATTACH_TIMEOUT" && ok=1
  echo "ue_attached $(uptime_s)" >>"$m"
  if (( ok )); then
    ue_ping "$PING_COUNT" "$RUN_DIR/data_${tag}_ping.txt" >/dev/null
    log "  ${N9_HOLD} s (wall) 관찰: SIB2 변경 전후의 SIB1 valueTag·P-RNTI·UE SI 재획득"; sleep "$N9_HOLD"
  fi
  stop_ue n9 "$ok" "sib2_change_after=$N9_CHANGE_AFTER"
  log "  gNB 로그 SIB2 변경 표지(OAI_TEST_SIB2_CHANGE) $(cnt "$GNB_LOG" "OAI_TEST_SIB2_CHANGE")줄 (0이면 관찰 시간 안에 변경이 일어나지 않음 → N9_CHANGE_AFTER·N9_HOLD 확인)"
  stop_gnb; sleep "$IDLE_GAP"
}

phase_n7() {  # NT-07, 25 — Koffset 스윕
  local k conf tag ok
  iperf_server start
  phase_head "n7 (NT-07, 25): Koffset 스윕 ${KOFFSET_SWEEP} (gNB MAC 로그 debug, UE 접속 최대 대기 ${N7_ATTACH_TIMEOUT} s, 접속 뒤 UDP UL·DL 각 ${N7_TIME} s)"
  for k in $KOFFSET_SWEEP; do
    conf=${KOFF_CONF[$k]}; tag=n7k$(printf '%03d' "$k"); ok=0
    log "--- $tag: Koffset $k"
    uses "gNB|$conf" "UE|$UE_CONF $UECAP"
    start_gnb "gnb_$tag" "$conf" "$MAC_DEBUG_OPTS" || { stop_gnb; continue; }
    start_ue "$tag"; wait_attach "$N7_ATTACH_TIMEOUT" && ok=1
    if (( ok )); then
      ue_ping "$PING_COUNT" "$RUN_DIR/data_${tag}_ping.txt" >/dev/null
      local IPERF_T=$N7_TIME
      ue_iperf "$RUN_DIR/data_${tag}_ul.json" -t "$N7_TIME" -u -b "$IPERF_UDP_BW"
      ue_iperf "$RUN_DIR/data_${tag}_dl.json" -t "$N7_TIME" -u -b "$IPERF_UDP_BW" -R
    else
      log "  Koffset $k 접속 실패 → UE SIB19 수신 $(cnt "$ULOG" "Found SIB19")회 (0회면 Koffset이 아니라 SIB19 수신 문제)"
    fi
    stop_ue n7 "$ok" "koffset=$k"
    stop_gnb; sleep "$IDLE_GAP"
  done
  iperf_server stop
}

run_hint() {
  local d=$1 rel me
  rel=$(realpath --relative-to="$ORIG_PWD" "$d" 2>/dev/null || echo "$d")
  me=$(realpath --relative-to="$ORIG_PWD" "$SCRIPT_DIR/$(basename "$0")" 2>/dev/null || echo "$SCRIPT_DIR/$(basename "$0")")
  [[ $me == */* ]] || me=./$me
  echo
  echo "결과: $d"
  if (( AUTO_BUNDLE )); then
    echo "  결과표 nt_summary.txt · 관측 정리 nt_observations.md · 대시보드 데이터 nt_dash.json · 업로드 묶음 $(basename "$d")_upload.tar.gz"
    echo "  대시보드: 'test_dashboard.html'을 열고 [묶음 열기]로 업로드 묶음 또는 nt_dash.json 선택"
  else
    echo "  (AUTO_BUNDLE=0: 변환·관측 정리·결과표·묶음을 하지 않았음) 이어서 할 때 $ORIG_PWD 에서:"
  fi
  echo "  sudo $me post $rel · sudo $me observe $rel · $me summary $rel · sudo $me bundle $rel"
}

cmd_run() {
  need_root
  local phases=${*:-$PHASES_DEFAULT} p f
  for p in $phases; do [[ $p =~ ^n[1-9]$ ]] || die "회차 이름은 n1~n9: $p"; done
  [[ -x $BUILD_DIR/nr-softmodem && -x $BUILD_DIR/nr-uesoftmodem ]] || die "softmodem 바이너리 없음: $BUILD_DIR"
  (( USE_T )) && { [[ -x $RECORD ]] || die "record 없음: $RECORD (cd $TRACER_DIR && make)"; }
  for f in "$GNB_CONF" "$UE_CONF" "$UECAP"; do [[ -f $f ]] || die "파일 없음: $f (먼저 ./ntn_test.sh init)"; done
  # 다른 시험(다른 그룹 포함)이 남긴 OAI 프로세스: CPU·스레드를 차지해 새 UE가 threadCreate() assertion으로 죽거나 결과가 흔들림
  local stale; stale=$(pgrep -af "$BUILD_DIR/nr-(soft|uesoft)modem" 2>/dev/null)
  if [[ -n $stale ]]; then
    log "[경고] 이미 돌고 있는 OAI 프로세스 $(wc -l <<<"$stale")개 (다른 시험이 정리하지 못하고 남긴 것):"; sed 's/^/    /' <<<"$stale" | cut -c1-200
    if (( ${KILL_STALE:-0} )); then pkill -INT -f "$BUILD_DIR/nr-(soft|uesoft)modem"; sleep 3; pkill -KILL -f "$BUILD_DIR/nr-(soft|uesoft)modem"; log "  KILL_STALE=1 → 정리함"
    else die "먼저 정리: sudo pkill -f nr-uesoftmodem; sudo pkill -f nr-softmodem (또는 KILL_STALE=1로 실행하면 자동 정리)"; fi
  fi
  if ! cn5g_ready; then
    if (( ${CN5G_AUTO:-0} )); then cmd_cn5g up
    else die "코어망이 준비되지 않음 (AMF·mysql·$DN_CONTAINER). 먼저 sudo $0 cn5g up (또는 CN5G_AUTO=1로 run)"; fi
  fi
  RUN_DIR=$OUT_ROOT/nt_$(date +%Y%m%d_%H%M%S); mkdir -p "$RUN_DIR"
  cd "$RUN_DIR" || die "cd 실패: $RUN_DIR"
  set -m
  trap on_exit EXIT
  trap 'on_exit; exit 130' INT TERM
  RUN_STAGE=phases; RUN_PHASES=$phases

  { echo "date=$(date -Is)"; echo "oai=$(git -C "$OAI_DIR" log -1 --oneline 2>/dev/null)"
    echo "oai_tag=$(git -C "$OAI_DIR" describe --tags --always 2>/dev/null)"   # 태그 이름 (태그 뒤 커밋이 있으면 태그-N-g해시)
    echo "oai_dirty=$(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)"
    echo "phases=$phases"
    echo "tshark=$(tshark -v 2>/dev/null | head -1)"
    for v in GNB_CONF UE_CONF UECAP BL_GNB_CONF UE_OPTS UE_NTN_OPTS LOG_OPTS GNB_EXTRA UE_EXTRA MAC_DEBUG_OPTS USE_T UE_PCAP GNB_OPT_PCAP \
             NTN_ALT_KM NTN_MIN_ELEV NTN_KOFFSET NTN_KOFFSET_MARGIN \
             RECORD_EXTRA ATTACH_TIMEOUT RELEASE_TIMEOUT HOLD_SEC IDLE_GAP N1_PRE N1_HOLD N1_POST KOFFSET_SWEEP N7_TIME N7_ATTACH_TIMEOUT UE_SIB1_WAIT UE_STUCK_RETRY N2_CYCLES N2_DEBUG_CYCLES N2_DATA_CYCLES \
             N3_TIME N3_UDP_DL_BW N3_UDP_UL_BW N3_TCP N3B_MACRLC N3C_GNB N4_WALL N4_END_T N4_PING_INT N4_KOFFSETS FEEDER_DELAYS FEEDER_DESIGN_RTT FEEDER_OUTAGES \
             FEEDER_RECOVER FEEDER_CONTAINERS FEEDER_LONG FEEDER_LONG_MAX FEEDER_LONG_HOLD FEEDER_LONG_RECOVER N6_CUT_AFTER N6_CUT_COUNTS N6_UE_DROP N6_MODES N6_OBSERVE N8_DROP N8_UDP_BW N8_TIME \
             N8F LOAD_VALIDITY N3D_TIME N3D_FB_MASK N3D_DEBUG RSS_SAMPLE N4E_POS_ERR_M N9_CHANGE_AFTER N9_HOLD DN_IP PING_COUNT IPERF_TIME IPERF_UDP_BW CN_IF; do
      printf '%s=%q\n' "$v" "${!v}"; done
    echo "gnb_conf_sha256=$(sha256sum "$GNB_CONF" | cut -d' ' -f1)"
    echo "ue_conf_sha256=$(sha256sum "$UE_CONF" | cut -d' ' -f1)"
    if [[ -x $HOOK_TOOL ]]; then   # 훅마다 <이름>_hooks=src=소스 bin=실행 파일 build=ok|needed (t430_hooks, pdcp_hooks …)
      hook_tool status -q 2>/dev/null | while read -r k st; do echo "${k}_hooks=$st"; done
    else echo "hooks=ntn_hooks.sh_missing"; fi
    echo "src_hooks=$(for h in $HOOK_NAMES; do src_has $h && printf '%s ' $h; done)"
    echo "bin_hooks=$(for h in $HOOK_NAMES; do { bin_has nr-softmodem $h || bin_has nr-uesoftmodem $h; } && printf '%s ' $h; done)"   # 실제 실행한 빌드 (회차 시행 기준)
  } >"$RUN_DIR/run.env"
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" suite "$SCRIPT_DIR/$(basename "$0")" >>"$RUN_DIR/run.env"   # 시험 묶음의 판 (compare_runs.py가 비교)
  bash "${SCRIPT_DIR%/*}/common/cn_rev.sh" "${AMF_CONTAINER:-oai-amf}" >>"$RUN_DIR/run.env" 2>/dev/null || true   # 코어망 이미지 (docker pull로 바뀌면 compare_runs.py가 경고)
  cp "$GNB_CONF" "$RUN_DIR/gnb_ntn.conf"; cp "$UE_CONF" "$RUN_DIR/ue_ntn.conf"; cp "$UECAP" "$RUN_DIR/"
  [[ -f $BL_GNB_CONF ]] && cp "$BL_GNB_CONF" "$RUN_DIR/gnb.conf"
  conf_check "$RUN_DIR/gnb_ntn.conf" "$RUN_DIR/ue_ntn.conf" "${BL_GNB_CONF}" "$(basename "$GNB_CONF")" >"$RUN_DIR/conf_summary.txt"
  while IFS= read -r l; do log "$l"; done <"$RUN_DIR/conf_summary.txt"
  echo "gnb,conf,ngsetup_ok,ngsetup_s,sib19_act,chan_act,env,t0_epoch" >"$RUN_DIR/gnb_runs.csv"
  echo "phase,tag,rnti,attach_ok,attach_s,release_ok,release_s,ra_attempts,cr_failures,rar_window_fail,t300_expiry,sync_failures,t430,sib19_rx,gnb_ctx_added,gnb_ctx_removed,ta_cmd_log,ul_failure,gnb,log_line0,log_line1,t0_epoch,ue_ip,dl_tb,dl_harq_retx,dl_errors,ul_tb,ul_harq_retx,ul_errors,ue_exit,note,rar_rx_fail,ra_ok,sib19_exp_min,sib19_exp_max,cpu_busy_pct,loadavg1" >"$RUN_DIR/cycles.csv"
  echo "outage_s,outage_wall_s,gnb_alive,ngsetup_again,sctp_events,ue_ctx_removed,ping_after_loss,reattach_ok,tag" >"$RUN_DIR/feeder_outage.csv"
  echo "tag,est_s,sctp_params,max_s,outage_wall_s,sctp_lost_s,gnb_alive,ngsetup_again,ngsetup_after_s,sctp_events,ue_ctx_removed,ue_rrc_release,ping_after_loss,reattach_ok,gnb_exit_s,sctp_lost_src,gnb_exit_msg" >"$RUN_DIR/feeder_long.csv"
  local ndirty oai_desc; ndirty=$(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)
  oai_desc="OAI $(git -C "$OAI_DIR" log -1 --format=%h 2>/dev/null) 수정 파일 ${ndirty}개"
  if (( ndirty )); then
    git -C "$OAI_DIR" diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ HEAD >"$RUN_DIR/oai.diff" 2>/dev/null
    python3 "${SCRIPT_DIR%/*}/common/hook_meta.py" "${SCRIPT_DIR%/*}" "$RUN_DIR/hook_meta.json" 2>/dev/null || true   # 훅 패치 제목 (대시보드 코드 수정 표 내용 칸)
  fi
  echo "oai_desc=$oai_desc" >>"$RUN_DIR/run.env"
  # NT-17 수정 방향 상자용: 이 실행의 OAI 소스에서 disable_harq를 쓰는 곳 (L1 openair1 / 상향 스케줄러)과 그 코드 → oai_disable_harq.json
  python3 - "$OAI_DIR" "$(git -C "$OAI_DIR" describe --tags --always 2>/dev/null)" >"$RUN_DIR/oai_disable_harq.json" 2>/dev/null <<'PY_DH' || rm -f "$RUN_DIR/oai_disable_harq.json"
import json, os, re, subprocess, sys
oai, tag = sys.argv[1:3]
l1 = subprocess.run(["grep", "-rn", "--include=*.c", "--include=*.h", "disable_harq", os.path.join(oai, "openair1")], capture_output=True, text=True).stdout
f = os.path.join(oai, "openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c")
L = open(f, errors="replace").read().splitlines() if os.path.exists(f) else []
blk = []
for i, l in enumerate(L):
    if "radio_config.disable_harq" not in l: continue
    fn = next((re.search(r"(\w+)\s*\(", L[j]).group(1) for j in range(i, -1, -1) if re.match(r"^(static\s+)?[A-Za-z_][\w\s\*]*\s\**\w+\s*\(", L[j]) and re.search(r"(\w+)\s*\(", L[j])), "?")
    end = next((j for j in range(i, min(i + 12, len(L))) if L[j].strip() == "}" and L[j].startswith("  }")), min(i + 6, len(L) - 1))
    blk.append(dict(func=fn, line=i + 1, code="\n".join(L[i:end + 1])))
print(json.dumps(dict(tag=tag, l1=[x.replace(oai + "/", "") for x in l1.splitlines()], ulsch=blk), ensure_ascii=False))
PY_DH
  run_head_log "$ndirty"
  make_variants $phases
  ns_up
  if (( CAPTURE_PCAP )); then
    tcpdump -i "$CN_IF" -U -w "$RUN_DIR/ngap_gtpu.pcap" 'sctp or udp port 2152' >"$RUN_DIR/tcpdump.log" 2>&1 &
    PIDS+=("$!"); sleep 1
  fi
  PROGRESS_PHASES=$phases
  for p in $phases; do
    CUR_PHASE=$p; progress running "$p"; cn_guard "$p"; "phase_$p"; DONE_PHASES+=" $p"; PROGRESS_DONE=$DONE_PHASES
    [[ $p == "${phases##* }" ]] || phase_analysis "$p"   # 마지막 회차 뒤는 아래 후처리가 같은 일을 함
  done
  CUR_PHASE=""
  log "회차 종료 (${DONE_PHASES# })"
  log_once_summary
  cleanup
  progress post "" "후처리"
  if (( AUTO_BUNDLE )); then
    local i=0 st
    for st in $POST_STEPS; do
      i=$(( i + 1 )); RUN_STAGE=$st
      phase_head "후처리 $i/$(wc -w <<<"$POST_STEPS"): $st ($(post_desc "$st"))"
      case $st in
        post)    cmd_post "$RUN_DIR" ;;
        observe) cmd_observe "$RUN_DIR" ;;
        scan)    cmd_scan "$RUN_DIR" >/dev/null ;;
        summary) cmd_summary "$RUN_DIR" >/dev/null ;;
        bundle)  cmd_bundle "$RUN_DIR" ;;
      esac
    done
    (( UPLOAD_BUNDLE )) || log "업로드 묶음: 만들지 않음 (필요하면 sudo $0 bundle $RUN_DIR)"
    echo; cat "$RUN_DIR/nt_summary.txt"
  fi
  RUN_STAGE=done; progress done
  run_hint "$RUN_DIR"
}

# ============================== conf 점검 =====================================
run_head_log() {  # run_head_log <수정 파일 수> — 구성 뒤의 소스·결과 묶음 (conf_check와 같은 열: 큰 항목 12칸, 작은 항목 10칸)
  local n=$1 nm kv s b k line first=1
  log "소스        OAI $(git -C "$OAI_DIR" log -1 --format=%h 2>/dev/null), 수정 파일 ${n}개$( ((n)) && echo " (시험용 훅 포함, oai.diff에 기록)")"
  while IFS='=' read -r nm kv; do
    nm=${nm%_hooks}
    if [[ $nm == hooks ]]; then line="ntn_hooks.sh 없음 → 훅 상태 모름"
    else
      s=$(sed -n 's/.*src=\([a-z]*\).*/\1/p' <<<"$kv"); b=$(sed -n 's/.*bin=\([a-z]*\).*/\1/p' <<<"$kv"); k=$(sed -n 's/.*build=\([a-z]*\).*/\1/p' <<<"$kv")
      case $s in applied) s="적용됨";; none) s="적용 안 됨";; partial) s="일부만 적용";; foreign) s="패치와 다른 줄 있음";; *) s="모름";; esac
      case $b in applied) b="있음";; none) b="없음";; partial) b="일부만";; nobin) b="없음(빌드 전)";; *) b="모름";; esac
      case $k in ok) k="빌드 일치";; needed) k="빌드 필요 ← 회차가 생략되거나 결과가 맞지 않을 수 있음";; nobin) k="빌드 전";; *) k="모름";; esac
      line=$(printf '%-6s소스 %s · 실행 파일 훅 %s · %s' "$nm" "$s" "$b" "$k")
    fi
    if (( first )); then log "            훅        $line"; first=0; else log "                      $line"; fi
  done < <(grep -E '^([a-z0-9]+_)?hooks=' "$RUN_DIR/run.env" | grep -vE '^(src|bin)_hooks=')
  log "결과        $RUN_DIR"
  log "            회차      $RUN_PHASES"
}

# conf_check <gnb_ntn.conf> <ue_ntn.conf> [<BL gnb.conf>] — NTN 설정 요약과 BL 대비 차이 (표준출력, 첫 줄이 한 줄 요약)
conf_check() {
  NTN_ALT_KM=$NTN_ALT_KM NTN_MIN_ELEV=$NTN_MIN_ELEV NTN_KOFFSET_MARGIN=$NTN_KOFFSET_MARGIN UE_OPTS=$UE_OPTS UE_NTN_OPTS=$UE_NTN_OPTS CC_MODE=${CC_MODE:-} \
    python3 - "$1" "$2" "${3:-}" "${4:-}" <<'PY'
import re, sys, os, difflib, hashlib, math, unicodedata
g, u, bl = sys.argv[1:4]
CHECK = os.environ.get("CC_MODE") == "check"
W1, W2 = 12, 10   # 큰 항목 열, 작은 항목 열 (한글 2칸 기준)
def dw(s): return sum(2 if unicodedata.east_asian_width(ch) in "WF" else 1 for ch in s)
def pad(s, w): return s + " " * max(1, w - dw(s))
def sec(label, first, subs=()):   # sec(큰 항목, 첫 줄, [(작은 항목, [줄...]), ...])
    out.append(pad(label, W1) + first)
    for sub, lines in subs:
        for i, l in enumerate(lines): out.append(" " * W1 + pad(sub if i == 0 else "", W2) + l)
NTN = re.compile(r"(?i)(koffset|ta[-_]?common|position[xyz][-_]r17|velocityv[xyz][-_]r17|ulsyncvalidity|kmac|ephemeris|epochtime|du_sibs|cu_sibs|sat_|ntn)")
def strip(t): return "\n".join(l.split("#", 1)[0].rstrip() for l in t.splitlines())
def block(t, name):
    m = re.search(r"(?m)^[ \t]*" + name + r"[ \t]*[:=]\s*[\{\(]", t)
    if not m: return None
    i, dep = m.end() - 1, 0
    for j in range(i, len(t)):
        if t[j] in "{(": dep += 1
        elif t[j] in "})":
            dep -= 1
            if dep == 0:
                k = j + 1
                while k < len(t) and t[k] in " \t;": k += 1
                return t[m.start():k]
    return t[m.start():]
def chan(t):
    rf = block(t, "rfsimulator") or ""
    opt = re.search(r"options\s*=\s*\(([^)]*)\)", rf)
    cm = block(t, "channelmod") or ""
    models = re.findall(r'model_name\s*=\s*"([^"]+)"\s*;?\s*type\s*=\s*"([^"]+)"', cm)
    noise = re.findall(r"noise_power_dB\s*=\s*([-\d.]+)", cm)
    return (opt.group(1).strip() if opt else "-"), models, noise, bool(cm)
out = []
if not os.path.exists(g):
    print(f"=== 구성\ngNB         conf 없음 ({g})"); sys.exit(0)
gt = strip(open(g, errors="replace").read())
sha = hashlib.sha256(open(g, "rb").read()).hexdigest()[:12]
opt, models, noise, has_cm = chan(gt)
NTNKEY = r"(?:cellSpecificKoffset[\w-]*|ta[-_]Common[\w-]*|position[XYZ][-_]r17|velocityV[XYZ][-_]r17|[\w-]*UlSyncValidity[\w-]*|kmac[\w-]*)"
kv = dict(re.findall(r"(?m)^[ \t]*(" + NTNKEY + r")[ \t]*=[ \t]*([^;\n]+);", gt))
sibs = re.findall(r"(?m)^[ \t]*((?:du|cu)_sibs)[ \t]*=[ \t]*([^;]+);", gt)
mstr = ", ".join(f"{a} {b}" for a, b in models) or "없음"
glab = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] and sys.argv[4] != os.path.basename(g) else os.path.basename(g)
out.append("=== 구성")
kvs = [(k, v.strip()) for k, v in kv.items()]
grp = [[f"{k}={v}" for k, v in kvs if not re.match(r"(position|velocity)", k)],
       [f"{k}={v}" for k, v in kvs if k.startswith("position")], [f"{k}={v}" for k, v in kvs if k.startswith("velocity")]]
ntn_lines = [", ".join(x) for x in grp if x] or ["NTN 파라미터 없음"]
sec("gNB", f"{glab} (sha256 {sha})", [
    ("rfsim", [f"options ({opt}), channelmod {mstr}" + (f", noise_power_dB={'/'.join(noise)}" if noise else "")]),
    ("NTN", ntn_lines),
    ("SIB", [", ".join(f"{k}={v.strip()}" for k, v in sibs) if sibs else "du_sibs 없음"])])
warn = []
if '"chanmod"' not in opt: warn.append("rfsimulator options에 chanmod 없음 → 채널 모델 미적용 (service link 지연 없음)")
if not has_cm: warn.append("channelmod 블록 없음")
if models and not any("SAT_LEO" in b for _, b in models): warn.append("채널 모델 type이 SAT_LEO_* 아님")
if any("SAT_LEO_TRANS" in b for _, b in models): warn.append("SAT_LEO_TRANS(투명형) 사용 → 재생형 시험이면 SAT_LEO_REGEN")
if not any("19" in v for k, v in sibs): warn.append("du_sibs에 19 없음 → SIB19 미송출")
if re.search(r"(?m)^[ \t]*@include", gt): warn.append("@include 사용 → 이 환경에서 열리지 않음(블록을 직접 넣을 것)")
bad = re.findall(r"(?m)^[ \t]*(noise_power_db|ploss_DB|Noise_power_dB)\b", gt)
if bad: warn.append("키 대소문자 불일치(무시됨): " + ", ".join(bad))
if os.path.exists(u):
    ut = strip(open(u, errors="replace").read())
    uopt, umodels, _, ucm = chan(ut)
    pos = re.search(r"position0\s*=\s*\{([^}]*)\}", ut)
    imsi = (re.findall(r'imsi\s*=\s*"(\d+)"', ut) or ["?"])[0]
    usha = hashlib.sha256(open(u, "rb").read()).hexdigest()[:12]
    cl = "--rfsimulator.options chanmod" in os.environ.get("UE_NTN_OPTS", "")
    uo_txt = f"options ({uopt})" if uopt != "-" else ("options 명령행 (--rfsimulator.options chanmod)" if cl else "options 없음")
    pxyz = ", ".join(f"{a}={b}" for a, b in re.findall(r"(\w+)\s*=\s*([-\d.eE+]+)", pos.group(1))) if pos else "없음"
    sec("UE", f"{os.path.basename(u)} (sha256 {usha}), IMSI {imsi}", [
        ("rfsim", [f"{uo_txt}, channelmod " + (", ".join(f"{a} {b}" for a, b in umodels) or "없음")]),
        ("NTN", [f"position0 {pxyz}"])])
    if not pos: warn.append("UE position0 없음 → UE가 위성까지 거리(TA)를 계산하지 못함")
    if block(ut, "rfsimulator") is not None and not re.search(r"serveraddr", block(ut, "rfsimulator")):
        warn.append("UE conf에 rfsimulator 블록 있음 → 명령행 --rfsimulator.serveraddr가 무시되어 127.0.0.1로 접속 (블록을 지우고 UE_NTN_OPTS의 --rfsimulator.options chanmod 사용)")
    if '"chanmod"' not in uopt and "--rfsimulator.options chanmod" not in os.environ.get("UE_NTN_OPTS", ""):
        warn.append("UE 채널 모델 미사용 (UE_NTN_OPTS에 --rfsimulator.options chanmod 없음) → DL 지연·Doppler 미적용")
    if not umodels: warn.append("UE conf에 channelmod 블록(rfsimu_channel_enB0) 없음")
    if any("SAT_LEO_TRANS" in b for _, b in umodels): warn.append("UE 채널 모델이 SAT_LEO_TRANS(투명형) → 재생형 시험이면 SAT_LEO_REGEN")
    gt_types = {b for _, b in models}; ut_types = {b for _, b in umodels}
    if gt_types and ut_types and gt_types != ut_types: warn.append(f"gNB·UE 채널 모델 type 불일치: gNB {sorted(gt_types)}, UE {sorted(ut_types)}")
# 시나리오 대조: conf Koffset vs. EN-03 산식 (구형 지구 R 6371 km), rfsim 패스(R 6377.9 km, 천정 통과)에서 수용 앙각
def _rtt(E, h, Re):
    Rs = Re + h; E = math.radians(E); th = math.asin(Re * math.cos(E) / Rs); g_ = math.pi / 2 - E - th
    return 2 * math.sqrt(Rs ** 2 + Re ** 2 - 2 * Rs * Re * math.cos(g_)) / 299792.458 * 1000
def _ek(K, h, Re):
    if _rtt(0, h, Re) <= K: return 0.0
    lo, hi = 0.0, 90.0
    for _ in range(50):
        m = (lo + hi) / 2; lo, hi = (m, hi) if _rtt(m, h, Re) > K else (lo, m)
    return hi
scen, chk = [], []   # scen: 시험 기록용 (작은 항목, 줄) 목록 (run·conf_summary), chk: check용 판정 줄
scen_head = "계산 전"
try:
    alt = float(os.environ.get("NTN_ALT_KM", 600)); emin = float(os.environ.get("NTN_MIN_ELEV", 10)); mg = int(os.environ.get("NTN_KOFFSET_MARGIN", 1))
    kconf = next((int(re.sub(r"\D", "", v)) for k, v in kv.items() if "offset" in k.lower()), None)
    need = math.ceil(_rtt(emin, alt, 6371.0)); adopt = need + mg
    r0 = _rtt(0, alt, 6377.9); krf = math.ceil(r0) + mg
    scen_head = f"위성 고도 {alt:.0f} km (EN-03 설계와 rfsim 모델 공통)"
    scen.append(("설계", [f"운용 최소 앙각 {emin:.0f}° (RTT {_rtt(emin, alt, 6371.0):.2f} ms) → Koffset {need} + 여유 {mg} = {adopt}  (EN-03, n7에서 실측)"]))
    tail = "" if kconf == krf else (f" ← rfsim 시험값보다 작음: 연결 후 앙각 {_ek(kconf, alt, 6377.9):.2f}°까지 RTT가 Koffset보다 큼 (접속 여부는 n7이 실측)"
                                    if kconf and kconf < krf else " ← rfsim 시험값과 다름")
    scen.append(("rfsim", [f"연결마다 시작 앙각 0° (RTT {r0:.2f} ms) → Koffset {math.ceil(r0)} + 여유 {mg} = {krf}  | conf Koffset {kconf}{tail}"]))
    def _pad(t, w=18):   # 한글 2칸 기준으로 열 맞춤
        return t + " " * max(1, w - sum(2 if ord(ch) > 0x1100 else 1 for ch in t))
    L1, L2 = _pad("gNB NTN 파라미터"), _pad("UE NTN 옵션")
    if kconf is None: chk.append(f"MISSING  {L1} cellSpecificKoffset 없음")
    elif kconf >= krf: chk.append(f"OK  {L1} Koffset {kconf} (rfsim 최대 RTT {r0:.2f} ms + 여유 {kconf - math.ceil(r0)} 슬롯)")
    elif kconf >= math.ceil(r0): chk.append(f"OK  {L1} Koffset {kconf} (rfsim 최대 RTT {r0:.2f} ms, 여유 0 슬롯)")
    else: chk.append(f"확인 필요  {L1} Koffset {kconf} < rfsim 최대 RTT {r0:.2f} ms → 연결 직후 앙각 {_ek(kconf, alt, 6377.9):.2f}°까지 수용 못 함 (의도한 사본이 아니면 conf 확인)")
    # UE NTN 옵션 vs. 모델의 앙각 0° 값 (apply_channelmod.c와 같은 식)
    Re_, Rs_ = 6377900.0, 6377900.0 + alt * 1000; w_ = math.sqrt(3.986e14 / Rs_ ** 3); t_ = -math.acos(Re_ / Rs_) / w_
    py_, pz_ = Rs_ * math.sin(w_ * t_), Rs_ * math.cos(w_ * t_); vy_, vz_ = w_ * Rs_ * math.cos(w_ * t_), -w_ * Rs_ * math.sin(w_ * t_)
    dy, dz = -py_, Re_ - pz_; dd = math.hypot(dy, dz); vr = (vy_ * dy + vz_ * dz) / dd; c_ = 299792458.0
    mfc = re.search(r"-C\s+(\d+)", os.environ.get("UE_OPTS", "")); fc = float(mfc.group(1)) if mfc else None
    fo_m = vr / (c_ - vr) * fc if fc else None; td_m = -vr / c_ * 1e6
    uo = os.environ.get("UE_NTN_OPTS", "")
    fo = re.search(r"--initial-fo\s+(-?[\d.]+)", uo); td = re.search(r"--ntn-initial-time-drift\s+(-?[\d.]+)", uo)
    ok_fo = fo and fo_m is not None and abs(float(fo.group(1)) - fo_m) < 500; ok_td = td and abs(float(td.group(1)) - td_m) < 0.5
    if fo_m is not None:
        scen.append(("UE 보정", [f"시작 앙각 0°, DL {fc / 1e6:g} MHz: Doppler {fo_m:,.0f} Hz, 지연 변화율 {td_m:.2f} µs/s",
                                f"UE 옵션 --initial-fo {fo.group(1) if fo else '없음'}, --ntn-initial-time-drift {td.group(1) if td else '없음'}"
                                + ("  (모델값과 일치)" if (ok_fo and ok_td) else "  ← 모델값과 다름")]))
    else:
        scen.append(("UE 보정", ["UE_OPTS에 -C 없음 → 대조 생략"]))
    if fo_m is None: chk.append(f"NA  {L2} 대조 생략 (UE_OPTS에 -C 없음)")
    elif ok_fo and ok_td: chk.append(f"OK  {L2} --initial-fo {fo.group(1)} --ntn-initial-time-drift {td.group(1)} (앙각 0° 모델값)")
    else: chk.append(f"확인 필요  {L2} --initial-fo {fo.group(1) if fo else '없음'} (모델 {fo_m:.0f} Hz), --ntn-initial-time-drift {td.group(1) if td else '없음'} (모델 {td_m:.2f} µs/s) → 앙각 0° 모델값과 다름")
    if fo_m is not None and not (ok_fo and ok_td) and os.environ.get("CC_MODE") != "check":
        warn.append("UE_NTN_OPTS의 --initial-fo·--ntn-initial-time-drift가 앙각 0° 모델값과 다름 (연결 시작 Doppler·지연 변화율)")
except Exception as ex:
    scen.append(("오류", [f"계산 실패: {ex}"])); chk.append(f"확인 필요  시나리오 계산 실패: {ex}")
if CHECK: out += chk
else: sec("시나리오", scen_head, scen)
if warn: sec("경고", warn[0], [("", warn[1:])] if warn[1:] else [])
if bl and os.path.exists(bl) and not CHECK:   # check에는 BL 대조를 넣지 않음 (run 기록에만)
    bt = strip(open(bl, errors="replace").read())
    def norm(t):
        for nm in ("channelmod",):
            b = block(t, nm)
            if b: t = t.replace(b, "")
        return [re.sub(r"\s+", " ", l).strip() for l in t.splitlines() if l.strip() and not NTN.search(l) and not re.search(r"^\s*options\s*=", l)]
    d = [l for l in difflib.unified_diff(norm(bt), norm(gt), lineterm="", n=0) if l[:1] in "+-" and not l.startswith(("+++", "---"))]
    if d:   # 차이가 있을 때만 (BL 셀에 NTN만 더했는지가 기본 전제)
        sec("BL 대조", f"{os.path.basename(bl)} 대비 NTN 이외의 차이 {len(d)}줄" + (" ← BL 셀과 다름" if d else " → BL 셀과 같은 셀에 NTN만 더함"),
            [("", d[:40])] if d else [])
print("\n".join(out))
PY
}

# ================================ init ========================================
cmd_init() {  # init [참조 gNB conf] — BL conf → NTN conf. 참조 conf가 있으면 그 NTN 줄을 옮겨 옴
  local ref=${1:-$NTN_REF_CONF}
  [[ -f $BL_GNB_CONF ]] || die "BL gNB conf 없음: $BL_GNB_CONF (BL_GNB_CONF 지정)"
  [[ -f $BL_UE_CONF ]] || die "BL UE conf 없음: $BL_UE_CONF (BL_UE_CONF 지정)"
  if [[ -e $GNB_CONF || -e $UE_CONF ]] && (( ! ${FORCE:-0} )); then
    die "이미 있음: $GNB_CONF 또는 $UE_CONF (덮어쓰려면 FORCE=1)"
  fi
  [[ -n $ref && ! -f $ref ]] && die "참조 conf 없음: $ref"
  local keys
  keys=$(grep -rhoE --include=*.h --include=*.c '"[A-Za-z][A-Za-z0-9_-]*"' "$OAI_DIR/openair2/GNB_APP" "$OAI_DIR/common/config" 2>/dev/null | tr -d '"' | sort -u)
  [[ -z $keys ]] && log "[경고] OAI 소스($OAI_DIR/openair2/GNB_APP)를 읽지 못함 → 기본 키 이름 사용 (check로 확인 필요)"
  NTN_KEYS=$keys python3 - "$BL_GNB_CONF" "$BL_UE_CONF" "$GNB_CONF" "$UE_CONF" "${ref:-}" "$NTN_KOFFSET" "$NTN_TA_COMMON" "$NTN_TA_DRIFT" \
    "$NTN_POSVEL" "$NTN_CHAN_TYPE" "$NTN_NOISE_DB" <<'PY' || die "init 실패"
import os, re, sys
blg, blu, outg, outu, ref, kof, tac, tad, posvel, ctype, noise = sys.argv[1:12]
known = set(os.environ.get("NTN_KEYS", "").split())
def pick(cands, default):
    for c in cands:
        if c in known: return c
    low = {k.lower(): k for k in known}
    for c in cands:
        if c.lower() in low: return low[c.lower()]
    return default
def block(t, name):
    m = re.search(r"(?m)^[ \t]*" + name + r"[ \t]*[:=]\s*[\{\(]", t)
    if not m: return None
    i, dep = m.end() - 1, 0
    for j in range(i, len(t)):
        if t[j] in "{(": dep += 1
        elif t[j] in "})":
            dep -= 1
            if dep == 0:
                k = j + 1
                while k < len(t) and t[k] in " \t;": k += 1
                return t[m.start():k]
    return None
NTN = re.compile(r"(?i)^[ \t]*(\w*koffset\w*|ta[-_]?common[\w-]*|position[xyz][-_]r17|velocityv[xyz][-_]r17|[\w-]*ulsyncvalidity[\w-]*|kmac[\w-]*)[ \t]*=")
g = open(blg).read(); u = open(blu).read()
src = "BL + 기본값"
if ref:
    r = open(ref).read()
    lines = [l for l in r.splitlines() if NTN.search(l.split("#", 1)[0])]
    sibs = [l for l in r.splitlines() if re.match(r"^[ \t]*(du|cu)_sibs[ \t]*=", l)]
    cm = block(r, "channelmod")
    src = f"BL + 참조 conf {ref.rsplit('/', 1)[-1]}의 키 이름 {len(lines)}개" + (", channelmod" if cm else "")
    # 값은 우리 설계 결정을 따른다: Koffset = EN-03 채택값, ta-Common 계열 = 0 (재생형)
    lines = [re.sub(r"(=\s*)-?\d+", r"\g<1>" + kof, l, count=1) if re.search(r"(?i)koffset", l) else
             (re.sub(r"(=\s*)-?\d+", r"\g<1>0", l, count=1) if re.search(r"(?i)ta[-_]?common", l) else l) for l in lines]
    # 위치·속도도 우리 값(NTN_POSVEL, 600 km 원 궤도)으로: 참조 conf가 GEO 값이면 UE 접속 전 SIB19가 GEO 위치로 나감
    pv = dict(zip(("positionx", "positiony", "positionz", "velocityvx", "velocityvy", "velocityvz"), posvel.split()))
    def _pv(l):
        m_ = re.match(r"\s*(position[XYZ]|velocityV[XYZ])[-_]r17", l, re.I)
        return re.sub(r"(=\s*)-?\d+", r"\g<1>" + pv[m_.group(1).lower()], l, count=1) if m_ else l
    lines = [_pv(l) for l in lines]
else:
    lines, sibs, cm = [], [], None
if not lines:
    px, py, pz, vx, vy, vz = posvel.split()
    names = [(pick(["cellSpecificKoffset_r17", "cellSpecificKoffset-r17"], "cellSpecificKoffset_r17"), kof),
             (pick(["ta-Common-r17", "ta_Common_r17"], "ta-Common-r17"), tac),
             (pick(["ta-CommonDrift-r17", "ta_CommonDrift_r17"], "ta-CommonDrift-r17"), tad),
             (pick(["positionX-r17", "positionX_r17"], "positionX-r17"), px), (pick(["positionY-r17", "positionY_r17"], "positionY-r17"), py),
             (pick(["positionZ-r17", "positionZ_r17"], "positionZ-r17"), pz), (pick(["velocityVX-r17", "velocityVX_r17"], "velocityVX-r17"), vx),
             (pick(["velocityVY-r17", "velocityVY_r17"], "velocityVY-r17"), vy), (pick(["velocityVZ-r17", "velocityVZ_r17"], "velocityVZ-r17"), vz)]
    lines = [f"      {k:<40} = {v};" for k, v in names]
if not sibs:
    sibs = [f"    {pick(['du_sibs'], 'du_sibs')} = [19];"]
    if "cu_sibs" in known: sibs.append("    cu_sibs = [2];   # SIB19를 Rel-17 SI 메시지로 넣으려면 SIB2~14 중 하나가 필요 (update_SIB1_NR_SI)")
if not cm:
    cm = ("channelmod = {\n  max_chan = 10;\n  modellist = \"modellist_rfsimu_1\";\n  modellist_rfsimu_1 = (\n"
          "    {\n      model_name     = \"%s\";\n      type           = \"" + ctype + "\";\n      noise_power_dB = " + noise + ";\n    }\n  );\n};")
cm_g = re.sub(r'model_name\s*=\s*"[^"]*"', 'model_name     = "rfsimu_channel_ue0"', cm) if "%s" not in cm else cm % "rfsimu_channel_ue0"
cm_u = re.sub(r'model_name\s*=\s*"[^"]*"', 'model_name     = "rfsimu_channel_enB0"', cm) if "%s" not in cm else cm % "rfsimu_channel_enB0"
TAG = "# [ntn_test.sh init] "
# 1) servingCellConfigCommon 첫 { 뒤에 NTN 파라미터
for l in lines:
    k = re.match(r"\s*([\w-]+)", l).group(1)
    g = re.sub(r"(?m)^[ \t]*" + re.escape(k) + r"[ \t]*=[^;\n]*;[^\n]*\n", "", g)
m = re.search(r"servingCellConfigCommon[ \t]*=[ \t]*\(\s*\{", g)
if not m: sys.exit("BL gnb.conf에 servingCellConfigCommon 블록 없음")
g = g[:m.end()] + "\n      " + TAG + "NTN-Config-r17 (" + src + "). 값: Koffset " + kof + " = rfsim 시험값(연결마다 앙각 0° 시작, RTT 18.89 ms → 19 + 여유 1; 설계값 14는 EN-03 DC-04), ta-Common 계열 0 (재생형), kmac 미설정 = DC-03 K_mac 0\n" + "\n".join("      " + l.strip() for l in lines) + "\n" + g[m.end():]
# 2) gNBs 블록 tracking_area_code 뒤에 du_sibs (기존 줄은 대체)
for l in sibs:
    k = re.match(r"\s*([\w-]+)", l).group(1)
    g = re.sub(r"(?m)^[ \t]*" + k + r"[ \t]*=[^;\n]*;[^\n]*\n", "", g)
m = re.search(r"\n[ \t]*tracking_area_code[^\n]*\n", g)
if not m: sys.exit("BL gnb.conf에 tracking_area_code 없음 (du_sibs 삽입 위치)")
g = g[:m.end()] + "    " + TAG + "SIB19 송출\n" + "\n".join("    " + l.strip() for l in sibs) + "\n" + g[m.end():]
# 3) rfsimulator options = ("chanmod")
def set_chanmod(t, server):
    b = block(t, "rfsimulator")
    if b:
        nb = re.sub(r"options\s*=\s*\([^)]*\)\s*;", 'options = ("chanmod");', b) if re.search(r"options\s*=", b) \
             else re.sub(r"([:=][ \t]*\{)", r'\1\n  options = ("chanmod");', b, count=1)
        return t.replace(b, nb)
    return t.rstrip() + "\n\n" + TAG + "채널 모델 사용\nrfsimulator : {\n" + ('  serveraddr = "server";\n' if server else "") + '  options = ("chanmod");\n};\n'
g = set_chanmod(g, True)
old = block(g, "channelmod")
g = (g.replace(old, "") if old else g).rstrip() + "\n\n" + TAG + "service link 채널 모델 (재생형 LEO)\n" + cm_g + "\n"
# UE: position0 (북극, 지구 반지름 6,377,900 m), 채널 모델
u = re.sub(r"(?m)^[ \t]*@include[^\n]*\n", "", u)
if not re.search(r"(?m)^[ \t]*position0[ \t]*=", u):
    u = u.rstrip() + "\n\n" + TAG + "UE 위치 (채널 모델의 지상국 위치와 같은 북극)\nposition0 = {\n  x = 0.0;\n  y = 0.0;\n  z = 6377900.0;\n};\n"
# UE: rfsimulator 블록을 넣으면 명령행 serveraddr가 무시됨 → 채널 모델은 UE_NTN_OPTS의 --rfsimulator.options chanmod로 켬
old = block(u, "rfsimulator")
if old: u = u.replace(old, "")
old = block(u, "channelmod")
u = (u.replace(old, "") if old else u).rstrip() + "\n\n" + TAG + "service link 채널 모델 (UE 수신)\n" + cm_u + "\n"
open(outg, "w").write(g); open(outu, "w").write(u)
print(src)
PY
  chown "$REAL_USER": "$GNB_CONF" "$UE_CONF" 2>/dev/null
  log "만듦: $GNB_CONF, $UE_CONF"
  echo "--- BL 대비 변경 (gNB)"; diff -u "$BL_GNB_CONF" "$GNB_CONF" | sed -n '3,200p' | grep -E '^[+-]' | head -60
  echo "--- BL 대비 변경 (UE)"; diff -u "$BL_UE_CONF" "$UE_CONF" | sed -n '3,200p' | grep -E '^[+-]' | head -40
  echo; conf_check "$GNB_CONF" "$UE_CONF" "$BL_GNB_CONF"
  echo; echo "키 이름은 OAI 소스에서 찾은 정의 문자열을 따름. check로 키 인식 여부를, run의 n1으로 SIB19 실제 내용을 확인할 것"
}

# ============================== check ========================================
cmd_check() {
  need_root
  local out=$OUT_ROOT/check_$(date +%Y%m%d_%H%M%S).txt k; mkdir -p "$OUT_ROOT"
  [[ -t 1 ]] && PAINT_TTY=1   # 색 여부는 파이프 전에 (check_paint는 파이프 안에서 돎)
  ue_help   # softmodem --help는 점검 출력 파이프가 열리기 전에 한 번 (파이프 안에서 실행 파일을 띄우지 않음)
  {
    echo "== OAI"; git -C "$OAI_DIR" log -1 --oneline 2>&1
    echo "태그: $(git -C "$OAI_DIR" describe --tags --always 2>/dev/null || echo -)  ($OAI_DIR)"
    local stl pids   # 다른 시험이 남긴 OAI 프로세스 (run은 이것이 있으면 멈춤). OAI가 fork한 자식(T tracer 등)은 개수에서 제외
    pids=$(pgrep -f "$BUILD_DIR/nr-(soft|uesoft)modem" 2>/dev/null | paste -sd,)
    [[ -n $pids ]] && stl=$(ps -o pid=,ppid=,etime=,args= -p "$pids" 2>/dev/null | awk -v L=",$pids," 'index(L, "," $2 ",") == 0 {
      p = $1; e = $3; sub(/-/, "일 ", e); $1 = $2 = $3 = ""; sub(/^ +/, ""); printf "    PID %-8s 경과 %-12s %s\n", p, e, substr($0, 1, 160) }')
    if [[ -n $stl ]]; then
      echo "MISSING  남은 OAI 프로세스 $(wc -l <<<"$stl")개 (다른 시험이 정리하지 못하고 남김) → 웹 화면 환경 탭 [모두 정리], 또는 sudo pkill -f nr-uesoftmodem; sudo pkill -f nr-softmodem"
      echo "$stl"
    else
      echo "OK  남은 OAI 프로세스 없음"
    fi
    echo "수정 파일 수: $(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)"
    git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | sed 's/^/  /'
    for b in nr-softmodem nr-uesoftmodem; do [[ -x $BUILD_DIR/$b ]] && echo "OK  $BUILD_DIR/$b" || echo "MISSING  $BUILD_DIR/$b"; done
    for o in $UE_NTN_OPTS; do
      [[ $o == --* && $o != --rfsimulator.* ]] || continue
      { ue_help; grep -q -- "${o#--}" <<<"$UE_HELP_TXT"; } && echo "OK  nr-uesoftmodem 옵션 $o" || echo "MISSING  nr-uesoftmodem 옵션 $o (UE_NTN_OPTS 확인)"
    done
    echo "환경 설정 파일: ${SITE_ENV:-없음 (기본값 사용)}  |  CONF_DIR: $CONF_DIR"
    echo; echo "== 입력 파일"
    for f in "$GNB_CONF" "$UE_CONF" "$UECAP" "$BL_GNB_CONF" "$T_DB"; do [[ -f $f ]] && echo "OK  $f" || echo "MISSING  $f"; done
    [[ -f $GNB_CONF ]] || echo "  → NTN conf가 없으면: ./ntn_test.sh init [참조 conf]"
    echo; echo "== 시험용 훅 ($(basename "$HOOK_TOOL"))"
    local ln
    ln=$(hook_tool status 2>&1)
    if [[ $? == 9 ]]; then echo "NA  ntn_hooks.sh 또는 공용 훅 도구(~/etrisat2/common/oai_hooks.sh) 없음 → 훅 상태 모름"
    else   # 훅마다 첫 줄, 그 아래에 빌드 필요·touch·패치와 다른 줄·경고만 (순서 유지)
      while IFS= read -r l; do
        case $l in
          "보호 훅 pre-commit"*) ;;
          " "*) [[ $l =~ 빌드\ +필요|touch|패치와\ 다른|\[경고\] ]] && echo "        ${l#"${l%%[! ]*}"}" ;;
          *) echo "STATUS  $l" ;;
        esac
      done <<<"$ln"
    fi
    if bin_has nr-uesoftmodem OAI_TEST_UE_SIB19_DROP; then
      echo "OK  UE SIB19 무시 훅 (OAI_TEST_UE_SIB19_DROP) → n6은 UE 훅으로. 다른 회차 결과도 진단 빌드 기준 (진단 로그 포함)"
      bin_has nr-uesoftmodem OAI_TEST_UE_ULSYNC_RECOVERY && echo "OK  UE 회복 방식 훅 (OAI_TEST_UE_ULSYNC_RECOVERY: resume·ra)" || echo "NA  UE 회복 방식 훅 없음 → n6은 default만"
    elif bin_has nr-softmodem OAI_TEST_SIB19_CUT_AFTER; then echo "OK  gNB SIB19 송출 차단 훅 (OAI_TEST_SIB19_CUT_AFTER)"
    else echo "NA  SIB19 차단 훅이 빌드에 없음 → n6 생략 (./ntn_hooks.sh apply t430 → UE 다시 빌드)"; fi
    bin_has nr-uesoftmodem OAI_TEST_RLC_RX_DROP && echo "OK  RLC 수신 PDU 버림 훅 (OAI_TEST_RLC_RX_DROP, UE) → n8r" \
      || echo "NA  RLC 수신 PDU 버림 훅이 nr-uesoftmodem에 없음 → n8r·n8f 생략 (./ntn_hooks.sh apply pdcp → 다시 빌드)"
    bin_has nr-softmodem OAI_TEST_HARQ_FB_MASK && echo "OK  HARQ 피드백 부분 비활성 훅 (OAI_TEST_HARQ_FB_MASK, gNB) → n3d 부분 비활성 $N3D_FB_MASK" \
      || echo "NA  HARQ 피드백 부분 비활성 훅 없음 → n3d는 전부 끈 상태로만 (./ntn_hooks.sh apply harqmask → gNB 다시 빌드)"
    bin_has nr-softmodem OAI_TEST_SIB2_CHANGE_AFTER && echo "OK  SIB2 변경 훅 (OAI_TEST_SIB2_CHANGE_AFTER, gNB) → n9" \
      || echo "NA  SIB2 변경 훅 없음 → n9 생략 (./ntn_hooks.sh apply sib2chg → gNB 다시 빌드)"
    echo; echo "== NTN 설정 ($(basename "$GNB_CONF")·$(basename "$UE_CONF"))"
    CC_MODE=check conf_check "$GNB_CONF" "$UE_CONF" "$BL_GNB_CONF" | sed "s/^=== 구성$/-- 구성/"   # check에서는 다른 소제목처럼 --
    echo "-- conf 키가 OAI 소스에 정의되어 있는지 (정의 없는 키는 오류 없이 무시됨)"
    for k in $(grep -vE '^[[:space:]]*#' "$GNB_CONF" 2>/dev/null | grep -oE '^[[:space:]]*(cellSpecificKoffset[A-Za-z0-9_-]*|ta[-_]Common[A-Za-z0-9_-]*|position[XYZ][-_]r17|velocityV[XYZ][-_]r17|[A-Za-z0-9_-]*UlSyncValidity[A-Za-z0-9_-]*|kmac[A-Za-z0-9_-]*)[[:space:]]*=' | tr -d ' =\t' | sort -u) du_sibs; do
      conf_key_known "$k" && echo "OK  $k" || echo "UNKNOWN  $k (OAI 소스에 정의 문자열 없음)"
    done
    echo "-- 회차별 선택 기능"
    for k in $(grep -oE '[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=' <<<"$N3B_MACRLC" | tr -d ' ='); do
      conf_key_known "$k" && echo "OK  n3b gNBs 키 $k" || echo "MISSING  n3b gNBs 키 $k → n3b 생략, NT-15·16은 32 HARQ 미지원으로 기록"
    done
    for k in $(grep -oE '[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=' <<<"$N3C_GNB" | tr -d ' ='); do
      conf_key_known "$k" && echo "OK  n3c gNBs 키 $k (HARQ 피드백 끄기)" || echo "MISSING  n3c gNBs 키 $k → n3c 생략, NT-17은 정적 검색으로만 판정"
    done
    if [[ -n $N4E_POS_ERR_M ]]; then
      tr -d '\n' <"$UE_CONF" 2>/dev/null | grep -qE "position0[[:space:]]*=[[:space:]]*\{[^}]*\by[[:space:]]*=" && echo "OK  n4e UE 위치 오차 사본 가능 (position0.y + ${N4E_POS_ERR_M} m)" \
        || echo "MISSING  ue conf에 position0 { … y = … } 없음 → n4e 생략"
    fi
    echo "-- rfsim 위성 모델 (Koffset·RTT 계산의 전제)"
    local hl hv hkm sts
    hl=$(grep -nE "sat_height *= *[0-9.e]+" "$OAI_DIR/openair1/SIMULATION/TOOLS/random_channel.c" 2>/dev/null | head -1)
    hv=$(grep -oE "= *[0-9.e]+" <<<"$hl" | tr -d '= ')
    hkm=$(awk -v v="$hv" 'BEGIN{ if (v != "") printf "%g", v / 1000 }')
    if [[ -z $hkm ]]; then
      echo "확인 필요  위성 고도         random_channel.c에서 sat_height 대입을 찾지 못함 (모델이 바뀌었을 수 있음)"
    elif awk -v a="$hkm" -v b="$NTN_ALT_KM" 'BEGIN{exit !(a == b)}'; then
      echo "OK  위성 고도         ${hkm} km = NTN_ALT_KM (random_channel.c:${hl%%:*}, 코드 상수라 다른 고도는 코드 수정 필요)"
    else
      echo "확인 필요  위성 고도         모델 ${hkm} km ≠ NTN_ALT_KM ${NTN_ALT_KM} km → Koffset·RTT 기대값이 틀어짐 (NTN_ALT_KM=${hkm}로 맞출 것)"
    fi
    sts=$(grep -rn "channel_model->start_TS *=" "$OAI_DIR/radio/rfsimulator" 2>/dev/null | awk -F: '{split($1,a,"/"); printf "%s%s:%s", (NR>1?", ":""), a[length(a)], $2}')
    if [[ -n $sts ]]; then
      echo "OK  궤도 시작         UE 연결마다 앙각 0°부터 ($sts) → 시험 Koffset 20, n4는 연결 하나로 패스(pass, 위성 1회 통과) 유지"
    else
      echo "확인 필요  궤도 시작         start_TS 대입을 찾지 못함 (rfsim 구조가 바뀌었을 수 있음: Koffset 20·n4 설계 전제 재확인)"
    fi
    echo; echo "== CN5G"
    echo "compose: $(cn5g_compose_file)"
    cn5g_ready && echo "OK  코어망 준비됨" || echo "MISSING  코어망 준비 안 됨 → sudo $0 cn5g up"
    local imsi; imsi=$(conf_imsi "$UE_CONF")
    docker exec "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_PASS" oai_db -N -e \
      "SELECT a.ueid, (s.ueid IS NOT NULL) FROM AuthenticationSubscription a LEFT JOIN SessionManagementSubscriptionData s ON a.ueid=s.ueid WHERE a.ueid='${imsi:-none}';" 2>/dev/null \
      | awk '{print "  가입자 " $1 " 세션데이터 " ($2 ? "있음" : "없음")}' || echo "  가입자 조회 실패"
    for c in $FEEDER_CONTAINERS; do p=$(cpid "$c"); [[ -n $p && $p != 0 ]] && echo "OK  컨테이너 $c (PID $p, n5 netem 대상)" || echo "MISSING  컨테이너 $c (FEEDER_CONTAINERS 확인)"; done
    echo "gNB N2/N3 주소: $(gnb_n2_ip) (n5 netem 필터 대상)"
    echo; echo "== 도구"
    for t in record replay textlog macpdu2wireshark; do [[ -x $TRACER_DIR/$t ]] && echo "OK  T-tracer $t" || echo "MISSING  $t (cd $TRACER_DIR && make)"; done
    for t in tshark tcpdump tc nsenter iperf3 python3; do command -v $t >/dev/null && echo "OK  $t" || echo "MISSING  $t"; done
    modprobe -n sch_netem 2>/dev/null && echo "OK  sch_netem 모듈" || echo "MISSING  sch_netem 모듈 (n5)"
    tshark -G fields 2>/dev/null | grep -q "nr-rrc.sib19_v1700_element\|sib19-v1700" && echo "OK  tshark SIB19(Rel-17) 디코딩" \
      || echo "확인 필요  tshark SIB19 필드 (Wireshark 4.x 이상 권장)"
    docker exec "$DN_CONTAINER" sh -c 'command -v iperf3' >/dev/null 2>&1 && echo "OK  iperf3 in $DN_CONTAINER" || echo "MISSING  iperf3 in $DN_CONTAINER"
    ip link show "$CN_IF" >/dev/null 2>&1 && echo "OK  interface $CN_IF" || echo "MISSING  interface $CN_IF"
    if ip netns add nt_chk 2>/dev/null; then ip netns delete nt_chk; echo "OK  ip netns"; else echo "FAIL  ip netns"; fi
    grep -q "\[DLSCH/PDSCH/PUCCH\] RNTI" "$OAI_DIR/openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_dlsch.c" 2>/dev/null \
      && echo "OK  gNB DL 스케줄링 기록 문구 (Koffset 슬롯 대조)" || echo "MISSING  gNB DL 스케줄링 기록 문구 → observe 파서 수정 필요"
  } | tee "$out" | check_paint
  chown "$REAL_USER": "$out" 2>/dev/null
  check_summary "$out"
  echo; echo "저장: $out (색 없음)"
}

# check 출력의 색: 터미널로 볼 때만 (파일·파이프로 넘기면 색 없음). NO_COLOR=1이면 끔
#   CHECK_COLOR=always면 늘 칠함 (터미널 판별이 안 되는 환경), never면 끔
#   빨강 굵게 = 지금 고쳐야 함(MISSING·FAIL·ERROR), 노랑 = 확인 필요(확인 필요·UNKNOWN·경고·빌드 필요),
#   초록 = OK 글자만, 흐리게 = NA(해당 기능 없이 진행), 굵게 = 소제목(== / --)
paint_on() {
  case ${CHECK_COLOR:-auto} in always) return 0 ;; never) return 1 ;; esac
  [[ -z ${NO_COLOR:-} && ${TERM:-xterm} != dumb ]] && { [[ -t 1 ]] || (( ${PAINT_TTY:-0} )); }
}
check_paint() {
  if ! paint_on; then cat; return; fi
  local aw=(awk); awk -W version 2>&1 | grep -q mawk && aw=(awk -W interactive)   # mawk: 줄 단위 입출력
  "${aw[@]}" -v R=$'\e[1;31m' -v Y=$'\e[33m' -v G=$'\e[32m' -v D=$'\e[2m' -v B=$'\e[1m' -v Z=$'\e[0m' '
    /^(MISSING|FAIL|ERROR)([[:space:]]|$)/                       { print R $0 Z; fflush(); next }
    /^(UNKNOWN|확인 필요)([[:space:]]|$)/                          { print Y $0 Z; fflush(); next }
    /\[경고\]|^[[:space:]]*경고[[:space:]]|빌드 +필요|일부만 적용|적용 안 됨|패치와 다른/ { print Y $0 Z; fflush(); next }
    /^OK[[:space:]]/                                              { sub(/^OK/, G "OK" Z); print; fflush(); next }
    /^NA[[:space:]]/                                              { print D $0 Z; fflush(); next }
    /^(==|--) /                                                   { print B $0 Z; fflush(); next }
    { print; fflush() }'
}
check_summary() {  # check_summary <저장 파일> — 마지막에 고칠 것·볼 것만 모아 다시 보여 줌
  local f=$1 nm nw R="" Y="" B="" Z=""
  paint_on && { R=$'\e[1;31m'; Y=$'\e[33m'; B=$'\e[1m'; Z=$'\e[0m'; }
  nm=$(grep -cE '^(MISSING|FAIL|ERROR)([[:space:]]|$)' "$f"); nw=$(grep -cE '^(UNKNOWN|확인 필요)([[:space:]]|$)|\[경고\]|^[[:space:]]*경고[[:space:]]|빌드 +필요' "$f")
  echo
  if (( nm + nw == 0 )); then echo "${B}== 점검 요약${Z}: 문제 없음"; return; fi
  echo "${B}== 점검 요약${Z}: 고칠 것 ${R}${nm}건${Z}, 확인할 것 ${Y}${nw}건${Z}"
  grep -E '^(MISSING|FAIL|ERROR)([[:space:]]|$)' "$f" | sed "s/^/  ${R}/; s/\$/${Z}/"
  grep -E '^(UNKNOWN|확인 필요)([[:space:]]|$)|\[경고\]|^[[:space:]]*경고[[:space:]]|빌드 +필요' "$f" | sed -E "s/^[[:space:]]*/  ${Y}/; s/\$/${Z}/"
}

# =============================== post ========================================
need_run_dir() {
  local cmd=$1 dir=${2:-} recent
  recent=$(ls -1dt "$OUT_ROOT"/nt_* 2>/dev/null | head -3 | sed 's/^/    /')
  [[ -z $dir ]] && die "결과 디렉터리를 지정하세요: ./ntn_test.sh $cmd <결과 디렉터리>${recent:+$'\n'  최근 실행:$'\n'$recent}"
  [[ -d $dir ]] || die "디렉터리 없음: $dir"
  [[ -f $dir/run.env || -f $dir/cycles.csv ]] || die "실행 결과 디렉터리가 아님: $dir (run.env, cycles.csv 없음)"
}

cmd_post() {  # baseline_test.sh·redcap_test.sh와 같은 변환
  need_run_dir post "${1:-}"
  local dir=$1 raw base
  shopt -s nullglob
  local raws=("$dir"/*.raw)
  (( ${#raws[@]} )) || { log "변환할 T 기록(.raw) 없음: $dir"; return 0; }
  for raw in "$dir"/*.raw; do
    base=${raw%.raw}
    [[ -s $base.mac_udp.pcap ]] && continue
    if [[ -x $MACPDU ]]; then
      "$MACPDU" -d "$T_DB" -i "$raw" -to-file "$base.mac.pcap" >"$base.mac.log" 2>&1 || log "[경고] macpdu2wireshark 실패 → $base.mac.log"
      if command -v tcpdump >/dev/null; then
        local want got try tp
        want=$(pkt_count "$base.mac.pcap"); want=${want:-0}
        (( want == 0 )) && { log "Wireshark(UDP): $(basename "$base") MAC PDU 없음"; continue; }
        for try in 1 2 3; do
          tcpdump -i lo -U -B 65536 -w "$base.mac_udp.pcap" "udp port $WS_UDP_PORT" >"$base.mac_udp.log" 2>&1 &
          tp=$!; sleep 1
          "$MACPDU" -d "$T_DB" -i "$raw" -ip 127.0.0.1 -p "$WS_UDP_PORT" >>"$base.mac_udp.log" 2>&1
          sleep $(( try * 2 )); stop_pid "$tp" INT 10 >/dev/null
          got=$(pkt_count "$base.mac_udp.pcap"); got=${got:-0}
          (( got > 0 && got * 100 >= want * 99 )) && break
          log "  [재시도 $try] $(basename "$base").mac_udp.pcap $got/$want 패킷"
        done
        log "Wireshark(UDP): $(basename "$base").mac_udp.pcap ($got/$want 패킷)"
      fi
    fi
  done
  chown -R "$REAL_USER": "$dir" 2>/dev/null
}

# ============================== observe ======================================
# 관측 정리: 판정은 하지 않고 관측값만 obs/ 와 nt_observations.md 로 정리
cmd_observe() {
  need_run_dir observe "${1:-}"
  local dir=${1%/}
  [[ -f $dir/cycles.csv ]] || die "$dir/cycles.csv 없음"
  shopt -s nullglob
  local raws=("$dir"/*.raw) pcaps=("$dir"/*.mac_udp.pcap)
  (( ${#raws[@]} && ! ${#pcaps[@]} )) && cmd_post "$dir"
  command -v tshark >/dev/null || log "[경고] tshark 없음 → SIB·RRC·HARQ·NGAP 관측 생략"
  mkdir -p "$dir/obs"
  log "관측 정리 시작 (SIB19, RA 슬롯, Koffset 대조, HARQ, NGAP, 패스, feeder)"
  local mu; mu=$(grep -o -- '--numerology [0-9]' <<<"$UE_OPTS" | awk '{print $2}')
  python3 - "$dir" "$WS_HEUR" "${mu:-0}" <<'PY_OBS'
import bisect, csv, gzip, json, math, os, re, shutil, statistics as st, subprocess, sys, time, collections
D, HEUR, MU = sys.argv[1], sys.argv[2], int(sys.argv[3])
SPF = 10 * (1 << MU); NSLOT = 1024 * SPF
OBS = f"{D}/obs"; TS = shutil.which("tshark")
def P(m): sys.stderr.write(time.strftime("%H:%M:%S") + "   " + m + "\n"); sys.stderr.flush()
TSC = f"{D}/.tshark_cache"   # tshark 결과 보관: 끝난 회차의 pcap은 바뀌지 않으므로 중간 분석·최종 observe가 같은 디코딩을 다시 하지 않음
def tsh(p, *a):
    if not TS or not p or not os.path.exists(p): return ""
    import hashlib
    s_ = os.stat(p)
    key = hashlib.sha1(repr((os.path.abspath(p), s_.st_size, int(s_.st_mtime), HEUR, a)).encode()).hexdigest()
    cf = f"{TSC}/{key}.gz"
    if os.path.exists(cf):
        try:
            with gzip.open(cf, "rt") as f: return f.read()
        except Exception: pass
    try: r = subprocess.run([TS, "-r", p, "--enable-heuristic", HEUR, *a], capture_output=True, text=True, timeout=1800)
    except Exception: return ""
    if r.returncode == 0:   # 오류(필드 이름 틀림 등)는 보관하지 않음
        try:
            os.makedirs(TSC, exist_ok=True)
            with gzip.open(cf + ".tmp", "wt", compresslevel=1) as f: f.write(r.stdout)
            os.replace(cf + ".tmp", cf)
        except Exception: pass
    return r.stdout
def rows(n):
    p = f"{D}/{n}"
    return list(csv.DictReader(open(p, errors="replace"))) if os.path.exists(p) else []
def opn(p): return gzip.open(p, "rt", errors="replace") if p.endswith(".gz") else open(p, errors="replace")
def logf(g):
    for p in (f"{D}/{g}.log", f"{D}/{g}.log.gz"):
        if os.path.exists(p): return p
    return None
def wcsv(name, hdr, rr, gz=False):
    with (gzip.open(f"{OBS}/{name}", "wt") if gz else open(f"{OBS}/{name}", "w")) as f:
        w = csv.writer(f); w.writerow(hdr); w.writerows(rr)
def stat(v):
    v = [x for x in v if x is not None]
    return dict(n=len(v), min=min(v), med=st.median(v), max=max(v)) if v else None
env = {}
for l in (open(f"{D}/run.env", errors="replace") if os.path.exists(f"{D}/run.env") else []):
    if "=" in l:
        k, v = l.rstrip("\n").split("=", 1)
        v = v[2:-1] if v.startswith("$'") else v
        env[k] = v.replace("\\ ", " ").strip("'\"")
cyc = rows("cycles.csv"); gruns = rows("gnb_runs.csv")
md = []; W = md.append
W(f"# NT 그룹 관측 정리 — {os.path.basename(D)}\n")
W(f"- 일시 {env.get('date','?')}, OAI `{env.get('oai','?')}`, {env.get('oai_desc','')}")
W(f"- 회차: {env.get('phases','?')}, tshark {env.get('tshark','?')}, 계측 훅(실행 파일) {env.get('bin_hooks', env.get('src_hooks','')) or '없음'}"
  + (f" — 소스와 다름: 소스 {env.get('src_hooks') or '없음'}" if 'bin_hooks' in env and env['bin_hooks'].split() != env.get('src_hooks','').split() else ""))
W("- 판정 없이 관측값만 정리. 판정은 summary(nt_summary.txt)와 대시보드에서\n")
if os.path.exists(f"{D}/conf_summary.txt"):
    W("## 구성\n\n```\n" + open(f"{D}/conf_summary.txt").read().strip() + "\n```\n")

# ---------------- SIB1·SIB19 ----------------
F19 = [("epoch_sfn", r"sfn-r17: (\d+)"), ("epoch_sf", r"subFrameNR-r17: (\d+)"), ("validity", r"ntn-UlSyncValidityDuration-r17: (\w+)"),
       ("koffset", r"cellSpecificKoffset-r17: (\d+)"), ("ta_common", r"ta-Common-r17: (-?\d+)"), ("drift", r"ta-CommonDrift-r17: (-?\d+)"),
       ("variant", r"ta-CommonDriftVariant-r17: (-?\d+)"), ("kmac", r"kmac-r17: (\d+)"), ("eph", r"ephemerisInfo-r17: ([\w-]+)"),
       ("px", r"positionX-r17: (-?\d+)"), ("py", r"positionY-r17: (-?\d+)"), ("pz", r"positionZ-r17: (-?\d+)"),
       ("vx", r"velocityVX-r17: (-?\d+)"), ("vy", r"velocityVY-r17: (-?\d+)"), ("vz", r"velocityVZ-r17: (-?\d+)")]
def frames_v(txt):
    out = {}; cur = None; buf = []
    for l in txt.splitlines():
        m = re.match(r"Frame (\d+):", l)
        if m:
            if cur: out[cur] = "\n".join(buf)
            cur, buf = int(m.group(1)), []
        buf.append(l)
    if cur: out[cur] = "\n".join(buf)
    return out
srcs = []
for p in sorted(os.listdir(D)):
    if p.endswith("_opt.pcap") or p.endswith(".mac_udp.pcap") or (p.startswith("ue_") and p.endswith("_mac.pcap")):
        g = re.sub(r"(_opt\.pcap|\.mac_udp\.pcap|_mac\.pcap)$", "", p)
        kind = "gnb_opt" if p.endswith("_opt.pcap") else ("ue_opt" if p.endswith("_mac.pcap") else ("ue_T" if p.startswith("ue_") else "gnb_T"))
        if kind in ("gnb_T",) and not re.match(r"gnb_n[14]", g): continue   # SIB19 전수는 n1·n4 gNB 기록만
        if re.match(r"(gnb|ue)_n9$", g): continue   # n9(SI 변경)는 valueTag·P-RNTI 집계(NT-04 ①)와 섞지 않고 아래 si_change에서 따로
        srcs.append((f"{D}/{p}", g, kind))
sib19 = []; sib1_vt = collections.Counter(); sib1_txt = None; si_sched = {}; dec_err = {}; prnti = {}
for p, g, kind in srcs:
    P(f"SIB 디코딩: {os.path.basename(p)}")
    lst = tsh(p, "-Y", "mac-nr.rnti-type == 4",   # SI-RNTI (T 기록은 rnti 0x0000, opt는 0xffff로 표기)
              "-T", "fields", "-e", "frame.number", "-e", "frame.time_epoch", "-e", "mac-nr.sfn",
              "-e", "mac-nr.slot", "-e", "frame.len", "-e", "_ws.col.Info")
    meta = {}
    for l in lst.splitlines():
        x = l.split("\t")
        if len(x) >= 6 and x[0].isdigit(): meta[int(x[0])] = x
    if not meta: continue
    # 디코딩 오류: SI-RNTI 프레임 중 malformed 또는 expert warning 이상 (이 스크립트의 tshark 필터)
    dec_err[f"{g} ({kind})"] = len([l for l in tsh(p, "-Y", "mac-nr.rnti-type == 4 && (_ws.malformed || _ws.expert.severity >= 6291456)",
                                                   "-T", "fields", "-e", "frame.number").splitlines() if l.strip()])
    if kind.startswith("gnb"):   # P-RNTI(rnti-type 1) = Paging·Short Message (SI 변경 통지 경로)
        prnti[g] = len([l for l in tsh(p, "-Y", "mac-nr.rnti-type == 1", "-T", "fields", "-e", "frame.number").splitlines() if l.strip()])
    si = [n for n, x in meta.items() if "SIB19" in x[5]] or [n for n, x in meta.items() if x[5].strip() not in ("SIB1", "MIB")]
    s1 = [n for n, x in meta.items() if x[5].strip() == "SIB1"]
    if s1:
        pick = s1[:: max(1, len(s1) // 200)]   # valueTag 대조는 최대 약 200개 표본
        v = tsh(p, "-Y", "frame.number in {" + ", ".join(map(str, pick)) + "}", "-V")
        for k in re.findall(r"valueTag(?:-r17)?: (\d+)", v): sib1_vt[f"{kind}:{k}"] += 1
        if sib1_txt is None and v:
            sib1_txt = frames_v(v).get(pick[0], v[:20000]); open(f"{OBS}/sib1.txt", "w").write(sib1_txt)
    for i in range(0, len(si), 400):
        chunk = si[i:i + 400]
        v = frames_v(tsh(p, "-Y", "frame.number in {" + ", ".join(map(str, chunk)) + "}", "-V"))
        for n in chunk:
            t = v.get(n, "")
            if "sib19" not in t.lower(): continue
            r = {"src": g, "kind": kind, "frame": n, "t": meta[n][1], "sfn": meta[n][2], "slot": meta[n][3], "len": meta[n][4]}
            for k, pat in F19:
                m = re.search(pat, t); r[k] = m.group(1) if m else ""
            sib19.append(r)
            if not os.path.exists(f"{OBS}/sib19_first.txt"): open(f"{OBS}/sib19_first.txt", "w").write(t)
if sib1_txt:
    for k, pat in (("si_periodicity_r17", r"si-Periodicity-r17: (\w+)"), ("si_window_position_r17", r"si-WindowPosition-r17: (\d+)"),
                   ("si_window_length", r"si-WindowLength: (\w+)"), ("sib19_in_sib1", r"(sib19)")):
        m = re.search(pat, sib1_txt, re.I); si_sched[k] = m.group(1) if m else None
H19 = ["src", "kind", "frame", "t", "sfn", "slot", "len"] + [k for k, _ in F19]
wcsv("sib19.tsv", H19, [[r[k] for k in H19] for r in sib19])
def sib19_stats():
    out = {}
    for g0, kd in sorted({(r["src"], r["kind"]) for r in sib19}):
        R = [r for r in sib19 if r["src"] == g0 and r["kind"] == kd]; g = f"{g0} ({kd})"
        ab, prev, wrap = [], None, 0
        sfn_ok = lambda r: r["sfn"].isdigit() and int(r["sfn"]) < 1024   # UE T 기록 등은 SFN을 65535(없음)로 남김
        for r in R:
            if not sfn_ok(r): continue
            a = int(r["sfn"]) * SPF + int(r["slot"] or 0)
            if prev is not None and a < prev - NSLOT // 2: wrap += 1
            prev = a; ab.append(a + wrap * NSLOT)
        gaps = collections.Counter(b - a for a, b in zip(ab, ab[1:]))
        ep = [(int(r["sfn"]), int(r["epoch_sfn"])) for r in R if sfn_ok(r) and r["epoch_sfn"].isdigit()]
        ep_off = collections.Counter((e - s) % 1024 for s, e in ep)
        eps = [int(r["epoch_sfn"]) for r in R if r["epoch_sfn"].isdigit()]
        uniq = lambda k: sorted({r[k] for r in R if r[k] != ""})
        rad = [math.sqrt(sum((int(r[k]) * 1.3) ** 2 for k in ("px", "py", "pz"))) for r in R if all(r[k].lstrip("-").isdigit() for k in ("px", "py", "pz"))]
        vel = [math.sqrt(sum((int(r[k]) * 0.06) ** 2 for k in ("vx", "vy", "vz"))) for r in R if all(r[k].lstrip("-").isdigit() for k in ("vx", "vy", "vz"))]
        pos_changes = len({(r["px"], r["py"], r["pz"]) for r in R})
        # 궤도 정합 (자체 계산): 연속 SIB19의 위치 차 / epoch 시간 차 ≈ 보고 속도, r·v ≈ 0 (원 궤도), |v| ≈ √(GM/|r|)
        #   시간축은 epochTime (위치·속도는 epoch 시점 값). epoch 없는 SIB19(UE 연결 전)와 epoch가 같은 연속 쌍(갱신 정지 뒤)은 제외
        pv = []
        for r in R:
            try: pv.append((int(r["epoch_sfn"]) if r["epoch_sfn"].isdigit() else None, [int(r[k]) * 1.3 for k in ("px", "py", "pz")], [int(r[k]) * 0.06 for k in ("vx", "vy", "vz")], r))
            except ValueError: pass
        verr, rvc, kep, badp = [], [], [], []
        excl = collections.Counter()   # 판정에서 뺀 쌍: rfsim 패스 반복 경계, 채널 모델 첫 갱신 값
        for i_, ((a1, p1, v1, r1), (a2, p2, v2, r2)) in enumerate(zip(pv, pv[1:])):
            if a1 is None or a2 is None: continue
            first_upd = i_ == 0 or pv[i_ - 1][0] is None   # epoch 없는 SIB19(conf 초기값) 바로 뒤의 첫 갱신 값
            dt = ((a2 - a1) % 1024) * 0.010
            if dt == 0 or dt > 2.0: continue
            ve = [(y - x) / dt for x, y in zip(p1, p2)]; vm = [(x + y) / 2 for x, y in zip(v1, v2)]
            nv = math.sqrt(sum(x * x for x in vm)) or 1
            e_ = math.sqrt(sum((a - b) ** 2 for a, b in zip(ve, vm))) / nv * 100
            why = ""
            if e_ >= 1.0:
                # 패스 반복: 하강 끝(y > 0)에서 상승 시작(y < 0)으로 넘어감 (rfsim 채널 모델이 궤도를 처음부터 다시 돎)
                if p1[1] > 0 > p2[1] and v1[2] < 0 < v2[2]: why = "wrap"
                # 첫 갱신 값 이상: conf 초기값 뒤 첫 SIB19가 궤도 위의 다른 시각 값 (위치·속도는 서로 맞음: r·v ≈ 0, |v| ≈ 궤도 속도)
                elif first_upd: why = "first"
            if why: excl[why] += 1
            else: verr.append(e_)
            if e_ >= 1.0:   # 어긋난 쌍은 위치를 남겨 원인(궤도 처음으로 되돌아감·내용 섞임 등)을 볼 수 있게
                dp = math.sqrt(sum((y - x) ** 2 for x, y in zip(p1, p2)))
                back = sum((y - x) * v for x, y, v in zip(p1, p2, vm)) < 0
                badp.append(dict(err_pct=round(e_, 2), dt_s=round(dt, 3), dpos_m=round(dp), back=back, expect_m=round(nv * dt), why=why,
                                 a=dict(frame=r1["frame"], sfn=r1["sfn"], slot=r1["slot"], epoch=a1, p=[r1[k] for k in ("px", "py", "pz")]),
                                 b=dict(frame=r2["frame"], sfn=r2["sfn"], slot=r2["slot"], epoch=a2, p=[r2[k] for k in ("px", "py", "pz")])))
        for _, p_, v_, _r in pv:
            nr = math.sqrt(sum(x * x for x in p_)) or 1; nv = math.sqrt(sum(x * x for x in v_)) or 1
            rvc.append(abs(sum(a * b for a, b in zip(p_, v_))) / nr / nv)
            kep.append((nv - math.sqrt(3.986004418e14 / nr)) / math.sqrt(3.986004418e14 / nr) * 100)
        orbit = dict(pairs=len(verr), vel_err_pct=stat(verr), rv_cos_max=max(rvc) if rvc else None, kepler_dev_pct=stat(kep),
                     bad_n=sum(1 for b_ in badp if not b_["why"]), bad=sorted(badp, key=lambda b_: (bool(b_["why"]), -b_["err_pct"]))[:5],
                     excl=dict(excl))
        out[g] = dict(kind=R[0]["kind"], n=len(R), gaps={str(k): v for k, v in gaps.most_common(6)}, len=uniq("len"),
                      koffset=uniq("koffset"), validity=uniq("validity"), ta_common=uniq("ta_common"), drift=uniq("drift"),
                      variant=uniq("variant"), kmac=uniq("kmac"), eph=uniq("eph"), epoch_present=sum(1 for r in R if r["epoch_sfn"] != ""),
                      epoch_sf=uniq("epoch_sf"), epoch_minus_sfn={str(k): v for k, v in ep_off.most_common(4)},
                      radius_m=stat(rad), speed_mps=stat(vel), distinct_positions=pos_changes, orbit=orbit,
                      decode_err=dec_err.get(g), validity_ms=None)
    return out
s19 = sib19_stats()
# n1 생애주기: UE 연결 전 / UE 연결 중 / UE 연결 종료 뒤 구간별 epoch
#   UE 연결 = UE 프로세스의 rfsim 연결(TCP). 이 연결이 있어야 채널 모델이 SIB19를 갱신하므로 RA·접속보다 조금 앞서 시작
#   T 기록 pcap의 시각은 변환(macpdu2wireshark) 시각이라 회차 표지와 대조 불가 → 송출 순서로 나눔
#   연결 전 = 첫 epoch 이전, 연결 중 = epoch가 바뀌는 동안, 연결 종료 뒤 = 마지막으로 바뀐 뒤 (채널 모델 갱신 정지 → epoch·위치 고정)
seg = {}
G1 = [r for r in sib19 if r["src"].startswith("gnb_n1") and r["kind"].startswith("gnb")]
if not G1:
    G1 = [r for r in sib19 if r["src"].startswith("ue_n1")]
iep = [i for i, r in enumerate(G1) if r["epoch_sfn"] != ""]
if iep:
    key = lambda r: (r["epoch_sfn"], r["px"], r["py"], r["pz"])
    k = len(G1) - 1                       # 끝에서부터 같은 값이 이어지는 구간 = 갱신 정지 뒤
    while k - 1 >= iep[0] and key(G1[k - 1]) == key(G1[k]): k -= 1
    last_chg = k - 1 if len(G1) - k >= 2 else len(G1) - 1
    for i, r in enumerate(G1):
        s_ = "pre" if i < iep[0] else ("during" if i <= last_chg else "post")
        d = seg.setdefault(s_, dict(n=0, epoch=0, off=collections.Counter(), pos=set()))
        d["n"] += 1; d["pos"].add((r["px"], r["py"], r["pz"]))
        if r["epoch_sfn"] != "":
            d["epoch"] += 1
            if r["sfn"].isdigit() and int(r["sfn"]) < 1024: d["off"][str((int(r["epoch_sfn"]) - int(r["sfn"])) % 1024)] += 1
    for d in seg.values(): d["off"] = dict(d["off"].most_common(4)); d["pos"] = len(d["pos"])
# epoch–위치 시각 정합 (NT-02): rfsim 위성 채널 모델이 gNB 로그에 1초마다 남기는 실제 위성 위치
#   "Satellite orbit: time t s, Position = (x, y, z)"를 기준 궤적으로 삼아, 각 SIB19의 위치가 궤도 시각 몇 초의 위치인지 구하고
#   (궤적에 투영), 그 시각 − epoch 프레임/100 이 늘 일정한지 본다. 일정하면 epoch 라벨이 위치 계산 시각과 같은 간격으로 붙은 것.
#   SIB19는 16 프레임마다 하나라 궤도 로그와 같은 순간이 거의 없으므로 위치 일치 대신 궤적 투영을 씀.
#   상대 검증: 일정한 어긋남(예: 1 프레임) 자체는 rfsim 시각 원점을 몰라 알 수 없음.
def epoch_truth():
    lf1 = logf("gnb_n1")
    if not lf1 or not G1: return {}
    RO = re.compile(r"Satellite orbits?: time (-?\d+(?:\.\d+)?) s, Position = \((-?[\d.]+), (-?[\d.]+), (-?[\d.]+)\)")
    TR = []
    with opn(lf1) as fh:
        for l in fh:
            m = RO.search(l)
            if m:
                t, x, y, z = (float(v) for v in m.groups())
                if TR and t <= TR[-1][0]: break          # 궤도 시각이 패스 처음으로 돌아가면(패스 반복) 그 앞까지만
                TR.append((t, x, y, z))
    if len(TR) < 3: return dict(nlog=len(TR))
    # SIB19: epoch 있는 행, (epoch, 위치)가 바뀐 행만 (연결 종료 뒤 멈춘 값 반복은 첫 1개만), epoch 프레임은 롤오버를 펴서 누적
    S, prev, wrap, last = [], None, 0, None
    for r in G1:
        if r["epoch_sfn"] == "" or not all(r[k].lstrip("-").isdigit() for k in ("px", "py", "pz")): continue
        key = (r["epoch_sfn"], r["px"], r["py"], r["pz"])
        if key == last: continue
        last = key; f = int(r["epoch_sfn"])
        if prev is not None and f < prev - 512: wrap += 1
        prev = f
        S.append((f + 1024 * wrap, tuple(int(r[k]) * 1.3 for k in ("px", "py", "pz"))))
    def at(t):   # 기준 궤적 위치·속도: 이웃 세 점 2차 보간
        i = min(max(bisect.bisect_left([a[0] for a in TR], t), 1), len(TR) - 2)
        (t0, *p0), (t1, *p1), (t2, *p2) = TR[i - 1], TR[i], TR[i + 1]
        L0 = lambda u: (u - t1) * (u - t2) / ((t0 - t1) * (t0 - t2)); L1 = lambda u: (u - t0) * (u - t2) / ((t1 - t0) * (t1 - t2))
        L2 = lambda u: (u - t0) * (u - t1) / ((t2 - t0) * (t2 - t1))
        pos = [L0(t) * a + L1(t) * b + L2(t) * c for a, b, c in zip(p0, p1, p2)]
        h = 1e-3; pos2 = [L0(t + h) * a + L1(t + h) * b + L2(t + h) * c for a, b, c in zip(p0, p1, p2)]
        return pos, [(q - p_) / h for p_, q in zip(pos, pos2)]
    C, RES = [], []
    for F, P in S:
        j = min(range(len(TR)), key=lambda k: sum((P[i] - TR[k][1 + i]) ** 2 for i in range(3)))
        if not 0 < j < len(TR) - 1: continue           # 기준 궤적 양 끝 밖은 보간이 불안정
        tau = TR[j][0]
        for _ in range(4):                              # 궤적 위에서 P에 가장 가까운 시각 찾기 (뉴턴 반복)
            X, V = at(tau); vv = sum(v * v for v in V)
            tau += sum((P[i] - X[i]) * V[i] for i in range(3)) / vv
        X, _ = at(tau)
        RES.append(math.dist(P, X)); C.append(tau - F / 100)
    if not C: return dict(nlog=len(TR), n=0)
    # 몇 개뿐인 동떨어진 값(다른 값들과 0.5 s 넘게)은 뺌: rfsim 채널 모델 첫 갱신 값처럼 궤도 위 다른 시각의 위치 (w49에서 ~124 s)
    #   '궤도 정합'이 같은 값을 "채널 모델 첫 갱신 값 이상"으로 빼는 것과 맞춤. 많으면(3개·1% 넘게) 실제 문제로 보고 그대로 둠
    cmed = sorted(C)[len(C) // 2]
    out_ = [i for i, c in enumerate(C) if abs(c - cmed) >= 0.5]
    drop = []
    if out_ and len(out_) <= max(3, len(C) // 100):
        drop = [round(C[i] - cmed, 1) for i in out_]
        C = [c for i, c in enumerate(C) if i not in out_]; RES = [r for i, r in enumerate(RES) if i not in out_]
    Cs = sorted(C)
    return dict(nlog=len(TR), n=len(C), spread_ms=(Cs[-1] - Cs[0]) * 1000, res_max_m=max(RES),
                res_med_m=sorted(RES)[len(RES) // 2], c_med_s=Cs[len(Cs) // 2], drop=drop)
try: etruth = epoch_truth()
except Exception as e_: etruth = dict(error=str(e_))
json.dump(dict(sib19=s19, si_sched=si_sched, sib1_valuetag={k: v for k, v in sib1_vt.items()}, decode_err=dec_err, prnti=prnti, epoch_seg=seg,
               epoch_truth=etruth),
          open(f"{OBS}/sib.json", "w"), indent=1)
# n9 (NT-04 ②): 훅이 SIB2를 바꾼 전후의 SIB2 내용 판(version), SIB1 valueTag, P-RNTI, UE의 SIB2 재획득
def si_change():
    """n9 (NT-04 ②): 훅이 SIB2를 바꾼 전후. gNB 쪽은 opt pcap에 SI가 없으면 T 기록(mac_udp)으로. SIB1·SIB2는 Info가 아니라 디코딩 내용으로 가림"""
    import hashlib
    out = {}
    def si_frames(p):
        fr = []
        for l in tsh(p, "-Y", "mac-nr.rnti-type == 4", "-T", "fields", "-e", "frame.number", "-e", "mac-nr.sfn", "-e", "_ws.col.Info").splitlines():
            x = l.split("\t")
            if len(x) >= 3 and x[0].isdigit(): fr.append((int(x[0]), x[1], x[2]))
        return fr
    def dec(p, nums):
        V = {}
        for i in range(0, len(nums), 300):
            V.update(frames_v(tsh(p, "-Y", "frame.number in {" + ", ".join(map(str, nums[i:i + 300])) + "}", "-V")))
        return V
    for who, cands in (("gnb", (f"{D}/gnb_n9_opt.pcap", f"{D}/gnb_n9.mac_udp.pcap")), ("ue", (f"{D}/ue_n9_mac.pcap", f"{D}/ue_n9.mac_udp.pcap"))):
        p, fr = None, []
        for c_ in cands:
            if os.path.exists(c_):
                fr = si_frames(c_)
                if fr: p = c_; break
        if not p:
            out[who] = dict(src=None, note="SI-RNTI 프레임 없음: " + ", ".join(os.path.basename(c_) for c_ in cands if os.path.exists(c_))); continue
        P(f"SI 변경 (n9): {os.path.basename(p)} (SI-RNTI {len(fr)}개)")
        V = dec(p, [f[0] for f in fr if "SIB19" not in f[2] and f[2].strip() != "MIB"])   # SIB19만 실린 SI는 빼고 디코딩
        s1, s2 = [], []
        for f in fr:
            t = V.get(f[0], "")
            if re.search(r"systemInformationBlockType1|si-SchedulingInfo", t): s1.append(f)
            elif re.search(r"(?i)\bsib2\b", t) and re.search(r"cellReselectionInfoCommon|q-Hyst", t): s2.append(f)
        ver, seq = {}, []
        for f in s2:
            t = V.get(f[0], ""); m = re.search(r"cellReselectionInfoCommon.*", t, re.S)
            body = re.sub(r"\s+", " ", re.sub(r"(?m)^\s*\[.*$", "", m.group(0) if m else t))
            h = hashlib.md5(body.encode()).hexdigest()[:8]
            ver.setdefault(h, len(ver)); seq.append((f[0], f[1], ver[h]))
        qh = sorted(set(re.findall(r"q-Hyst: (\w+)", " ".join(V.get(f[0], "") for f in s2))))
        chg = next((x for x in seq if x[2] > 0), None); cf = chg[0] if chg else None
        d = dict(src=os.path.basename(p), si_n=len(fr), sib2_n=len(s2), versions=len(ver), q_hyst=qh,
                 change_frame=cf, change_sfn=chg[1] if chg else None)
        if who == "gnb":
            def vts(fs):
                fs = fs[:: max(1, len(fs) // 40)]
                return sorted(set(re.findall(r"valueTag(?:-r17)?: (\d+)", " ".join(V.get(f[0], "") for f in fs)))) if fs else []
            d["vt_before"] = vts([f for f in s1 if cf is None or f[0] < cf]); d["vt_after"] = vts([f for f in s1 if cf is not None and f[0] > cf])
            pr = [int(l) for l in tsh(p, "-Y", "mac-nr.rnti-type == 1", "-T", "fields", "-e", "frame.number").split() if l.isdigit()]
            d["prnti_before"] = len([x for x in pr if cf is None or x < cf]); d["prnti_after"] = len([x for x in pr if cf is not None and x > cf])
            lf9 = logf("gnb_n9")
            if lf9:
                with opn(lf9) as fh: d["hook_lines"] = [l.strip()[:200] for l in fh if "OAI_TEST_SIB2_CHANGE" in l][:3]
        out[who] = d
    lu = logf("ue_n9")
    if lu:
        with opn(lu) as fh: t_ = fh.read()
        out.setdefault("ue", {})["short_msg_lines"] = len(re.findall(r"[Ss]hort [Mm]essage|systemInfoModification", t_))
        out["ue"]["sib2_log_lines"] = len(re.findall(r"(?i)found sib2|sib2 ", t_))
    return out
# 부하 중 SI 슬롯 충돌 (UE PHY 한 슬롯 한 PDSCH: 데이터 PDSCH가 SI-RNTI PDSCH를 밀어냄) → SIB19 재획득 실패 → T430 만료
sicol = {}
for c_ in cyc:
    tag_ = c_.get("tag"); lf_ = logf(f"ue_{tag_}") if tag_ else None
    if not lf_ or tag_.startswith("n6"): continue   # n6은 훅으로 일부러 만료시킴
    rp_ = ms_ = 0; streak = 0; ev_ = []
    with opn(lf_) as fh:
        for l in fh:
            if "replaces DLSCH of rnti_type 4" in l: rp_ += 1; streak += 1
            elif "expired without SI reception" in l: ms_ += 1
            elif "Found SIB19" in l: streak = 0
            elif "Timer T430 expired" in l: ev_.append(streak)
    if rp_ or ev_: sicol[tag_] = dict(si_replaced=rp_, si_window_miss=ms_, t430=len(ev_), si_replaced_before_t430=ev_)
json.dump(sicol, open(f"{OBS}/si_collision.json", "w"), indent=1)
if sicol: W(f"- 부하 중 SI 슬롯 충돌 (UE가 데이터 PDSCH 때문에 SI를 버린 횟수, T430 만료 전 연속 횟수): {sicol}")
try: sic = si_change()
except Exception as e_: sic = dict(error=str(e_))
json.dump(sic, open(f"{OBS}/si_change.json", "w"), indent=1)
W("## SIB1 SI 일정·SIB19 (NT-00~05, 08, 09)\n")
if sic: W(f"- n9 SI 변경 (NT-04 ②): {sic}")
W(f"- SIB1 si-SchedulingInfo: {si_sched or '디코딩 없음'}; SIB1 valueTag 표본: {dict(sib1_vt) or '없음'}; P-RNTI 프레임: {prnti or '없음'}")
W(f"- 디코딩 오류(malformed·expert warning 이상): {dec_err}")
W(f"- n1 생애주기(epoch 있음/SIB19, 위치 수): " + ", ".join(f"{k} {v['epoch']}/{v['n']} 위치 {v['pos']} epoch−SFN {v['off']}" for k, v in seg.items()))
W("| 출처 | SIB19 수 | 송출 간격(slot: 건수) | 크기 B | Koffset | validity | ta-Common | drift | kmac | ephemeris | epoch 있음 | epoch−SFN | 위성 반지름 m |")
W("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
for g, s in s19.items():
    W(f"- {g} 궤도 정합: {s['orbit']}")
for g, s in s19.items():
    W(f"| {g} | {s['n']} | {s['gaps']} | {s['len']} | {s['koffset']} | {s['validity']} | {s['ta_common']} | {s['drift']} | {s['kmac'] or '없음'} | {s['eph']} | {s['epoch_present']} | {s['epoch_minus_sfn']} | {s['radius_m']} |")
W("")

# ---------------- RRC 설정값 (SIB1 + 전용) ----------------
cfg = {}
def grab_cfg(t):
    for k, pat in (("ra_rw", r"ra-ResponseWindow: sl(\d+)"), ("ra_rw_v1700", r"ra-ResponseWindow-v1700: sl(\d+)"),
                   ("ra_crt", r"ra-ContentionResolutionTimer: sf(\d+)"), ("ra_crt_v1700", r"ra-ContentionResolutionTimer-v1700: sf(\d+)"),
                   ("t300", r"t300: ms(\d+)"), ("t301", r"t301: ms(\d+)"), ("t310", r"t310: ms(\d+)"), ("t311", r"t311: ms(\d+)"), ("t319", r"t319: ms(\d+)"),
                   ("harq_dl", r"nrofHARQ-ProcessesForPDSCH: n(\d+)"), ("harq_dl_v1700", r"nrofHARQ-ProcessesForPDSCH-v1700: n(\d+)"),
                   ("harq_ul_r17", r"nrofHARQ-ProcessesForPUSCH-r17: n(\d+)"), ("harq_fb_disabled", r"(downlinkHARQ-FeedbackDisabled-r17)"),
                   ("t_poll", r"t-PollRetransmit: ms(\d+)"), ("t_reasm", r"t-Reassembly: ms(\d+)"), ("t_status", r"t-StatusProhibit: ms(\d+)"),
                   ("t_reord", r"t-Reordering: ms(\d+)"), ("discard", r"discardTimer: (\w+)"), ("rlc_sn", r"sn-FieldLength: (\w+)"),
                   ("pdcp_sn", r"pdcp-SN-SizeDL: (\w+)"), ("tat", r"timeAlignmentTimer\w*: (\w+)"), ("pdsch_aggr", r"pdsch-AggregationFactor: (\w+)"),
                   ("pusch_aggr", r"pusch-AggregationFactor: (\w+)"), ("msg3_rep", r"(numberOfMsg3-Repetitions\w*)"), ("dmrs_bundling", r"(DMRS-Bundling\w*)")):
        if k in cfg: continue
        m = re.search(pat, t)
        if m: cfg[k] = m.group(1)
    sn = sorted({int(x) for x in re.findall(r"sn-FieldLength: size(\d+)", t)} | set(cfg.get("rlc_sn_all", [])))
    if sn: cfg["rlc_sn_all"] = sn
    m = re.search(r"dl-DataToUL-ACK: (\d+) items", t)
    if m and "k1_set" not in cfg: cfg["k1_set"] = [int(x) for x in re.findall(r"dl-DataToUL-ACK item: (\d+)", t[m.end():])[:int(m.group(1))]]
    k2 = [int(x) for x in re.findall(r"\bk2: (\d+)", t)]
    if k2: cfg.setdefault("k2_all", sorted(set(k2)))
if sib1_txt: grab_cfg(sib1_txt)
m = re.search(r"pusch-TimeDomainAllocationList.*?(?=pucch-ConfigCommon|$)", sib1_txt or "", re.S)
cfg["k2_common"] = [int(x) for x in re.findall(r"\bk2: (\d+)", m.group(0))] if m else []
for g in [r["gnb"] for r in gruns if re.match(r"gnb_n2", r["gnb"])][:1] + [r["gnb"] for r in gruns if r["gnb"].startswith("gnb_n3")]:
    p = f"{D}/{g}.mac_udp.pcap"
    lst = tsh(p, "-Y", "nr-rrc && mac-nr.rnti-type == 3", "-T", "fields", "-e", "frame.number", "-e", "_ws.col.Info")
    fr = [l.split("\t")[0] for l in lst.splitlines() if re.search(r"RRC ?Setup(?! ?(Complete|Request))|RRC ?Reconfiguration(?! ?Complete)", l.split("\t")[-1])][:3]   # Info 뒤에 "(Padding N bytes)" 등이 붙음
    if not fr: continue
    P(f"전용 RRC 디코딩: {g}")
    v = tsh(p, "-Y", "frame.number in {" + ", ".join(fr) + "}", "-V")
    with gzip.open(f"{OBS}/{g}_rrc_full.txt.gz", "wt") as f: f.write(v)
    if g.startswith(("gnb_n3c", "gnb_n3d")):
        mfb = re.search(r"downlinkHARQ-FeedbackDisabled-r17: setup.*?\n\s*setup: ([0-9a-fA-F]+)", v, re.S)
        cfg[g[4:] + "_fbdis"] = (mfb.group(1) if mfb else ("present" if "downlinkHARQ-FeedbackDisabled-r17" in v else ""))
        continue
    if g.startswith("gnb_n3b"):
        cfg["n3b_harq_dl"] = (re.findall(r"nrofHARQ-ProcessesForPDSCH(?:-v1700)?: n(\d+)", v) or [None])[-1]
        cfg["n3b_harq_ul"] = (re.findall(r"nrofHARQ-ProcessesForPUSCH-r17: n(\d+)", v) or [None])[-1]
    else:
        grab_cfg(v)
        md_ = re.search(r"pusch-TimeDomainAllocationList: setup.*?(?=\n\s{0,40}\w+-Config|$)", v, re.S)
        if md_ and "k2_ded" not in cfg: cfg["k2_ded"] = [int(x) for x in re.findall(r"\bk2: (\d+)", md_.group(0))]
json.dump(cfg, open(f"{OBS}/rrc_cfg.json", "w"), indent=1)
W("## RRC 설정값 (SIB1·RRCSetup·RRCReconfiguration 디코딩)\n")
W("```\n" + json.dumps(cfg, ensure_ascii=False) + "\n```\n")

# ---------------- RA 슬롯 (gNB 로그) ----------------
koff = None
for g, s in s19.items():
    if s["koffset"]: koff = int(s["koffset"][0]); break
if koff is None:
    m = re.search(r"cellSpecificKoffset[-_]r17\s*=\s*(\d+)", open(f"{D}/gnb_ntn.conf").read()) if os.path.exists(f"{D}/gnb_ntn.conf") else None
    koff = int(m.group(1)) if m else None
koff_sl = koff << MU if koff is not None else None
grun_conf = {r["gnb"]: r["conf"] for r in gruns}
def koff_of(g):   # gNB 기동별 Koffset (그 기동에 쓴 conf, n7은 값마다 다른 사본)
    p = f"{D}/{grun_conf.get(g, '')}"
    m = re.search(r"(?m)^[ \t]*cellSpecificKoffset[\w-]*[ \t]*=[ \t]*(\d+)", open(p).read()) if os.path.isfile(p) else None
    return (int(m.group(1)) << MU) if m else koff_sl
def fs(s): f, sl = s.split("."); return int(f) * SPF + int(sl.strip())
def dsl(a, b): return (b - a) % NSLOT
ra = []
for gr in gruns:
    g = gr["gnb"]; lf = logf(g)
    if not lf: continue
    rng = [(int(c["log_line0"]), int(c["log_line1"]), c["tag"]) for c in cyc if c["gnb"] == g and c["log_line1"].isdigit()]
    cur = None
    with opn(lf) as fh:
        for i, l in enumerate(fh):
            m = re.search(r"\[RAPROC\] (\d+\.\d+) Initiating RA procedure with preamble (\d+), energy ([\d.]+) dB", l)
            if m:
                tag = next((t for a, b, t in rng if a <= i < b), "")
                cur = dict(gnb=g, tag=tag, prach=fs(m.group(1)), energy=float(m.group(3)), line=i); ra.append(cur); continue
            if cur is None: continue
            m = re.search(r"(\d+\.\d+) Generating RA-Msg2 DCI", l)
            if m and "msg2" not in cur: cur["msg2"] = fs(m.group(1))
            m = re.search(r"Msg3 scheduled at (\d+\.\d+)", l)
            if m and "msg3" not in cur: cur["msg3"] = fs(m.group(1))
            if "Received Ack of Msg4" in l and "msg4ack" not in cur:
                m2 = re.search(r"(\d+)\.\s*(\d+) UE", l)
                if m2: cur["msg4ack"] = int(m2.group(1)) * SPF + int(m2.group(2))
rr = []
for r in ra:
    d = lambda a, b: dsl(r[a], r[b]) if a in r and b in r else None
    r.update(prach_rar=d("prach", "msg2"), rar_msg3=d("msg2", "msg3"), msg3_ack=d("msg3", "msg4ack"), total=d("prach", "msg4ack"))
    rr.append([r["gnb"], r["tag"], r["energy"], r.get("prach_rar"), r.get("rar_msg3"), r.get("msg3_ack"), r.get("total"), int(r["energy"] < 30)])
wcsv("ra.csv", ["gnb", "tag", "energy_db", "prach_rar", "rar_msg3", "msg3_msg4ack", "total", "false_alarm"], rr)
okra = [r for r in ra if r["energy"] >= 30 and r.get("total") is not None and koff_of(r["gnb"]) == koff_sl]   # 기본 Koffset 기동만 (n7 제외)
ra_sum = {k: stat([r[k] for r in okra]) for k in ("prach_rar", "rar_msg3", "msg3_ack", "total")}
ra_sum["false_alarm"] = sum(1 for r in ra if r["energy"] < 30); ra_sum["koffset_slots"] = koff_sl
ra_sum["rar_msg3_minus_koff"] = sorted({r["rar_msg3"] - koff_sl for r in okra if r.get("rar_msg3") is not None}) if koff_sl is not None else None
W("## RA 단계별 슬롯 (NT-23~25, gNB 로그)\n")
W(f"- 검출 {len(ra)}건 (energy 30 dB 미만 오검출 {ra_sum['false_alarm']}건 제외), Koffset {koff} ({koff_sl} slot)")
for k in ("prach_rar", "rar_msg3", "msg3_ack", "total"): W(f"- {k}: {ra_sum[k]}")
W(f"- RAR→Msg3 − Koffset: {ra_sum['rar_msg3_minus_koff']} (기대 k2 + Δ, Δ = {[2, 3, 4, 6][MU] if MU < 4 else '?'} slot)\n")

# ---------------- MAC debug 할당 → Koffset 대조 (NT-07, 13) ----------------
RDL = re.compile(r"(\d+)\.\s*(\d+) \[DLSCH/PDSCH/PUCCH\] RNTI ([0-9a-f]{4}) DCI L \d+ start\s+(\d+) RBs\s+(\d+) startSymbol\s+(\d+) nb_symbol\s+(\d+)"
                 r".*?MCS\s+(\d+) nrOfLayers (\d+) TBS\s+(\d+) HARQ PID\s+(\d+) round (\d+).*?dl_data_to_ULACK (\d+) \(\s*(\d+)\.\s*(\d+)\)")
RUL = re.compile(r"ULSCH/PUSCH:\s+(\d+)\.\s*(\d+) RNTI ([0-9a-f]{4}) UL sched\s+(\d+)\.\s*(\d+) DCI L \d+ start\s+(\d+) RBS\s+(\d+) TDA\s+(\d+)")
alloc = []
for gr in gruns:
    g = gr["gnb"]; lf = logf(g)
    if not lf or not re.match(r"gnb_n(2dbg|7|8)", g): continue   # MAC debug 기동
    P(f"gNB 스케줄링 기록 추출 (MAC debug): {g}")
    with opn(lf) as fh:
        for l in fh:
            m = RDL.search(l)
            if m:
                a = int(m.group(1)) * SPF + int(m.group(2)); t = int(m.group(14)) * SPF + int(m.group(15))
                alloc.append([g, "DL", m.group(3), a, dsl(a, t), int(m.group(13)), "", int(m.group(11)), int(m.group(12))]); continue
            m = RUL.search(l)
            if m:
                a = int(m.group(1)) * SPF + int(m.group(2)); t = int(m.group(4)) * SPF + int(m.group(5))
                mp = re.search(r"HARQ PID\s*(\d+)(?:.*?round\s*(\d+))?", l[m.end():])   # OAI 버전에 따라 상향 줄에도 있을 수 있음
                alloc.append([g, "UL", m.group(3), a, dsl(a, t), "", int(m.group(8)),
                              int(mp.group(1)) if mp else "", int(mp.group(2)) if mp and mp.group(2) else ""])
wcsv("sched_alloc.csv.gz", ["gnb", "dir", "rnti", "slot_abs", "delta_slots", "k1_logged", "tda", "harq_pid", "round"], alloc, gz=True)
k1_ok = set(cfg.get("k1_set") or []) | set(range(1, 9))
k2_list = cfg.get("k2_ded") or cfg.get("k2_common") or []
def kcheck(rows_, ks):
    c = dict(koffset_slots=ks, dl_n=0, dl_bad=0, ul_n=0, ul_bad=0, dl_delta=collections.Counter(), ul_delta=collections.Counter(), dl_minus_k1log=collections.Counter())
    for g, d_, rn, a, delta, k1l, tda, pid, rnd in rows_:
        if d_ == "DL":
            c["dl_n"] += 1; c["dl_delta"][delta] += 1; c["dl_minus_k1log"][delta - k1l] += 1
            if ks is None or (delta - ks) not in k1_ok: c["dl_bad"] += 1
        else:
            c["ul_n"] += 1; c["ul_delta"][delta] += 1
            exp = k2_list[tda] if k2_list and tda < len(k2_list) else None
            if ks is None or (exp is not None and delta - ks != exp) or (exp is None and delta - ks < 0): c["ul_bad"] += 1
    for k in ("dl_delta", "ul_delta", "dl_minus_k1log"): c[k] = {str(x): n for x, n in c[k].most_common(8)}
    return c
kchk = kcheck([x for x in alloc if x[0].startswith("gnb_n2")], koff_sl)
by_gnb = {}
for g in sorted({x[0] for x in alloc} | {r["gnb"] for r in gruns if re.match(r"gnb_n[78]", r["gnb"])}):
    c = kcheck([x for x in alloc if x[0] == g], koff_of(g))
    rg = [r for r in ra if r["gnb"] == g and r["energy"] >= 30 and r.get("rar_msg3") is not None]
    c["msg3_minus_koff"] = sorted({r["rar_msg3"] - (koff_of(g) or 0) for r in rg}); c["ra_n"] = len(rg)
    cy = next((x for x in cyc if x["gnb"] == g), {})
    c["attach_ok"] = cy.get("attach_ok"); c["sib19_rx"] = cy.get("sib19_rx"); c["note"] = cy.get("note")
    by_gnb[g] = c
kchk["by_gnb"] = by_gnb
kchk["k2_list"] = k2_list; kchk["k1_set"] = sorted(k1_ok)
tacnt = {}
for gr in gruns:
    lf = logf(gr["gnb"])
    if lf and re.match(r"gnb_n(2dbg|7|8)", gr["gnb"]):
        with opn(lf) as fh: tacnt[gr["gnb"]] = sum(1 for l in fh if re.search(r"[Tt]iming [Aa]dvance|TA command|ta_update", l))
kchk["ta_cmd_lines"] = tacnt
def harq_reuse(rows_):
    """같은 (gNB, RNTI, HARQ 번호)의 연속 송신에서, 다음 송신 슬롯 − 직전 송신의 결과 슬롯 (DL: HARQ-ACK 슬롯, UL: PUSCH 슬롯).
    0 이하면 결과가 오기 전에 같은 번호를 다시 쓴 것. 프레임 롤오버는 gNB별로 펴서 계산"""
    out = {}
    for d_ in ("DL", "UL"):
        last, base, prev = {}, collections.Counter(), {}
        gaps = []; bad = 0
        for g, dd, rn, a, delta, k1l, tda, pid, rnd in rows_:
            if dd != d_ or pid in ("", None): continue
            if g in prev and a < prev[g] - SPF * 512: base[g] += 1024 * SPF
            prev[g] = a
            A = a + base[g]; F = A + delta
            key = (g, rn, pid)
            if key in last:
                gap = A - last[key]; gaps.append(gap)
                if gap <= 0: bad += 1
            last[key] = F
        if gaps:
            gs = sorted(gaps)
            out[d_] = dict(pairs=len(gaps), bad=bad, min_gap=gs[0], med_gap=gs[len(gs) // 2],
                           gnbs=sorted({x[0] for x in rows_ if x[1] == d_ and x[7] not in ("", None)}))
    return out
kchk["harq_reuse"] = harq_reuse(alloc)
def harq_fbdis():
    """n3d (NT-17): 같은 (RNTI, HARQ 번호)의 연속 DL 송신 간격. gNB MAC debug 줄의 'PUCCH allocation -1' = 피드백 끈 번호(HARQ-ACK 자리 없음,
    dl_data_to_ULACK 0 (0.0)으로 찍힘). 끈 번호는 피드백을 켰다면 결과가 왔을 시점(기준 = Koffset + 최소 k1)보다 먼저 다시 쓰면 즉시 해제,
    켠 번호는 실제 HARQ-ACK 슬롯 전에 다시 쓰면 조기 재사용(결함)"""
    out = {}
    k1m = min(cfg.get("k1_set") or [1])
    for gr in gruns:
        g = gr["gnb"]; lf = logf(g)
        if not lf or not g.startswith("gnb_n3d"): continue
        P(f"피드백 끈 HARQ 번호 재사용 (MAC debug): {g}")
        ref = (koff_of(g) or 0) + k1m
        last, prevA, base = {}, None, 0; by = collections.defaultdict(lambda: [0, 0, 0, 0]); ntx = [0, 0]; applied = set()
        with opn(lf) as fh:
            for l in fh:
                m = RDL.search(l)
                if not m: continue
                mp = re.search(r"PUCCH allocation (-?\d+)", l[m.end():]); dis = bool(mp and int(mp.group(1)) < 0)
                a = int(m.group(1)) * SPF + int(m.group(2)); fb = int(m.group(14)) * SPF + int(m.group(15))
                if prevA is not None and a < prevA - SPF * 512: base += NSLOT
                prevA = a; A = a + base; F = A + (ref if dis else dsl(a, fb)); key = (m.group(3), int(m.group(11)))
                if dis: applied.add(key[0])
                if key[0] not in applied: continue   # 전용 구성(비트맵) 적용 전 송신(Msg4·초기 SRB 등)은 모두 피드백 켬 → 제외
                ntx[0 if dis else 1] += 1; by[key[1]][2 if dis else 3] += 1
                if key in last:
                    pA, pF = last[key]; by[key[1]][0] += 1
                    if A < pF: by[key[1]][1] += 1
                last[key] = (A, F)
        if sum(ntx):
            out[g] = dict(method="MAC debug", ref_slots=ref, tx_fbdis=ntx[0], tx_fben=ntx[1],
                          by_pid={str(k): v for k, v in sorted(by.items())})   # 번호별 [연속 쌍, 결과 시점 전 재사용, 끈 송신 수, 켠 송신 수]
            continue
        # MAC debug가 없으면 T 기록(DL MAC PDU의 HARQ 번호·SFN·slot)으로: 송신별 끔/켬은 비트맵(n3d_mask)에서 정함
        p = f"{D}/{g}.mac_udp.pcap"
        if not os.path.exists(p): continue
        P(f"피드백 끈 HARQ 번호 재사용 (T 기록): {g}")
        mask = env.get("n3d_mask", "all")
        try: dis_set = None if mask in ("", "all") else {i for i in range(32) if int(mask, 16) >> (31 - i) & 1}
        except ValueError: dis_set = None
        last, prevA, base = {}, None, 0; by = collections.defaultdict(lambda: [0, 0, 0, 0]); ntx = [0, 0]
        for l in tsh(p, "-Y", "mac-nr.rnti-type == 3 && mac-nr.direction == 1 && mac-nr.harqid", "-T", "fields",
                     "-e", "mac-nr.rnti", "-e", "mac-nr.sfn", "-e", "mac-nr.slot", "-e", "mac-nr.harqid").splitlines():
            x = l.split("\t")
            if len(x) < 4 or not (x[1].isdigit() and x[2].isdigit() and x[3].strip().isdigit()) or int(x[3]) >= 32: continue
            a = int(x[1]) * SPF + int(x[2]); pid = int(x[3])
            if prevA is not None and a < prevA - SPF * 512: base += NSLOT
            prevA = a; A = a + base; key = (x[0], pid); dis = dis_set is None or pid in dis_set
            ntx[0 if dis else 1] += 1; by[pid][2 if dis else 3] += 1
            if key in last:
                by[pid][0] += 1
                if A - last[key] < ref: by[pid][1] += 1   # 켰다면 결과가 올 수 있는 가장 이른 시점(Koffset + 최소 k1) 전에 다시 씀
            last[key] = A
        if sum(ntx):
            out[g] = dict(method="T 기록", ref_slots=ref, tx_fbdis=ntx[0], tx_fben=ntx[1], mask=mask,
                          by_pid={str(k): v for k, v in sorted(by.items())})
    return out
kchk["harq_fbdis"] = harq_fbdis()
json.dump(kchk, open(f"{OBS}/koffset.json", "w"), indent=1)
W("## Koffset 반영 (NT-07·13, MAC debug 회차)\n")
W(f"- DL {kchk['dl_n']}건: PDSCH→HARQ-ACK 슬롯 차 {kchk['dl_delta']}, 위반(차 − Koffset이 k1 집합 밖) {kchk['dl_bad']}건")
W(f"- UL {kchk['ul_n']}건: DCI→PUSCH 슬롯 차 {kchk['ul_delta']}, 위반(차 − Koffset ≠ TDA의 k2) {kchk['ul_bad']}건, k2 목록 {k2_list}")
W(f"- TA 관련 로그 줄 (NT-10): {tacnt}")
for g, h in (kchk.get("harq_fbdis") or {}).items():
    W(f"- {g} HARQ 번호 재사용 (NT-17): 피드백 끈 송신 {h['tx_fbdis']}건·켠 송신 {h['tx_fben']}건, 끈 번호 {sorted(int(k) for k, v in h['by_pid'].items() if v[2])}, 기준 {h['ref_slots']} slot, 번호별 [쌍, 결과 시점 전 재사용, 끈, 켠] {h['by_pid']}")
for g, c in by_gnb.items():
    W(f"- {g}: Koffset {c['koffset_slots']} slot, 접속 {c['attach_ok']}, DL {c['dl_n']}건 위반 {c['dl_bad']} (슬롯 차 {c['dl_delta']}), UL {c['ul_n']}건 위반 {c['ul_bad']} (슬롯 차 {c['ul_delta']}), RAR→Msg3 − Koffset {c['msg3_minus_koff']}")
W("")

# ---------------- N3(GTP-U) ICMP 왕복: ping 지연이 gNB 뒤(UPF·DN)에서 생겼는지 ----------------
n3i = {}
pcN3 = f"{D}/ngap_gtpu.pcap"
if os.path.exists(pcN3):
    rowsI = [l.split("\t") for l in tsh(pcN3, "-Y", "gtp && icmp && (icmp.type == 8 || icmp.type == 0)", "-T", "fields",
                                       "-e", "frame.time_epoch", "-e", "icmp.type", "-e", "icmp.seq", "-e", "ip.src", "-e", "ip.dst").splitlines()]
    rowsI = [r for r in rowsI if len(r) >= 5 and r[0]]
    cs = sorted([c for c in cyc if c.get("t0_epoch") and c.get("ue_ip") not in ("", "NA")], key=lambda c: float(c["t0_epoch"]))
    for i, c in enumerate(cs):
        a = float(c["t0_epoch"]); b = float(cs[i + 1]["t0_epoch"]) if i + 1 < len(cs) else 1e18
        req, rtt = {}, []
        for t, ty, sq, src, dst in ((float(r[0]), r[1], r[2].split(",")[0], r[3].split(",")[-1], r[4].split(",")[-1]) for r in rowsI):
            if not (a <= t < b): continue
            if ty.startswith("8") and src == c["ue_ip"]: req[sq] = t
            elif ty.startswith("0") and dst == c["ue_ip"] and sq in req: rtt.append((t - req.pop(sq)) * 1000)
        if rtt or req:
            n3i[c["tag"]] = dict(n_rep=len(rtt), max_ms=round(max(rtt), 1) if rtt else None, over1s=sum(1 for x in rtt if x > 1000), no_reply=len(req))
json.dump(n3i, open(f"{OBS}/n3_icmp.json", "w"), indent=1)
if any(v["over1s"] or v["no_reply"] for v in n3i.values()):
    W("## N3(GTP-U) ICMP 왕복 (gNB가 UPF로 보낸 ping 요청 → UPF에서 돌아온 응답)\n")
    W("| 회차 | 응답 | 최대 ms | 1 s 초과 | 응답 없음 |\n|---|---|---|---|---|")
    for t_, v in n3i.items():
        if v["over1s"] or v["no_reply"]: W(f"| {t_} | {v['n_rep']} | {v['max_ms']} | {v['over1s']} | {v['no_reply']} |")
    W("")

# ---------------- UL 전달률 (n3*): UE가 만든 UL MAC PDU vs. gNB가 받은(CRC 통과) UL MAC PDU ----------------
# disable_harq이면 gNB가 UL 오류를 집계하지 않으므로(ulsch_errors·BLER이 0으로 고정) 두 pcap의 개수 차이로 손실을 본다
uld = {}
for c in cyc:
    if not c["phase"].startswith("n3") or not c.get("rnti") or c.get("rnti") == "NA": continue
    t_ = c["tag"]; fl = f"mac-nr.rnti == 0x{c['rnti']} && mac-nr.direction == 0"
    gp, up_ = f"{D}/gnb_{t_}.mac_udp.pcap", f"{D}/ue_{t_}_mac.pcap"
    if not (os.path.exists(gp) and os.path.exists(up_)): continue
    P(f"UL 전달률: {t_}")
    ng = len(tsh(gp, "-Y", fl, "-T", "fields", "-e", "frame.number").split())
    nu = len(tsh(up_, "-Y", fl, "-T", "fields", "-e", "frame.number").split())
    uld[t_] = dict(rnti=c["rnti"], ue_ul=nu, gnb_ul=ng, ratio=round(ng / nu, 3) if nu else None)
json.dump(uld, open(f"{OBS}/ul_delivery.json", "w"), indent=1)
if uld:
    W("## UL 전달률 (UE가 만든 UL MAC PDU vs. gNB가 받은 것, 첫 RNTI 기준)\n")
    W("| 회차 | RNTI | UE 생성 | gNB 수신 | 비율 |\n|---|---|---|---|---|")
    for t_, v in uld.items(): W(f"| {t_} | {v['rnti']} | {v['ue_ul']} | {v['gnb_ul']} | {v['ratio']} |")
    W("")

# ---------------- HARQ 프로세스 분포 (NT-15·16) ----------------
harq = []
for gr in gruns:
    g = gr["gnb"]; p = f"{D}/{g}.mac_udp.pcap"
    if not re.match(r"gnb_n[23]", g) or not os.path.exists(p): continue
    P(f"HARQ 프로세스 분포: {g}")
    c = collections.Counter()
    for l in tsh(p, "-Y", "mac-nr.rnti-type == 3 && mac-nr.harqid", "-T", "fields", "-e", "mac-nr.direction", "-e", "mac-nr.harqid").splitlines():
        x = l.split("\t")
        if len(x) == 2 and x[1].strip().isdigit() and int(x[1]) < 32:   # 255 = HARQ 번호 없는 PDU (T 기록 표기), 제외
            c[(("UL", "DL")[x[0].strip() == "1"], int(x[1]))] += 1
    harq += [[g, d_, pid, n] for (d_, pid), n in sorted(c.items())]
wcsv("harq.csv", ["gnb", "dir", "pid", "count"], harq)
W("## HARQ 프로세스 (NT-15·16)\n")
for g in sorted({h[0] for h in harq}):
    for d_ in ("DL", "UL"):
        p_ = [h[2] for h in harq if h[0] == g and h[1] == d_]
        if p_: W(f"- {g} {d_}: 사용 PID {len(p_)}개 (최대 {max(p_)})")
W("")

# ---------------- NGAP (NT-26·28·29·30) ----------------
ng = []; ngs = []
pc = f"{D}/ngap_gtpu.pcap" if os.path.exists(f"{D}/ngap_gtpu.pcap") else f"{D}/ngap_only.pcap"
if os.path.exists(pc):
    P("NGAP 절차 시간")
    ev = []
    for l in tsh(pc, "-Y", "ngap", "-T", "fields", "-e", "frame.time_epoch", "-e", "frame.len", "-e", "_ws.col.Info").splitlines():
        x = l.split("\t")
        if len(x) < 3: continue
        for part in re.split(r",\s*(?=[A-Z])", x[2]):
            ev.append((float(x[0]), int(x[1]), part.strip()))
    sess = []; setup = None
    for t, ln, info in ev:
        if info.startswith("NGSetupRequest"): setup = t
        elif info.startswith("NGSetupResponse") and setup: ngs.append([setup, round((t - setup) * 1000, 1)]); setup = None
        if info.startswith("InitialUEMessage"): sess.append(dict(t0=t, ev=[]))
        if sess: sess[-1]["ev"].append((t, ln, info))
    starts = sorted((float(c["t0_epoch"]), c["tag"]) for c in cyc if c["t0_epoch"] not in ("", "NA"))
    for s in sess:
        first = lambda k: next((t for t, _, i in s["ev"] if i.startswith(k)), None)
        ium, ics, pq, pr, rc, rcc = (first("InitialUEMessage"), first("InitialContextSetupRequest"), first("PDUSessionResourceSetupRequest"),
                                    first("PDUSessionResourceSetupResponse"), first("UEContextReleaseCommand"), first("UEContextReleaseComplete"))
        tag = next((tg for t0, tg in reversed(starts) if t0 <= s["t0"] + 1), "")
        ms = lambda a, b: round((b - a) * 1000, 1) if a and b else None
        ng.append([tag, round(s["t0"], 3), ms(ium, ics), ms(pq, pr), ms(rc, rcc), len(s["ev"]), sum(ln for _, ln, _ in s["ev"])])
wcsv("ngap.csv", ["tag", "t_ium", "reg_ms", "pdu_ms", "release_ms", "msgs", "bytes"], ng)
wcsv("ngsetup.csv", ["t_req", "ngsetup_ms"], ngs)
W("## NGAP (NT-28·29·30, 캡처 지점은 gNB 쪽 브리지)\n")
W("| 회차 | 등록(IUM→ICS) ms | PDU 세션 ms | 해제 ms | 메시지 | 바이트 |\n|---|---|---|---|---|---|")
for r in ng: W(f"| {r[0]} | {r[2]} | {r[3]} | {r[4]} | {r[5]} | {r[6]} |")
W(f"\nNG Setup (요청→응답 ms): {[r[1] for r in ngs]}\n")

# ---------------- rfsim 배속 ----------------
spd = []
for gr in gruns:
    lf = logf(gr["gnb"])
    if not lf: continue
    A = []; off = 0; prev = None
    with opn(lf) as fh:
        for l in fh:
            m = re.match(r"(\d+\.\d+) \[NR_MAC\] I Frame\.Slot (\d+)\.(\d+)", l)
            if m:
                fr = int(m.group(2))
                if prev is not None and fr < prev: off += 1024
                prev = fr; A.append((float(m.group(1)), fr + off))
    seg = [(A[i][1] - A[i - 1][1]) * 0.01 / (A[i][0] - A[i - 1][0]) for i in range(1, len(A)) if A[i][0] > A[i - 1][0]]
    spd.append([gr["gnb"], round(st.median(seg), 2) if seg else "", len(A), off // 1024])
wcsv("speed.csv", ["gnb", "speed_x", "anchors", "sfn_wraps"], spd)

# ---------------- 패스 전체 (n4): 접속 시각의 위성 위치 → 앙각·RTT ----------------
U = (0.0, 0.0, 6377900.0)
def geo(r):
    try: S = tuple(int(r[k]) * 1.3 for k in ("px", "py", "pz"))
    except ValueError: return None
    d = [s - u for s, u in zip(S, U)]; dist = math.sqrt(sum(x * x for x in d))
    el = math.degrees(math.asin(sum(a * b for a, b in zip(d, U)) / dist / math.sqrt(sum(u * u for u in U))))
    return dist, el
pts = sorted(((float(r["t"]), r) for r in sib19 if r["src"].startswith(("gnb_n4", "ue_n4")) and r["t"]), key=lambda x: x[0])
pas = []
for c in cyc:
    if c["phase"] != "n4": continue
    t0 = float(c["t0_epoch"]); near = min(pts, key=lambda x: abs(x[0] - t0), default=None)
    g_ = geo(near[1]) if near and abs(near[0] - t0) < 30 else None
    rr_ = next((r for r in ra if r["tag"] == c["tag"] and r["energy"] >= 30), {})
    pas.append([c["tag"], round(t0, 3), c["attach_ok"], c["attach_s"], round(g_[1], 1) if g_ else "", round(g_[0] / 1000, 1) if g_ else "",
                round(2 * g_[0] / 299792.458, 2) if g_ else "", koff if koff is not None else "", rr_.get("prach_rar", ""), rr_.get("msg3_ack", ""),
                c["ra_attempts"], c["rar_window_fail"], c["cr_failures"]])
for t, r in pts[:: max(1, len(pts) // 400)]:
    g_ = geo(r)
    if g_: pas.append(["sib19", round(t, 3), "", "", round(g_[1], 1), round(g_[0] / 1000, 1), round(2 * g_[0] / 299792.458, 2), r["koffset"], "", "", "", "", ""])
# 접속별 위성 기하: 그 UE가 받은 첫·마지막 SIB19 (rfsim 패스 시작 시점과 무관하게 실측)
ag = []
for c in cyc:
    R_ = [r for r in sib19 if r["src"] == f"ue_{c['tag']}" and r["kind"] == "ue_opt"]
    g1 = geo(R_[0]) if R_ else None; g2 = geo(R_[-1]) if R_ else None
    ag.append([c["tag"], c["phase"], c["gnb"], c["attach_ok"], len(R_), round(g1[1], 1) if g1 else "", round(2 * g1[0] / 299792.458, 2) if g1 else "",
               round(g2[1], 1) if g2 else "", round(2 * g2[0] / 299792.458, 2) if g2 else ""])
# 접속 순간의 위성 기하: gNB 궤도 로그(무선 1 s마다, UE 연결 중에만 찍힘)에서 회차 구간의 RA 시점별 위치
#   ra_first = 첫 RA 시도, ra_last = 마지막 RA 시도, attach = 첫 Msg4 ACK(RA 완료). UE 첫 SIB19는 연결 직후 값이라 기다렸다 붙으면 0°로 남음
RE_ORB_ = re.compile(r"\[HW\]\s+I Satellite orbits?: time (-?[\d.]+) s, Position = \((-?[\d.]+), (-?[\d.]+), (-?[\d.]+)\)")
RE_RA_ = re.compile(r"\[RAPROC\] \d+\.\d+ Initiating RA procedure with preamble \d+, energy ([\d.]+) dB")
def _el(y, z):
    dz = z - 6377900.0; d_ = math.hypot(y, dz); return round(math.degrees(math.asin(dz / d_)), 2), round(2 * d_ / 299792458 * 1e3, 2)
gat = {}
for gr in gruns:
    g = gr["gnb"]; lf = logf(g)
    rng = [(int(c["log_line0"]), int(c["log_line1"]) if c["log_line1"].isdigit() else 10 ** 12, c["tag"]) for c in cyc if c["gnb"] == g and c["log_line0"].isdigit()]
    if not lf or not rng: continue
    with opn(lf) as fh:
        tag = None; cur = None; st_ = None
        for i, l in enumerate(fh):
            t_ = next((t for a, b, t in rng if a <= i < b), None)
            if t_ != tag: tag, cur = t_, None; st_ = gat.setdefault(t_, {}) if t_ else None
            if st_ is None: continue
            m = RE_ORB_.search(l)
            if m: cur = (float(m.group(1)),) + _el(float(m.group(3)), float(m.group(4))); continue
            if cur is None: continue
            m = RE_RA_.search(l)
            if m and float(m.group(1)) >= 30:
                st_.setdefault("ra_first", cur); st_["ra_last"] = cur; st_["ra_n"] = st_.get("ra_n", 0) + 1
            elif "Received Ack of Msg4" in l and "ack" not in st_: st_["ack"] = cur
for row in ag:
    st_ = gat.get(row[0], {}); a = st_.get("ack"); f_ = st_.get("ra_first"); l_ = st_.get("ra_last")
    row += [a[0] if a else "", a[1] if a else "", a[2] if a else "", f_[1] if f_ else "", l_[1] if l_ else "", st_.get("ra_n", "")]
uesi = {}
for c in cyc:
    lf_ = logf(f"ue_{c['tag']}")
    if not lf_: continue
    n1 = nsi = t430 = ndi = ulc = si_over = si_win_miss = 0
    with opn(lf_) as fh:
        for l in fh:
            # 진단 패치(ntn_t430.patch): 한 슬롯에 PDSCH 둘 → 앞의 것이 버려짐. SI-RNTI(ffff)가 버려진 경우만 셈
            if "replaces DLSCH" in l and "(rnti ffff)" in l: si_over += 1
            if "expired without SI reception" in l: si_win_miss += 1
            if "SIB1 decoded" in l: n1 += 1
            elif "Decoding SI" in l: nsi += 1
            elif "Timer T430 expired" in l: t430 += 1
            elif "NDI indicates re-transmission but computed TBS" in l: ndi += 1
            elif "Error in ul config consistency" in l: ulc += 1
    uesi[c["tag"]] = dict(sib1=n1, si=nsi, t430_expired=t430, ul_tbs_mismatch=ndi, ul_cfg_err=ulc, si_pdsch_replaced=si_over, si_window_missed=si_win_miss)
json.dump(uesi, open(f"{OBS}/ue_si.json", "w"))
# 회차별 RA 경과: 실제 RA가 끝나기 전(첫 Msg4 ACK 또는 gNB RA 감시 시간 만료)까지
#   ghost = 번호를 잘못 검출한 RA: 에너지 30 dB 이상으로 검출되어 RAR을 보내고 Msg3를 예약했으나 Msg3를 못 받고 끝난 RA.
#   UE가 보낸 프리앰블을 gNB가 옆 번호로 검출(조기 도착)해 UE가 RAR을 무시한 경우 = UE 쪽 RAPID 불일치와 같은 사건 (NT-23)
#   실제 RA의 Msg4 ACK 뒤에 실패가 기록돼도 셈 (Msg3 HARQ 재전송 한도까지 기다린 뒤 실패하므로 늦게 기록됨)
RE_INIT = re.compile(r"Initiating RA procedure with preamble (\d+), energy ([\d.]+) dB.*?delay (\d+)")
RE_M3S = re.compile(r"UE ([0-9a-f]{4}): Msg3 scheduled at")
raghost = {}
for gr in gruns:
    lf_ = logf(gr["gnb"])
    rng_ = [(int(c["log_line0"]), int(c["log_line1"]) if c["log_line1"].isdigit() else 10 ** 12, c["tag"]) for c in cyc if c["gnb"] == gr["gnb"] and c["log_line0"].isdigit()]
    if not lf_ or not rng_: continue
    st_ = {}
    with opn(lf_) as fh:
        last_e = None
        for i, l in enumerate(fh):
            t_ = next((t for a, b, t in rng_ if a <= i < b), None)
            if not t_: continue
            d_ = st_.setdefault(t_, dict(rnti=[], ghost=0, ghost_pd=[], msg4_nack=0, msg4_ack=False, cr_expired=0, done=False, delays=[], pd={}))
            if "RA failed at state WAIT_Msg3" in l:
                r_ = next((r for r in d_["rnti"] if f"UE {r} " in l), None)
                if r_: d_["ghost"] += 1; d_["ghost_pd"].append(d_["pd"].get(r_))
                continue
            if d_["done"]: continue
            m = RE_INIT.search(l)
            if m: last_e = (float(m.group(2)), int(m.group(3)), int(m.group(1))); continue
            m = RE_M3S.search(l)
            if m and last_e and last_e[0] >= 30:
                d_["rnti"].append(m.group(1)); d_["delays"].append(last_e[1]); d_["pd"][m.group(1)] = [last_e[2], last_e[1]]; last_e = None; continue
            elif "Received Nack in Msg4" in l: d_["msg4_nack"] += 1
            elif "Received Ack of Msg4" in l: d_["msg4_ack"] = True; d_["done"] = True
            elif "Contention Resolution timer expired" in l: d_["cr_expired"] += 1; d_["done"] = True
    for t_, d_ in st_.items():
        raghost[t_] = {k: v for k, v in d_.items() if k not in ("done", "rnti", "pd")}
json.dump(raghost, open(f"{OBS}/ra_ghost.json", "w"))
# 회차별 UE 이상 표지 (gNB 로그): UL Failure(PUSCH DTX 연속) 감지 수
uehealth = {}
for gr in gruns:
    lf_ = logf(gr["gnb"])
    rng_ = [(int(c["log_line0"]), int(c["log_line1"]) if c["log_line1"].isdigit() else 10 ** 12, c["tag"]) for c in cyc if c["gnb"] == gr["gnb"] and c["log_line0"].isdigit()]
    if not lf_ or not rng_: continue
    with opn(lf_) as fh:
        for i, l in enumerate(fh):
            if "Detected UL Failure" not in l: continue
            t_ = next((t for a, b, t in rng_ if a <= i < b), None)
            if t_: uehealth.setdefault(t_, {"ul_failure": 0})["ul_failure"] += 1
json.dump(uehealth, open(f"{OBS}/ue_health.json", "w"))
# gNB 기동 직후 첫 SI가 첫 SIB1보다 먼저 나갔는지, 그 첫 SI가 어느 SIB인지
#   첫 SI 송출 때 SI PDCCH 구조(sched_pdcch_otherSI)를 캐시하는데, 그때 CORESET#0 설정(type0_PDCCH_CSS_config)이
#   SSB 스케줄 전이라 비어 있으면 이후 모든 SI DCI가 UE가 찾는 위치와 어긋남 (gNB_scheduler_bch.c)
#   순서: MAC debug 기동은 gNB 로그(LOG_D, 기동 첫 줄부터 있음), 그 밖의 기동은 gNB pcap(SI-RNTI 프레임 순서)
#   이름: gNB pcap의 Info 열 (SIB2·SIB19 등). 로그 줄 'otherSIB payload'에는 SIB 종류가 없음
siord = {}
RE_OSI = re.compile(r"\((\d+)\.(\d+)\) otherSIB payload"); RE_S1 = re.compile(r"\((\d+)\.(\d+)\) SIB1 transmission")
def si_head_pcap(p, nmax=64):
    """gNB pcap 앞쪽 SI-RNTI 프레임: [(sfn.slot, 이름)] 최대 nmax개 (SIB1·SI가 둘 다 나오고 nmax개 차면 tshark 중단)"""
    out = []
    if not TS or not os.path.exists(p): return out
    try:
        pr = subprocess.Popen([TS, "-r", p, "--enable-heuristic", HEUR, "-Y", "mac-nr.rnti-type == 4", "-T", "fields",
                               "-e", "mac-nr.sfn", "-e", "mac-nr.slot", "-e", "_ws.col.Info"],
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        for l in pr.stdout:
            x = l.rstrip("\n").split("\t")
            if len(x) < 3 or not x[0].isdigit() or int(x[0]) >= 1024: continue
            info = x[2].strip()
            if "MIB" in info: continue
            if re.fullmatch(r"(?i)sib1", info): name = "SIB1"
            else:
                sibs = sorted({int(n) for n in re.findall(r"(?i)sib-?(\d+)", info) if n != "1"})
                name = "+".join(f"SIB{n}" for n in sibs) or "SI"
            out.append((f"{int(x[0])}.{int(x[1] or 0)}", name))
            if len(out) >= nmax and any(n == "SIB1" for _, n in out) and any(n != "SIB1" for _, n in out): break
        pr.kill(); pr.wait()
    except Exception: pass
    return out
for gr in gruns:
    g_ = gr["gnb"]
    head = si_head_pcap(f"{D}/{g_}.mac_udp.pcap")
    names = {}
    for fs, n in head: names.setdefault(fs, n)
    fo = fs1 = None; src = None
    lf_ = logf(g_)
    if lf_:   # MAC debug 기동: 로그 순서가 기동 첫 프레임부터 온전함
        with opn(lf_) as fh:
            for i, l in enumerate(fh):
                if fo is None and (m := RE_OSI.search(l)): fo = (i, f"{m.group(1)}.{m.group(2)}")
                if fs1 is None and (m := RE_S1.search(l)): fs1 = (i, f"{m.group(1)}.{m.group(2)}")
                if fo and fs1: break
        if fo or fs1: src = "log"
    if src is None and head:   # 그 밖의 기동: pcap 프레임 순서
        io = next((k for k, (_, n) in enumerate(head) if n != "SIB1"), None)
        i1 = next((k for k, (_, n) in enumerate(head) if n == "SIB1"), None)
        fo = (io, head[io][0]) if io is not None else None
        fs1 = (i1, head[i1][0]) if i1 is not None else None
        src = "pcap"
    if fo or fs1:
        siord[g_] = dict(first_osi=fo[1] if fo else None, first_sib1=fs1[1] if fs1 else None,
                         first_osi_sib=names.get(fo[1]) if fo else None,   # pcap에서 같은 프레임.슬롯의 SI 이름 (없으면 None)
                         pcap_first=head[0][0] if head else None,          # pcap에 잡힌 첫 SI-RNTI 프레임 (기동 초기 누락 확인용)
                         src=src, early=bool(fo and (not fs1 or fo[0] < fs1[0])))
json.dump(siord, open(f"{OBS}/si_order.json", "w"))
wcsv("attach_geo.csv", ["tag", "phase", "gnb", "attach_ok", "sib19_rx_pcap", "elev_first", "rtt_first_ms", "elev_last", "rtt_last_ms",
                        "orbit_t_attach", "elev_attach", "rtt_attach_ms", "elev_ra_first", "elev_ra_last", "ra_n_gnb"], ag)
# n4 궤도 추적: gNB 로그(궤도 시각·위치·UL 지연·Doppler, 무선 1 s마다) + UE 로그(DL 지연·Doppler) + 연속 ping(-D epoch)
RE_ORB = re.compile(r"^(\d+\.\d+) \[HW\]\s+I Satellite orbits?: time (-?[\d.]+) s, Position = \((-?[\d.]+), (-?[\d.]+), (-?[\d.]+)\)")
RE_UL = re.compile(r"Uplink delay (-?[\d.]+) ms, Doppler shift UE->SAT (-?[\d.]+) kHz")
RE_DL = re.compile(r"^(\d+\.\d+) \[HW\]\s+I Downlink delay (-?[\d.]+) ms, Doppler shift SAT->UE (-?[\d.]+) kHz")
track = []
import bisect
for gr in [g for g in gruns if re.match(r"gnb_n4(k\d+)?$", g["gnb"])]:
    g4 = gr["gnb"]; lf4 = logf(g4); tg = next((c["tag"] for c in cyc if c["gnb"] == g4), None)
    if not lf4 or not tg: continue
    kv4 = koff_of(g4); T4 = []; cur = None
    with opn(lf4) as fh:
        for l in fh:
            m = RE_ORB.search(l)
            if m:
                up_, ot_, y_, z_ = float(m.group(1)), float(m.group(2)), float(m.group(4)), float(m.group(5))
                dy, dz = y_, z_ - 6377900.0; dist = math.hypot(dy, dz)
                cur = dict(gnb=g4, k=kv4, up=up_, ot=ot_, el=math.degrees(math.asin(dz / dist)), dist_km=dist / 1000, ul_ms=None, ul_khz=None, dl_ms=None, dl_khz=None, sent=0, rcvd=0)
                T4.append(cur); continue
            m = RE_UL.search(l)
            if m and cur is not None and cur["ul_ms"] is None: cur["ul_ms"], cur["ul_khz"] = float(m.group(1)), float(m.group(2))
    lf4u = logf(f"ue_{tg}")
    if T4 and lf4u:
        ups = [r["up"] for r in T4]
        with opn(lf4u) as fh:
            for l in fh:
                m = RE_DL.search(l)
                if m:
                    i = bisect.bisect_right(ups, float(m.group(1))) - 1
                    if i >= 0 and T4[i]["dl_ms"] is None: T4[i]["dl_ms"], T4[i]["dl_khz"] = float(m.group(2)), float(m.group(3))
        clk = None
        for l in (open(f"{D}/data_{tg}_marks.txt") if os.path.exists(f"{D}/data_{tg}_marks.txt") else []):
            x = l.split()
            if x and x[0] == "clock": clk = float(x[1]) - float(x[2])   # epoch − uptime
        pf = f"{D}/data_{tg}_ping_cont.txt"
        if clk is not None and os.path.exists(pf):
            seen = {}
            for l in open(pf, errors="replace"):
                m = re.match(r"\[(\d+\.\d+)\].*icmp_seq=(\d+)", l)
                if not m: continue
                sq = int(m.group(2)); ok_ = "time=" in l
                if sq not in seen or ok_: seen[sq] = (float(m.group(1)) - clk, ok_)
            for up_, ok_ in seen.values():
                i = bisect.bisect_right(ups, up_) - 1
                if i >= 0: T4[i]["sent"] += 1; T4[i]["rcvd"] += int(ok_)
    track += T4
wcsv("pass_track.csv", ["gnb", "koffset", "orbit_t", "uptime", "elev_deg", "dist_km", "ul_delay_ms", "ul_doppler_khz", "dl_delay_ms", "dl_doppler_khz", "ping_sent", "ping_rcvd"],
     [[r["gnb"], r["k"], r["ot"], r["up"], round(r["el"], 2), round(r["dist_km"], 1), r["ul_ms"], r["ul_khz"], r["dl_ms"], r["dl_khz"], r["sent"], r["rcvd"]] for r in track])
for g4 in sorted({r["gnb"] for r in track}):
    T4 = [r for r in track if r["gnb"] == g4]
    W(f"## 패스(pass, 위성 1회 통과) 추적 ({g4}, Koffset {T4[0]['k']}, 연결 하나 유지)\n")
    ot_ = [r["ot"] for r in T4]; ul_ = [r["ul_ms"] for r in T4 if r["ul_ms"] is not None]
    up_ok = [r["el"] for r in T4 if r["ot"] < 0 and r["rcvd"] > 0]; dn_ok = [r["el"] for r in T4 if r["ot"] > 0 and r["rcvd"] > 0]
    W(f"- ping 성공 앙각: 상승 쪽 첫 {min(up_ok):.1f}°" if up_ok else "- ping 성공 앙각: 상승 쪽 없음")
    W(f"- ping 성공 앙각: 하강 쪽 마지막 {min(dn_ok):.1f}°" if dn_ok else "- ping 성공 앙각: 하강 쪽 없음")
    track_ = track; track = T4
    W(f"- 궤도 시각 {min(ot_):.0f}~{max(ot_):.0f} s (패스 −385.7~+385.7 s, 덮은 비율 {(max(ot_) - min(ot_)) / 771.3 * 100:.0f}%), "
      f"앙각 최대 {max(r['el'] for r in track):.1f}°, 단방향 지연 {min(ul_ or [0]):.2f}~{max(ul_ or [0]):.2f} ms, "
      f"ping {sum(r['rcvd'] for r in track)}/{sum(r['sent'] for r in track)}\n")
    track = track_
wcsv("pass.csv", ["tag", "t_epoch", "attach_ok", "attach_s", "elev_deg", "dist_km", "rtt_ms", "koffset", "prach_rar", "msg3_msg4ack", "ra_attempts", "rar_window_fail", "cr_failures"], pas)
if pas:
    W("## 패스 전체 (n4, NT-11·23·24)\n")
    ok_ = [p for p in pas if p[0] != "sib19"]
    W(f"- 재접속 {len(ok_)}회, 성공 {sum(1 for p in ok_ if p[2] == '1')}, 앙각 범위 {min((p[4] for p in pas if p[4] != ''), default='?')}~{max((p[4] for p in pas if p[4] != ''), default='?')}°, "
      f"RTT {min((p[6] for p in pas if p[6] != ''), default='?')}~{max((p[6] for p in pas if p[6] != ''), default='?')} ms, Koffset {sorted({str(p[7]) for p in pas if p[7] != ''})}\n")

# ---------------- feeder link (n5) ----------------
fo = rows("feeder_outage.csv")
fd = [c for c in cyc if c["phase"] == "n5a"]
if fd or fo:
    W("## feeder link (n5, NT-30·31)\n")
    W("| 추가 RTT ms | 접속 | 접속 s wall | 등록 ms | PDU ms | 비고 |\n|---|---|---|---|---|---|")
    ngd = {r[0]: r for r in ng}
    for c in fd:
        n_ = ngd.get(c["tag"], [None] * 7)
        dd = re.sub(r".*rtt_add=(\d+).*", r"\1", c["note"])
        W(f"| {dd} | {c['attach_ok']} | {c['attach_s']} | {n_[2]} | {n_[3]} | {c['note']} |")
    for o in fo: W(f"- 단절 {o['outage_s']} s: gNB 생존 {o['gnb_alive']}, NG Setup 재수립 {o['ngsetup_again']}, SCTP 표지 {o['sctp_events']}, "
                   f"UE context 삭제 {o['ue_ctx_removed']}, 복구 후 ping 손실 {o['ping_after_loss']}%, 재접속 {o['reattach_ok']}")
    W("")
# ---------------- n6 ----------------
n6 = [c for c in cyc if c["phase"] == "n6"]
if n6:
    W("## SIB19 차단 (n6, NT-06)\n")
    for c in n6: W(f"- {c['tag']} ({c['note']}): 접속 {c['attach_ok']}, T430 표지 {c['t430']}, SIB19 수신 {c['sib19_rx']}, gNB UL 실패 {c['ul_failure']}, RA 시도 {c['ra_attempts']}, 해제 {c['release_ok']}")
    rec = rows("n6_recovery.csv")
    if rec:
        W("\n| 회차 | 회복 방식 | T430 만료 | UL 동기 획득 표지 | 만료→SIB19 s | 만료→SR 한도 s | 만료→RA 개시 s | 만료→RA 성공 s | 만료→gNB UL Failure s | 만료→gNB C-RNTI RA s | 만료→UL failure 해제 s | ping 무응답 s |\n|---|---|---|---|---|---|---|---|---|---|---|---|")
        d_ = lambda r, k: f"{float(r[k]) - float(r['t430']):.2f}" if r.get(k) and r.get("t430") else "-"
        for r in rec:
            W(f"| {r['tag']} | {r['mode']} | {r['t430'] or '없음'} | {r['ulsync_msg'] or '-'} | {d_(r,'sib19_after')} | {d_(r,'sr_fail')} | {d_(r,'ra_init')} | {d_(r,'ra_ok')} | {d_(r,'gnb_ul_failure')} | {d_(r,'gnb_crnti_ra')} | {d_(r,'gnb_release')} | {r['ping_gap_s']} |")
    W("")
json.dump(dict(ra=ra_sum), open(f"{OBS}/ra.json", "w"), indent=1, default=str)
open(f"{D}/nt_observations.md", "w").write("\n".join(md) + "\n")
PY_OBS
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  log "관측 정리: $dir/nt_observations.md"
}

# =============================== scan ========================================
# OAI 소스 정적 점검: 코드 리뷰가 필요한 NT 항목의 근거(file:line). 판정 없이 위치만 모은다
cmd_scan() {  # scan [출력 디렉터리 (기본: 현재 위치, run 중에는 결과 디렉터리)]
  local out=${1:-$PWD}
  [[ -d $OAI_DIR/openair2 ]] || { log "[경고] OAI 소스 없음: $OAI_DIR → scan 생략"; return 0; }
  mkdir -p "$out"
  python3 - "$OAI_DIR" "$out" <<'PY_SCAN'
import os, re, subprocess, sys, json
OAI, OUT = sys.argv[1:3]
EXCL = ["--exclude-dir=LTE", "--exclude-dir=tests", "--exclude-dir=MAC", "--exclude-dir=openair3", "--exclude-dir=build",
        "--exclude-dir=ran_build", "--exclude-dir=NR_UE_TRANSPORT_LTE", "--exclude-dir=asn1c", "--exclude-dir=ASN1"]
R = [  # (TC, 항목, 정규식, 범위, 판단 힌트)
 ("NT-03", "orbital conf 키 (gNB 설정)", r"semiMajorAxis|eccentricity|EPHEMERIS_(SEMI|ECC|ORBIT|INCL)|[Oo]rbital", ["openair2/GNB_APP"],
  "0건이면 gNB conf로 orbital 형식을 설정할 수 없음 (position·velocity 키만)"),
 ("NT-03", "orbital SIB19 생성 (gNB)", r"PR_orbital_r17|choice\.orbital_r17|not yet the OrbitalParams", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR"],
  "orbital을 해제하고 positionVelocity로 고정하는 코드면 송출 불가"),
 ("NT-03", "orbital 처리 (UE)", r"PR_orbital_r17|orbital_r17", ["openair2/LAYER2/NR_MAC_UE", "openair2/RRC/NR_UE"],
  "0건이면 UE는 orbital을 받아도 위성 위치를 구하지 못함"),
 ("NT-04", "SI 변경 통지 송출 (gNB)", r"short_messages_indicator\s*=|short_messages\s*=|systemInfoModification", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR"],
  "Short Message를 실제로 채워 보내는 코드가 없으면 변경 통지 불가"),
 ("NT-04", "valueTag 설정 (gNB)", r"valueTag(_r17)?\s*=", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR", "openair2/GNB_APP"],
  "상수로만 넣으면 SI가 바뀌어도 valueTag가 오르지 않음"),
 ("NT-04", "Short Message 처리 (UE)", r"short_messages|systemInfoModification", ["openair2/LAYER2/NR_MAC_UE", "openair2/RRC/NR_UE"], ""),
 ("NT-04", "eDRX (NR)", r"[Ee][Dd][Rr][Xx]", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR", "openair2/GNB_APP", "openair2/LAYER2/NR_MAC_UE", "openair2/RRC/NR_UE"],
  "LTE·eMTC 디렉터리는 검색하지 않음"),
 ("NT-00", "SIB19 갱신 메시지 송신 (rfsim 외)", r"itti_alloc_new_message[^;]*GNB_SAT_POSITION_UPDATE", ["openair2", "openair3", "common", "executables"],
  "0건이면 rfsim 없이 SIB19 위성 정보를 갱신할 경로가 없음 (gnb_app.c는 받기만 함)"),
 ("NT-00", "gNB 시각 입력 (L2/L3)", r"\b(pps|PPS)\b|gps_time|gnss_time|GNSS_time|sat_time|satellite_time",
  ["openair2/GNB_APP", "openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR", "openair2/COMMON"],
  "0건이면 gNB L2/L3가 위성체의 시각 기준(GNSS 시각·PPS)을 받아 SFN과 대응시키는 통로 없음 (GNB_SAT_POSITION_UPDATE에는 SFN·서브프레임만 있음)"),
 ("NT-00", "다른 입력 통로 (telnet·E2·F1)", r"[Ss][Ii][Bb]19|\bntn|NTN|[Ee]phemeris|sat_pos|GNB_SAT",
  ["common/utils/telnetsrv", "openair2/E2AP", "openair2/F1AP"],
  "런타임에 값을 넣을 수 있는 다른 통로(telnet 명령, E2 서비스 모델, F1 메시지)에 SIB19·위성 정보가 있는지"),
 ("NT-02", "epoch 라벨 vs 위치 계산 시각 (rfsim 위성 모델)", r"\.sfn\s*=\s*\(?\s*abs_subframe\s*/\s*10\s*\+\s*1", ["radio/rfsimulator"],
  "걸리면 epoch를 다음 프레임(F+1)으로 붙이면서 위치는 이번 블록(프레임 F 시작) 시각으로 계산 → 위치가 epoch보다 10 ms 이름 (시험 도구 문제, 실제 입력 경로는 NT-00)"),
 ("NT-07", "Koffset 사용처 (gNB MAC)", r"[Kk]offset|K_offset|koffset", ["openair2/LAYER2/NR_MAC_gNB"], "PUSCH·PUCCH 시점 계산에 더해지는지"),
 ("NT-08", "gNB의 kmac 설정·SIB19 기록", r"kmac", ["openair2/RRC/NR", "openair2/GNB_APP"], "0건이면 gNB는 kmac을 보낼 경로가 없음 (재생형 요구와 일치)"),
 ("NT-09", "ta-Common·drift 생성", r"ta_Common_r17|ta_CommonDrift_r17|ta_CommonDriftVariant", ["openair2/LAYER2/NR_MAC_gNB", "radio/rfsimulator", "openair2/GNB_APP"], "재생형은 0이 기대값"),
 ("NT-10", "TA 명령 (MAC CE) 발행", r"ta_update|TA_COMMAND|ta_command|[Tt]iming[ _][Aa]dvance", ["openair2/LAYER2/NR_MAC_gNB"], "NTN 분기 없이 지상망 루프만 있으면 self-compensation과 충돌 가능성 검토"),
 ("NT-10", "TA 명령의 NTN 분기", r"ntn.*\bta|\bta.*ntn", ["openair2/LAYER2/NR_MAC_gNB"], "0건이면 NTN 분기 없음"),
 ("NT-11", "Koffset 동적 갱신", r"cellSpecificKoffset_r17\s*=|update_sib19|nr_update_sib19", ["openair2", "radio"], "Koffset 쓰기가 설정 읽기뿐이면 동적 갱신 없음"),
 ("NT-12", "고정 지연 상수", r"#define\s+\w*(DELAY|RTT|AHEAD|RX_TO_TX|TX_TO_RX|RXTX)\w*\s+\(?[0-9]", ["openair1", "openair2", "executables", "radio"], "항목별로 NTN 유효성 판정 필요 (목록화)"),
 ("NT-13", "k1·k2 범위 제한", r"dl_DataToUL_ACK|minRXTXTIME|NR_MAX_K1|max_k1|MAX_K2|k2\s*[<>]=?\s*[0-9]+", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR"], "NTN 확장 범위(k + Koffset)에서 배열 크기·검사 확인"),
 ("NT-14", "SFN 롤오버 처리", r"MAX_FRAME_NUMBER|%\s*1024\b", ["openair2/LAYER2/NR_MAC_gNB"], "대용량 offset 더한 뒤 모듈로 처리 여부"),
 ("NT-15", "DL HARQ 프로세스 수 (32)", r"nrofHARQ_ProcessesForPDSCH_v1700|NR_MAX_HARQ_PROCESSES|num_dlharq", ["openair2", "common"], "v1700 n32 구성 코드가 있으면 지원"),
 ("NT-16", "UL HARQ 프로세스 수 (32)", r"nrofHARQ_ProcessesForPUSCH_r17|num_ulharq|harq_ProcessNumberSizeDCI", ["openair2", "common"], "r17 n32 구성 코드가 있으면 지원"),
 ("NT-17", "HARQ feedback disabled (gNB 구성·스케줄)", r"downlinkHARQ_FeedbackDisabled_r17|harq_feedback_disabled|HARQ_FeedbackDisabled|disable_harq|uplinkHARQ_mode", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR", "openair2/GNB_APP"], "gNB 쪽 0건이면 미지원 (UE 코드는 판정에서 제외) → NT-18·34·37 Blocked"),
 ("NT-20", "RLC 타이머 설정값", r"t_PollRetransmit|t_poll_retransmit|t_Reassembly|t_StatusProhibit", ["openair2/RRC/NR", "openair2/GNB_APP", "openair2/LAYER2/nr_rlc"], "conf에서 바꿀 수 있는지 (NTN 권장값 적용 경로)"),
 ("NT-21", "PDCP t-Reordering", r"t_Reordering|t_reordering", ["openair2/RRC/NR", "openair2/LAYER2/nr_pdcp", "openair2/GNB_APP"], ""),
 ("NT-22", "discardTimer 만료 처리 (PDCP 송신)", r"(->|\.)discard_timer\b|t_discard", ["openair2/LAYER2/nr_pdcp"],
  "설정·전달·저장(대입)은 빼고 값을 읽어 쓰는 코드만 셈. 0건이면 만료 처리 없음 → OAI UE는 어떤 값에서도 폐기하지 않음 (폐기율 실측 불가)"),
 ("NT-22", "PDCP discardTimer", r"discardTimer|discard_timer", ["openair2/RRC/NR", "openair2/LAYER2/nr_pdcp", "openair2/GNB_APP"], ""),
 ("NT-23", "ra-ResponseWindow (NTN 확장 v1700)", r"ra_ResponseWindow_v1700|ra_ResponseWindow_v1610|ra_ResponseWindow\b", ["openair2"], "v1700 확장이 없으면 sl80(80 slot) 상한"),
 ("NT-24", "ra-ContentionResolutionTimer (v1700)", r"ra_ContentionResolutionTimer_v1700|ra_ContentionResolutionTimer\b", ["openair2"], ""),
 ("NT-25", "RAR grant Msg3 시점의 Koffset", r"[Mm]sg3.*[Kk]offset|[Kk]offset.*[Mm]sg3", ["openair2/LAYER2/NR_MAC_gNB", "openair2/LAYER2/NR_MAC_UE"], ""),
 ("NT-27", "RRC 타이머 설정 (T300 등)", r"t300|t301|t310|t311|t319", ["openair2/RRC/NR", "openair2/GNB_APP"], "conf로 바꿀 수 있는지"),
 ("NT-32", "PDSCH·PUSCH 슬롯 집성·반복", r"pdsch_AggregationFactor|pusch_AggregationFactor|repK\b|numberOfRepetitions|pusch_RepTypeIndicator", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR", "openair2/GNB_APP"], "0건이면 미지원 → NT-33·34·36 Blocked"),
 ("NT-34", "RV 순환", r"nr_rv_round_map|rv_index|rvidx", ["openair2/LAYER2/NR_MAC_gNB", "common"], "반복 전송이 없으면 HARQ 재전송 RV만 해당"),
 ("NT-35", "Msg3 repetition", r"numberOfMsg3_Repetitions|msg3_Repetitions|Msg3_Repetition", ["openair2"], ""),
 ("NT-36", "DMRS bundling", r"DMRS_Bundling|dmrs_bundling", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR"], "미지원이면 사실과 제약 문서화로 종결"),
 ("NT-37", "링크 adaptation (BLER 기반 MCS)", r"get_mcs_from_bler|bler_stats|bler_options", ["openair2/LAYER2/NR_MAC_gNB"], "피드백 없는 조건에서 MCS 고착·발산 여부 검토 대상"),
]
CODE_ONLY = {"discardTimer 만료 처리 (PDCP 송신)"}   # 주석 줄은 세지 않는 항목 이름 (필요한 항목만)
USE_ONLY = {"discardTimer 만료 처리 (PDCP 송신)": r"(->|\.)discard_timer\s*=(?!=)"}   # 이 식에 맞는 줄(대입)은 세지 않음 — grep -E에는 앞보기 조건이 없어 여기서 거름
def is_comment(l):   # grep 줄 "파일:줄번호:내용"의 내용이 주석으로 시작하는지 (/*, *, //)
    return ((l.split(":", 2) + ["", ""])[2]).lstrip().startswith(("/*", "*", "//"))
rows = []
for tc, item, pat, dirs, hint in R:
    inc = ["--include=*.c", "--include=*.h"] + (["--include=*.cpp"] if any(d.startswith("radio/USRP") for d in dirs) else [])
    paths = [os.path.join(OAI, d) for d in dirs if os.path.exists(os.path.join(OAI, d))]
    # -H: 파일 하나만 검색해도 파일명을 붙임. 범위가 하나도 없으면 grep -r이 현재 디렉터리를 뒤지므로 검색하지 않음
    cmd = ["grep", "-rnHE", *inc, *EXCL, pat] + paths
    try: out = subprocess.run(cmd, capture_output=True, text=True, timeout=300).stdout if paths else ""
    except Exception: out = ""
    hits = [l for l in out.splitlines() if "/MESSAGES/" not in l and "_asn" not in l.lower() and "/tests/" not in l
            and not (item in CODE_ONLY and is_comment(l))
            and not (item in USE_ONLY and re.search(USE_ONLY[item], (l.split(":", 2) + ["", ""])[2]))]
    ex = []
    for l in (hits if tc == "NT-12" else hits[:8]):   # NT-12는 항목별 분류가 산출물이라 전부 남김
        f, ln, txt = (l.split(":", 2) + ["", ""])[:3]
        ex.append(f"{os.path.relpath(f, OAI)}:{ln}  {' '.join(txt.split())[:120]}")
    files = sorted({os.path.relpath(l.split(':', 1)[0], OAI) for l in hits})
    rows.append(dict(tc=tc, item=item, pattern=pat, hits=len(hits), files=len(files), samples=ex, hint=hint))
head = subprocess.run(["git", "-C", OAI, "log", "-1", "--oneline"], capture_output=True, text=True).stdout.strip()
json.dump(dict(oai=head, rows=rows), open(f"{OUT}/nt_code_scan.json", "w"), ensure_ascii=False, indent=1)
with open(f"{OUT}/nt_code_scan.md", "w") as f:
    f.write(f"# NT 코드 점검 (정적 검색) — OAI {head}\n\n판정 없이 검색 결과만. 0건은 해당 기능 코드가 없을 가능성이 높음(이름이 다를 수 있으므로 확인 필요)\n\n")
    for r in rows:
        f.write(f"## {r['tc']} {r['item']} — {r['hits']}건 ({r['files']}개 파일)\n\n- 검색식 `{r['pattern']}`\n- 판단 힌트: {r['hint'] or '-'}\n")
        f.write("".join(f"- `{x}`\n" for x in r["samples"]) + "\n")
print(f"{OUT}/nt_code_scan.md")
for r in rows: print(f"{r['tc']:6} {r['hits']:5}건  {r['item']}")
PY_SCAN
}

# ============================== summary ======================================
# NT 항목별 자동 판정 → nt_summary.txt (표), nt_dash.json (대시보드 'test_dashboard.html'이 읽는 데이터)
cmd_summary() {
  need_run_dir summary "${1:-}"
  local dir=${1%/}
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" summ "$SCRIPT_DIR/$(basename "$0")" >"$dir/summary.env" 2>/dev/null || true   # 판정표를 만든 스크립트의 판
  [[ -f $dir/nt_code_scan.json ]] || cmd_scan "$dir" >/dev/null
  local mu; mu=$(grep -o -- '--numerology [0-9]' <<<"$UE_OPTS" | awk '{print $2}')
  echo "NT 결과표 만드는 중: 회차 로그·디코딩 결과 분석 (로그가 크면 수십 초)" >&2
  HOOK_ROOT="${SCRIPT_DIR%/*}" python3 - "$dir" "${mu:-0}" <<'PY_SUM'
import collections, csv, glob, gzip, json, math, os, re, sys, unicodedata, statistics as st
D, MU = sys.argv[1], int(sys.argv[2]); SPF = 10 * (1 << MU)
_RD = {}
def rd(p, gz=False):
    """파일 전체 (한 번 읽은 것은 기억: 같은 gNB·UE 로그를 여러 TC가 읽으므로. 압축 해제도 한 번만)"""
    p = os.path.join(D, p)
    if (p, gz) in _RD: return _RD[(p, gz)]
    if not os.path.exists(p): return None
    t = (gzip.open(p, "rt", errors="replace") if gz else open(p, errors="replace")).read()
    if len(t) < (256 << 20): _RD[(p, gz)] = t
    return t
def count_in(path, needle):
    """파일(.gz 포함)에서 문자열 개수만 셀 때: 문자열로 풀지 않고 바이트 조각으로 (큰 debug 로그도 빠르게)"""
    nb = needle.encode(); n = 0; tail = b""
    with (gzip.open(path, "rb") if path.endswith(".gz") else open(path, "rb")) as f:
        while True:
            b = f.read(16 << 20)
            if not b: break
            b = tail + b; n += b.count(nb); tail = b[-(len(nb) - 1):] if len(nb) > 1 else b""
            n -= tail.count(nb)
    return n + tail.count(nb)
def rows(p):
    t = rd(p); return list(csv.DictReader(t.splitlines())) if t else []
def js(p, dflt=None):
    t = rd(p)
    try: return json.loads(t) if t else dflt
    except Exception: return dflt
def sctp_model(pm):
    """리눅스 커널 SCTP가 하트비트 무응답으로 연결을 끊기까지 (가운데, 하한, 상한) s. 옛 결과(pmr·pf 없음)는 커널 기본값으로."""
    try:
        hb, rto, rmax, amr = (int(pm.get(k, d)) for k, d in (("hb", 30000), ("rto_min", 1000), ("rto_max", 60000), ("amr", 10)))
        pmr, pfe, pfr = (int(pm.get(k, d)) for k, d in (("pmr", 5), ("pf", 1), ("pfr", 0)))
    except ValueError:
        return None, None, None
    c, lo, hi = (hb + rto) / 2 + hb + rto, hb + rto / 2, 2 * (hb + rto) + rto
    for e in range(1, amr + 1):
        rto = min(rto * 2, rmax); h = 0 if (e <= pmr and pfe and e > pfr) else hb
        c += h + rto; lo += h + rto / 2; hi += h + rto * 1.5
    return c / 1000, lo / 1000, hi / 1000


def num(x):
    try: return float(x)
    except (TypeError, ValueError): return None
env = {}
for l in (rd("run.env") or "").splitlines():
    if "=" in l:
        k, v = l.split("=", 1); v = v[2:-1] if v.startswith("$'") else v
        env[k] = v.replace("\\ ", " ").strip("'\"")
phases = set((os.environ.get("SUMMARY_PHASES") or env.get("phases") or "").split())   # 진행 중 중간 판정이면 끝난 회차만
cyc = rows("cycles.csv"); gruns = rows("gnb_runs.csv")
sib = js("obs/sib.json", {}) or {}; s19 = sib.get("sib19", {}); si_sched = sib.get("si_sched", {}) or {}; vt = sib.get("sib1_valuetag", {}) or {}
derr = sib.get("decode_err", {}) or {}; prnti = sib.get("prnti", {}) or {}; eseg = sib.get("epoch_seg", {}) or {}
cfg = js("obs/rrc_cfg.json", {}) or {}; kchk = js("obs/koffset.json", {}) or {}; rasum = (js("obs/ra.json", {}) or {}).get("ra", {})
scan = {}
for r in (js("nt_code_scan.json", {}) or {}).get("rows", []): scan.setdefault(r["tc"], []).append(r)
harq = rows("obs/harq.csv"); ngap = rows("obs/ngap.csv"); ngsetup = rows("obs/ngsetup.csv"); pas = rows("obs/pass.csv")
spd = rows("obs/speed.csv"); fo = rows("feeder_outage.csv"); ra_rows = rows("obs/ra.csv")
UESI = json.loads(rd("obs/ue_si.json") or "{}")
RAG = json.loads(rd("obs/ra_ghost.json") or "{}")
def si_first(o_):   # 기동 순서의 첫 SI: gNB pcap에서 확인한 SIB 이름(프레임.슬롯), pcap에서 못 찾으면 "SI(…, 종류 미확인)"
    return f"{o_['first_osi_sib']}({o_.get('first_osi')})" if o_.get("first_osi_sib") else f"SI({o_.get('first_osi')}, 종류 미확인)"
def si_src(SIORD):  # 기동 순서를 무엇으로 봤는지
    n_ = collections.Counter(o_.get("src", "log") for o_ in SIORD.values())
    return " + ".join(f"{'MAC debug 로그' if k == 'log' else 'gNB pcap'} {v}개" for k, v in sorted(n_.items()))   # 회차별: ghost(번호를 잘못 검출한 RA), msg4_nack, msg4_ack, cr_expired
def rag_line():
    if not RAG: return []
    m4f = [t for t, d in RAG.items() if d.get("cr_expired") or (d.get("msg4_nack") and not d.get("msg4_ack"))]
    gh = [t for t, d in RAG.items() if d.get("ghost")]
    both = [t for t in m4f if t in gh]
    out = [f"– 번호를 잘못 검출한 RA (RAPID 불일치, NT-23): {len(gh)}/{len(RAG)}회차 {gh or ''}".rstrip()]
    if m4f:
        out.append(f"✗ Msg4 단계 실패 {len(m4f)}회차 {m4f}: Msg4 HARQ-ACK NACK " + ", ".join(f"{t} {RAG[t]['msg4_nack']}회" + (" (gNB RA 감시 시간 만료)" if RAG[t].get("cr_expired") else "") for t in m4f)
                   + f" → 그중 번호 오검출 RA 동반 {len(both)}/{len(m4f)} (그 RA의 Msg3 자리 예약·재전송이 UL 자원을 점유, UE PUCCH 송신은 UE MAC debug로 확인)")
    return out
AG = {r["tag"]: r for r in rows("obs/attach_geo.csv")}
ALT = num(env.get("NTN_ALT_KM")) or 600.0; EMIN = num(env.get("NTN_MIN_ELEV")) or 10.0; KMG = int(num(env.get("NTN_KOFFSET_MARGIN")) or 1)
def rtt_e(E, h=ALT, Re=6371.0):
    Rs = Re + h; E = math.radians(E); th = math.asin(Re * math.cos(E) / Rs); g_ = math.pi / 2 - E - th
    return 2 * math.sqrt(Rs ** 2 + Re ** 2 - 2 * Rs * Re * math.cos(g_)) / 299792.458 * 1000
def e_of_k(K, h=ALT, Re=6377.9):   # rfsim 패스에서 Koffset K(ms)가 수용하는 최저 앙각
    if rtt_e(0, h, Re) <= K: return 0.0
    lo, hi = 0.0, 90.0
    for _ in range(50):
        m = (lo + hi) / 2; lo, hi = (m, hi) if rtt_e(m, h, Re) > K else (lo, m)
    return hi
K_ADOPT = math.ceil(rtt_e(EMIN)) + KMG                       # 설계값 (EN-03)
K_RFSIM = math.ceil(rtt_e(0, ALT, 6377.9)) + KMG              # rfsim 시험값: 연결마다 앙각 0°에서 시작
def fail_class(tags, K):   # 접속 실패를 앙각으로 분류: 수용 범위 밖 / 범위 안(결함 후보) / 앙각 모름
    e_k = e_of_k(K) if K else None; out_, in_, unk = [], [], []
    for t in tags:
        a_ = AG.get(t) or {}; el = num(a_.get("elev_ra_last")); el = el if el is not None else num(a_.get("elev_first"))   # 마지막 RA 시도 앙각
        (unk if el is None or e_k is None else (out_ if el < e_k else in_)).append(f"{t}({el if el is not None else '?'}°)")
    return out_, in_, unk, e_k
ITEM = {0: "위성 정보 공급 인터페이스", 1: "SIB19 생성 및 스케줄링", 2: "ntn-Config-r17 내용 정확성", 3: "ephemeris 표현 형식 지원", 4: "SIB19 주기 갱신 및 SI change notification",
        5: "epochTime 라벨 정합성", 6: "T430(ntn-UlSyncValidityDuration) 만료 시 동작", 7: "cellSpecificKoffset 적용", 8: "kmac 미송출 확인 (재생형)",
        9: "ta-Common / drift / driftVariation 처리", 10: "폐루프 TA 명령과 UE 사전 보정의 정합", 11: "동적 Koffset 갱신", 12: "고정 RTT 가정 코드 탐색·제거",
        13: "k1·k2 + Koffset의 UE 처리 시간(N1·N2) 여유", 14: "SFN / slot wrap-around 처리", 15: "32 DL HARQ process", 16: "32 UL HARQ process",
        17: "HARQ feedback disabled 동작", 18: "HARQ feedback disable → RLC AM 재전송 위임", 19: "RLC AM 윈도우 정지 정량 분석", 20: "RLC 타이머 NTN 적합성",
        21: "PDCP t-Reordering / COUNT 안정성", 22: "PDCP discardTimer 적합성", 23: "ra-ResponseWindow NTN 확장", 24: "contention resolution timer 확장",
        25: "RAR grant의 Koffset 반영", 26: "long-delay RRC Setup 절차", 27: "RRC 타이머 NTN 적합성", 28: "NG Setup 및 Registration 경로",
        29: "PDU Session 수립 및 N3 tunnel", 30: "feeder-link 지연 하 NG 절차", 31: "feeder-link 단절 및 복구", 32: "슬롯 집성(aggregation) 설정 및 슬롯 선점",
        33: "반복 구간과 피드백 타이밍의 정합 (Koffset 조합)", 34: "RV 순환 및 HARQ feedback disabled 조합", 35: "Msg3 repetition 요청 식별 및 RAR 반영",
        36: "DMRS bundling 윈도우의 스케줄러 제약", 37: "링크 적응 부재 하 고정 MCS·반복 정책 결정"}
# 주제 묶음 (대시보드 판정 목록의 제목): (이름, 첫 TC, 끝 TC)
TOPICS = [("SIB19·위성 정보", 0, 6), ("타이밍·스케줄링", 7, 14), ("재전송·순차 전달", 15, 22), ("접속 절차", 23, 29),
          ("피더 링크", 30, 31), ("반복 전송·MCS 정책", 32, 37)]
PH = {0: "n1", 1: "n1", 2: "n1", 3: "n1", 4: "n1", 5: "n1", 6: "n6", 7: "n7", 8: "n1", 9: "n1", 10: "n2", 11: "n4", 12: "scan", 13: "n2", 14: "n3",
      15: "n3", 16: "n3", 17: "n3", 18: "n3", 19: "n3", 20: "n3", 21: "n3", 22: "n3", 23: "n2", 24: "n2", 25: "n2", 26: "n2", 27: "n2",
      28: "n2", 29: "n2", 30: "n5", 31: "n5", 32: "scan", 33: "scan", 34: "scan", 35: "scan", 36: "scan", 37: "n3"}
V = {}
# 한 줄 요약: 근거 행의 항목(괄호 앞) → (✓ 문구, ✗ 문구, △ 문구, – 문구). △·– 문구가 없으면 앞 것을 씀
BRIEF = {
    "SIB19 디코딩 오류": ("SIB19 디코딩 오류 없음", "SIB19 디코딩 오류 있음", "SIB19 디코딩 확인 불가"),
    "SIB19 송출 간격": ("SIB19 송출 주기 정상", "SIB19 송출 주기 어긋남", "SIB19 송출 주기 확인 불가"),
    "SIB19 송출 위치": ("SIB19 SI window 안 송출", "SIB19 SI window 밖 송출", "SIB19 송출 위치 확인 불가"),
    "필수 필드": ("필수 필드 있음", "필수 필드 없음"),
    "epochTime": ("epochTime 있음", "epochTime 없음", "epochTime 일부 없음 (선택 필드)"),
    "ephemeris": ("ephemeris 있음", "ephemeris 없음"),
    "위성 반지름": ("위성 반지름 정상", "위성 반지름 어긋남", "위성 위치 디코딩 없음"),
    "위성 속도": ("위성 속도 정상", "위성 속도 어긋남", "위성 속도 디코딩 없음"),
    "ta-Common": ("ta-Common 0", "ta-Common 0 아님"),
    "궤도 정합": ("궤도 정합", "궤도 정합 어긋남", "궤도 정합 계산 불가"),
    "epoch–위치 시각 정합": ("epoch–위치 시각 정합", "epoch–위치 시각 어긋남", "epoch–위치 시각 정합 확인 불가"),
    "Koffset": ("Koffset = 시험값", "Koffset ≠ 시험값", "Koffset 디코딩 없음"),
    "positionVelocity 형식": ("positionVelocity 형식 지원", "positionVelocity 송출 없음"),
    "orbital 형식": ("orbital 형식 지원", "orbital 형식 지원 안 함"),
    "epoch 기준 프레임": ("epoch = 송출 프레임", "epoch 기준 프레임 불일치"),
    "SFN 롤오버": ("SFN 롤오버 불연속 없음", "SFN 롤오버 불연속"),
    "SIB1 valueTag 변화": ("SIB1 valueTag 불변", "SIB1 valueTag 바뀜", "SIB1 valueTag 확인 불가", "SIB1 valueTag 확인 불가"),
    "SIB19 내용 변화": ("SIB19 내용 변화 있음", "SIB19 내용 변화 없음"),
    "SIB19 변경 통지": ("SIB19 변경 통지 없음 (규격대로)", "SIB19 변경 통지 있음", "P-RNTI 관측 없음"),
    "통상 SI 변경 통지": ("통상 SI 변경 통지 지원", "통상 SI 변경 통지 미지원", "통상 SI 변경 통지 확인 필요"),
    "eDRX": ("eDRX 지원", "eDRX 미지원", "eDRX 확인 필요"),
    "양자화 상한": ("양자화 오차 Te_NTN 이내", "양자화 오차 Te_NTN 초과", "양자화 비교 기준 없음"),
}
def brief_of(mark, item):
    t = BRIEF.get(re.sub(r"\s*\(.*\)$", "", item))
    if not t: return item
    i = {"✓": 0, "✗": 1, "△": 2, "–": 3}.get(mark, 3)
    return t[min(i, len(t) - 1)] if i < 2 else (t[i] if len(t) > i else t[-1])
def crow(mark, item, meas="", cfg="", exp="", sub=None, ph="", brief=None):
    """근거 표 한 행: 표지 | 항목 | 실측 | 설정 | 설정에 따른 기대 동작 (설정 없으면 cfg = "").
    칸 안 줄바꿈은 "\n". sub = [(실측, 설정, 기대), ...]이면 실측·설정·기대를 점선으로 나눈 여러 칸으로 그림.
    ph = 이 근거가 나온 회차 (예: "n7"). 대시보드 한 줄 요약에서 이 행이 대표로 나오면 회차 칸에 씀"""
    r = dict(mark=mark, item=item, meas=meas, cfg=cfg, exp=exp, ph=ph, brief=brief or brief_of(mark, item))
    if sub:
        r["sub"] = [dict(meas=a, cfg=b, exp=c) for a, b, c in sub]
        r.update(r["sub"][0])
    return r
def crow_txt(r):   # 결과표(nt_summary.txt)·옛 대시보드용 한 줄
    one = lambda x: (x["meas"].replace("\n", " / ") + (f" · 설정: {x['cfg']}" if x["cfg"] else "")
                     + (f" · 기대: {x['exp']}" if x["exp"] else "")).replace("\n", " / ")
    return f"{r['mark']} {r['item']}: " + " ‖ ".join(one(x) for x in (r.get("sub") or [r]))
def fail_upper(k, n, conf=0.95):
    """n번 중 k번 실패했을 때 실제 실패율의 한쪽 신뢰 상한 (이항분포 정확 구간, Clopper-Pearson).
    k = 0이면 1 − (1 − conf)^(1/n) (근사하면 3/n, '3의 규칙'). k > 0이면 P(X ≤ k | n, p) = 1 − conf가 되는 p를 이분법으로 구함"""
    if n <= 0: return None
    if k <= 0: return 1 - (1 - conf) ** (1 / n)
    if k >= n: return 1.0
    cdf = lambda p: sum(math.comb(n, i) * p ** i * (1 - p) ** (n - i) for i in range(k + 1))
    lo, hi = k / n, 1.0
    for _ in range(60):
        mid = (lo + hi) / 2
        if cdf(mid) > 1 - conf: lo = mid
        else: hi = mid
    return (lo + hi) / 2
def put(n, res, act, checks, ev, todo=""):
    tbl = [c for c in checks if isinstance(c, dict)]
    V[n] = dict(tc=f"NT-{n:02d}", item=ITEM[n], phase=PH[n], result=res, action=act,
                checks=[crow_txt(c) if isinstance(c, dict) else c for c in checks], evidence=ev, todo=todo)
    if tbl:   # 대시보드는 table을 표로, notes를 그 아래 목록으로 그림
        V[n].update(table=tbl, notes=[c for c in checks if not isinstance(c, dict)])
def notrun(n, why):
    put(n, "미시험", "", ["– " + why], "", "")
def sc(tc):   # 정적 검색 건수, 예시 한 줄
    r = scan.get(tc, [])
    return sum(x["hits"] for x in r), (r[0]["samples"][0] if r and r[0]["samples"] else "")
RUN = os.path.basename(os.path.normpath(D))
mk = lambda ok: "✓" if ok else "✗"

# ---------- n1: SIB19 ----------
TC = 1 / (480e3 * 4096)   # 38.211 기본 시간 단위 Tc (s)
TE_NTN_K = {(0, 0): 29, (0, 1): 24, (1, 0): 24, (1, 1): 22}   # 38.133 표 7.1C.2-1 FR1-NTN: (SSB μ, UL μ) → Te_NTN = k·64·Tc (60 kHz UL은 N/A)
def te_ntn(mu_ssb=None):
    """UE 초기 송신 타이밍 오차 한계 Te_NTN: (k, ns). SSB SCS는 따로 모르면 UL과 같다고 봄 (이번 n256 구성은 둘 다 15 kHz)"""
    k = TE_NTN_K.get((MU if mu_ssb is None else mu_ssb, MU))
    return (k, k * 64 * TC * 1e9) if k else (None, None)
def nt03_rows(x, eph):
    """NT-03 근거 표. orbital은 송출 실측 + 정적 검색 3건(gNB conf 키, gNB SIB19 생성, UE 처리)을 칸으로 나눔.
    38.331 EphemerisInfo-r17은 CHOICE (positionVelocity 또는 orbital, 'may be expressed either ... or ...')라
    gNB는 둘 중 하나만 송출하면 됨 → 판정은 '둘 중 하나라도 송출·디코딩되면 ✓'. 각 형식 행은 지원 여부를 보여 주는 참고(지원 ✓, 미지원 –)"""
    S3 = {r_["item"]: r_ for r_ in scan.get("NT-03", [])}
    def _s(key):
        r_ = next((v for k, v in S3.items() if key in k), None)
        return (r_["hits"], r_["samples"]) if r_ else (None, [])
    n_ = x.get("n", 0); pv = any("positionVelocity" in e for e in eph); orb = any("orbital" in e for e in eph)
    rows_ = [crow(mk(pv or orb), "ephemeris 형식 (둘 중 하나)",
                  f"n1 SIB19 {n_}개: {', '.join(sorted(eph)) or '디코딩 없음'}",
                  "gnb_ntn.conf", "positionVelocity-r17 또는 orbital-r17 중 하나로 송출하고 UE가 디코딩 (38.331 EphemerisInfo-r17 CHOICE)",
                  ph="n1", brief="ephemeris 형식 (positionVelocity·orbital 중 하나)"),
             crow("✓" if pv else "–", "positionVelocity 형식",
                  f"n1 SIB19 {n_}개 {'모두 ' if pv and not orb else ''}{', '.join(sorted(eph)) or '디코딩 없음'}, 디코딩 오류 {sum(derr.values())}건",
                  "positionX~Z-r17, velocityVX~VZ-r17 (gnb_ntn.conf)", "positionVelocity-r17로 송출, UE 디코딩 (참고: 이 형식만 써도 됨)", ph="n1",
                  brief="positionVelocity 형식 지원" if pv else "positionVelocity 형식 미사용 (참고)")]
    hc, sc_ = _s("conf 키"); hg, sg = _s("SIB19 생성"); hu, su = _s("(UE)")
    loc = lambda smp: smp[0].split("  ")[0].rsplit("/", 1)[-1] if smp else ""   # 파일명:줄
    g_fixed = any("not yet the OrbitalParams" in t or "ASN_STRUCT_FREE(asn_DEF_NR_Orbital_r17" in t for t in sg)   # ~w37: orbital이면 해제하고 positionVelocity로 고정
    g_orb = not g_fixed and any("PR_orbital_r17" in t and ("present =" in t or "!=" in t) or "choice.orbital_r17 =" in t for t in sg)   # w49~: gNB가 orbital-r17을 만들어 넣음
    cnt = lambda h: "?" if h is None else f"{h}건"
    sub_ = [(f"SIB19 송출: orbital {'있음' if orb else '0건'}", "", "orbital로 설정하면 orbital-r17로 송출"),
            (f"gNB conf 키: {cnt(hc)}" + (f" ({loc(sc_)})" if hc else " (GNB_APP에 position·velocity 키만)" if hc == 0 else ""),
             "", "궤도 6요소(장반경·이심률·경사각 등) conf 키"),
            (f"gNB SIB19 생성: " + ("orbital이면 해제하고 positionVelocity로 고정" + (f" ({loc(sg)})" if sg else "") if g_fixed
                                   else ("orbital-r17 생성 코드 있음 " + cnt(hg) + (f" ({loc(sg)})" if sg else "")) if g_orb
                                   else cnt(hg) + (f" ({loc(sg)})" if sg else "")),
             "", "orbital-r17 인코딩, rfsim 위성 모델 갱신 때도 형식 유지"),
            (f"UE 처리: {cnt(hu)}" + (f" ({loc(su)})" if hu else " (positionVelocity 분기만)" if hu == 0 else ""),
             "", "궤도 6요소로 위성 위치·속도 계산"
             "\n(NOTE) 38.331상 gNB는 positionVelocity·orbital 중 하나만 쓰면 됨 (EphemerisInfo-r17 CHOICE)."
             " 설계에서 orbital이 필요해지면(UE 외삽 오차를 줄여 유효 시간을 길게 등) 그때 추가")]
    orb_ok = orb and hu
    rows_.append(crow("✓" if orb_ok else "–", "orbital 형식 (선택, 참고)", sub=sub_, ph="n1",
                      brief="orbital 형식 지원" if orb_ok else "orbital 형식 미지원 (선택 형식, 참고)"))
    # 양자화 상한
    vmap = {f"s{v}": v for v in (5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 120, 180, 240, 900)}
    T_ = max([vmap.get(v, 5) for v in (x.get("validity") or ["s5"])])
    ep = 1.3 * math.sqrt(3); ev = 0.06 * math.sqrt(3); er = ep + ev * T_; ta = 2 * er / 299792458 * 1e9
    te_k, te_ns = te_ntn()
    rows_.append(crow(mk(te_ns is not None and ta < te_ns), "양자화 상한 (자체 계산)",
                      f"위치 {ep:.2f} m + 속도 {ev:.3f} m/s × {T_} s = 거리 {er:.2f} m\n→ 왕복 TA {ta:.1f} ns",
                      f"위치 단위 1.3 m, 속도 단위 0.06 m/s (38.331 PositionVelocity-r17), validity s{T_}",
                      (f"TA 오차 < Te_NTN {te_ns:.0f} ns (38.133 표 7.1C.2-1, FR1-NTN SSB·UL {15 << MU} kHz: {te_k}·64·Tc)" if te_ns else
                       f"Te_NTN 기준 없음 (38.133 표 7.1C.2-1에 UL {15 << MU} kHz 없음)")
                      + f"\n(NOTE) 축마다 1단위 미만 × √3, 속도 오차는 validity 동안 누적. 지상망 Te {12 * 64 * TC * 1e9:.0f} ns(표 7.1.2-1)보다 완화된 NTN 기준", ph="n1"))
    return (pv or orb) and not any(t["mark"] == "✗" for t in rows_), rows_
def q_line(x):   # 양자화 상한 (자체 계산): 0 쪽 절삭이면 축마다 1 단위 미만
    vmap = {"s5": 5, "s10": 10, "s15": 15, "s20": 20, "s25": 25, "s30": 30, "s35": 35, "s40": 40, "s45": 45, "s50": 50, "s55": 55, "s60": 60, "s120": 120, "s180": 180, "s240": 240, "s900": 900}
    T_ = max([vmap.get(v, 5) for v in (x.get("validity") or ["s5"])])
    ep = 1.3 * math.sqrt(3); ev = 0.06 * math.sqrt(3); er = ep + ev * T_
    te_ns = te_ntn()[1] or 0
    return (f"{mk(2 * er / 299792458 * 1e9 < te_ns)} 양자화 상한(자체 계산): 위치 {ep:.2f} m + 속도 {ev:.3f} m/s × validity {T_} s = 거리 {er:.2f} m → 왕복 TA {2 * er / 299792458 * 1e9:.1f} ns "
            f"(비교 기준 TS 38.133 표 7.1C.2-1 Te_NTN {te_ns:.0f} ns)")
def orb_line(x):
    ob = x.get("orbit") or {}; ve = ob.get("vel_err_pct") or {}
    if not ob.get("pairs"): return "△ 궤도 정합 계산 불가 (연속 SIB19 없음)"
    ok_ = ve.get("max", 99) < 1.0 and (ob.get("rv_cos_max") or 0) < 0.01
    return (f"{mk(ok_)} 궤도 정합(자체 계산): 연속 SIB19 {ob['pairs']}쌍의 위치 차/epoch 시간 차 vs. 보고 속도 오차 최대 {ve.get('max', 0):.2f}% (허용 1%), "
            f"r·v 방향 코사인 최대 {ob.get('rv_cos_max', 0):.4f} (원 궤도 0), 케플러 속도 대비 {((ob.get('kepler_dev_pct') or {}).get('med') or 0):+.2f}%")
NTNC = {}   # conf_summary.txt의 gNB NTN 값 (gnb_ntn.conf): 키=값. 키 이름으로 찾음 (이전 형식의 [NTN] 줄도 읽힘)
for l_ in (rd("conf_summary.txt") or "").splitlines():
    NTNC.update(re.findall(r"(cellSpecificKoffset[\w-]*|ta[-_]Common[\w-]*|position[XYZ][-_]r17|velocityV[XYZ][-_]r17|[\w-]*UlSyncValidity[\w-]*|kmac[\w-]*)=(-?\d+)", l_))
def ncf(*ks):   # conf 값 표기: "키=값, …" (conf에 없으면 "키=?")
    return ", ".join(f"{k}={NTNC.get(k, '?')}" for k in ks)
# 대시보드에서 근거 파일 위에 보이는 참고 설명 (V[n]["legend"]: 제목 + 줄 목록)
NEED_CODES = dict(title="38.331 6.1.2절 표 6.1.2-1: OPTIONAL 필드가 메시지에 없을 때 UE 동작", lines=[
    "Need M (Maintain): 없으면 예전 값을 그대로 유지",
    "Need R (Release): 없으면 예전 값을 버림",
    "Need N (No action): 없으면 아무것도 안 함. 한 번 쓰고 끝나는 필드에 사용",
    "Need S (Specified): 없을 때 할 일을 필드 설명에 따로 적어 둠"])
SI_CHANGE_RULE = dict(title="38.331: SIB19 내용이 바뀔 때 SI 변경 절차", lines=[
    "보통의 SI 변경: SIB1 valueTag를 올리고, P-RNTI Short Message(systemInfoModification)로 알린 뒤 다음 modification period부터 새 SI 송출 (5.2.2.2.2)",
    "SIB19 예외: ephemerisInfo·ta-Common·ta-CommonDrift·ta-CommonDriftVariant 변경은 SI 변경 판단에서 제외, 바뀌어도 변경 통지도 valueTag 변경도 하지 않음 (NTN-Config 필드 설명)",
    "예외를 둔 이유: 위성 위치는 송출마다 바뀌므로, 그때마다 SI 변경 절차를 밟으면 UE가 쉬지 않고 SI를 다시 받아야 함",
    "그 대신 UE는 ntn-UlSyncValidityDuration(epochTime부터)이 끝나기 전에 SIB19를 스스로 다시 받음 (5.2.2.4.21 NOTE)"])
def nt00_rows():
    """NT-00 근거 표: 위성 정보 공급 인터페이스 (NT-01~05의 전제).
    위성체 위치(ephemeris) 입력 경로, 위성체 시각 입력 경로"""
    S0 = {r_["item"]: r_ for r_ in scan.get("NT-00", [])}
    ext = next((v for k, v in S0.items() if "rfsim 외" in k), None)
    loc = lambda smp: smp[0].split("  ")[0].rsplit("/", 1)[-1] if smp else ""
    pre_, post_ = (eseg or {}).get("pre"), (eseg or {}).get("post")
    seen_ = ", ".join(x for x in [
        f"UE 연결 전 epochTime {pre_['epoch']}/{pre_['n']}·위치 {pre_['pos']}가지" if pre_ else "",
        f"연결 종료 뒤 epochTime {post_['epoch']}/{post_['n']}·위치 {post_['pos']}가지" if post_ else ""] if x)
    exp_ext = ("실제 환경에서 위성체 탑재 컴퓨터로부터 위성 ephemeris와 그 기준 시각을 받고, gNB가 epochTime(SFN)에 맞춰 SIB19 갱신"
               "\n(NOTE) 입력 인터페이스가 없으면 rfsim이 없는 실제 환경에서는 SIB19가 conf 초기 위치에 고정되고 epochTime도 없음")
    seen_txt = f"\nn1: {seen_} (rfsim 채널 모델이 돌지 않는 동안 SIB19 고정)" if seen_ else ""
    if ext is None:
        rows_ = [crow("△", "위성체 위치 입력 인터페이스 (ephemeris)", "정적 검색 결과 없음 (scan 다시 실행 필요)", "–", exp_ext, ph="scan")]
    else:
        alt = next((v for k, v in S0.items() if "다른 입력 통로" in k), None)
        alt_txt = ("" if alt is None else "\n다른 입력 통로(telnet·E2·F1)에도 SIB19·위성 정보 0건" if alt["hits"] == 0
                   else f"\n다른 입력 통로(telnet·E2·F1)에 SIB19·위성 정보 {alt['hits']}건 ({loc(alt['samples'])}): 입력 통로인지 확인 필요")
        mark_ext = "✓" if ext["hits"] else ("△" if alt and alt["hits"] else "✗")
        rows_ = [crow(mark_ext, "위성체 위치 입력 인터페이스 (ephemeris)",
                      ("SIB19 갱신 메시지(GNB_SAT_POSITION_UPDATE)를 보내는 코드 0건\ngnb_app.c는 받기만 함 (메시지 정의·수신 코드만 있음)" if ext["hits"] == 0
                       else f"SIB19 갱신 메시지 송신 {ext['hits']}건 ({loc(ext['samples'])})") + alt_txt + seen_txt,
                      "–", exp_ext, ph="n1" if seen_ else "scan",
                      brief={"✗": "위성체 위치 입력 인터페이스 없음", "✓": "위성체 위치 입력 인터페이스 있음"}.get(mark_ext, "위성체 위치 입력 인터페이스 확인 필요"))]
    # 위성체 시각 입력 (OAI L2/L3 범위): gNB가 위성체 탑재 컴퓨터로부터 시각 기준(GNSS 시각·PPS)을 받아 SFN과 대응시키는 통로가 있는가.
    #   UTC일 필요는 없음. 시각 기준은 L1의 무선 시각(SFN 경계)과 맞아야 하며, 방향(L1 → L2/L3 또는 L2/L3 → L1)은 구현 선택.
    #   위치는 재생형에서 gNB 위치 = 위성 위치 = ephemeris이므로 첫 행(ephemeris 입력)이 봄
    ti = next((v for k, v in S0.items() if "시각 입력" in k), None)
    t_exp = ("위성체 탑재 컴퓨터와 같은 시각 기준(GNSS 시각 또는 PPS 정렬)으로, 받은 ephemeris의 기준 시각을 SFN으로 바꿀 수 있음"
             "\n(NOTE) 시각 입력이 있어야 epochTime(SFN)을 정확히 붙일 수 있음 (10 ms 어긋나면 위성 위치 약 75 m 오차)"
             "\n(NOTE) 시각 기준은 L1의 무선 시각(SFN 경계)과 맞아야 함")
    if ti is None:
        rows_.append(crow("△", "위성체 시각 입력 인터페이스 (GNSS)", "정적 검색 결과 없음 (scan 다시 실행 필요)", "–", t_exp, ph="scan"))
    else:
        rows_.append(crow("✓" if ti["hits"] else "✗", "위성체 시각 입력 인터페이스 (GNSS)",
                          f"있음 ({loc(ti['samples'])})" if ti["hits"] else
                          "gNB가 위성체로부터 시각 기준(GNSS 시각·PPS 등)을 받아 SFN과 대응시키는 입력 인터페이스 없음 (conf 키·메시지 0건)",
                          "–", t_exp, ph="scan",
                          brief="위성체 시각 입력 인터페이스 있음" if ti["hits"] else "위성체 시각 입력 인터페이스 없음"))
    return rows_
N6_METHOD = [   # 대시보드에서 근거 표 아래 설명 상자 (V[n]["legend"]가 목록이면 상자를 여러 개 그림)
    dict(title="n6 시험 방법", lines=[
        "UE 훅 OAI_TEST_UE_SIB19_DROP=시작:길이(무선 s)로 그 구간 동안 UE가 SIB19를 무시",
        "마지막으로 받은 SIB19의 epoch로부터 ntn-UlSyncValidityDuration이 지나면 T430 만료 → UE는 UL 동기를 잃고 상향 송신 중지",
        "무시 구간이 끝나 SIB19를 다시 받은 뒤 UE가 회복하는지 관찰"]),
    dict(title="n6 회복 방식", lines=[
        "default: OAI UE 원래 동작 (판정 대상)",
        "resume: UE 훅으로 38.321 5.2a대로 상향 재개, SR을 보내다가 sr-TransMax에 이르면 C-RNTI로 RA (참고)",
        "ra: UE 훅으로 SIB19를 다시 받자마자 C-RNTI로 RA (참고)"]),
    dict(title="ping 무응답 시간", lines=[
        "UE에서 0.2 s 간격으로 보낸 ping의 마지막 응답과 회복 뒤 첫 응답 사이 시간 (wall 기준)",
        "rfsim은 실제보다 빠르게 돌므로 무선 시각으로는 더 김"]),
]
def nt06_rows(n6, rec):
    """NT-06 근거 표: T430 만료 뒤 OAI 원래 동작(default)으로 회복되는가를 판정 (안 되면 UE 결함 ✗ → Fail/ADD).
    resume·ra는 UE 훅으로 회복 동작을 넣어 gNB 수용 여부만 본 참고(–)라 판정에 쓰지 않음.
    회차 기본 확인(크래시, T430 만료)은 각 행 실측에 함께 적음"""
    by_tag = {c["tag"]: c for c in n6}
    val = ncf("ntn-UlSyncValidityDuration-r17")
    exp_ = dict(resume="SR이 sr-TransMax에 이르면 C-RNTI RA → gNB가 같은 UE context로 받아 회복 (38.321 5.2a)",
                ra="SIB19를 다시 받은 뒤 C-RNTI RA → gNB가 같은 UE context로 받아 회복")
    rows_ = []
    if not rec:   # 회복 분석이 없으면 회차 기본 확인만
        for c in n6:
            crash = c["ue_exit"] not in ("-", "")
            rows_.append(crow("✗" if crash else "△", f"{c['tag']} 회차",
                              f"크래시 {'있음 ' + c['ue_exit'] if crash else '없음'}, T430 만료 {c['t430'] or 0}회, gNB UL 실패 {c['ul_failure'] or 0}, RA 시도 {c['ra_attempts']}",
                              f"{val}, {c['note']}", "T430 만료 뒤 SIB19를 다시 받으면 회복 (n6_recovery.csv 없음: 회복 여부 판정 불가)", ph="n6"))
        return rows_
    order = {"default": 0, "resume": 1, "ra": 2}
    for r in sorted(rec, key=lambda r: order.get(r["mode"], 9)):
        c = by_tag.get(r["tag"], {})
        crash = c.get("ue_exit", "-") not in ("-", "")
        okr = r["ping_gap_s"] not in ("no_recovery", "NA", "")
        base = f"T430 만료 {c.get('t430') or ('있음' if r['t430'] else 0)}회, 크래시 {'있음 ' + c.get('ue_exit', '') if crash else '없음'}"
        ra_txt = (f"RA 성공 (시도 {c.get('ra_attempts', '?')}회)" if r["ra_ok"] else ("RA 개시만" if r["ra_init"] else "RA 없음"))
        if r["mode"] == "resume" and r.get("sr_fail"): ra_txt = "SR 한도 도달 → " + ra_txt
        meas = (base + "\n" + ra_txt + (", gNB C-RNTI RA 수용" if r.get("gnb_crnti_ra") else "")
                + (", gNB UL failure 해제" if r["gnb_release"] else ", gNB 해제 없음")
                + "\n" + (f"ping 무응답 {r['ping_gap_s']} s(wall) 뒤 회복" if okr else "ping 회복 없음"))
        d_ = re.match(r"(\d+(?:\.\d+)?):(\d+(?:\.\d+)?)$", r.get("drop") or "")
        drop_txt = (f"OAI_TEST_UE_SIB19_DROP={r.get('drop') or '?'} (UE 훅)"
                    + (f"\n= SIB19 무시: 무선 시각 {d_.group(1)} s부터 {d_.group(2)} s 동안" if d_ else ""))
        cfg = f"{val}\n{drop_txt}" + ("" if r["mode"] == "default" else f"\nOAI_TEST_UE_ULSYNC_RECOVERY={r['mode']} (UE 훅)")
        if r["mode"] == "default":
            mark_ = "△" if crash else mk(okr)
            rows_.append(crow(mark_, "회복: default (OAI 원래 동작)", meas, cfg,
                              "T430 만료 뒤 SIB19를 다시 받으면 UE가 UL 동기를 회복 (상향 재개 또는 C-RNTI RA, 38.321 5.2a)"
                              + ("\n(NOTE) UE 결함: SIB19를 다시 받은 뒤에도 RA 상태가 SUCCEEDED로 남아 RA를 시작하지 않음" if not okr else ""),
                              ph="n6", brief=("T430 만료 뒤 회복 없음 (UE 결함)" if mark_ == "✗" else
                                              "T430 만료 뒤 회복" if mark_ == "✓" else "T430 만료 뒤 회복 확인 필요 (UE 크래시)")))
        else:
            rows_.append(crow("–", f"참고: {r['mode']} (UE 훅 사용)", meas, cfg,
                              exp_.get(r["mode"], "gNB가 같은 UE context로 받아 회복")
                              + "\n(NOTE) UE 훅으로 회복 동작을 넣어 gNB가 C-RNTI RA를 받아 회복시키는지만 본 참고 결과, 판정에 안 씀",
                              ph="n6", brief=f"{r['mode']} 회복 " + ("성공" if okr and r.get("gnb_crnti_ra") else "실패") + " (UE 훅, 참고)"))
    return rows_
KOFF_RULE = [
    dict(title="Koffset과 접속 조건", lines=[
        "UE는 RTT만큼 상향을 미리 당겨 보내므로 상향 시점에 Koffset을 더함: PUSCH = DCI 슬롯 + k2 + Koffset, HARQ-ACK = PDSCH 슬롯 + k1 + Koffset, Msg3 = RAR 슬롯 + k2 + Δ + Koffset (정확히는 2^μ · Koffset, 15 kHz면 μ = 0, TS 38.213)",
        "접속 조건: Msg3는 (k2 + Δ + Koffset) 슬롯 ≥ RTT, 그 뒤 PUSCH(RRCSetupComplete 등)는 (k2 + Koffset) 슬롯 ≥ RTT (15 kHz에서 1 slot = 1 ms)",
        "규격 처리 시간 조건: 38.214 6.4(PUSCH 준비 시간)·5.3(PDSCH 처리 시간)은 TA 효과를 포함한 송신 시각이 DCI·PDSCH 수신 끝에서 Tproc,2·Tproc,1 뒤여야 한다고 정함. NTN에서 TA ≈ RTT이므로 Msg3는 (k2 + Δ + Koffset) 슬롯 − RTT ≥ Tproc,2, PUSCH는 (k2 + Koffset) 슬롯 − RTT ≥ Tproc,2, HARQ-ACK은 (k1 + Koffset) 슬롯 − RTT ≥ Tproc,1 (처리 능력 1·15 kHz: Tproc,2 = N2 10 + d2,1 1 = 11심볼 0.79 ms, Tproc,1 = N1 13심볼 0.93 ms). 규격에 적힌 숫자가 아니라 이 셀의 k·RTT에 적용한 하한",
        "UE 조건: D − TA ≥ 약 1슬롯. D = UE가 상향 샘플을 먼저 만들기 시작하는 슬롯 수 = rx2tx + Koffset (TA가 아니라 Koffset으로 정하는 결함, UE 결함 ②). rfsim은 연결마다 앙각 0°(RTT 18.89 ms)에서 시작",
        "판정: 두 조건을 모두 만족하는 Koffset은 접속해야 함(실패 ✗). 규격 처리 시간 조건으로는 가능하나 UE 조건 밖에서 실패 = ◆ UE 결함. 규격상 불가에서 실패 = '–'. 경계 밖인데 접속 = '–'(근거 아님)"]),
    dict(title="SI 기동 순서 오류", lines=[
        "gNB가 기동 직후 첫 SI를 첫 SIB1보다 먼저 보내면 gNB_scheduler_bch.c가 SI PDCCH 구조를 비어 있는 CORESET#0 설정으로 캐시",
        "그 뒤 gNB를 재기동할 때까지 UE가 SI(SIB2·SIB19)를 받지 못해 RA를 시작하지 못함",
        "Koffset 값에 따라 기동 타이밍이 달라져 재현 여부가 갈림 (일의 자리 6~9에서 재현)"])]
OAI_RX_TO_TX = 3   # UE가 상향 샘플을 먼저 만들기 시작하는 슬롯 수(D)의 기본값: ~w37 NR_UE_CAPABILITY_SLOT_RX_TO_TX (nr_common.h), w49~ --ue-capability-rx2tx 기본값. NTN이면 rx2tx + (Koffset << μ) 슬롯 (nr_ntn_l1.c:152)
_m_rx = re.search(r"--ue-capability-rx2tx[= ]+(\d+)", f"{env.get('UE_OPTS', '')} {env.get('UE_EXTRA', '')}")
RX2TX = int(_m_rx.group(1)) if _m_rx else OAI_RX_TO_TX   # 이 실행의 값 (UE 옵션으로 늘린 확인 실험이면 그 값)
UE_RA = 1.0   # UE가 받은 슬롯을 다 읽은 뒤 처리하므로 쓰는 위치가 받은 슬롯 끝 뒤여야 함 (w49 실측: 여유 +0.18 실패, +1.18 접속)
_LW = {}
def late_writes(tag):
    """UE 로그의 'late write … already sent, dropped' 횟수 (w49~ 송신 링이 이미 보낸 시각의 쓰기를 버린 것). 로그 없으면 None"""
    if tag in _LW: return _LW[tag]
    f = open_log(f"ue_{tag}"); n = None
    if f:
        with f: n = sum(1 for l in f if "late write at" in l)
    _LW[tag] = n; return n
SPEED = {r["gnb"]: num(r["speed_x"]) for r in spd}
_UETX = {}; _GRA = {}
def open_log(name):
    """로그를 한 줄씩 읽는 파일 객체 (.log 또는 .log.gz). 큰 debug 로그를 통째로 메모리에 올리지 않기 위해"""
    p = os.path.join(D, f"{name}.log")
    if os.path.exists(p): return open(p, errors="replace")
    if os.path.exists(p + ".gz"): return gzip.open(p + ".gz", "rt", errors="replace")
    return None
RE_GINIT = re.compile(r"(\d+\.\d+) \[NR_PHY\]\s+A \[RAPROC\] (\d+)\.(\d+) Initiating RA procedure with preamble (\d+), energy ([\d.]+) dB.*?delay (\d+)")
def log_tail(name, nbytes=4 << 20):
    """일반 .log 파일의 끝부분만 읽기 (RU 정지·마지막 Frame.Slot 표지용). .gz는 None (처음부터 읽어야 함)"""
    p = os.path.join(D, f"{name}.log")
    if not os.path.exists(p): return None
    with open(p, "rb") as f:
        f.seek(0, 2); n = f.tell(); f.seek(max(0, n - nbytes))
        return f.read().decode(errors="replace")
def gnb_ra(gnb, until=None):
    """gNB 로그 훑기 (로그마다 캐시): 30 dB 이상 RA 검출 (시각, 프레임, 슬롯, 번호, 에너지, 지연), Frame.Slot 표지 시각, RU 정지 시각.
    - 여러 회차가 한 gNB 로그를 쓰므로(n2) 캐시. 문자열 검사로 해당 줄만 골라 정규식은 그 줄에만 씀
    - until(로그 시각)을 주면 그 시각을 지나면 읽기를 멈춤 (MAC debug 로그가 커서). RU 정지·마지막 Frame.Slot은 파일 끝부분에서 따로 읽음"""
    c_ = _GRA.get(gnb)
    if c_ and (c_[3] is None or (until is not None and until <= c_[3])): return c_
    det, fs, end, stop = [], [], None, None
    f = open_log(gnb)
    if f:
        with f:
            for n_, l in enumerate(f):
                if "Initiating RA procedure" in l:
                    m = RE_GINIT.match(l)
                    if m and float(m.group(5)) >= 30:
                        det.append((float(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4)), float(m.group(5)), int(m.group(6))))
                elif "Frame.Slot" in l and "[NR_MAC]" in l:
                    try: fs.append(float(l.split(" ", 1)[0]))
                    except ValueError: pass
                elif "turned off RU" in l:
                    try: end = float(l.split(" ", 1)[0])
                    except ValueError: pass
                if until is not None and n_ % 5000 == 0:
                    try:
                        if float(l.split(" ", 1)[0]) > until: stop = until; break
                    except ValueError: pass
    if stop is not None:   # 끝까지 안 읽었으면 파일 끝부분에서 RU 정지·마지막 Frame.Slot
        t_ = log_tail(gnb) or ""
        for l in t_.splitlines():
            if "Frame.Slot" in l and "[NR_MAC]" in l:
                try: fs.append(float(l.split(" ", 1)[0]))
                except ValueError: pass
            elif "turned off RU" in l:
                try: end = float(l.split(" ", 1)[0])
                except ValueError: pass
    _GRA[gnb] = (det, fs, end, stop); return _GRA[gnb]
UE_KEYS = ("NTN Config Rxd", "timing_advance_ntn", "writeBlockSize", "PRACH [UE", "RAR", "RAPID", "RA procedure succeeded")
def uetx(tag, gnb=None):
    """UE·gNB 로그로 본 첫 RA. SIB19 반영(Epoch SFN, Koffset, NTN TA), TA 올리기(writeBlockSize 음수 → 그 슬롯 무송신) 횟수,
    PRACH 시도마다 보낸 번호·UE 결과·gNB 검출(30 dB 이상, 번호·지연), UE 정지(마지막 PRACH 뒤 RAR 결과 없음), gNB 정지(Frame.Slot 표지 끊김)"""
    if tag in _UETX: return _UETX[tag]
    r = dict(sib_f=None, sib_t=None, K=None, ta=None, ramp=0, step=None, prach=[], stall=False, gnb_stall=False)
    cur = None; tas = []
    f = open_log(f"ue_{tag}")
    if f:
        with f:
            for l in f:
                if not any(k in l for k in UE_KEYS): continue
                m = re.match(r"(\d+\.\d+) ", l); ts = float(m.group(1)) if m else None
                if r["sib_f"] is None:
                    m = re.search(r"NTN Config Rxd\. Epoch HFN: \d+, Epoch SFN: (\d+), Epoch Subframe: \d+, k_offset: (\d+)ms", l)
                    if m: r.update(sib_f=int(m.group(1)), K=int(m.group(2)), sib_t=ts); continue
                if r["ta"] is None:
                    m = re.search(r"timing_advance_ntn: (\d+) samples", l)
                    if m: r["ta"] = int(m.group(1))
                m = re.search(r"writeBlockSize is -\d+, setting it to 0 and changing timing_advance to (\d+)", l)
                if m: r["ramp"] += 1; tas.append(int(m.group(1))); continue
                m = re.search(r"PRACH \[UE \d+\] in frame\.slot (\d+)\.(\d+),.*preambleIndex = (\d+)", l)
                if m:
                    cur = dict(t=ts, f=int(m.group(1)), s=int(m.group(2)), idx=int(m.group(3)), out=None, rx=None, det=None); r["prach"].append(cur); continue
                if cur and cur["out"] is None:
                    m = re.search(r"Received RAR preamble \((\d+)\) doesn't match the intended RAPID", l)
                    if m: cur["rx"] = int(m.group(1)); continue
                    if "Found RAR with the intended RAPID" in l: cur["out"] = "ok"; continue
                    if "RAR reception failed" in l: cur["out"] = "mis" if cur["rx"] is not None else "norar"; continue
                if "RA procedure succeeded" in l: break   # 첫 RA만 보면 되므로 나머지는 읽지 않음
    if len(tas) > 1: r["step"] = tas[1] - tas[0]   # 한 슬롯의 샘플 수 (TA를 한 슬롯씩 올림)
    r["stall"] = bool(r["prach"]) and r["prach"][-1]["out"] is None
    if gnb:
        tl_ = [p["t"] for p in r["prach"] if p["t"]]
        det, fs, end, _ = gnb_ra(gnb, (max(tl_) + 5) if tl_ else None)
        for p in r["prach"]:
            c_ = [d for d in det if d[1] == p["f"] and d[2] == p["s"] and abs(d[0] - (p["t"] or 0)) < 1.0]
            p["det"] = (c_[0][3], c_[0][5]) if c_ else None
        r["gnb_stall"] = bool(fs and end and r["sib_t"] and end - fs[-1] > 30 and fs[-1] < r["sib_t"] + 15)
    _UETX[tag] = r; return r
def ue_lead(ux, ag_):
    """(D: UE가 상향 샘플을 먼저 만들기 시작하는 슬롯 수, TA 슬롯). TA 슬롯은 UE 로그의 NTN TA ÷ 슬롯 샘플 수(TA 올리기 간격), 없으면 접속 시점 RTT"""
    if not ux or ux.get("K") is None: return None, None
    lead = RX2TX + (ux["K"] << MU)
    if ux.get("ta") and ux.get("step"): return lead, ux["ta"] / ux["step"]
    rtt_ = num((ag_ or {}).get("rtt_attach_ms")) or num((ag_ or {}).get("rtt_first_ms"))
    return lead, (rtt_ * (1 << MU) if rtt_ else None)
UE_DEFECTS = dict(title="UE 쪽 결함 (gNB 판정과 별도로 기록)", tone="ue", lines=[
    dict(nest=dict(t="① SIB19 직후 송신 타임라인 전환 구간의 PRACH 기회 선택 (확인: UE·gNB 로그, OAI 코드)", c=[
        "SIB19를 반영하면 D(상향 샘플을 먼저 만들기 시작하는 슬롯 수)가 3 → 3 + Koffset 슬롯으로 바뀌고(nr_ntn_l1.c), TA 변수가 Koffset 슬롯에서 NTN TA로 옮겨 감",
        "TA를 올려야 하면 writeBlockSize가 음수가 되어 그 슬롯을 비우고 한 슬롯씩 올림 (그 동안 무송신, UE 로그 'writeBlockSize is -…')",
        "UE MAC은 이 전환 구간 안의 PRACH 기회(SIB19를 받은 프레임)를 골라, 첫 PRACH가 송신되지 않음 → gNB 검출 기록 없음, RAR 창 만료",
        "Koffset 20처럼 TA를 내리는 쪽은 무송신 메시지가 없음. D가 3 → 23 슬롯으로 뛰며 건너뛴 슬롯에 걸린 것으로 추정",
        "수정: 새 D·TA 전환이 끝난 뒤의 PRACH 기회만 고르거나, 전환이 끝날 때까지 RA 시작을 미룸"])),
    dict(nest=dict(t="② 상향 샘플 생성 시점 결함: 상향 샘플을 먼저 만들기 시작하는 슬롯 수(D)를 TA가 아니라 Koffset으로 정함 (확인: w49 late write, --ue-capability-rx2tx 실험)", c=[
        "UE는 상향 슬롯의 샘플을 그 슬롯보다 D = rx2tx(기본 3) + Koffset 슬롯 먼저 만들기 시작하고, TA만큼 앞당긴 위치에 씀 (nr_ntn_l1.c:152, nr-ue.c writeTimestamp). 쓰는 위치 = 받은 슬롯 + D − TA",
        "D − TA가 약 1슬롯보다 작으면 보낼 시각이 지난 뒤에 샘플을 만듦 → 실제 장비라면 그 상향은 나가지 못함 (이 위성 고도·앙각 0°, TA 18.8슬롯에서 Koffset 17 이상 필요, 규격상 하한은 14)",
        "w37 이하 rfsim은 늦은 샘플도 받아 줘 Koffset 12~15가 접속됨(근거 아님). w49부터 UE 송신 링(커밋 24659bc492)이 이미 보낸 시각의 쓰기를 버려('late write … dropped') PRACH가 gNB에 닿지 않고 RAR 창 만료 반복",
        "확인 실험(2026.12.28, w49): UE_EXTRA='--ue-capability-rx2tx 6'이면 Koffset 14·15·16 모두 접속, late write 0회",
        "수정: D(duration_rx_to_tx)를 TA 기준(ceil(TA) + 1 이상, k2 + Koffset 이하)으로 잡음"]))])
def nt07_rows(src7):
    """NT-07 근거 표: Koffset 스윕(n7). Koffset마다 기대(접속해야 하는지)를 먼저 정하고 실측과 대조
      규격 처리 시간 하한: (k2(+Δ)·k1 + Koffset) slot − RTT ≥ Tproc,2·Tproc,1 (38.214 6.4·5.3, TA 효과 포함, 접속 앙각의 RTT)
      UE 경계: D − TA ≥ UE_RA, D = rx2tx + Koffset (상향 샘플을 보낼 시각 전에 만드는 조건, nr_ntn_l1.c:152)
      접속: 두 조건을 만족하면 슬롯 차 = k + Koffset으로 ✓/✗, 아니면 '–' (늦은 상향을 rfsim이 받아 준 결과, 근거 아님)
      실패: SI 기동 순서 오류 ✗(Partial) · 처리 시간 조건 불만족 '–' · 처리 시간 조건 만족, UE 경계 밖 ◆(UE 결함 ②) · 둘 다 만족 ✗(Fail)"""
    SIORD7 = json.loads(rd("obs/si_order.json") or "{}")
    kmin = min(cfg.get("k2_all") or [0]); D3 = (2, 3, 4, 6)[MU] if MU < 4 else 6
    per7 = int(re.sub(r"\D", "", str(si_sched.get("si_periodicity_r17") or "")) or 0)
    ww7 = int(re.sub(r"\D", "", str(si_sched.get("si_window_length") or "")) or 0)
    wp7 = int(re.sub(r"\D", "", str(si_sched.get("si_window_position_r17") or "")) or 0)
    def next_win(f1):   # SIB1 뒤 첫 SIB19 창
        m = re.match(r"(\d+)\.(\d+)$", str(f1 or ""))
        if not (m and per7 and ww7 and wp7): return "??"
        fs = (int(m.group(1)), int(m.group(2))); x = (wp7 - 1) * ww7; fx, sx = divmod(x, SPF)
        f_ = fs[0] - (fs[0] % per7) + fx
        while (f_, sx) <= fs: f_ += per7
        e_ = f_ * SPF + sx + ww7 - 1
        return f"{f_ % 1024}.{sx}~{(e_ // SPF) % 1024}.{e_ % SPF} 창"
    keys = lambda d: "·".join(sorted((d or {}).keys(), key=lambda x: int(x) if str(x).lstrip("-").isdigit() else 0)) or "?"
    kmin1 = min(cfg.get("k1_set") or [kmin]); sl = 1.0 / (1 << MU)
    n2_ = (N2_SYM.get(MU, 10) + D21) / 14 * sl; n1_ = N1_SYM.get(MU, 13) / 14 * sl   # Tproc,2·Tproc,1 (ms)
    def spec_ok(K_, el_):   # 규격 처리 시간 조건 만족 여부와 가장 빠듯한 조건
        rtt_ = rtt_e(el_ if el_ is not None else 0, ALT, 6377.9)
        cs = [("Msg3", (kmin + D3 + K_) * sl - rtt_, n2_), ("PUSCH", (kmin + K_) * sl - rtt_, n2_), ("HARQ-ACK", (kmin1 + K_) * sl - rtt_, n1_)]
        bad_ = [c for c in cs if c[1] < c[2]]
        return (not bad_), (bad_[0] if bad_ else min(cs, key=lambda c: c[1] - c[2])), rtt_
    def k_spec(el_=0):
        return next((k for k in range(0, 200) if spec_ok(k, el_)[0]), None)
    keys = lambda d: "·".join(sorted((d or {}).keys(), key=lambda x: int(x) if str(x).lstrip("-").isdigit() else 0)) or "?"
    ok_sub, boot_sub, phys_sub, ue_sub, lag_sub, other_sub = [], [], [], [], [], []
    boot_k, bad, ta_seen = [], 0, []
    for g, c in sorted(src7.items(), key=lambda x: x[1].get("koffset_slots") or 0):
        K_ = c.get("koffset_slots") or 0; tag_ = g.replace("gnb_", "")
        cx = next((x for x in cyc if x.get("gnb") == g), {}); ag_ = AG.get(tag_, {})
        cfg_ = f"cellSpecificKoffset {K_}" + (f", rx2tx {RX2TX}" if RX2TX != OAI_RX_TO_TX else "")
        ux = uetx(tag_, g); ld_, ts_ = ue_lead(ux, ag_); lw = late_writes(tag_); sp_ = SPEED.get(g)
        if ts_: ta_seen.append(ts_)
        ue_m = (ld_ - ts_) if ld_ is not None and ts_ else None
        ue_ok = None if ue_m is None else ue_m >= UE_RA
        ue_txt = (f"D = rx2tx {RX2TX} + Koffset {K_} = {ld_}슬롯, TA {ts_:.2f}슬롯 → D − TA {ue_m:+.2f}슬롯" if ue_m is not None else "D − TA 모름 (UE 로그에 TA 없음)")
        lw_txt = "" if lw is None else f", late write {lw}회"
        if c.get("attach_ok") == "0":
            si_ = UESI.get(tag_, {}); o7 = SIORD7.get(g, {})
            el = num(ag_.get("elev_ra_last")); el = el if el is not None else num(ag_.get("elev_first"))
            sok, (cn, cm, cneed), rtt_ = spec_ok(K_, el)
            stl = ux["stall"] and ux["gnb_stall"] and ux["prach"]
            stl_txt = (f"\n첫 PRACH({ux['prach'][0]['f']}.{ux['prach'][0]['s']}) 뒤 UE·gNB 모두 정지 (RAR 창 만료·재시도 없음)" + (f", 배속 {sp_:g}" if sp_ else "")) if stl else ""
            if str(c.get("sib19_rx")) in ("0", "") and si_.get("sib1", 0) > 0 and si_.get("si", 0) == 0 and o7.get("early"):
                boot_k.append(K_)
                boot_sub.append((f"Koffset {K_} gNB: {si_first(o7)} → SIB1({o7.get('first_sib1')})"
                                 f"\n→ UE: SIB1 수신 {si_['sib1']}회, SI 수신 0회, 접속 실패", cfg_,
                                 f"SIB1({o7.get('first_sib1')}) → SIB19({next_win(o7.get('first_sib1'))})\n(NOTE) Koffset과 무관한 gNB 결함 (NT-01)"))
            elif not sok:
                phys_sub.append((f"Koffset {K_}: 앙각 {el if el is not None else '?'}°에서 {cn} 시점 여유 {cm:.2f} ms < 처리 시간 {cneed:.2f} ms (RTT {rtt_:.2f} ms)" + stl_txt, cfg_,
                                 f"규격 처리 시간 조건 불만족 (k2 {kmin}·k1 {kmin1}, Δ {D3}): 실패가 정상" + (f"\n앙각 {e_of_k(K_ + kmin):.1f}° 이상에서만 PUSCH 시점 성립" if K_ + kmin < rtt_e(0, ALT, 6377.9) else "")))
            elif ue_ok is False:
                rg = RAG.get(cx.get("tag"), {})
                ue_sub.append((f"Koffset {K_}: 접속 실패 — {ue_txt} < {UE_RA:g}{lw_txt}"
                               + (f"\nRA {cx.get('ra_attempts')}회, RAR 창 만료 {cx.get('rar_window_fail')}회" if cx.get("ra_attempts") not in (None, "", "NA") else "")
                               + (f", 배속 {sp_:g}" if sp_ else "") + stl_txt, cfg_,
                               "규격 처리 시간 조건 만족 (여유 ≥ Tproc,2·Tproc,1)\n(NOTE) UE가 상향 샘플을 보낼 시각이 지난 뒤에 만듦 (UE 상향 샘플 생성 시점 결함, UE 결함 ②). "
                               + ("w49 이후 UE 송신 링이 늦은 샘플을 버려 PRACH가 gNB에 닿지 않음" if lw else "늦은 샘플이 버려지거나 rfsim이 멈춤")))
            else:
                rg = RAG.get(cx.get("tag"), {})
                why = (f"UE SIB19 수신 {c.get('sib19_rx') or 0}회, SIB1 {si_.get('sib1', '?')}회, SI {si_.get('si', '?')}회" +
                       (f", RA {cx.get('ra_attempts')}회, 경합 해소 실패 {cx.get('cr_failures')}회" if str(cx.get("cr_failures", "0")) not in ("0", "", "NA") else "") +
                       (f", gNB RA 감시 시간 만료 {rg.get('cr_expired')}회" if rg.get("cr_expired") else "") +
                       (f", 앙각 {el}°" if el is not None else "") + f"\n{ue_txt}{lw_txt}")
                other_sub.append((f"Koffset {K_}: 접속 실패\n{why}" + stl_txt, cfg_, "처리 시간 조건·UE 조건 모두 만족해 접속해야 하는 값 → 실패 (원인 확인 필요)"))
            continue
        b_ = c["dl_bad"] + c["ul_bad"]; bad += b_
        ea = num(ag_.get("elev_attach")); ab = cx.get("ue_exit", "")
        sok, (cn, cm, cneed), rtt_ = spec_ok(K_, ea)
        meas_ = (f"Koffset {K_}: HARQ-ACK 슬롯 차 {keys(c.get('dl_delta'))} ({c['dl_n']}건)·PUSCH 슬롯 차 {keys(c.get('ul_delta'))} ({c['ul_n']}건), 위반 {b_}"
                 + (f"\n접속 앙각 {ea}° (RA {ag_.get('ra_n_gnb') or '?'}회)" if ea is not None else "")
                 + (f"\n접속 뒤 UE 중단 ({ab})" if ab not in ("", "-") else ""))
        exp_ = f"슬롯 차 = k + Koffset ({kmin} + {K_} = {kmin + K_})"
        if sok and ue_ok is not False:
            ok_sub.append((meas_, cfg_, exp_))
        else:
            why = (f"규격 처리 시간 조건 불만족: {cn} 여유 {cm:.2f} ms < Tproc {cneed:.2f} ms" if not sok else f"{ue_txt} < {UE_RA:g}") + lw_txt
            lag_sub.append((meas_ + f"\n{why}", cfg_, exp_ + ("\n(NOTE) 위반 0이라도 이 값에서 동작한다는 근거 아님: 경계 밖인데 접속됨. "
                                                              "w37 이하 rfsim은 늦은 상향 샘플을 받아 줌" + (f" (배속 {sp_:g})" if sp_ else "")
                                                              + ". 실제 장비에서는 불가")))
    # 판정표는 Koffset 순서로 한 값에 한 행
    rows_ = []; ent = []
    ta_m = st.median(ta_seen) if ta_seen else rtt_e(0, ALT, 6377.9) * (1 << MU)
    ks, ku = k_spec(0), math.ceil((ta_m + UE_RA - RX2TX) / (1 << MU))
    rows_.append(crow("–", "접속해야 하는 Koffset (계산, 앙각 0°)", f"규격 처리 시간 조건으로는 {ks} 이상 · UE 조건(D − TA ≥ {UE_RA:g})으로는 {ku} 이상 · 설계 관례(RTT 올림 + 여유 {KMG})는 {math.ceil(rtt_e(0, ALT, 6377.9)) + KMG}",
                      f"k2 {kmin}, k1 최소 {kmin1}, Δ {D3}, Tproc,2 {n2_:.2f} ms·Tproc,1 {n1_:.2f} ms, rx2tx {RX2TX}, TA {ta_m:.2f}슬롯",
                      f"규격 처리 시간 조건(38.214 6.4·5.3): (k2 + Koffset) slot − RTT ≥ Tproc,2 (k1·Tproc,1, Msg3도). UE: D − TA ≥ {UE_RA:g}슬롯, D = 상향 샘플을 먼저 만들기 시작하는 슬롯 수 = rx2tx + Koffset (nr_ntn_l1.c:152)."
                      f" 둘 다 만족하는 Koffset {max(ks or 0, ku)} 이상은 접속해야 함", ph="n7", brief=f"접속해야 하는 Koffset: 규격 {ks} 이상, UE {ku} 이상"))
    for subs, m_, lab in ((ok_sub, None, "Koffset 적용"), (boot_sub, "✗", "SI 기동 순서 오류로 접속 실패"),
                          (phys_sub, "–", "처리 시간 조건 불만족 (예상된 실패)"), (ue_sub, "◆", "UE 상향 샘플 생성 시점 결함으로 접속 실패 (UE 결함 ②)"),
                          (lag_sub, None, "경계 밖인데 접속 (근거 아님)"), (other_sub, "✗", "접속 실패 (기대: 접속)")):
        for meas_, cfgx_, exp_ in subs:
            k_ = int(re.search(r"Koffset (\d+)", meas_).group(1))
            v_ = re.search(r"위반 (\d+)", meas_); nv = int(v_.group(1)) if v_ else 0
            mm = m_
            if subs is ok_sub:
                mm = "✗" if nv else "✓"
                br = f"Koffset {k_}: 적용 정상 (슬롯 차 = k + Koffset)" if not nv else f"Koffset {k_}: 슬롯 차 위반 {nv}건"
            elif subs is lag_sub:
                mm = "✗" if nv else "–"
                br = f"Koffset {k_}: 경계 밖인데 접속 (근거 아님)" if not nv else f"Koffset {k_}: 슬롯 차 위반 {nv}건"
            else:
                br = f"Koffset {k_}: {lab}"
            meas2 = re.sub(r"^Koffset \d+( gNB)?: ?", lambda x: "gNB: " if x.group(1) else "", meas_)
            ent.append((k_, mm, f"Koffset {k_}: {lab}", meas2, cfgx_, exp_, br))
    for k_, mm, it_, meas_, cfgx_, exp_, br in sorted(ent, key=lambda x: x[0]):
        rows_.append(crow(mm, it_, meas_, cfgx_, exp_, ph="n7", brief=br))
    res = "Fail" if bad or other_sub else ("Partial" if boot_sub else "Pass")
    act = "MODIFY" if bad or boot_sub or other_sub else "KEEP"
    todo = ("gNB 기동 순서 수정: 첫 SI를 첫 SIB1 뒤에 송출 (gNB_scheduler_bch.c SI PDCCH 캐시 시점), 수정 뒤 Koffset "
            + "·".join(map(str, boot_k)) + " 재시험") if boot_sub else ""
    if other_sub:
        todo += ("; " if todo else "") + "규격·UE 경계를 모두 넘는 Koffset " + "·".join(re.search(r"Koffset (\d+)", x[0]).group(1) for x in other_sub) + "의 접속 실패 원인 분석"
    if ue_sub or lag_sub:
        todo += ("; " if todo else "") + ("(UE 결함 ②) D(상향 샘플을 먼저 만들기 시작하는 슬롯 수) = rx2tx + Koffset이 TA보다 충분히 크지 않으면 샘플이 늦게 만들어짐 → nr_ntn_l1.c:152 duration_rx_to_tx를 TA 기준으로."
                                          f" 확인 실험: UE_EXTRA='--ue-capability-rx2tx N' (N ≥ TA + {UE_RA:g} − Koffset)로 같은 Koffset을 다시 돌려 접속·late write 0 확인")
    return rows_, res, act, todo
def nt14_rows(spd, EV, errs_other, errs_ue):
    """NT-14 근거 표: 회차별로 SFN 롤오버 횟수와 롤오버를 낀 구간의 HARQ 오류, MAC debug 회차의 슬롯 차 위반.
    n3 = 부하가 꽉 찬 상태의 롤오버, n4 = 롤오버 횟수가 많고 RTT·TA가 바뀌는 동안의 롤오버, n2 = 반복 접속 중 롤오버"""
    grp = lambda name: "n2" if re.match(r"(gnb_)?n2", name) else "n3" if re.match(r"(gnb_)?n3[ab]", name) else "n4" if re.match(r"(gnb_)?n4", name) else None
    W = collections.defaultdict(list)
    for r in spd:
        k_ = grp(r["gnb"])
        if k_: W[k_].append((r["gnb"], int(r["sfn_wraps"] or 0)))
    E = collections.Counter()
    for t, v in EV.items():
        k_ = grp(t)
        if k_: E[k_] += sum(x["n"] for x in v if x["wrap"])
    spec = dict(
        n3=("n3 부하 중 롤오버", "UDP DL·UL 40 Mbit/s 고정 송신·TCP 제한 없음 (n3a HARQ 16, n3b HARQ 32)",
            "롤오버 순간에 진행 중인 PDSCH·PUSCH 스케줄과 HARQ 프로세스가 많아도 HARQ 오류 없음"),
        n4=("n4 패스 중 롤오버", "Koffset 20, 연결 하나로 패스 전체 유지, ping 1 s",
            "RTT·TA가 18.9 ms → 4 ms로 바뀌는 동안의 롤오버에서도 HARQ 오류 없음 (패스 반복 뒤 구간 제외)"),
        n2=("n2 반복 접속 중 롤오버", "Koffset 20, 접속·해제 반복", "접속·해제를 오가는 동안의 롤오버에서도 HARQ 오류 없음"))
    rows_ = []
    for k_ in ("n3", "n4", "n2"):
        if k_ not in W: continue
        w_ = sum(n for _, n in W[k_]); e_ = E.get(k_, 0); it, cf, ex = spec[k_]
        rows_.append(crow("△" if w_ == 0 else mk(e_ == 0), it,
                          f"SFN 롤오버 {w_}회 (" + ", ".join(f"{g} {n}" for g, n in W[k_]) + f")\n롤오버를 낀 통계 구간의 HARQ 오류 {e_}건", cf, ex, ph=k_,
                          brief=(f"{k_} 롤오버 {w_}회, HARQ 오류 {e_}건" if w_ else f"{k_} 롤오버 관측 없음")))
    by_ = (kchk.get("by_gnb") or {})
    ok_ = {g: c for g, c in by_.items() if c.get("attach_ok") != "0" and (c.get("dl_n") or c.get("ul_n"))}
    if ok_:
        dn = sum(c.get("dl_n") or 0 for c in ok_.values()); un = sum(c.get("ul_n") or 0 for c in ok_.values())
        bd = sum((c.get("dl_bad") or 0) + (c.get("ul_bad") or 0) for c in ok_.values())
        kmx = max((c.get("koffset_slots") or 0) for c in ok_.values()); k2m = min(cfg.get("k2_all") or [0])
        rows_.append(crow(mk(bd == 0), "롤오버를 넘는 스케줄의 슬롯 차 (MAC debug)",
                          f"gNB 스케줄 기록 DL(PDSCH → HARQ-ACK) {dn}건·UL(DCI → PUSCH) {un}건 중 슬롯 차 위반 {bd}건 (롤오버를 넘는 스케줄 포함)"
                          f"\n가장 큰 offset: Koffset {kmx} → k2 {k2m} + Koffset {kmx} = {k2m + kmx} 슬롯\n" + ", ".join(sorted(re.sub(r'^gnb_', '', g) for g in ok_)),
                          "gNB MAC debug (n2 debug·n7)", "프레임 1023 → 0을 넘어도 슬롯 차 = k + Koffset", ph="n2, n7",
                          brief=f"롤오버를 넘는 슬롯 차 위반 {bd}건"))
    if errs_other:
        rows_.append(crow("–", "참고: 롤오버와 무관한 HARQ 오류", "\n".join(f"{t} {x['kind']} {x['n']}건 (Frame {x['frames']}, MCS {x['mcs']})" for t, x in errs_other),
                          "–", "(NOTE) 롤오버를 끼지 않은 구간의 오류라 NT-14 판정에 안 씀 (높은 MCS의 무선 오류 등)", ph="n3",
                          brief=f"롤오버와 무관한 HARQ 오류 {sum(x['n'] for _, x in errs_other)}건 (참고)"))
    if errs_ue:
        rows_.append(crow("–", "참고: UE 이상 동반 회차의 HARQ 오류", "\n".join(f"{t} {e}건 ({w})" for t, e, w in errs_ue),
                          "–", "(NOTE) UE 쪽 이상(UL Failure·T430 만료 등)과 함께 난 오류라 NT-14 판정에서 뺌", ph="n3",
                          brief=f"UE 이상 동반 HARQ 오류 (참고)"))
    return rows_
_TA_CACHE = None
def ta_residual():
    """gNB가 PUSCH에서 잰 TA(T_A, 31 = 보정 없음)의 분포 (MAC debug 기동의 gNB 로그). NT-08·NT-10 공용.
    UE가 미리 맞춘 TA가 실제 UE-gNB RTT와 같으면 gNB가 잰 TA는 31 근처의 잔차만 남음"""
    global _TA_CACHE
    if _TA_CACHE is None:
        tav = collections.Counter(); tasch = 0; srcs = []
        for g_ in sorted({c.get("gnb") for c in cyc if c.get("gnb")}):
            if re.match(r"gnb_n(4e|3d)$", g_): continue   # 위치 오차를 일부러 넣은 n4e·피드백 끈 n3d는 기준 잔차에서 뺌 (n4e는 NT-10 추종 행에서 따로)
            t_ = rd(f"{g_}.log") or rd(f"{g_}.log.gz", True) or ""
            if "Received ULSCH sdu" not in t_ and "timing advance command =" not in t_: continue   # w49: TA 명령 값으로 대신
            srcs.append(g_)
            for m in (re.finditer(r"Received ULSCH sdu from PHY \(rnti \w+\) ul_cqi \d+ TA (\d+)", t_) if "Received ULSCH sdu" in t_ else re.finditer(r"NR MAC CE timing advance command = (\d+)", t_)):
                v = int(m.group(1))
                if v != 65535: tav[v] += 1
            tasch += t_.count("TA scheduled") or t_.count("timing advance command =")
        _TA_CACHE = (tav, tasch, srcs)
    return _TA_CACHE
TA_RULE = [   # 설명 상자 셋: 이 TC가 보는 것 → TA를 맞추는 두 방식 (TA 명령 표 포함) → NTN에서의 최종 TA
    dict(title="이 TC가 보는 것", lines=[
        "폐루프 TA 명령이 제 역할(UE 사전 보정 뒤 남은 작은 오차만 보정)대로 동작하는지",
        "폐루프 TA 명령과 UE 사전 보정이 엇갈려 서로 상쇄하지 않는지",
        "폐루프만으로 TA를 맞추는지를 보는 것이 아님 (NTN에서는 지연이 커서 폐루프만으로는 따라가지 못함)"]),
    dict(title="TA를 맞추는 두 방식", lines=[
        "폐루프(closed-loop) TA: gNB가 UE 신호의 도착 오차를 재고 → TA 명령으로 고치게 하고 → 고친 결과를 다시 재는 되먹임 고리가 닫혀 있어 '폐루프'",
        "개루프(open-loop) TA; UE 사전 보정 방식: UE가 자기 GNSS 위치와 SIB19 ephemeris로 위성까지의 지연을 스스로 계산해 미리 당김. "
        "gNB의 측정 되먹임 없이 UE 혼자 정하므로 고리가 열려 있어 '개루프'",
        dict(gap=True),
        "TA 명령 (MAC CE \"Timing Advance Command\"): 6비트 값 T_A(0~63) 하나를 보내고, UE는 지금의 TA를 (T_A − 31)단위만큼 바꿈 (상대 조정)",
        dict(table=dict(head=["T_A", "조정량", "뜻"], rows=[
            ["31", "0", "그대로"], ["32", "+1단위", "1단위 더 당겨 보냄"], ["30", "−1단위", "1단위 덜 당겨 보냄"],
            ["0 / 63", "−31 / +32단위", "한 번에 줄 수 있는 최대 조정"]])),
        "1단위 = 16·64·Tc ≈ 0.52 µs (15 kHz, 30 kHz면 절반) → 명령 하나로 약 ±16 µs",
        "폐루프 TA의 처음 값은 RA 때 RAR의 TA 명령(12비트, 0~3846, 절대값)이 정하고, 그 뒤 MAC CE TA 명령이 위 표대로 상대 조정 (둘 다 같은 폐루프 몫 N_TA를 다룸)"]),
    dict(title="NTN에서의 최종 TA", lines=[
        "최종 TA = 폐루프 명령 누적 + ta-Common + UE 사전 보정 (+ 고정 offset) (38.211 4.3.1의 N_TA, N_TA,adj^common, N_TA,adj^UE)",
        "지연의 대부분(수~수십 ms)은 UE 사전 보정이 담고, 폐루프 명령은 그 뒤 남은 작은 오차(µs 단위)만 고침"])]
def put10(rows10):
    # 판정 행(위치 오차 패스의 폐루프 TA 추종, n4e)을 맨 위로. 나머지(접속 직후 TA 잔차 = L1 측정, 패스 정합 = rfsim 조건, 정적 검색)는 그 아래 근거·참고
    rows10 = sorted(rows10, key=lambda t: 0 if str(t.get("item", "")).startswith("위치 오차 패스의 폐루프 TA 추종") else 1)
    # 접속 직후 TA 잔차는 gNB L1이 잰 UE 사전 보정 정확도 → 판정 밖 참고 (판정 전에 내려야 결과와 표가 맞음)
    rows10 = [dict(t, mark="–", item="참고: " + t["item"], brief=(t.get("brief") or t["item"]) + " (참고)")
              if str(t.get("item", "")).startswith("TA 잔차") else t for t in rows10]
    mk10 = {t["mark"] for t in rows10}
    put(10, "Fail" if "✗" in mk10 else ("Partial" if "△" in mk10 else "Pass"), "MODIFY" if "✗" in mk10 else "KEEP",
        rows10, f"{RUN}: gnb_n2dbg·n7 MAC debug 로그, obs/pass_track.csv")
    V[10]["legend"] = TA_RULE
def nt10_rows(tav, tasch, srcs, hb):
    """NT-10 근거 표: 접속 직후 TA 잔차 (MAC debug), 패스 전체의 정합 (n4, 나중에 채움)"""
    unit_us = 16 * 64 / (480e3 * 4096) / (1 << MU) * 1e6
    if tav:
        n_ = sum(tav.values()); near = sum(c for v, c in tav.items() if abs(v - 31) <= 2); fr = near / n_
        r0 = crow("✓" if fr >= 0.99 else "✗", "TA 잔차 (접속 직후, MAC debug)",
                  f"gNB가 PUSCH에서 잰 TA {n_}건 중 31±2 {fr * 100:.1f}% (±{2 * unit_us:.1f} µs)"
                  f"\n분포 " + ", ".join(f"{v}: {c}" for v, c in sorted(tav.items())),
                  "MAC debug 기동 " + ", ".join(re.sub(r"^gnb_", "", g) for g in srcs),
                  "UE 사전 보정이 지연을 담아, gNB가 잰 오차는 31(조정 없음) ±2 안에 99% 이상"
                  "\n(NOTE) 측정은 접속 직후(앙각 0° 부근)", ph="n2, n7",
                  brief="TA 잔차 31±2 (사전 보정 정상)" if fr >= 0.99 else "TA 잔차 큼 (사전 보정 어긋남)")
    else:
        r0 = crow("△", "TA 잔차 (접속 직후, MAC debug)", f"MAC debug 로그에 PUSCH TA 값 없음 (TA 관련 로그 {kchk.get('ta_cmd_lines', {})})",
                  "–", "UE 사전 보정이 지연을 담아, gNB가 잰 오차는 31(조정 없음) ±2 안에 99% 이상", ph="n2, n7")
    r1 = crow("△", "패스 전체의 정합 (n4)", "n4 결과 없음 (n4 미시행 또는 패스 기록 없음)", "–",
              "RTT가 계속 바뀌어도 폐루프 명령과 UE 사전 보정이 엇갈리지 않아 상향 유지", ph="n4")
    return [r0, r1]
KOFF_DYN_RULE = [
    dict(title="이 TC가 보는 것", lines=[
        "gNB가 패스 동안 RTT에 맞춰 Koffset을 바꾸는가 (판정)",
        "참고: 바꾸지 않을 때의 비용 (머리 위에서 남는 Koffset만큼의 지연), 고정 Koffset으로의 연결 유지·접속 앙각",
        "연결 유지·접속 앙각은 rfsim에 손실이 거의 없어 동적 갱신의 필요성 판단에 쓰지 않음",
        "어느 Koffset부터 최대 RTT(앙각 0°)를 덮어 접속되는지는 NT-07 스윕에서 봄"]),
    dict(title="동적 갱신의 효과", lines=[
        "Koffset은 셀의 최대 RTT(앙각 0°)를 덮어야 하지만, 위성이 머리 위에 오면 RTT가 크게 줄어 고정 Koffset의 대부분이 기다리기만 하는 시간이 됨",
        "RTT에 맞춰 Koffset을 줄이면 상향 grant → PUSCH, PDSCH → HARQ-ACK 지연이 그만큼 짧아짐",
        "HARQ 왕복 시간도 짧아져 같은 HARQ 프로세스 수로 더 많이 보낼 수 있음 (n3a HARQ 16의 TCP DL이 n3b HARQ 32의 절반인 것도 Koffset이 HARQ 왕복을 늘린 영향)",
        "실제 채널에서 재전송이 늘면 재전송마다 Koffset만큼 지연이 붙어 고정 Koffset의 비용이 더 커짐",
        "RTT 변화가 큰 LEO에서 효과가 크고, RTT가 거의 일정한 GEO에서는 효과가 작음"])]
NT12_RULE = [
    dict(title="정적 검색 27건의 분류 (OAI ceccfc8ffa 기준)", lines=[
        dict(table=dict(head=["분류", "건수", "항목", "이유"], rows=[
            ["무관: 쓰지 않는 도구", "15", "otg_config.h의 *_DELAY", "LTE 시절 트래픽 생성기(OTG) 설정값, gNB 동작 경로에서 쓰지 않음"],
            ["무관: 설정 배열 인덱스", "4", "GNB_MINRXTXTIME_IDX, RU_END_OF_BURST_DELAY_IDX, RU_SF_AHEAD, RU_SL_AHEAD", "지연값이 아니라 설정 파라미터 표의 위치 번호"],
            ["무관: 시험·기록 도구", "3", "record_player.h DEF_SF_DELAY_READ/WRITE, sim.h CHANMODEL_FREE_DELAY", "샘플 기록·재생 도구의 µs 값, 채널 시뮬레이터 플래그"],
            ["무관: 물리계층 신호 처리", "2", "MAX_DELAY_COMP, M_DIFFERENTIAL_DELAY", "채널 추정·필터의 샘플 단위 값 (L1 소관)"],
            ["무해", "1", "rrc_gNB.c MAX_DELAYS", "PDU 세션 요청을 10 ms씩 최대 100회(1 s) 미루는 횟수 상한, NTN 재구성(수십 ms)보다 충분히 김"],
            ["표에서 판정", "2", "NR_RRC_RECONFIGURATION_DELAY_MS, NR_RRC_BWP_SWITCHING_DELAY_MS", "합쳐서 핸드오버 때 UE 송신 중지 시간 16 ms로 쓰임"]]))]),
    dict(title="이 TC의 한계", lines=[
        "정적 검색은 이름에 DELAY·RTT·AHEAD가 들어간 #define 상수만 찾음: 코드에 숫자로 바로 쓴 가정이나 다른 이름의 상수는 찾지 못함",
        "본 프로젝트 범위 밖 경로(핸드오버 등)의 상수는 참고로만 기록",
        "그래서 숨은 지상망 가정은 주로 기능 시험(NT-07·13 슬롯 시점, NT-14 롤오버, NT-19~22 RLC·PDCP 타이머, NT-23·24·27 RA·RRC 타이머, NT-11 패스 유지)에서 드러남",
        "분류는 OAI 버전이 바뀌면 다시 해야 함"])]
def nt12_rows():
    """NT-12 근거 표: 정적 검색 27건 중 RTT를 담지 않는 상수(핸드오버 때 UE 송신 중지 시간 16 ms)와 그 경로의 실행 여부, MAX_DELAYS (참고)"""
    S12 = scan.get("NT-12", [])
    if not S12: return [], ""
    smp = [x for r_ in S12 for x in r_["samples"]]
    has_rc = any("NR_RRC_RECONFIGURATION_DELAY_MS" in x for x in smp)
    # 이 경로(CU의 TransmissionActionIndicator=Stop → DU MAC 송신 중지 타이머)가 시험 중 실행됐는지: gNB 로그의 LOG_I
    nstop = 0; gl = []
    for f_ in sorted(glob.glob(f"{D}/gnb_*.log")) + sorted(glob.glob(f"{D}/gnb_*.log.gz")):
        b_ = os.path.basename(f_)
        if re.search(r"(mac|raw|stats)", b_): continue
        n_ = count_in(f_, "TransmissionActionIndicator with Stop")
        if n_: gl.append(re.sub(r"^gnb_|\.log(\.gz)?$", "", b_) + f" {n_}")
        nstop += n_
    rows_ = []
    if has_rc:
        mark_ = "✗" if nstop else "–"   # 핸드오버는 본 프로젝트 범위 밖: 실행되지 않으면 참고
        rows_.append(crow(mark_, ("" if nstop else "참고: ") + "핸드오버 때 UE 송신 중지 시간 (nr_mac_get_reconfig_delay_slots)",
            "코드 분석: CU가 송신 중지(TransmissionActionIndicator=Stop)를 지시하면 gNB MAC이 그 UE에 대한 송신을 정해진 시간 동안 멈춤 "
            "(UE가 새 설정으로 바꿀 시간)"
            "\n그 시간 = 16 ms(38.331 표 12.1-1 RRC 처리 10 ms + BWP 전환 6 ms) + 10 slot: 위성을 거치는 전달 지연은 빠져 있음"
            "\n쓰는 곳: 핸드오버 경로뿐 (rrc_gNB_mobility.c)"
            f"\n시험 중 실행 {nstop}회" + (f" ({', '.join(gl)})" if gl else " (gNB 로그 'TransmissionActionIndicator with Stop' 0건)"),
            "–",
            "송신 중지 시간 ≥ 메시지가 UE에 닿는 시간(NTN 최대 RTT/2 ≈ 9.5 ms) + UE가 새 설정으로 바꾸는 시간 (부족하면 UE가 바꾸기 전에 gNB가 송신을 다시 시작)"
            + ("\n(NOTE) 본 프로젝트는 핸드오버를 하지 않음 → 판정 대상 아님" if not nstop else "\n(NOTE) 시험 중 실행됨: 하향 지연만큼 여유 부족"),
            ph="scan",
            brief=("핸드오버 송신 중지 시간에 전달 지연 빠짐 (시험 중 실행됨)" if nstop else "핸드오버 송신 중지 시간에 전달 지연 빠짐 (프로젝트 범위 밖)")))
    else:
        rows_.append(crow("△", "핸드오버 때 UE 송신 중지 시간 (nr_mac_get_reconfig_delay_slots)", "검색 결과에 NR_RRC_RECONFIGURATION_DELAY_MS 없음 (OAI 변경 가능)", "–",
                          "송신 중지 시간 ≥ 메시지 전달 지연 + UE가 새 설정으로 바꾸는 시간\n(NOTE) 상수가 바뀌었으면 27건 분류를 다시 해야 함", ph="scan"))
    if any("MAX_DELAYS" in x for x in smp):
        rows_.append(crow("–", "참고: PDU 세션 요청 미루기 (MAX_DELAYS)", "10 ms × 최대 100회 = 1 s, PDU 세션 여러 개를 연달아 열 때만 동작", "–",
                          "(NOTE) NTN 재구성 1회(RTT + 처리, 수십 ms)보다 충분히 길어 무해. 이번 시험은 PDU 세션 1개", ph="scan",
                          brief="MAX_DELAYS 1 s 상한, 무해 (참고)"))
    todo = ("핸드오버 송신 중지 시간(16 ms)에 전달 지연 더하기: 시험 중 이 경로 실행됨" if nstop else "") if has_rc else "27건 재분류"
    return rows_, todo
def timing_svg():
    """NT-13 설명 그림: gNB·UE 시간축, RTT/2 전달, (k + Koffset) 슬롯, UE 여유 ≥ N. 색은 대시보드 CSS 변수"""
    W, X0, H2, KK = 760, 110, 120, 520            # 폭, gNB 슬롯 n 위치, RTT/2 길이(px), (k + Koffset) 길이(px)
    def panel(y, dn, up, k_, n_, cap):
        t0, t1 = X0, X0 + KK; r0, s1 = t0 + H2, t1 - H2; yg, yu = y + 46, y + 136
        ink, sub, acc, ok = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--pass)"
        T = lambda x, yy, t, a="middle", c=sub, w=400, sz=12: f'<text x="{x}" y="{yy}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
        L = lambda x1, y1, x2, y2, c=sub, w=1.2, d="": f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" style="stroke:{c};stroke-width:{w}" {d}/>'
        g = [T(8, y + 12, cap, "start", ink, 650, 13),
             L(70, yg, W - 10, yg, ink, 1.4), T(60, yg + 4, "gNB", "end", ink, 600),
             L(70, yu, W - 10, yu, ink, 1.4), T(60, yu + 4, "UE", "end", ink, 600),
             L(t0, yg - 6, t0, yg + 6, ink, 2), T(t0 - 4, yg - 10, f"슬롯 n: {dn} 송신", "start", ink),
             L(t1, yg - 6, t1, yg + 6, ink, 2), T(t1, yg - 10, f"슬롯 n + {k_} + Koffset: {up} 도착", c=ink),
             L(t0, yg, r0, yu, acc, 1.6, 'marker-end="url(#ah)"'), T((t0 + r0) / 2 - 8, (yg + yu) / 2, "RTT/2", "end", acc),
             L(s1, yu, t1, yg, acc, 1.6, 'marker-end="url(#ah)"'), T((s1 + t1) / 2 + 8, (yg + yu) / 2, "RTT/2", "start", acc),
             L(r0, yu - 6, r0, yu + 6, ink, 2), T(r0, yu + 22, f"{dn} 수신"),
             L(s1, yu - 6, s1, yu + 6, ink, 2), T(s1, yu + 22, f"{up} 송신 (TA = RTT만큼 앞당김)"),
             # gNB 축: (k + Koffset) 슬롯 / UE 축: 여유
             L(t0, yg + 16, t1, yg + 16, sub, 1, 'stroke-dasharray="4 3"'), T((t0 + t1) / 2, yg + 30, f"({k_} + Koffset) 슬롯"),
             f'<rect x="{r0}" y="{yu - 16}" width="{s1 - r0}" height="10" rx="2" style="fill:{ok};opacity:.25"/>',
             T((r0 + s1) / 2, yu - 38, "UE 준비 여유", c=ok, w=650),
             T((r0 + s1) / 2, yu - 22, f"= ({k_} + Koffset) 슬롯 − RTT ≥ {n_}", c=ok, w=650)]
        return "".join(g)
    body = (panel(0, "DCI(상향 grant)", "PUSCH", "k2", "N2", "① PUSCH: 상향 grant → PUSCH  (N2 = PUSCH 준비 시간)")
            + panel(190, "PDSCH", "HARQ-ACK", "k1", "N1", "② HARQ-ACK: PDSCH → HARQ-ACK (PUCCH)  (N1 = PDSCH 처리 시간)"))
    return (f'<svg viewBox="0 0 {W} 380" width="100%" style="max-width:{W}px;display:block;margin:6px 0 4px" role="img" '
            'aria-label="gNB와 UE 시간축에서 k + Koffset, RTT, UE 준비 여유의 관계">'
            '<defs><marker id="ah" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
            '<path d="M0,0 L10,5 L0,10 z" style="fill:var(--accent)"/></marker></defs>' + body + '</svg>')
N2_SYM = {0: 10, 1: 12, 2: 23, 3: 36}   # 38.214 표 6.4-1 PUSCH 준비 시간 N2 (UE 처리 능력 1, 심볼)
N1_SYM = {0: 13, 1: 13, 2: 20, 3: 24}   # 38.214 표 5.3-1 PDSCH 처리 시간 N1 (UE 처리 능력 1, 추가 DMRS 있는 보수적 값, 심볼)
D21 = 1   # 38.214 6.4 d2,1: PUSCH 첫 심볼이 DMRS만이 아니면 1 → Tproc,2 = (N2 + d2,1) 심볼 (d2,2 = 0: BWP 전환 없음). Tproc,1은 d1,1 = 0으로 봄
NT13_TERMS = dict(title="용어", lines=[
    "k1: PDSCH를 받은 슬롯에서 그 HARQ-ACK을 PUCCH로 보낼 때까지의 슬롯 수. RRC가 PUCCH 설정의 dl-DataToUL-ACK로 후보(최대 8개)를 주고, "
    "PDSCH를 스케줄하는 DCI가 그중 하나를 고름 (PDSCH-to-HARQ_feedback timing indicator)",
    "k2: 상향 grant(DCI)를 받은 슬롯에서 PUSCH를 보낼 때까지의 슬롯 수. RRC가 PUSCH-TimeDomainResourceAllocation 목록으로 후보를 주고, DCI가 그중 하나를 고름",
    "Koffset: NTN에서 k1·k2 뒤에 더하는 슬롯 수 (SIB19 cellSpecificKoffset). 실제 상향 시점 = 받은 슬롯 + k1(또는 k2) + Koffset",
    "RTT: UE와 gNB 사이 왕복 지연. UE는 TA = RTT만큼 상향을 미리 당겨 보냄",
    "N1: UE의 PDSCH 처리 시간 (PDSCH를 받고 HARQ-ACK을 만들기까지), N2: UE의 PUSCH 준비 시간 (DCI를 받고 PUSCH를 만들기까지)"])
NT13_RULE = [dict(title="이 TC가 보는 것", lines=[
    dict(svg=timing_svg()),
    "UE는 RTT만큼 상향을 미리 당겨 보내므로, DCI를 받고 PUSCH를 보내기까지 UE에게 남는 시간은 (k2 + Koffset) 슬롯 − RTT",
    "이 여유가 PUSCH 준비 시간 Tproc,2보다 길어야 UE가 PUSCH를 보냄 (38.214 6.4: TA 효과를 포함한 PUSCH 첫 심볼이 DCI 수신 끝에서 Tproc,2 뒤. UE 처리 능력 1·15 kHz: N2 10 + d2,1 1 = 11 심볼 ≈ 0.79 ms)",
    "HARQ-ACK도 같은 구조: k2 대신 k1(PDSCH → HARQ-ACK 슬롯 수), Tproc,2 대신 Tproc,1(PDSCH 처리 시간, 38.214 5.3·표 5.3-1, UE 처리 능력 1: 15 kHz 추가 DMRS(Demodulation Reference Signal, 복조 참조 신호) 있을 때 13 심볼 ≈ 0.93 ms)",
    "판정: rfsim 시험값 Koffset(앙각 0°의 RTT)과 설계값 Koffset(설계 최소 앙각의 RTT)에서 PUSCH 여유 ≥ Tproc,2, HARQ-ACK 여유 ≥ Tproc,1인가 (k1·k2는 후보 중 가장 작은 값)",
    "참고: n7 스윕의 Koffset별 여유와 실제 접속 결과를 나란히 보임",
    "k + Koffset 시점 계산 자체는 NT-07, 큰 offset의 롤오버는 NT-14에서 봄"])]
NT13_LAG = []; NT13_STALL = []
def nt13_rows():
    """NT-13 근거 표: PUSCH 준비 여유 = (k2 + Koffset) 슬롯 − RTT ≥ Tproc,2, HARQ-ACK 처리 여유 = (k1 + Koffset) 슬롯 − RTT ≥ Tproc,1
    (시험값·설계값 판정, n7 Koffset별 참고, 구성 범위 참고)"""
    k2s = cfg.get("k2_all") or []; k2 = min(k2s) if k2s else None
    sl = 1.0 / (1 << MU); n2 = (N2_SYM.get(MU, 10) + D21) / 14.0 * sl   # Tproc,2 (ms)
    rows_ = []
    if k2 is None:
        return [crow("△", "PUSCH 준비 여유", "k2 디코딩 없음 (obs/rrc_cfg.json)", "–", "(k2 + Koffset) 슬롯 − RTT ≥ Tproc,2", ph="n2")]
    k1s = [int(x) for x in (cfg.get("k1_set") or []) if str(x).lstrip("-").isdigit()]; k1 = min(k1s) if k1s else None
    n1 = N1_SYM.get(MU, 13) / 14.0 * sl
    for name, K_, rtt_, where in ((f"rfsim 시험값", K_RFSIM, rtt_e(0, ALT, 6377.9), "앙각 0°"),
                                  (f"설계값", K_ADOPT, rtt_e(EMIN), f"설계 최소 앙각 {EMIN:.0f}°")):
        m_ = (k2 + K_) * sl - rtt_
        rows_.append(crow(mk(m_ >= n2), f"PUSCH 준비 여유: {name} Koffset {K_}",
            f"(k2 {k2} + Koffset {K_}) × {sl:g} ms − RTT {rtt_:.2f} ms ({where}) = {m_:.2f} ms",
            f"k2 {k2}, cellSpecificKoffset {K_}",
            f"여유 ≥ Tproc,2 {n2:.2f} ms (N2 {N2_SYM.get(MU, 10)} + d2,1 {D21} 심볼, 38.214 6.4)", ph="n2",
            brief=(f"{name} Koffset {K_}: PUSCH 준비 여유 {m_:.1f} ms ≥ Tproc,2" if m_ >= n2 else f"{name} Koffset {K_}: PUSCH 준비 여유 부족 ({m_:.1f} ms)")))
        if k1 is None:
            rows_.append(crow("△", f"HARQ-ACK 처리 여유: {name} Koffset {K_}", "k1 후보 디코딩 없음 (obs/rrc_cfg.json)", f"cellSpecificKoffset {K_}",
                              f"(k1 + Koffset) 슬롯 − RTT ≥ Tproc,1 {n1:.2f} ms", ph="n2"))
            continue
        m1 = (k1 + K_) * sl - rtt_
        rows_.append(crow(mk(m1 >= n1), f"HARQ-ACK 처리 여유: {name} Koffset {K_}",
            f"(k1 {k1} + Koffset {K_}) × {sl:g} ms − RTT {rtt_:.2f} ms ({where}) = {m1:.2f} ms",
            f"k1 후보 {k1s} 중 최소 {k1}, cellSpecificKoffset {K_}",
            f"여유 ≥ Tproc,1 {n1:.2f} ms (N1 {N1_SYM.get(MU, 13)} 심볼, 38.214 5.3)", ph="n2",
            brief=(f"{name} Koffset {K_}: HARQ-ACK 처리 여유 {m1:.1f} ms ≥ Tproc,1" if m1 >= n1 else f"{name} Koffset {K_}: HARQ-ACK 처리 여유 부족 ({m1:.1f} ms)")))
    # 참고: n7 Koffset별 여유와 실제 결과
    SIORD7 = json.loads(rd("obs/si_order.json") or "{}")
    sub_ = []
    for g, c in sorted((kchk.get("by_gnb") or {}).items(), key=lambda x: x[1].get("koffset_slots") or 0):
        if not g.startswith("gnb_n7"): continue
        K_ = c.get("koffset_slots") or 0; tag_ = g.replace("gnb_", ""); ag_ = AG.get(tag_, {})
        el = num(ag_.get("elev_attach")); el = el if el is not None else num(ag_.get("elev_ra_last")) if num(ag_.get("elev_ra_last")) is not None else num(ag_.get("elev_first"))
        rtt_ = rtt_e(el if el is not None else 0, ALT, 6377.9); m_ = (k2 + K_) * sl - rtt_
        si_ = UESI.get(tag_, {})
        if c.get("attach_ok") == "0" and str(c.get("sib19_rx")) in ("0", "") and si_.get("sib1", 0) > 0 and si_.get("si", 0) == 0:
            res_ = "접속 실패: SI 기동 순서 오류로 RA 전 (여유와 무관, NT-07)"
        elif c.get("attach_ok") == "0":
            ux = uetx(tag_, g)
            stl_ = ux["stall"] and ux["gnb_stall"]
            if stl_: NT13_STALL.append(K_)
            res_ = ("접속 실패: 첫 PRACH 직후 UE·gNB가 함께 멈춤 (D가 TA보다 충분히 크지 않음: UE 상향 샘플 생성 시점 결함, NT-07). 여유 계산과 무관" if stl_ else "접속 실패")
        else:
            res_ = f"접속 성공, PUSCH {c.get('ul_n') or 0}건"
            ld_, ts_ = ue_lead(uetx(tag_, g), ag_)
            if ld_ and ts_ and ld_ < ts_:
                NT13_LAG.append(K_)
                res_ += (f"\n(NOTE) UE가 상향 샘플을 늦게 만드는 값 (D {ld_}슬롯 − TA {ts_:.1f}슬롯 < 1)."
                         " 늦은 상향 샘플을 rfsim이 받아 줘서 접속됨(w37 이하) → 실제 장비에서도 된다는 근거 아님 (NT-07, UE 결함 ②)")
        pred_ = "여유 ≥ Tproc,2 → 접속 기대" if m_ >= n2 else ("여유 < 0 → PUSCH 불가 기대" if m_ < 0 else "0 ≤ 여유 < Tproc,2 → 규격 처리 시간 조건상 준비 시간 부족")
        sub_.append((f"Koffset {K_}: 앙각 {el if el is not None else '?'}°, 여유 {m_:.2f} ms\n{res_}", f"cellSpecificKoffset {K_}", pred_))
    if sub_:
        rows_.append(crow("–", "참고: Koffset별 여유와 실측 (n7)", sub=sub_, ph="n7", brief="Koffset별 PUSCH 준비 여유 (n7, 참고)"))
    dd = max(map(int, kchk.get("dl_delta", {}) or {0: 0})); ud = max(map(int, kchk.get("ul_delta", {}) or {0: 0}))
    rows_.append(crow("–", "참고: 구성 범위", f"k1 후보 {cfg.get('k1_set')}, k2 {k2s}\n실제 최대 슬롯 차 DL {dd} / UL {ud} (= k + Koffset)", "rrc_cfg (dl-DataToUL-ACK, PUSCH TDA)",
                      "(NOTE) NTN은 k를 키우지 않고 Koffset을 더하는 방식이라 k1·k2 상한 확장은 시험하지 않음", ph="n2", brief="구성 범위 k1·k2 (참고)"))
    return rows_
def harq_flow_svg(d, R):
    """NT-15·16 흐름도: gNB·UE 사이에서 한 HARQ 번호(h)가 한 바퀴 도는 동안 주고받는 것. DL은 HARQ-ACK이 오가고, UL은 응답 없이 다음 grant의 NDI로 알림"""
    W, H, XG, XU = 470, 336, 190, 410
    ink, sub, dn, up, ok = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--partial)", "var(--pass)"
    T = lambda x, y, t, a="middle", c=sub, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def arrow(x1, y1, x2, y2, c, lab, lab2=""):
        mx, my = (x1 + x2) / 2, (y1 + y2) / 2
        mid = "dn" if c == dn else "up"
        g = [f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" style="stroke:{c};stroke-width:1.8" marker-end="url(#{mid}{d})"/>',
             T(mx, min(y1, y2) - 6, lab, c=c, w=650)]          # 화살표 위쪽 끝보다 위에 써서 선과 겹치지 않게
        if lab2: g.append(T(mx, max(y1, y2) + 16, lab2, c=c))
        return "".join(g)
    g = [T(XG, 20, "gNB", c=ink, w=700, sz=13), T(XU, 20, "UE", c=ink, w=700, sz=13),
         f'<line x1="{XG}" y1="28" x2="{XG}" y2="{H - 10}" style="stroke:{ink};stroke-width:1.4"/>',
         f'<line x1="{XU}" y1="28" x2="{XU}" y2="{H - 10}" style="stroke:{ink};stroke-width:1.4"/>']
    if d == "DL":
        g += [arrow(XG, 52, XU, 80, dn, "DCI 1_1 + PDSCH", "HARQ 번호 h, NDI"),
              T(XU - 8, 124, "k1 + Koffset 슬롯 뒤 응답", "end"),
              arrow(XU, 152, XG, 180, up, "HARQ-ACK / NACK (PUCCH)", "번호 h의 결과를 직접 알림"),
              f'<rect x="{XG - 100}" y="208" width="200" height="38" rx="4" style="fill:var(--sunk);stroke:{sub}"/>',
              T(XG, 224, "ACK → 번호 h에 새 데이터", c=ink), T(XG, 240, "NACK → 번호 h로 재전송", c=ink),
              arrow(XG, 268, XU, 296, dn, "번호 h를 다시 쓰는 PDSCH", "NDI 바뀜 = 새 데이터, 그대로 = 재전송")]
    else:
        g += [arrow(XG, 52, XU, 80, dn, "DCI 0_1 (상향 grant)", "HARQ 번호 h, NDI"),
              T(XU - 8, 124, "k2 + Koffset 슬롯 뒤 송신", "end"),
              arrow(XU, 152, XG, 180, up, "PUSCH (번호 h의 데이터)"),
              f'<rect x="{XG - 100}" y="208" width="200" height="38" rx="4" style="fill:var(--sunk);stroke:{sub}"/>',
              T(XG, 224, "PUSCH 디코딩 성공/실패", c=ink), T(XG, 240, "따로 ACK을 보내지 않음", c=ink),
              arrow(XG, 268, XU, 296, dn, "번호 h를 다시 쓰는 DCI 0_1", "NDI 바뀜 = 새 데이터, 그대로 = 재전송"),
              T(XU + 8, 206, "결과를 모름:", "start", ink), T(XU + 8, 222, "다음 grant까지", "start", ink), T(XU + 8, 238, "버퍼에 보관", "start", ink)]
    BX = XG - 112   # 번호 h가 묶이는 구간 (gNB 쪽 괄호)
    g += [f'<line x1="{BX}" y1="52" x2="{BX}" y2="268" style="stroke:{ok};stroke-width:2"/>',
          f'<line x1="{BX - 6}" y1="52" x2="{BX + 6}" y2="52" style="stroke:{ok};stroke-width:2"/>',
          f'<line x1="{BX - 6}" y1="268" x2="{BX + 6}" y2="268" style="stroke:{ok};stroke-width:2"/>',
          T(BX - 8, 146, "번호 h", "end", ok, 650), T(BX - 8, 162, "묶임", "end", ok, 650), T(BX - 8, 178, f"≈{R}슬롯+", "end", ok),
          T((XG + XU) / 2, H - 4, "그 사이 다른 데이터는 다른 번호로 (오른쪽 그림)", c=sub, sz=11)]
    W2 = XU + (120 if d == "UL" else 30)
    return (f'<svg viewBox="0 0 {W2} {H}" width="100%" style="max-width:{W2}px;height:auto;display:block" role="img" '
            f'aria-label="{"하향" if d == "DL" else "상향"} HARQ 한 번호의 흐름">'
            f'<defs><marker id="dn{d}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{dn}"/></marker>'
            f'<marker id="up{d}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{up}"/></marker></defs>'
            + "".join(g) + '</svg>')
def harq_svg(d, R):
    """NT-15·16 그림: 슬롯마다 어느 HARQ 번호로 보내는가. 위 = 16개(왕복 R 슬롯 동안 16 슬롯만 보내고 쉼), 아래 = 32개(계속 보냄)"""
    NS, X0, SW, SH = 44, 112, 13, 22          # 그릴 슬롯 수, 시작 x, 슬롯 폭, 높이
    W = X0 + NS * SW + 20
    ink, sub, acc = "var(--ink)", "var(--ink3)", "var(--accent)"
    T = lambda x, y, t, a="middle", c=sub, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def row(y, n, label):
        g = [T(X0 - 10, y + 15, label, "end", ink, 600)]
        for k in range(NS):
            x = X0 + k * SW
            # n개로 보낼 수 있는 슬롯: 처음 n 슬롯, 그 뒤로는 왕복 R마다 결과가 돌아온 번호부터 다시 씀
            busy = (k % R) < n if n < R else True
            pid = (k % R) if n < R else (k % n)
            if busy and n < R and k == R:   # 번호 0의 결과가 NACK이었다면: 같은 번호 0으로 재전송
                g.append(f'<rect x="{x + 1}" y="{y}" width="{SW - 2}" height="{SH}" rx="2" style="fill:var(--fail);opacity:.85"/>')
                g.append(T(x + 2, y - 6, ("NACK이면" if d == "DL" else "복호 실패면") + " 같은 번호 0으로 재전송", "start", "var(--fail)", 600, 11))
                g.append(T(x + SW / 2, y + SH + 12, "0", sz=9))
            elif busy:
                first = k < n   # 처음 쓰는 번호는 진하게, 결과가 돌아와 다시 쓰는 번호는 옅게
                g.append(f'<rect x="{x + 1}" y="{y}" width="{SW - 2}" height="{SH}" rx="2" style="fill:{acc};opacity:{0.85 if first else 0.4}"/>')
                if pid in (0, n - 1) and (first or (n < R and R < k < R + n)): g.append(T(x + SW / 2, y + SH + 12, str(pid), sz=9))
            else:
                g.append(f'<rect x="{x + 1.5}" y="{y + 0.5}" width="{SW - 3}" height="{SH - 1}" rx="2" style="fill:none;stroke:{sub};stroke-dasharray:2 2"/>')
        if n < R:
            g.append(T(X0 + (n + R) / 2 * SW, y + SH / 2 + 4, "쉼", c=sub, sz=11))
        return "".join(g)
    up = "HARQ-ACK이" if d == "DL" else "PUSCH 결과가"
    xr = X0 + R * SW
    body = (row(40, 16, "HARQ 16개") + row(110, 32, "HARQ 32개")
            + f'<line x1="{X0}" y1="20" x2="{xr}" y2="20" style="stroke:{ink};stroke-width:1.2" marker-end="url(#ah2)"/>'
            + T((X0 + xr) / 2, 15, f"번호 0의 왕복: 보낸 뒤 {up} 돌아와 다시 쓸 수 있을 때까지 약 {R} 슬롯", c=ink, w=600)
            + f'<line x1="{xr}" y1="24" x2="{xr}" y2="148" style="stroke:{ink};stroke-width:1;stroke-dasharray:4 3"/>'
            + T(X0 + NS * SW / 2, 172, "칸 하나 = 슬롯 하나 · 칸 아래 숫자 = HARQ 번호", c=sub)
            + T(X0 + NS * SW / 2, 189, "진한 칸 = 새 번호로 보냄 · 옅은 칸 = " + ("ACK이 온" if d == "DL" else "복호에 성공한") + " 번호에 새 데이터", c=sub)
            + T(X0 + NS * SW / 2, 206, "빨간 칸 = " + ("NACK이 온" if d == "DL" else "복호에 실패한") + " 번호로 재전송 · 점선 칸 = 쉼", c=sub))
    return (f'<svg viewBox="0 0 {W} 214" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px 0 4px" role="img" '
            f'aria-label="HARQ 프로세스 16개와 32개일 때 슬롯 사용 비교">'
            '<defs><marker id="ah2" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
            f'<path d="M0,0 L10,5 L0,10 z" style="fill:{ink}"/></marker></defs>' + body + '</svg>')
def harq_rule(d):
    """NT-15·16 표 아래 설명: DL·UL HARQ 동작과 프로세스가 모자라는 이유 (그림 포함)"""
    k1s = cfg.get("k1_set") or []; k2s = cfg.get("k2_all") or []
    if d == "DL":
        R = (min(k1s) if k1s else 6) + K_RFSIM
        rt = (f"k1({min(k1s)}~{max(k1s)}) + Koffset {K_RFSIM} + gNB 처리 = 약 {min(k1s) + K_RFSIM}~{max(k1s) + K_RFSIM} 슬롯 이상" if k1s
              else f"k1 + Koffset {K_RFSIM} + gNB 처리")
        return [dict(title="하향(DL) HARQ와 프로세스 수", lines=[
            dict(svgs=[harq_flow_svg("DL", R), harq_svg("DL", R)]),
            "하향 HARQ: gNB가 PDSCH를 보내면 UE가 k1 + Koffset 슬롯 뒤 PUCCH로 HARQ-ACK을 보냄. "
            "결과를 기다리는 동안 다른 데이터는 다른 번호로 보내고, 결과가 온 뒤 그 번호를 다시 쓸 때 ACK이었으면 새 데이터, NACK이었으면 재전송 (DCI의 NDI로 구분)",
            f"그래서 한 번호는 PDSCH를 보낸 때부터 HARQ-ACK을 받아 처리할 때까지 묶임: {rt}",
            "재전송은 반드시 같은 번호로 보냄: 번호는 순서가 아니라 받는 쪽 버퍼 칸의 이름이고, 실패한 수신분을 그 칸에 두었다가 재전송과 합쳐 복호함",
            "NDI(New Data Indicator): DCI의 1비트. 같은 번호에서 직전 값과 다르면 새 데이터, 같으면 재전송 (값 0·1 자체에는 뜻이 없음)",
            "16개면 그 왕복 동안 16 슬롯만 보내고 나머지는 쉼 (그림 위), 32개면 왕복보다 번호가 많아 쉬지 않고 보냄 (그림 아래)",
            "지상망은 왕복이 몇 슬롯이라 16개(Rel-15 최대)로 충분",
            "Rel-17: 최대 32개 (RRC nrofHARQ-ProcessesForPDSCH-v1700 = n32, 하향 DCI 1_1의 HARQ 번호 필드 5비트)"])]
    R = (min(k2s) if k2s else 6) + K_RFSIM
    rt = f"k2({min(k2s)}) + Koffset {K_RFSIM} + gNB 처리 = 약 {min(k2s) + K_RFSIM} 슬롯 이상" if k2s else f"k2 + Koffset {K_RFSIM} + gNB 처리"
    return [dict(title="상향(UL) HARQ와 프로세스 수", lines=[
        dict(svgs=[harq_flow_svg("UL", R), harq_svg("UL", R)]),
        "상향 HARQ: gNB가 grant를 보내면 UE가 k2 + Koffset 슬롯 뒤 PUSCH를 보냄. NR 상향에는 따로 ACK이 없고, "
        "gNB가 그 번호를 다시 쓰는 grant의 NDI(새 데이터 표시) 비트로 새 데이터인지 재전송인지 알림. 그 사이 다른 grant는 다른 번호로 줌",
        f"그래서 한 번호는 grant를 보낸 때부터 그 PUSCH를 받아 결과를 낼 때까지 묶임: {rt}",
        "UE는 그 번호의 다음 grant를 받을 때까지 보낸 데이터를 버퍼에 들고 있음 (재전송 대비). 재전송은 반드시 같은 번호로 함",
        "NDI(New Data Indicator): DCI의 1비트. 같은 번호에서 직전 값과 다르면 새 데이터, 같으면 재전송 (값 0·1 자체에는 뜻이 없음). 상향에서는 NDI가 바뀌는 것 자체가 UE에게 ACK 역할",
        "16개면 그 왕복 동안 16 슬롯만 상향을 줄 수 있고 나머지는 쉼 (그림 위), 32개면 쉬지 않음 (그림 아래)",
        "Rel-17: 최대 32개 (RRC nrofHARQ-ProcessesForPUSCH-r17 = n32, 상향 DCI 0_1의 HARQ 번호 필드 5비트)"])]
def nt1516_rows(d, a, b, hv, skip):
    """NT-15·16 근거 표: 32 HARQ 사용(n3b, 판정), 기본 16(n3a)·처리율 비교·조기 재사용(참고)"""
    key = "nrofHARQ-ProcessesForPDSCH-v1700" if d == "DL" else "nrofHARQ-ProcessesForPUSCH-r17"
    def tp(tag, k):
        v = thr(tag, k); return f"{v[0]:.1f} Mbps" if v else "?"
    rows_ = []
    if b:
        ok32 = len(b) >= 32
        rows_.append(crow(mk(ok32), "32 HARQ 사용 (n3b)", f"사용 PID {len(b)}개 (0~{max(b)})\nRRC 구성 n{hv or '?'}",
                          f"gnb_ntn_harq32.conf ({key} = n32)", "RRC로 n32를 알리고, 실제로 PID 32개를 모두 씀", ph="n3",
                          brief=f"32 HARQ 사용 (PID {len(b)}개)" if ok32 else f"32 HARQ 미사용 (PID {len(b)}개)"))
    else:
        rows_.append(crow("✗" if skip.startswith("no_key") else "△", "32 HARQ 사용", "32 HARQ conf 키 없음 (" + skip + ")" if skip else "n3b 미시행",
                          f"{key}", "RRC로 n32를 알리고, 실제로 PID 32개를 모두 씀", ph="n3",
                          brief="32 HARQ conf 키 없음" if skip.startswith("no_key") else "32 HARQ 미시행"))
    rows_.append(crow("–", "참고: 기본 16 HARQ (n3a)", f"사용 PID {len(a)}개", "gnb_ntn.conf (기본)", "(NOTE) Rel-15 최대 16개", ph="n3",
                      brief=f"기본 HARQ {len(a)}개 (참고)"))
    if b:
        t_ = "tcp_dl" if d == "DL" else "tcp_ul"; u_ = "udp_dl" if d == "DL" else "udp_ul"
        ta, tb = thr("n3a", t_), thr("n3b", t_); ua, ub = thr("n3a", u_), thr("n3b", u_)
        ratio = f" (×{tb[0] / ta[0]:.1f})" if ta and tb and ta[0] else ""
        rows_.append(crow("–", "참고: 처리율 비교 (n3a 16개 → n3b 32개)",
            f"TCP {d}: {tp('n3a', t_)} → {tp('n3b', t_)}{ratio}"
            + f"\nUDP {d}: {tp('n3a', u_)} → {tp('n3b', u_)}" + (f" (손실 {ua[1]:.1f}% → {ub[1]:.1f}%)" if ua and ub else ""),
            "UDP 40 Mbit/s 고정 송신, TCP 제한 없음 (각 20 s, wall)",
            "HARQ 프로세스가 부족해 비어 있던 슬롯을 32개가 채워 처리율이 늘어남", ph="n3",
            brief=f"TCP {d} {tp('n3a', t_)} → {tp('n3b', t_)} (참고)"))
    hr = (kchk.get("harq_reuse") or {}).get(d)
    fb = "HARQ-ACK" if d == "DL" else "PUSCH"
    exp_r = (f"같은 번호는 직전 송신의 {fb} 슬롯이 지난 뒤에만 다시 씀 (결과 전에 쓰면 재전송할 데이터를 덮어씀)")
    if hr:
        rows_.append(crow(mk(hr["bad"] == 0), "결과 전 같은 번호 재사용 (MAC debug)",
            f"같은 번호의 연속 송신 {hr['pairs']}쌍 중 결과 전 재사용 {hr['bad']}건"
            f"\n다음 송신까지 간격: {fb} 슬롯 뒤 최소 {hr['min_gap']} / 중앙 {hr['med_gap']} 슬롯",
            "MAC debug 기동 " + ", ".join(re.sub(r"^gnb_", "", g) for g in hr["gnbs"]) + " (기본 HARQ 16)", exp_r, ph="n2, n7",
            brief="결과 전 같은 번호 재사용 없음" if hr["bad"] == 0 else f"결과 전 같은 번호 재사용 {hr['bad']}건"))
    else:
        rows_.append(crow("–", "참고: 결과 전 같은 번호 재사용", "직접 지표 없음 (" + ("MAC debug 상향 기록에 HARQ 번호 없음" if d == "UL" else "MAC debug 기록 없음") + ")",
                          "–", exp_r, ph="n2, n7", brief="결과 전 같은 번호 재사용: 지표 없음 (참고)"))
    mk_ = {t["mark"] for t in rows_}
    res_ = "Fail" if "✗" in mk_ else ("Partial" if "△" in mk_ else "Pass")
    return rows_, res_, ("ADD" if skip.startswith("no_key") else "MODIFY") if "✗" in mk_ else ("" if "△" in mk_ else "KEEP")
def harq_off_cmp(m):
    """NT-17 비교 (실측 왼쪽, 기대 동작 오른쪽): 칸마다 흐름 그림 + 설명 목록. 실측 칸은 데이터대로 그려서,
    패치 뒤 다시 돌리면 실측이 기대 동작과 같은 모양이 됨. 대시보드가 두 칸을 같은 너비로 나란히 놓음"""
    PW, BW, BH, GAP = 380, 176, 26, 12
    ink, sub = "var(--ink)", "var(--ink3)"
    sty = dict(ok=("var(--pass-bg)", "var(--pass)"), bad=("var(--fail-bg)", "var(--fail)"), n=("var(--sunk)", "var(--line)"))
    T = lambda x, y, t, a="middle", c=sub, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def box(cx, y, t, k, bw=None):
        f, st = sty[k]; bw = bw or BW
        return (f'<rect x="{cx - bw / 2}" y="{y}" width="{bw}" height="{BH}" rx="4" style="fill:{f};stroke:{st};stroke-width:1.2"/>'
                + T(cx, y + 17, t, c=ink if k != "bad" else "var(--fail)", w=500 if k != "n" else 400))
    down = lambda cx, y1, y2: f'<line x1="{cx}" y1="{y1}" x2="{cx}" y2="{y2}" style="stroke:{sub};stroke-width:1.2" marker-end="url(#ahk)"/>'
    def chain(cx, y0, items):
        g, y = [], y0
        for n_, (t, k) in enumerate(items):
            if n_: g.append(down(cx, y - GAP, y - 1))
            g.append(box(cx, y, t, k)); y += BH + GAP
        return "".join(g), y
    def panel(title, dl, ul, H):
        cxa, cxb, top = 92, 288, 92
        g = [T(PW / 2, 18, title, c=ink, w=700, sz=13),
             box(PW / 2, 30, "disable_harq: 하향 HARQ 피드백 끔", "n", 250),
             f'<path d="M{PW / 2} {30 + BH} V68 H{cxa} V{top - 1}" style="fill:none;stroke:{sub};stroke-width:1.2" marker-end="url(#ahk)"/>',
             f'<path d="M{PW / 2} 68 H{cxb} V{top - 1}" style="fill:none;stroke:{sub};stroke-width:1.2" marker-end="url(#ahk)"/>',
             T(cxa + 8, 84, "하향", "start", ink, 650), T(cxb + 8, 84, "상향", "start", ink, 650)]
        a_, _ = chain(cxa, top, dl); b_, _ = chain(cxb, top, ul)
        return (f'<svg viewBox="0 0 {PW} {H}" width="100%" style="max-width:{PW + 40}px;height:auto;display:block;margin:0 auto" role="img" aria-label="{title}">'
                '<defs><marker id="ahk" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto">'
                f'<path d="M0,0 L10,5 L0,10 z" style="fill:{sub}"/></marker></defs>' + "".join(g + [a_, b_]) + '</svg>')
    dl_act = [("UE: HARQ-ACK 안 보냄", "ok") if m["skipped"] else ("UE: HARQ-ACK 생략 흔적 없음", "bad"),
              ("gNB: 하향 재전송 없음", "ok") if m["dl_rtx"] == 0 else (f"gNB: 하향 재전송 {m['dl_rtx']}건", "bad"),
              ("RLC가 복구 (NT-18)", "n")]
    if m["ul_bad"]:
        ul_act = [("PUSCH 실패를 안 셈", "bad"), ("UL BLER 갱신 안 됨", "bad"),
                  (f"UL MCS {m['ulmcs']}까지 상승" if m["ulmcs"] is not None else "UL MCS 과상승", "bad"), ("PUSCH 조용히 손실", "bad")]
    else:
        ul_act = [("PUSCH 실패를 셈", "ok"), ("UL BLER 갱신", "ok"), ("UL MCS가 SNR을 따라감", "ok")]
    ul_act += [("SRB1 RLC 최대 재전송", "bad"), ("RLF → RRC 재수립", "bad")] if m["rlf"] else [("연결 유지", "ok")]
    dl_exp = [("UE: HARQ-ACK 안 보냄", "ok"), ("gNB: 하향 재전송 없음", "ok"), ("RLC가 복구 (NT-18)", "n")]
    ul_exp = [("PUSCH 실패를 셈", "ok"), ("UL BLER 갱신", "ok"), ("UL MCS가 SNR을 따라감", "ok"), ("연결 유지", "ok")]
    H = 92 + (BH + GAP) * max(len(ul_act), len(ul_exp), 3) - GAP + 8      # 두 칸 그림 높이를 같게
    if m["ul_bad"]:
        head, tone = "왜 이렇게 됐나 (코드 확인: gNB MAC, L2)", "fail"
        left = ["disable_harq이면 handle_nr_ul_harq()가 PUSCH CRC 결과를 보지 않고 return → 실패가 오류·UL BLER에 잡히지 않음 (gNB_scheduler_ulsch.c)",
                (f"BLER이 늘 0으로 보여 MCS를 계속 올려 상한({m['ulmcs']})에 머묾" if m["ulmcs"] is not None else "BLER이 늘 0으로 보여 MCS를 계속 올림"),
                "post_process_ulsch()가 HARQ 번호를 결과 전에 반납(finish_nr_ul_harq) → 그 번호의 다음 grant는 새 데이터(NDI 바뀜) → UE는 성공으로 알고 버림",
                "RLC가 다시 보내도 같은 높은 MCS로 나가 또 사라짐"]
    elif m["rlf"]:
        head, tone = "실측 해석", "fail"
        left = ["상향 링크 adaptation은 기대대로 동작", "연결 끊김은 다른 원인: UE·gNB 로그 확인 필요"]
    else:
        head, tone = "실측 해석", "pass"
        left = ["기대 동작과 같음"]
    right = ["MCS를 올리다 PUSCH 복호에 실패하면 gNB가 실패를 세고 MCS를 낮춤",
             "상향 재전송은 선택: 위성 RTT 동안 HARQ 번호가 묶이지 않게 재전송을 안 하더라도, 실패는 셈해야 MCS가 내려옴 (재전송까지 하면 RLC 부담도 줄어듦)",
             "그래서 MCS가 SNR이 받쳐 주는 한계 근처에 머묾" + (f" (n3a 중앙값 {m['med_a']})" if m.get("med_a") not in (None, "?") else "")]
    return dict(cmp=dict(left=dict(svg=panel("실측 (n3c)", dl_act, ul_act, H), head=head, tone=tone, lines=left),
                         right=dict(svg=panel("기대 동작", dl_exp, ul_exp, H), head="이렇게 동작해야 함", tone="pass", lines=right)))
def la_flow_svg():
    """상향 링크 adaptation 순서도 (OAI gNB, BLER 기반)"""
    W, H = 760, 230
    ink, sub = "var(--ink)", "var(--ink3)"
    T = lambda x, y, t, a="middle", c=ink, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def bx(x, y, w, t, k="n", t2=""):
        f, st = {"n": ("var(--sunk)", "var(--line)"), "q": ("var(--accent-bg)", "var(--accent)"), "up": ("var(--pass-bg)", "var(--pass)"),
                 "dn": ("var(--fail-bg)", "var(--fail)")}[k]
        r = 13 if k == "q" else 4
        return (f'<rect x="{x}" y="{y}" width="{w}" height="{40 if t2 else 28}" rx="{r}" style="fill:{f};stroke:{st};stroke-width:1.2"/>'
                + T(x + w / 2, y + 18, t, w=500) + (T(x + w / 2, y + 33, t2, c=sub, sz=11) if t2 else ""))
    A = lambda x1, y1, x2, y2, lab="", la="middle", lx=None, ly=None: (
        f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" style="stroke:{sub};stroke-width:1.2" marker-end="url(#ahl)"/>'
        + (T(lx if lx is not None else (x1 + x2) / 2, ly if ly is not None else (y1 + y2) / 2 - 5, lab, la, sub, 400, 11) if lab else ""))
    g = [bx(10, 20, 150, "PUSCH 복호", "n", "성공 / 실패를 셈"),
         A(160, 40, 198, 40),
         bx(200, 20, 160, "구간마다 UL BLER 계산", "n", "= 실패 ÷ 전체"),
         A(360, 40, 398, 40),
         bx(400, 26, 150, "BLER < 목표 하한?", "q"),
         A(550, 40, 598, 40, "예"),
         bx(600, 26, 150, "MCS 한 단계 올림", "up"),
         A(475, 54, 475, 92, "아니오", "start", 481, 77),
         bx(400, 94, 150, "BLER > 목표 상한?", "q"),
         A(550, 108, 598, 108, "예"),
         bx(600, 94, 150, "MCS 한 단계 내림", "dn"),
         A(475, 122, 475, 160, "아니오", "start", 481, 145),
         bx(400, 162, 150, "MCS 그대로", "n"),
         # 다음 PUSCH로 돌아감
         f'<path d="M675 54 V72 H740 V200 H85 V61" style="fill:none;stroke:{sub};stroke-width:1.2;stroke-dasharray:4 3" marker-end="url(#ahl)"/>',
         f'<path d="M675 122 V140 H740" style="fill:none;stroke:{sub};stroke-width:1.2;stroke-dasharray:4 3"/>',
         f'<path d="M475 190 V200" style="fill:none;stroke:{sub};stroke-width:1.2;stroke-dasharray:4 3"/>',
         T(300, 216, "바뀐 MCS로 다음 PUSCH를 보냄 (반복)", c=sub, sz=11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px 0 4px" role="img" aria-label="상향 링크 adaptation 순서도">'
            '<defs><marker id="ahl" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto">'
            f'<path d="M0,0 L10,5 L0,10 z" style="fill:{sub}"/></marker></defs>' + "".join(g) + '</svg>')
def rlf_flow_svg():
    """SRB1 메시지가 계속 사라질 때 RLF까지의 흐름"""
    W, H = 760, 110
    ink, sub = "var(--ink)", "var(--ink3)"
    T = lambda x, y, t, c=ink, w=500, sz=12: f'<text x="{x}" y="{y}" text-anchor="middle" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def bx(x, w, t, t2, k="n"):
        f, st = {"n": ("var(--sunk)", "var(--line)"), "bad": ("var(--fail-bg)", "var(--fail)")}[k]
        return (f'<rect x="{x}" y="40" width="{w}" height="42" rx="4" style="fill:{f};stroke:{st};stroke-width:1.2"/>'
                + T(x + w / 2, 58, t, "var(--fail)" if k == "bad" else ink) + T(x + w / 2, 74, t2, sub, 400, 11))
    A = lambda x1, x2: f'<line x1="{x1}" y1="61" x2="{x2}" y2="61" style="stroke:{sub};stroke-width:1.2" marker-end="url(#ahr)"/>'
    g = [bx(0, 150, "① SRB1 메시지 손실", "PUSCH에서 사라짐"), A(150, 178),
         bx(180, 160, "② RLC가 다시 보냄", "빠진 번호를 알고 재전송"), A(340, 368),
         bx(370, 170, "③ 최대 횟수 도달", "maxRetxThreshold", "bad"), A(540, 568),
         bx(570, 90, "④ RLF 선언", "무선 링크 실패", "bad"), A(660, 678),
         bx(680, 80, "⑤ 재수립", "RRC 재수립", "bad"),
         f'<path d="M300 40 V22 H220 V38" style="fill:none;stroke:{sub};stroke-width:1.2;stroke-dasharray:4 3" marker-end="url(#ahr)"/>',
         T(260, 16, "또 사라지면 다시 (반복)", sub, 400, 11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px 0 4px" role="img" aria-label="SRB1 손실에서 RLF까지">'
            '<defs><marker id="ahr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto">'
            f'<path d="M0,0 L10,5 L0,10 z" style="fill:{sub}"/></marker></defs>' + "".join(g) + '</svg>')
def rlc_arq_svg():
    """NT-18 순서도: RLC AM 재전송(ARQ)과 타이머. 보내는 RLC ↔ 받는 RLC, PDU 하나가 사라졌을 때"""
    W, H, XS, XR = 760, 480, 232, 528
    ink, sub, acc, up, bad, ok = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--partial)", "var(--fail)", "var(--pass)"
    T = lambda x, y, t, a="middle", c=ink, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def ar(x1, y1, x2, y2, c, lab, lab2="", dash=False, cross=False):
        g = [f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" style="stroke:{c};stroke-width:1.7{";stroke-dasharray:5 4" if dash else ""}"'
             + ("" if cross else f' marker-end="url(#{"ra" if c == acc else "rb"})"') + '/>',
             T((x1 + x2) / 2, min(y1, y2) - 6, lab, c=c, w=600)]
        if lab2: g.append(T((x1 + x2) / 2, max(y1, y2) + 15, lab2, c=c))
        if cross:
            g.append(T(x2 + 8, y2 + 5, "×", "start", bad, 700, 18))
        return "".join(g)
    def note(x, y, w, lines, side="s", k="n"):   # 세로선 옆 상자 (타이머·판단)
        f, st = {"n": ("var(--sunk)", "var(--line)"), "t": ("var(--accent-bg)", acc), "bad": ("var(--fail-bg)", bad), "ok": ("var(--pass-bg)", ok)}[k]
        h = 8 + 15 * len(lines)
        x0 = x - w - 10 if side == "s" else x + 10
        return (f'<rect x="{x0}" y="{y}" width="{w}" height="{h}" rx="4" style="fill:{f};stroke:{st};stroke-width:1.1"/>'
                + "".join(T(x0 + w / 2, y + 16 + 15 * i, t, c=ink if k != "bad" else bad, sz=11.5) for i, t in enumerate(lines)))
    g = [T(XS, 18, "gNB RLC (하향 송신)", w=700, sz=13), T(XR, 18, "UE RLC (하향 수신)", w=700, sz=13),
         f'<line x1="{XS}" y1="26" x2="{XS}" y2="{H - 8}" style="stroke:{ink};stroke-width:1.4"/>',
         f'<line x1="{XR}" y1="26" x2="{XR}" y2="{H - 8}" style="stroke:{ink};stroke-width:1.4"/>',
         # ① 보냄
         ar(XS, 50, XR, 66, acc, "PDU SN 5"),
         ar(XS, 92, XR - 70, 104, acc, "PDU SN 6", "UE RLC가 버림 (n8f 손실 주입)", dash=True, cross=True),
         ar(XS, 144, XR, 160, acc, "PDU SN 7 (poll 켬)"),
         note(XS, 128, 210, ["규칙에 따라 poll을 켬 (예: 버퍼의", "마지막 PDU) · SN 6 손실은 모름", "→ t-PollRetransmit 시작"], "s", "t"),
         # ② 받는 쪽이 빠진 번호를 알아챔
         note(XR, 166, 210, ["SN 5 다음에 SN 7 → SN 6이 빔", "t-Reassembly 시작", "(늦게 올 수도 있어 잠시 기다림)"], "r", "t"),
         note(XR, 226, 210, ["poll을 받았거나 t-Reassembly 끝", "→ STATUS 보냄 (t-StatusProhibit", "동안은 연달아 못 보냄)"], "r", "t"),
         # ③ STATUS
         ar(XR, 292, XS, 310, up, "STATUS: SN 7까지 받음, SN 6 빠짐 (NACK)", "상향 PUSCH로 감 · NT-17 결함이 끼어드는 곳"),
         note(XS, 312, 210, ["SN 6 다시 보냄", "RETX_COUNT: 처음 다시 보낼 때 0, 그 뒤 +1"], "s", "n"),
         ar(XS, 356, XR, 372, acc, "PDU SN 6 재전송"),
         # ④ 판단
         note(XS, 384, 210, ["RETX_COUNT = maxRetxThreshold", "→ RRC에 알림 → RRC가 RLF 선언"], "s", "bad"),
         note(XR, 384, 210, ["받으면 STATUS로 ACK", "→ 보내는 쪽은 SN 6을 지움"], "r", "ok"),
         # t-PollRetransmit 만료 경로
         note(XS, 430, 210, ["STATUS가 안 오고 t-PollRetransmit이", "끝나면 → poll을 다시 실어 보냄"], "s", "t"),
         T((XS + XR) / 2, 444, "STATUS 한 번 = 왕복 1회 (NTN: RTT 수십 ms)", "middle", sub, 400, 11),
         T((XS + XR) / 2, 460, "→ 타이머가 RTT보다 길어야 함 (NT-19·20)", "middle", sub, 400, 11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="RLC AM 재전송과 타이머 순서도">'
            f'<defs><marker id="ra" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{acc}"/></marker>'
            f'<marker id="rb" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{up}"/></marker></defs>'
            + "".join(g) + '</svg>')
def rlc_timer_svg(tr, tharq, tp, rtt, sdelay):
    """NT-20 그림: 시간축 위에 ① t-Reassembly vs. HARQ 재전송, ② t-PollRetransmit vs. STATUS 도착"""
    tmax = max(tharq, sdelay, tp, tr) * 1.12 + 5
    W, X0, X1 = 760, 150, 735
    xs = lambda t: X0 + (X1 - X0) * t / tmax
    ink, sub, acc, ok, bad, wa = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--pass)", "var(--fail)", "var(--partial)"
    T = lambda x, y, t, a="middle", c=ink, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def bar(y, t1, t2, c, lab, op=.28):
        return (f'<rect x="{xs(t1)}" y="{y}" width="{xs(t2) - xs(t1)}" height="18" rx="3" style="fill:{c};opacity:{op};stroke:{c}"/>'
                + T(xs(t1) + 6, y + 13, lab, "start", ink, 500, 11.5))
    def mark(t, y1, y2, c, lab, la="middle", ly=None):
        return (f'<line x1="{xs(t)}" y1="{y1}" x2="{xs(t)}" y2="{y2}" style="stroke:{c};stroke-width:2"/>'
                + T(xs(t) + (4 if la == "start" else -4 if la == "end" else 0), ly if ly is not None else y2 + 14, lab, la, c, 650, 11.5))
    def axis(y):
        g = [f'<line x1="{X0}" y1="{y}" x2="{X1}" y2="{y}" style="stroke:{sub};stroke-width:1"/>']
        step = 20 if tmax > 80 else 10
        for t in range(0, int(tmax) + 1, step):
            g.append(f'<line x1="{xs(t)}" y1="{y}" x2="{xs(t)}" y2="{y + 4}" style="stroke:{sub}"/>' + T(xs(t), y + 16, f"{t}", c=sub, sz=10.5))
        g.append(T(X1, y + 30, "ms", "end", sub, 400, 10.5))
        return "".join(g)
    # ① 받는 쪽
    g = [T(8, 20, "① 받는 RLC: t-Reassembly vs. HARQ 재전송", "start", ink, 700, 13),
         T(X0 - 10, 52, "HARQ 재전송", "end", sub, 400, 11.5), bar(40, 0, tharq, acc, f"SN 6이 아래층 HARQ에서 재전송 중 (최대 {tharq:.0f} ms)"),
         T(X0 - 10, 80, "t-Reassembly", "end", sub, 400, 11.5), bar(68, 0, tr, bad if tr < tharq else ok, f"{tr:g} ms"),
         f'<line x1="{xs(tharq)}" y1="32" x2="{xs(tharq)}" y2="96" style="stroke:{ok};stroke-width:2"/>',
         T(xs(tharq) - 4, 32, "SN 6 도착 (HARQ 성공)", "end", ok, 650, 11.5)]
    if tr < tharq:
        g.append(mark(tr, 64, 96, bad, "만료 → NACK (불필요한 RLC 재전송)", "start", 112))
    g.append(axis(120))
    # ② 보내는 쪽
    y2 = 176
    vline = lambda t, ya, yb, c, dash=False: (f'<line x1="{xs(t)}" y1="{ya}" x2="{xs(t)}" y2="{yb}" style="stroke:{c};stroke-width:2'
                                              + (';stroke-dasharray:5 4' if dash else '') + '"/>')
    by = y2 + 30                                   # 막대 위치
    g += [T(8, y2, "② 보내는 RLC: t-PollRetransmit vs. STATUS 도착", "start", ink, 700, 13),
          T(X0 - 10, by + 13, "t-PollRetransmit", "end", sub, 400, 11.5), bar(by, 0, tp, ok if tp >= sdelay else wa, f"{tp:g} ms"),
          # 보통 STATUS 도착: 초록 실선, 글자는 막대 위
          vline(rtt, by - 12, by + 22, ok), T(xs(rtt) + 4, by - 4, f"STATUS 도착 (보통): RTT {rtt:.1f} ms", "start", ok, 650, 11.5),
          # HARQ 재정렬 뒤 STATUS 도착: 주황 점선, 글자는 맨 아래
          vline(sdelay, by - 2, by + 66, wa, True), T(xs(sdelay) - 4, by + 64, f"STATUS 도착 (HARQ 재정렬 뒤, 점선): ≈ {sdelay:.0f} ms", "end", wa, 650, 11.5)]
    if tp < sdelay:   # 만료: 빨강, 글자는 막대 바로 아래
        g += [vline(tp, by - 2, by + 40, bad), T(xs(tp) + 4, by + 38, "만료 → poll 다시 보냄", "start", bad, 650, 11.5)]
    g.append(axis(y2 + 104))
    H = y2 + 140
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" '
            'aria-label="RLC 타이머와 HARQ 재전송 시간 관계">' + "".join(g) + '</svg>')
NT17_RULE = [
    dict(title="이 TC가 보는 것", lines=[
        "설정: 하향(DL) HARQ 피드백 끄기 (RRC downlinkHARQ-FeedbackDisabled-r17, HARQ 번호별 비트맵)",
        "DL 기대 동작 확인: UE는 그 번호의 HARQ-ACK을 보내지 않고, gNB는 결과를 기다리지 않고 그 번호를 바로 새 데이터에 다시 씀 → 왕복 시간을 기다리지 않음",
        "UL 기대 동작 확인: DL HARQ 피드백을 끈 것과 무관하게 상향 링크 adaptation·재전송이 그대로 동작",
        "부하가 끝날 때까지 연결 유지"]),
    dict(title="MCS와 상향 링크 adaptation 절차", lines=[
        "MCS(Modulation and Coding Scheme): 같은 무선 자원에 데이터를 얼마나 많이 실을지(전송 효율) 정하는 번호. 정하는 것은 변조(신호 하나에 몇 비트: QPSK 2, 16QAM 4, 64QAM 6, 256QAM 8)와 "
        "부호율(전송하는 비트 중 실제 데이터의 비율, 나머지는 오류 정정을 위한 여분)",
        dict(table=dict(head=["MCS (256QAM 표)", "변조"], rows=[["0~4", "QPSK"], ["5~10", "16QAM"], ["11~19", "64QAM"], ["20~27", "256QAM"]])),
        "번호가 클수록 같은 자원에 데이터를 많이 싣고 여분은 줄어듦: 27은 256QAM에 부호율 약 0.93으로 전송 효율이 가장 높음",
        "MCS마다 복호에 필요한 SNR이 있음 (대략, 오류율 10% 기준): MCS 20 약 18~19 dB, MCS 27 약 25 dB 이상",
        dict(gap=True),
        "상향 링크 adaptation(링크 품질에 따라 MCS를 바꾸는 기능, OAI gNB): 기준값은 gNB conf의 ul_bler_target_lower·ul_bler_target_upper, 상한은 ul_max_mcs",
        dict(svg=la_flow_svg()),
        "정상이면 MCS가 올라가다 실패가 늘기 시작하는 지점, 곧 SNR이 받쳐 주는 한계 근처에서 오르내리며 머묾"]),
    dict(title="SRB1과 무선 링크 실패(RLF)", lines=[
        "SRB1(Signalling Radio Bearer 1): 사용자 데이터가 아니라 RRC 제어 메시지가 다니는 통로 (중요한 메시지라 RLC AM으로 보내서, 빠지면 반드시 다시 보냄)",
        dict(svg=rlf_flow_svg()),
        "곧 SRB1을 못 보냈다는 것은 연결을 유지하는 데 필요한 제어 메시지가 전달되지 못해 연결이 끊겼다는 뜻"])]
NT18_RULE = [dict(title="이 TC가 보는 것", lines=[
    "설정 (n8f): 하향(DL) HARQ 피드백 끄기 + UE RLC가 받은 하향 PDU 일부를 일부러 버림 (OAI_TEST_RLC_RX_DROP). 비교 n8r: 피드백 켜고 같은 버림",
    "확인: HARQ로는 되살릴 수 없는 하향 손실을 RLC AM 재전송(ARQ)이 메우는가 → 손실 1% 미만, 순서 뒤바뀜 0",
    "그 결과 연결이 유지되는가: RLC STATUS·SRB1은 상향(PUSCH)으로 가므로 상향 HARQ 결함(NT-17)이 있으면 여기서 끊길 수 있음"]),
    dict(title="HARQ 대신 RLC가 복구하는 흐름", lines=[
    dict(svg=rlc_arq_svg()),
    "poll: RLC AM PDU 머리의 1비트, 켜면 \"STATUS 보고를 보내 달라\"는 요청. 보내는 쪽이 규칙에 따라 가끔 켬 "
    "(poll 없이 보낸 새 PDU 수·바이트가 pollPDU·pollByte에 닿았을 때, 이 PDU로 송신·재전송 버퍼가 비게 될 때, 보낼 창이 가득 차 새 SDU를 못 보낼 때, "
    "PDCP가 남은 시간 기반 poll 조건을 알려 올 때, t-PollRetransmit이 끝났을 때) (38.322 5.3.3)",
    "받는 쪽은 SN이 건너뛴 것으로 빠진 PDU를 앎. STATUS는 poll을 받았을 때, t-Reassembly가 끝났을 때(빈칸 확정), t-RxDiscard가 끝났을 때 보냄 "
    "(38.322 5.3.4, poll은 마지막 PDU가 사라져 빈칸이 안 보이는 경우 등을 대비)",
    "RLC AM: 송신 쪽이 PDU마다 번호(SN)를 붙이고, 받는 쪽이 STATUS 보고로 빠진 SN을 알려 주면 그 PDU만 다시 보냄 (ARQ)",
    "HARQ 재전송보다 느림: STATUS 보고가 한 번 왕복하고, poll·t-PollRetransmit 같은 타이머가 걸림 → NTN에서는 RLC 타이머·윈도우가 RTT를 담아야 함 (NT-19·20)",
    "재전송 카운터(RETX_COUNT: 처음 다시 보낼 때 0, 그 뒤 +1)가 maxRetxThreshold와 같아지면 RLC가 상위 계층에 알리고, RRC가 RLF를 선언 → RRC 재수립 (38.322 5.3.2, 38.331 5.3.10.3)",
    ])
    , dict(title="poll을 켜는 규칙과 RLC 파라미터를 정하는 곳", lines=[
        "보내는 쪽은 카운터 두 개를 들고 있음: PDU_WITHOUT_POLL(poll 없이 보낸 새 PDU 수), BYTE_WITHOUT_POLL(poll 없이 보낸 새 데이터 바이트 수)",
        "새 데이터를 담은 PDU를 보낼 때마다 두 카운터를 올리고, PDU_WITHOUT_POLL ≥ pollPDU 또는 BYTE_WITHOUT_POLL ≥ pollByte가 되면 그 PDU(다음 PDU가 아님)에 poll을 켜고 두 카운터를 0으로 (38.322 5.3.3.2, 재전송 PDU는 세지 않음)",
        "예: pollPDU = p4이면 1·2·3번째는 poll 없이, 4번째 PDU에 poll. 값 단위는 pollPDU p4 = 4 PDU, pollByte kB25 = 25 kByte, 둘 다 infinity(끝없음)도 가능 (38.331)",
        dict(table=dict(head=["방향", "보내는 쪽", "pollPDU, pollByte, t-PollRetransmit, maxRetxThreshold", "받는 쪽", "t-Reassembly, t-StatusProhibit"], rows=[
            ["상향 (UE → gNB)", "UE", "gNB가 정해 RRC로 알림 (RLC-BearerConfig의 ul-AM-RLC)", "gNB", "gNB 자신의 구현 값"],
            ["하향 (gNB → UE)", "gNB", "gNB 자신의 구현 값 (UE에 알릴 필요 없음)", "UE", "gNB가 정해 RRC로 알림 (dl-AM-RLC)"]])),
        "곧 어느 방향이든 결정은 gNB가 하고, UE가 쓰는 값만 RRC로 내려 줌",
        dict(gap=True),
        "파라미터의 뜻",
        dict(table=dict(head=["파라미터", "쓰는 쪽", "뜻"], rows=[
            ["pollPDU", "보내는 쪽", "poll 없이 보낸 새 PDU가 이 개수에 닿으면 그 PDU에 poll을 켬"],
            ["pollByte", "보내는 쪽", "poll 없이 보낸 새 데이터가 이 바이트에 닿으면 그 PDU에 poll을 켬"],
            ["t-PollRetransmit", "보내는 쪽", "poll을 보낸 뒤 그 poll에 대한 STATUS를 기다리는 시간. 끝날 때까지 안 오면 재전송할 SDU를 골라 poll을 다시 실어 보냄"],
            ["maxRetxThreshold", "보내는 쪽", "RLC SDU(분할 조각 포함)의 재전송 한도. 재전송 카운터 RETX_COUNT는 처음 다시 보낼 때 0, 그 뒤 다시 보낼 때마다 +1이고, "
             "이 값과 같아지면 상위 계층에 알림 → RRC가 RLF 선언. 예: t8 = 처음 전송 1번 + 재전송 8번이 모두 실패하면 포기"],
            ["t-Reassembly", "받는 쪽", "하위 계층에서 PDU가 사라진 것을 알아내는 타이머: 빈 번호가 생긴 뒤 늦게 올 수도 있어 기다리는 시간. 끝나면 STATUS를 띄움 (빈 번호는 NACK)"],
            ["t-StatusProhibit", "받는 쪽", "STATUS를 보낸 뒤 다음 STATUS를 보내지 않는 시간 (지나치게 자주 보내지 않도록)"]])),
        "출처: 38.322 §7.3(타이머)·§7.4(파라미터)·§5.3(절차). 값은 38.331로 설정"])
    , dict(title="SRB1의 RLC 기본값 (38.331 9.2.1 Default SRB configurations)", lines=[
        dict(table=dict(head=["상향 ul-AM-RLC (UE가 보냄)", "값", "하향 dl-AM-RLC (UE가 받음)", "값"], rows=[
            ["t-PollRetransmit", "ms45", "t-Reassembly", "ms35"],
            ["pollPDU", "infinity", "t-StatusProhibit", "ms0"],
            ["pollByte", "infinity", "", ""],
            ["maxRetxThreshold", "t8", "", ""]])),
        "RRC가 따로 바꾸지 않으면 SRB1·2·3은 이 값을 씀",
        "상향 SRB1: pollPDU·pollByte가 infinity라 개수·용량으로는 poll이 켜지지 않고, 버퍼의 마지막 PDU를 보낼 때와 t-PollRetransmit(45 ms)이 끝났을 때만 켜짐",
        "maxRetxThreshold t8: 처음 전송 1번 + 재전송 8번이 모두 실패하면 RLC가 RRC에 알리고, RRC가 RLF를 선언 (38.322 5.3.2, 38.331 5.3.10.3)",
        "NTN: STATUS가 한 번 오가는 데 RTT(최대 약 19 ms)에 처리 시간이 더해지므로 45 ms·35 ms는 넉넉하지 않음 → 타이머가 NTN에 맞는지는 NT-19·20에서 검증"])
    , dict(title="용어: 무작위 손실(random loss)과 계통적 손실(systematic loss)", lines=[
        dict(table=dict(head=["", "무작위 손실 (random loss)", "계통적 손실 (systematic loss)"], rows=[
            ["원인", "잡음·순간 페이딩(fading)처럼 그때그때 우연히 생김", "잘못된 설정·동작처럼 원인이 계속 남아 있음"],
            ["다시 보내면", "다음 전송은 대개 성공", "같은 원인 때문에 다시 보내도 또 실패"],
            ["RLC 재전송 (ARQ)", "몇 번 안에 복구됨", "최대 횟수(maxRetxThreshold)까지 반복해도 복구 안 됨"]])),
        "\"계통적\"은 측정의 \"계통 오차(systematic error)\"에서 온 말: 우연이 아니라 같은 원인으로 늘 같은 방향으로 생기는 것",
        "n3c: rfsim 잡음이 −100 dB라 무작위 손실은 거의 없는데도 RLC가 최대 재전송까지 감 → UL MCS가 복호할 수 없는 값에 고정된 원인(NT-17)이 계속 남아 있던 계통적 손실(systematic loss)"])]
NT19_RULE = [
    dict(title="이 TC가 보는 것", lines=[
        "RTT가 길어도 RLC AM의 보낼 수 있는 범위(윈도우)가 부족해 송신이 멈추지 않는가 (계산으로 확인)",
        "판정: ACK을 기다리는 PDU 수가 윈도우의 50% 미만 (계산은 아래 \"실측 계산\")"]),
    dict(title="윈도우 정지(window stall)", lines=[
        "RLC AM 보내는 쪽은 ACK을 받지 못한 PDU를 윈도우 크기까지만 내보낼 수 있음 (윈도우 = SN 12비트 2,048 PDU, 18비트 131,072 PDU, 38.322 7.2 AM_Window_Size)",
        "ACK은 STATUS 보고로 오는데, STATUS가 오가는 동안(RTT 이상) 보낸 PDU는 모두 \"아직 ACK 못 받은\" 상태로 윈도우를 차지함",
        "RTT가 길수록, 처리율이 높을수록 이 수가 늘고, 윈도우를 다 채우면 보내는 쪽은 새 PDU를 보내지 못하고 멈춤 = 윈도우 정지",
        "지상망은 RTT가 짧아 거의 일어나지 않지만, RTT가 긴 NTN에서는 따져 봐야 함"])]
def pdcp_reorder_svg():
    """NT-21 순서도: PDCP 순서 맞춤과 t-Reordering. 아래 RLC → 받는 PDCP → 위 계층, 번호 11이 늦게 오는 경우"""
    W, H, XL, XP, XU = 760, 470, 120, 400, 680
    ink, sub, acc, up, bad, ok = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--partial)", "var(--fail)", "var(--pass)"
    T = lambda x, y, t, a="middle", c=ink, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    def ar(x1, y1, x2, y2, c, lab, lab_y=None):
        m = {acc: "pa", up: "pb", ok: "pc"}.get(c, "pa")
        return (f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" style="stroke:{c};stroke-width:1.7" marker-end="url(#{m})"/>'
                + T((x1 + x2) / 2, (lab_y if lab_y is not None else min(y1, y2) - 6), lab, c=c, w=600))
    def note(x, y, w, lines, k="n"):   # PDCP 세로선 가운데 상자
        f, st = {"n": ("var(--sunk)", "var(--line)"), "t": ("var(--accent-bg)", acc), "bad": ("var(--fail-bg)", bad), "ok": ("var(--pass-bg)", ok)}[k]
        h = 8 + 15 * len(lines)
        return (f'<rect x="{x - w / 2}" y="{y}" width="{w}" height="{h}" rx="4" style="fill:{f};stroke:{st};stroke-width:1.1"/>'
                + "".join(T(x, y + 16 + 15 * i, s, c=bad if k == "bad" else ink, sz=11.5) for i, s in enumerate(lines)))
    g = [T(XL, 18, "아래 RLC", w=700, sz=13), T(XP, 18, "받는 PDCP (보관 버퍼)", w=700, sz=13), T(XU, 18, "위 계층 (IP)", w=700, sz=13)]
    for x in (XL, XP, XU):
        g.append(f'<line x1="{x}" y1="26" x2="{x}" y2="{H - 70}" style="stroke:{ink};stroke-width:1.4"/>')
    g += [
        # ① 순서대로 옴 → 바로 올림
        ar(XL, 46, XP, 56, acc, "10"),
        ar(XP, 60, XU, 70, ok, "10 올림"),
        # ② 11을 건너뛰고 12가 옴 → 보관, t-Reordering 시작
        ar(XL, 96, XP, 106, acc, "12 (11이 아직 안 옴)"),
        note(XP, 112, 236, ["11이 빔 → 12를 보관", "t-Reordering 시작"], "t"),
        ar(XL, 166, XP, 176, acc, "13"),
        note(XP, 182, 236, ["앞이 비어 있으니 13도 보관"], "n"),
        # t-Reordering 막대 (PDCP 선 왼쪽)
        f'<rect x="{XP + 134}" y="112" width="10" height="140" rx="2" style="fill:{acc};opacity:.25;stroke:{acc}"/>',
        T(XP + 152, 176, "t-Reordering", "start", acc, 650, 11.5), T(XP + 152, 191, "기다리는 중", "start", acc, 400, 11),
        # ③ 11이 RLC 재전송으로 늦게 도착 → 채워짐 → 순서대로 올림
        ar(XL, 230, XP, 246, up, "11 (RLC 재전송으로 늦게 옴)"),
        note(XP, 252, 236, ["빈칸이 채워짐 → t-Reordering 멈춤"], "ok"),
        ar(XP, 298, XU, 308, ok, "11 · 12 · 13 순서대로 올림", lab_y=296),
        # ④ 끝내 안 오면
        note(XP, 334, 300, ["11이 t-Reordering 안에 끝내 안 오면", "→ 만료 때 11은 잃은 것으로 보고 12 · 13을 올림"], "bad"),
        T(W / 2, H - 44, "t-Reordering = RLC가 빠진 PDU를 재전송으로 되찾아 올 때까지 기다려 주는 시간", "middle", sub, 400, 11.5),
        T(W / 2, H - 26, "→ t-Reassembly + 최대 RTT보다 짧으면, 되찾아 오는 중인 PDU를 잃은 것으로 처리함 (NTN은 RTT가 길어 더 길게)", "middle", sub, 400, 11.5),
        T(W / 2, H - 8, "번호는 PDCP COUNT. NR의 RLC는 순서를 맞추지 않고 받은 대로 넘기므로, 순서 맞춤은 PDCP가 함", "middle", sub, 400, 11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="PDCP 순서 맞춤과 t-Reordering 순서도">'
            f'<defs><marker id="pa" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{acc}"/></marker>'
            f'<marker id="pb" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{up}"/></marker>'
            f'<marker id="pc" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{ok}"/></marker></defs>'
            + "".join(g) + '</svg>')
def discard_svg():
    """NT-22 그림: UE 상향 SDU 하나의 시간축 위에 discardTimer 세 경우 (짧은 값·중간 값·infinity)"""
    W, H, X0, X1 = 760, 330, 168, 730
    ink, sub, acc, up, bad, ok = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--partial)", "var(--fail)", "var(--pass)"
    T = lambda x, y, t, a="middle", c=ink, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{t}</text>'
    A = X0 + (X1 - X0) * 0.44   # 첫 전송
    B = X0 + (X1 - X0) * 0.86   # 전달 완료
    def seg(x1, x2, y, c, lab):
        return (f'<rect x="{x1}" y="{y}" width="{x2 - x1}" height="22" rx="3" style="fill:{c};opacity:.22;stroke:{c}"/>'
                + T((x1 + x2) / 2, y + 15, lab, c=ink, w=500, sz=11.5))
    def vline(x, y1, y2, c, lab):
        return (f'<line x1="{x}" y1="{y1}" x2="{x}" y2="{y2}" style="stroke:{c};stroke-width:1.6;stroke-dasharray:4 3"/>'
                + T(x, y1 - 6, lab, c=c, w=650, sz=11.5))
    def timer(y, x_end, c, lab, res, res_c, res_x, inf=False):   # 결과 글자는 막대 아래, res_x부터 (다음 점선 앞에서 끝나게)
        g = T(X0 - 10, y + 13, lab, "end", ink, 600, 11.5)
        if inf:
            g += f'<line x1="{X0}" y1="{y + 9}" x2="{X1}" y2="{y + 9}" style="stroke:{c};stroke-width:3" marker-end="url(#dc)"/>'
        else:
            g += (f'<rect x="{X0}" y="{y + 2}" width="{x_end - X0}" height="14" rx="3" style="fill:{c};opacity:.30;stroke:{c}"/>'
                  + f'<line x1="{x_end}" y1="{y - 2}" x2="{x_end}" y2="{y + 20}" style="stroke:{c};stroke-width:2.4"/>')
        return g + T(res_x, y + 34, res, "start", res_c, 650, 11.5)
    g = [T(X0 - 10, 70, "SDU 하나", "end", ink, 700, 12.5), T(X0 - 10, 85, "(UE 상향)", "end", sub, 400, 11),
         seg(X0, A, 58, up, "큐 대기 (SR → grant: RTT + Koffset)"),
         seg(A, B, 58, acc, "HARQ·RLC 재전송"),
         vline(X0, 46, 290, ink, "PDCP 도착 = 타이머 시작"),
         vline(A, 46, 290, up, "첫 전송 (아래층으로 보냄)"),
         vline(B, 46, 290, ok, "전달 완료"),
         T(X0 - 10, 122, "discardTimer", "end", sub, 700, 11.5),
         timer(130, X0 + (A - X0) * 0.55, bad, "짧은 값 (지상망용)", "만료: 아직 안 보냄 → 버림 (조기 폐기)", bad, X0 + 6),
         timer(180, A + (B - A) * 0.45, up, "중간 값", "만료: 이미 보냄 → RLC는 안 버림", sub, A + 6),
         timer(230, 0, ok, "infinity (이번 설정)", "만료 없음 → 버리지 않음", ok, X0 + 6, inf=True),
         T(W / 2, H - 22, "만료 때 PDCP가 폐기를 알려도 RLC는 아래층으로 한 번도 안 보낸 패킷만 버림 (TS 38.322 §5.4) → 조기 폐기는 '첫 전송 전 대기'에서 생김", "middle", sub, 400, 11),
         T(W / 2, H - 5, "NTN: 상향 첫 전송 전 대기에 SR → grant 왕복(RTT)과 Koffset이 더해짐 → 지상망용 짧은 값이면 정상 패킷을 버릴 수 있음", "middle", sub, 400, 11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="discardTimer와 첫 전송 전 대기">'
            f'<defs><marker id="dc" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{ok}"/></marker></defs>'
            + "".join(g) + '</svg>')
NT22_RULE = [
    dict(title="이 TC가 보는 것", lines=[
        "discardTimer: PDCP 보내는 쪽의 타이머. 위 계층에서 패킷(SDU)이 들어오면 패킷마다 시작하고, 만료 때 그 패킷을 버림 (TS 38.323 §5.2.1·§5.3). 오래된 데이터를 계속 들고 있지 않기 위한 장치",
        "질문: 지상망 기준의 짧은 값이 지연이 긴 NTN에서 정상 패킷을 지나치게 일찍 버리게 하는가 (조기 폐기)",
        "RRC(PDCP-Config)로 설정하는 값은 UE의 PDCP 보내는 쪽, 즉 상향(UL)에 적용됨. 시험 대상인 gNB는 값을 정해 UE에 설정하고, 실제로 버리는 것은 UE",
        "infinity면 만료가 없어 조기 폐기가 원리적으로 없음. IoT 데이터는 지연을 견디는 편이라 적합 (대가: 혼잡·단절 때 오래된 데이터가 버퍼에 쌓임)"]),
    dict(title="discardTimer가 실제로 버리는 패킷", lines=[
        dict(svg=discard_svg()),
        "만료 때 PDCP는 RLC에 폐기를 알리지만, RLC는 아래층(MAC)으로 한 번도 보내지 않은 패킷만 버림 (TS 38.322 §5.4). 이미 보낸 패킷은 HARQ·RLC 재전송이 계속됨",
        "그래서 NTN에서 조기 폐기를 부르는 것은 재전송이 아니라 첫 전송 전 대기: 상향은 SR을 보내고 grant를 받기까지 RTT와 Koffset이 더해지고, BSR 왕복과 스케줄링 대기도 있음",
        "유한 값으로 바꾸면 이 대기보다 길어야 함. 폐기율을 재고 RTT에 맞춰 조정한 뒤 다시 재는 시험은 discardTimer를 구현한 UE로 해야 함: "
        "OAI는 값을 설정·RRC 전달·엔티티 저장만 하고 만료 처리가 없어 OAI UE로는 폐기가 늘 0 (근거 표의 '폐기 건수 실측' 행)"])]
def _svg_common():
    ink, sub, acc, up, bad, ok = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--partial)", "var(--fail)", "var(--pass)"
    T = lambda x, y, s, a="middle", c=ink, w=400, sz=12: f'<text x="{x}" y="{y}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{s}</text>'
    mk_ = lambda i, c: f'<marker id="{i}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0,0 L10,5 L0,10 z" style="fill:{c}"/></marker>'
    return ink, sub, acc, up, bad, ok, T, mk_

def ra_svg(focus, v):
    """NT-23·24·25 그림: RA 4단계 (UE ↔ gNB). focus = 23(RAR 창) | 24(경합 해소 타이머) | 25(Msg3 슬롯·Koffset), v = 이번 실측값"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common()
    W, H, XU, XG = 760, 400, 250, 500
    hi = lambda f: acc if focus == f else sub          # 강조 색
    op = lambda f: "1" if focus == f else ".45"         # 강조 아니면 흐리게
    def msg(y1, y2, frm, lab, f, side_lab=None):
        x1, x2 = (XU, XG) if frm == "ue" else (XG, XU)
        c = hi(f); mid = (x1 + x2) / 2
        return (f'<g style="opacity:{op(f)}"><line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" style="stroke:{c};stroke-width:1.8" marker-end="url(#ra_{f})"/>'
                + T(mid, (y1 + y2) / 2 - 12, lab, c=c, w=650) + "</g>")
    def bar(x, y1, y2, f, lab1, lab2, side="left"):
        c = hi(f); xa = x - 16 if side == "left" else x + 6; ta = "end" if side == "left" else "start"; xt = x - 24 if side == "left" else x + 24
        return (f'<g style="opacity:{op(f)}"><rect x="{xa}" y="{y1}" width="10" height="{y2 - y1}" rx="2" style="fill:{c};opacity:.28;stroke:{c}"/>'
                + T(xt, (y1 + y2) / 2 - 2, lab1, ta, c, 650, 11.5) + T(xt, (y1 + y2) / 2 + 13, lab2, ta, c, 400, 11) + "</g>")
    def gap(y1, y2, lab, f, lab2=""):   # gNB 쪽 실측 간격 (오른쪽 괄호), 둘째 줄은 계산식
        c = hi(f); ym = (y1 + y2) / 2 + (4 if not lab2 else -3)
        return (f'<g style="opacity:{op(f)}"><path d="M{XG + 8},{y1} h8 V{y2} h-8" style="fill:none;stroke:{c};stroke-width:1.3"/>'
                + T(XG + 22, ym, lab, "start", c, 600, 11.5) + (T(XG + 22, ym + 15, lab2, "start", c, 400, 11) if lab2 else "") + "</g>")
    g = [T(XU, 20, "UE", w=700, sz=13), T(XG, 20, "gNB (위성)", w=700, sz=13)]
    for x in (XU, XG): g.append(f'<line x1="{x}" y1="30" x2="{x}" y2="{H - 58}" style="stroke:{ink};stroke-width:1.4"/>')
    g += [msg(44, 74, "ue", "Msg1 프리앰블 (PRACH)", 23),
          gap(74, 112, f"PRACH→RAR {v.get('pr', '?')} slot", 23),
          msg(112, 142, "gnb", "Msg2 RAR (UL grant)", 23),
          bar(XU, 104, 160, 23, f"ra-ResponseWindow sl{v.get('rw', '?')}", "PRACH 끝 + RTT부터 열림"),
          gap(112, 206, f"RAR→Msg3 {v.get('rm', '?')} slot", 25, f"= k2 {v.get('k2', '?')} + Δ {v.get('d', '?')} + Koffset {v.get('koff', '?')}"),
          msg(176, 206, "ue", "Msg3 (RAR이 정한 슬롯)", 25),
          gap(206, 286, f"Msg3→Msg4 ACK {v.get('m3', '?')} slot", 24),
          msg(250, 280, "gnb", "Msg4 경합 해소", 24),
          bar(XU, 236, 292, 24, f"ra-ContentionResolutionTimer {v.get('crt', '?')} slot", "Msg3 끝 + RTT부터 시작"),
          msg(300, 324, "ue", "HARQ-ACK (Msg4 수신)", 24)]
    note = {23: ["NTN에서 RAR 창은 PRACH 끝에서 T_TA + k_mac(= UE-gNB RTT) msec 뒤에 열림 (TS 38.213 §8.2, 38.321 §5.1.4가 참조)",
                 "→ 창은 위성 왕복 지연이 아니라 gNB 처리 시간(PRACH→RAR)만 담으면 됨"],
            24: ["NTN에서 UE는 경합 해소 타이머를 'Msg3 끝 + UE-gNB RTT'부터 시작 (TS 38.321 §5.1.5)",
                 "→ gNB에서 잰 Msg3→Msg4 ACK(Msg4 전달·ACK 회신 왕복 포함)는 UE 타이머 기준보다 보수적인 비교"],
            25: ["Msg3 슬롯 = RAR을 받은 슬롯 n + k2 + Δ + 2^μ · Koffset (TS 38.213 §8.3, 15 kHz면 μ = 0). Koffset은 위성 왕복만큼 늦게 보내라는 값",
                 "→ 실측 RAR→Msg3에서 Koffset을 빼면 k2 + Δ가 남아야 함"]}[focus]
    g += [T(W / 2, H - 30, note[0], "middle", sub, 400, 11.5), T(W / 2, H - 12, note[1], "middle", sub, 400, 11.5)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="RA 4단계 순서도">'
            f'<defs>{mk_("ra_23", hi(23))}{mk_("ra_24", hi(24))}{mk_("ra_25", hi(25))}</defs>' + "".join(g) + '</svg>')

def attach_svg(focus, v):
    """NT-26~29 그림: 접속 전 과정 (UE ↔ gNB ↔ AMF·SMF ↔ UPF·DN). focus = 26(RRC Setup) | 27(RRC 타이머) | 28(NG Setup·등록) | 29(PDU 세션·N3)"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common()
    W, H = 760, 520
    X = dict(ue=118, gnb=336, amf=540, upf=704)
    hi = lambda fs: acc if focus in fs else sub
    op = lambda fs: "1" if focus in fs else ".42"
    def msg(y, a, b, lab, fs, dy=16, dash=False):
        x1, x2 = X[a], X[b]; c = hi(fs); mid = (x1 + x2) / 2
        d = ";stroke-dasharray:5 3" if dash else ""
        return (f'<g style="opacity:{op(fs)}"><line x1="{x1}" y1="{y}" x2="{x2}" y2="{y + dy}" style="stroke:{c};stroke-width:1.7{d}" marker-end="url(#at_{"h" if focus in fs else "n"})"/>'
                + T(mid, y + dy / 2 - 6, lab, c=c, w=600, sz=11.5) + "</g>")
    def box(y, a, b, lab, fs, h=22):
        x1, x2 = X[a] - 10, X[b] + 10; c = hi(fs)
        return (f'<g style="opacity:{op(fs)}"><rect x="{x1}" y="{y}" width="{x2 - x1}" height="{h}" rx="4" style="fill:{c};opacity:.14;stroke:{c}"/>'
                + T((x1 + x2) / 2, y + 15, lab, c=ink, w=500, sz=11.5) + "</g>")
    def brk(x, y1, y2, lab, fs, side="right"):
        c = hi(fs); s = 1 if side == "right" else -1
        return (f'<g style="opacity:{op(fs)}"><path d="M{x},{y1} h{6 * s} V{y2} h{-6 * s}" style="fill:none;stroke:{c};stroke-width:1.4"/>'
                + T(x + 12 * s, (y1 + y2) / 2 + 4, lab, "start" if s > 0 else "end", c, 650, 11.5) + "</g>")
    g = [T(X["ue"], 18, "UE", w=700, sz=13), T(X["gnb"], 18, "gNB (위성)", w=700, sz=13), T(X["amf"], 18, "AMF·SMF", w=700, sz=13), T(X["upf"], 18, "UPF·DN", w=700, sz=13)]
    for x in X.values(): g.append(f'<line x1="{x}" y1="26" x2="{x}" y2="{H - 56}" style="stroke:{ink};stroke-width:1.3"/>')
    y = 34
    g += [box(y, "gnb", "amf", f"NG Setup (gNB 기동 때 한 번, {v.get('ngs', '?')})", (28,)),
          box(y + 34, "ue", "gnb", "RA 절차 Msg1~4 (NT-23~25 그림)", (26,)),
          msg(y + 70, "ue", "gnb", "RRCSetupRequest", (26, 27)),
          msg(y + 100, "gnb", "ue", "RRCSetup", (26, 27)),
          brk(X["ue"] - 8, y + 70, y + 116, f"T300 {v.get('t300', '?')} ms", (27,), "left"),
          msg(y + 134, "ue", "gnb", "RRCSetupComplete + 등록 요청", (26, 28)),
          msg(y + 150, "gnb", "amf", "InitialUEMessage", (28,), dy=12),
          box(y + 178, "ue", "amf", "인증·NAS 보안 (UE ↔ AMF, gNB는 전달)", (28,)),
          msg(y + 214, "amf", "gnb", "InitialContextSetup", (28,), dy=12),
          msg(y + 234, "gnb", "ue", "Security Mode Command · RRCReconfiguration", (28,), dy=14),
          brk(X["amf"] + 8, y + 150, y + 226, f"등록 {v.get('reg', '?')}", (28,)),
          msg(y + 272, "ue", "amf", "PDU 세션 수립 요청 (NAS)", (29,), dy=14),
          msg(y + 304, "amf", "gnb", "PDU Session Resource Setup (UPF 주소·TEID)", (29,), dy=12),
          box(y + 328, "gnb", "upf", "N3 GTP-U 터널 (gNB ↔ UPF)", (29,)),
          brk(X["amf"] + 8, y + 272, y + 350, f"PDU 세션 {v.get('pdu', '?')}", (29,)),
          msg(y + 370, "ue", "upf", "사용자 데이터 (ping) — N3 터널을 지남", (29,), dy=0),
          msg(y + 392, "upf", "ue", "응답", (29,), dy=0, dash=True)]
    note = {26: ["RRC 연결 수립 = RRCSetupRequest → RRCSetup → RRCSetupComplete (TS 38.331 §5.3.3). 앞은 RA, 뒤는 등록·PDU 세션",
                 "→ 반복 접속(n2)으로 성공률과 단계별 지연을 셈"],
            27: ["T300 = RRCSetupRequest를 보내고 RRCSetup을 기다리는 시간. 응답 대기 타이머(T300·T301·T319)는 RTT + gNB 처리보다 길면 됨",
                 "T310·T311은 링크 감시용이라 RTT보다 링크 단절·위성 가시 시간과 관계. T304(핸드오버)는 해당 없음 (DC-16)"],
            28: ["NG Setup = gNB ↔ AMF의 N2 연결 수립 (gNB 기동 때 한 번). 등록 = InitialUEMessage부터 InitialContextSetup까지 (TS 38.413, 23.502)",
                 "재생성형 위성에서는 N2가 피더 링크를 지남 → 피더 지연·단절은 n5에서 따로 시험 (여기서는 코어 직결)"],
            29: ["PDU 세션 수립 때 AMF·SMF가 gNB에 UPF 주소·TEID를 알려 N3 GTP-U 터널을 만듦 (TS 38.413, 29.281)",
                 "→ ping이 UE ↔ DN을 왕복하면 터널이 실제로 사용자 트래픽을 나르는 것"]}[focus]
    g += [T(W / 2, H - 30, note[0], "middle", sub, 400, 11.2), T(W / 2, H - 12, note[1], "middle", sub, 400, 11.2)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="접속 전 과정 순서도">'
            f'<defs>{mk_("at_h", acc)}{mk_("at_n", sub)}</defs>' + "".join(g) + '</svg>')

def acc_rule(n, v):
    """NT-23~29 설명: 이 TC가 보는 것 + 그림"""
    see = {
     23: ["RA 2단계: UE가 프리앰블(Msg1)을 보낸 뒤 RAR(Msg2)을 기다리는 창 = ra-ResponseWindow (TS 38.321 §5.1.4)",
          "질문: 위성 왕복 지연 때문에 RAR이 늦어도 창 안에 들어오는가, 정상 조건에서 창 만료가 없는가",
          "NTN에서 창은 PRACH 끝에서 T_TA + k_mac(= UE-gNB RTT) msec 뒤에 열림 (TS 38.213 §8.2). 즉 RTT를 미리 빼고 시작함 → 창은 gNB 처리 시간만 담으면 되고, 지상망 값(sl10)으로도 충분할 수 있음",
          "창 만료가 있으면 원인을 나눔: 창이 짧아서 RAR이 창 밖에 왔는지, 아니면 gNB가 프리앰블을 검출하지 못하는 등 다른 원인인지"],
     24: ["RA 4단계: UE가 Msg3를 보낸 뒤 Msg4(경합 해소)를 기다리는 타이머 = ra-ContentionResolutionTimer (TS 38.321 §5.1.5)",
          "질문: Msg3~Msg4 구간에 위성 왕복 지연이 더해져도 타이머 안에 끝나는가, 정상 조건에서 경합 해소 실패가 없는가",
          "NTN에서 UE는 타이머를 'Msg3 끝 + UE-gNB RTT'부터 시작 → 타이머는 gNB 처리·스케줄링 시간만 담으면 됨",
          "실측은 gNB에서 잰 Msg3→Msg4 ACK라 Msg4 전달과 ACK 회신 왕복까지 들어 있어, UE 타이머 기준보다 보수적인 비교"],
     25: ["RAR 안의 UL grant가 Msg3를 보낼 슬롯을 정함: RAR을 받은 슬롯 n → n + k2 + Δ + 2^μ · Koffset (TS 38.213 §8.3). "
          "μ는 PUSCH 부반송파 간격 설정(15 kHz면 0), Δ는 TS 38.214 표 6.1.2.1.1-5 (μ = 0이면 2), Koffset 단위는 15 kHz 기준 슬롯 (TS 38.331)",
          "Koffset(cellSpecificKoffset, SIB19) = 위성 왕복 지연 때문에 UE가 그만큼 늦게 보내도록 더하는 슬롯 수",
          "질문: gNB가 Msg3를 기다리는 슬롯에 Koffset을 반영하는가 → 실측 RAR→Msg3 간격에서 Koffset을 빼면 k2 + Δ가 남아야 함 (Koffset 값을 바꿔 가며 확인, n7)",
          "Msg3를 그 슬롯에서 받았는지는 RA가 끝까지(Msg4 ACK) 완결됐는지로 확인: Msg4는 Msg3를 받아야 나감"],
     26: ["RRC 연결 수립 = RRCSetupRequest → RRCSetup → RRCSetupComplete (TS 38.331 §5.3.3). 앞에 RA 절차, 뒤에 등록이 이어짐",
          "질문: 위성 왕복 지연 아래에서 이 절차가 반복해서 완결되는가 (성공률), 단계마다 얼마나 걸리는가, 절차 중 타이머 만료가 없는가",
          "성공률 = 반복 접속(n2)에서 시도한 횟수 중 성공한 횟수. TC에 목표 성공률(몇 %)이 정해져 있지 않아, 성공 횟수와 함께 '그 횟수로 말할 수 있는 실패율의 상한'을 적음",
          "예: 10번 모두 성공해도 '실패율 0%'라고는 할 수 없고, '실패율이 25.9%보다 낮다(95% 신뢰)'까지만 말할 수 있음",
          "계산: 실제 실패율이 p면 n번 모두 성공할 확률은 (1 − p)^n. 이 확률이 5%가 되는 p가 상한 → p = 1 − 0.05^(1/n). "
          "n이 크면 약 3/n으로 근사됨('3의 규칙'). 실패가 있으면 같은 원리로 이항분포에서 구함(Clopper-Pearson)",
          dict(table=dict(head=["시도 횟수 (모두 성공)", "말할 수 있는 실패율 상한", "3/n 근사"], rows=[
              [str(n_), f"{fail_upper(0, n_) * 100:.1f}%", f"{300 / n_:.0f}%"] for n_ in (10, 30, 100, 300)])),
          "목표 성공률이 정해지면 그에 맞게 시도 횟수를 늘림 (N2_CYCLES, 예: 99%를 보이려면 모두 성공으로 약 300번)",
          "접속 실패가 있으면 접속 시점 앙각으로 나눔: 운용 최소 앙각(EN-03) 밖의 실패는 결함으로 보지 않음"],
     27: ["RRC 타이머 = UE가 gNB의 응답을 기다리거나 링크 상태를 지켜보는 시간 (TS 38.331)",
          dict(table=dict(head=["타이머", "재는 것", "NTN에서 볼 점"], rows=[
              ["T300", "RRCSetupRequest → RRCSetup 응답 대기", "RTT + gNB 처리보다 길어야 함"],
              ["T301", "RRCReestablishmentRequest → 응답 대기", "T300과 같은 기준"],
              ["T319", "RRCResumeRequest → 응답 대기", "T300과 같은 기준"],
              ["T310", "물리 계층 문제 감지 → RLF 판정까지", "RTT보다 링크 단절·위성 가시 시간과 관계"],
              ["T311", "재수립 절차 시작 → 적합한 셀 선택까지 (RLF 등으로 재수립을 시작할 때)", "위와 같음"],
              ["T304", "reconfigurationWithSync(핸드오버) 수신 → 대상 셀 RA 완료 대기", "해당 없음: 핸드오버를 두지 않음 (DC-16)"]])),
          "질문: 지상망 기본값이 위성 왕복 지연에서 지나치게 짧아 만료되는가 → 만료가 있으면 그 지점에서 권장값을 도출해 재시험",
          "RA 계열 타이머(RAR 창·경합 해소)도 '타이머 부족에 의한 만료'에 함께 셈"],
     28: ["on-board gNB와 5GC(AMF)의 N2 시그널링: gNB 기동 때 NG Setup 한 번, UE마다 InitialUEMessage로 등록 시작 → InitialContextSetup으로 보안·컨텍스트 설정 (TS 38.413, 23.502)",
          "질문: NG Setup과 UE 등록이 완결되고, 절차 중 타임아웃(재시도)이 없는가",
          "재생성형 위성에서는 gNB가 위성에 있어 N2가 피더 링크를 지남. 이 회차는 코어와 직결이고, 피더 지연·단절은 n5에서 따로 시험"],
     29: ["PDU 세션 수립 때 AMF·SMF가 gNB에 UPF 주소·TEID를 알려 gNB ↔ UPF 사이에 N3 GTP-U 터널을 만듦 (TS 38.413, 29.281)",
          "질문: 터널이 만들어지고 사용자 트래픽이 양방향으로 지나가는가",
          "확인 세 가지: PDU 세션 수립(NGAP), UE ↔ DN ping(end-to-end), N3에서 본 ICMP 왕복(터널 상태: 요청마다 응답이 N3를 다시 지나는가)"]}[n]
    fig = ra_svg(n, v) if n in (23, 24, 25) else attach_svg(n, v)
    title = {23: "RA 4단계와 RAR 창", 24: "RA 4단계와 경합 해소 타이머", 25: "RA 4단계와 Msg3 슬롯 (Koffset)",
             26: "접속 전 과정: RRC 연결 수립", 27: "접속 전 과정: RRC 타이머", 28: "접속 전 과정: NG Setup·등록", 29: "접속 전 과정: PDU 세션·N3 터널"}[n]
    return [dict(title="이 TC가 보는 것", lines=see), dict(title=title, lines=[dict(svg=fig)])]

def feeder_delay_svg(pts):
    """NT-30 그림: 추가 RTT(가로)에 따른 절차 시간의 증가분(세로). pts = [(d, Δ등록, ΔNG Setup, ΔPDU)], 기준선 3 × 추가 RTT"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common()
    W, H, L, Rr, Tp, B = 760, 384, 80, 730, 20, 280
    dmax = max([d for d, *_ in pts] + [1]); ymax = max([3 * dmax] + [v for _, a, b, c in pts for v in (a, b, c) if v is not None]) * 1.08
    X = lambda d: L + (Rr - L) * d / dmax
    Y = lambda v: B - (B - Tp) * v / ymax
    g = [f'<line x1="{L}" y1="{B}" x2="{Rr}" y2="{B}" style="stroke:{ink};stroke-width:1.2"/>',
         f'<line x1="{L}" y1="{Tp}" x2="{L}" y2="{B}" style="stroke:{ink};stroke-width:1.2"/>',
         T((L + Rr) / 2, B + 34, "feeder 추가 RTT (ms, 5GC → gNB 방향 netem)", c=ink, w=600, sz=11.5),
         f'<text x="22" y="{(Tp + B) / 2}" transform="rotate(-90 22 {(Tp + B) / 2})" text-anchor="middle" style="fill:{ink};font-size:11.5px;font-weight:600">지연 0 ms 대비 늘어난 시간 (ms)</text>']
    step = 200 if ymax > 800 else 100
    for v in range(0, int(ymax) + 1, step):
        g += [f'<line x1="{L - 4}" y1="{Y(v)}" x2="{Rr}" y2="{Y(v)}" style="stroke:{sub};stroke-width:.5;opacity:.35"/>', T(L - 8, Y(v) + 4, f"{v:,}", "end", sub, 400, 10.5)]
    for d, *_ in pts: g.append(T(X(d), B + 16, f"{d}", c=sub, sz=10.5))
    g.append(f'<line x1="{X(0)}" y1="{Y(0)}" x2="{X(dmax)}" y2="{Y(3 * dmax)}" style="stroke:{sub};stroke-width:1.5;stroke-dasharray:6 4"/>')
    def series(i, c, lab):
        q = [(X(d), Y(v[i])) for d, *v in pts if v[i] is not None]
        if not q: return ""
        s = f'<polyline points="{" ".join(f"{x:.1f},{y:.1f}" for x, y in q)}" style="fill:none;stroke:{c};stroke-width:2"/>'
        return s + "".join(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="3.5" style="fill:{c}"/>' for x, y in q)
    g += [series(0, acc, "등록"), series(1, up, "NG Setup"), series(2, ok, "PDU 세션")]
    lg = [(acc, "등록 (InitialUEMessage → InitialContextSetup)", False), (up, "NG Setup (gNB 기동 → NGSetupResponse)", False),
          (ok, "PDU 세션 (gNB가 요청을 받은 뒤 → 응답)", False), (sub, "기준선: 3 × 추가 RTT", True)]
    for i, (c, s, dash) in enumerate(lg):   # 범례: 그래프 안 왼쪽 위 (선이 지나지 않는 자리)
        y = Tp + 14 + 18 * i
        g += [f'<line x1="{L + 16}" y1="{y}" x2="{L + 40}" y2="{y}" style="stroke:{c};stroke-width:2{";stroke-dasharray:6 4" if dash else ""}"/>',
              T(L + 48, y + 4, s, "start", ink, 500, 11)]
    g += [T(W / 2, H - 38, "등록·NG Setup은 5GC → gNB 방향 메시지를 세 번씩 기다림 → 약 3 × 추가 RTT씩 늘어남", "middle", sub, 400, 11),
          T(W / 2, H - 22, "(등록: 인증 요청·보안 모드 명령·InitialContextSetup / NG Setup: SCTP 연결 수립 두 번·NGSetupResponse)", "middle", sub, 400, 10.5),
          T(W / 2, H - 5, "PDU 세션 시간은 요청이 gNB에 도착한 뒤부터 재므로 feeder 지연이 들어가지 않음 (그래서 평평함)", "middle", sub, 400, 11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="feeder 지연에 따른 NG 절차 시간">'
            + "".join(g) + '</svg>')

def feeder_outage_svg(rows_, long_res=None):
    """NT-31 그림: 단절마다 연속 ping 시간축(단절 구간 음영) + 단절 길이에 따른 복구 경로. rows_ = [(단절 s, 관찰 s, 손실 %, 결과 문구)]"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common()
    W, L, Rr = 760, 150, 720
    tmax = max([tot for _, tot, _, _ in rows_] + [1])
    X = lambda s: L + (Rr - L) * s / tmax
    g = [T(W / 2, 18, "기존 UE의 연속 ping (0.5 s 간격): 단절 3 s 전부터 복구 뒤 관찰까지", c=ink, w=650, sz=12)]
    y = 40
    for o, tot, loss, res in rows_:
        g += [T(L - 10, y + 16, f"단절 {o} s", "end", ink, 650, 12),
              f'<rect x="{X(0)}" y="{y + 4}" width="{X(tot) - X(0)}" height="18" rx="3" style="fill:{ok};opacity:.20;stroke:{ok}"/>',
              f'<rect x="{X(3)}" y="{y + 4}" width="{X(3 + o) - X(3)}" height="18" style="fill:{bad};opacity:.40;stroke:{bad}"/>',
              T(X(3 + o / 2), y + 17, "단절 (응답 없음)", c=ink, w=600, sz=10.5) if X(3 + o) - X(3) > 90 else "",
              T(X(3 + o) + 6, y + 17, "복구 → 응답 재개", "start", ok, 600, 10.5),
              T(L, y + 40, f"ping 손실 {loss}% ≈ 단절 {o} s / 관찰 {tot:.0f} s = {100 * o / tot:.0f}%  ·  {res}", "start", sub, 400, 11)]
        y += 62
    y += 8
    g += [T(W / 2, y, "복구 경로는 단절 길이에 따라 갈림", c=ink, w=650, sz=12)]
    y += 14
    bx = lambda x, w, t1, t2, t3, c: (f'<rect x="{x}" y="{y}" width="{w}" height="62" rx="5" style="fill:{c};opacity:.14;stroke:{c}"/>'
                                       + T(x + w / 2, y + 19, t1, c=ink, w=650, sz=11.5) + T(x + w / 2, y + 36, t2, c=sub, w=400, sz=10.5)
                                       + T(x + w / 2, y + 52, t3, c=ink, w=600, sz=10.5))
    g += [bx(40, 330, "짧은 단절: N2(SCTP) 연결이 유지됨", "NG Setup 재수립 없이 같은 세션으로 이어짐", "이번 시험: " + ", ".join(f"{o} s" for o, *_ in rows_), ok),
          bx(390, 330, "긴 단절: SCTP가 연결을 끊음", "NG Setup 재수립 + UE context 정리 필요", long_res or "미시험", up)]
    y += 16
    g.append(T(W / 2, y + 66, "SCTP가 연결을 끊는 단절 길이는 하트비트·재전송 설정으로 정해짐 (리눅스 기본값으로 계산하면 약 6~13분, 가운데 9분, 실측은 근거 표) → 긴 단절 시험(n5c)", "middle", sub, 400, 11))
    H = y + 78
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="feeder 단절과 복구">'
            + "".join(g) + '</svg>')

NT30_SEE = ["재생성형 위성에서는 gNB가 위성에 있어, gNB ↔ 5GC의 N2(시그널링)·N3(사용자 데이터)가 feeder link(위성 ↔ 지상국)를 지남",
            "질문: feeder 지연이 NG 절차(NG Setup·등록·PDU 세션)의 타이머에 걸리지 않는가, 설계 지연 범위에서 성공하는가, 어디까지 늘려도 되는가(임계 지연)",
            "시험: 5GC(AMF·UPF) → gNB 방향에 netem으로 지연을 단계별로 더함 (FEEDER_DELAYS). 지연마다 gNB를 새로 띄워 NG Setup부터 접속·데이터까지 한 번씩 수행",
            "인가한 지연이 실제로 걸렸는지는 N3에서 본 ICMP 왕복과 UE ping으로 확인",
            dict(sub="지연을 거는 위치 (도커 네트워크 전체가 아님)"),
            "AMF·UPF 컨테이너(FEEDER_CONTAINERS) 안의 eth0 송신에 우선순위 큐를 붙이고, 목적지가 gNB의 NG 주소인 패킷만 필터로 골라 netem 지연 칸으로 보냄",
            "그래서 코어 내부 통신(AMF ↔ SMF·AUSF·NRF 등)과 UPF ↔ DN 구간, 도커 브리지 자체에는 지연이 걸리지 않음. 필터 설치 여부는 단계마다 feeder_marks.txt의 containers_ok에 기록",
            "판정은 '지연 0 ms 단계 대비 증가분'으로 봄 → 도커 네트워크 자체의 기본 처리 시간은 0 ms 단계에도 똑같이 들어 있어 빼면 사라짐. "
            "증가분이 인가값의 정수배(N3 왕복 1배, 등록·NG Setup 약 3배)로 나오면 도커 쪽에서 더 느려진 것이 없다는 뜻",
            "한계: 지연을 5GC → gNB 한 방향에만 적용 (실제 feeder는 양방향에 나뉨). 요청 → 응답을 기다리는 타이머는 왕복만 보므로 결과가 같지만, 한 방향 지연이 의미 있는 동작은 실제와 다를 수 있음"]
NT31_SEE = ["feeder link가 잠시 끊겼다 이어질 때 gNB가 죽지 않고, 복구 뒤 연결을 다시 세우거나(NG Setup 재수립·세션 복구) 정해진 대로 정리하는가",
            "시험: UE가 연결된 상태에서 5GC → gNB 방향을 FEEDER_OUTAGES초 동안 끊음(100% 손실). 단절 전후로 UE ping을 계속 보내고, 복구 뒤 기존 UE 통신과 새 UE 접속을 확인",
            "복구 경로는 단절 길이에 따라 갈림: 짧으면 N2(SCTP) 연결이 유지돼 그대로 이어지고, 길어서 SCTP가 연결을 끊으면 NG Setup 재수립과 UE context 정리가 필요",
            "확장 관점: 단절을 장애가 아니라 정상 상태로 다루는 S&F(저장 후 전달)의 전 단계",
            "단절 거는 방식: AMF·UPF 컨테이너에서 gNB행 패킷을 100% 버리고(NT-30과 같은 필터), 호스트의 코어 쪽 브리지(CN_IF) 송신도 100% 버려 gNB → 5GC 방향까지 끊음. "
            "컨테이너끼리의 코어 내부 통신은 이 브리지 송신을 지나지 않아 영향 없음",
            dict(sub="긴 단절 (n5c)"),
            "짧은 단절(10·60 s)은 SCTP가 버텨 세션이 그대로 이어지는 경로만 봄. 실제 feeder 단절(지상국 가시 범위 이탈·지상국 전환)은 수 분일 수 있어, SCTP가 연결을 끊는 경로를 따로 시험",
            "SCTP 끊김 예상 시간: 리눅스 커널 SCTP는 상대가 응답하지 않으면 하트비트를 다시 보낼 때마다 오류를 1씩 세고 RTO를 두 배로 늘림(rto_min → 상한 rto_max). "
            "오류가 association_max_retrans(기본 10)에 이르면 그다음 타이머에서 연결을 끊음(COMM_LOST)",
            "재시도 간격은 경로 상태에 따라 다름: 처음엔 hb_interval + RTO. 오류가 pf_retrans(기본 0)를 넘으면 경로가 PF(잠재 장애) 상태가 되어 hb_interval 없이 RTO만 기다리고, "
            "path_max_retrans(기본 5)를 넘으면 INACTIVE가 되어 다시 hb_interval + RTO. 타이머마다 ±RTO/2 무작위 흔들림이 있고, 단절 시작부터 첫 하트비트까지는 0 ~ (hb_interval + RTO)",
            "리눅스 기본값(30 s, RTO 1~60 s, 10, PF 사용)이면 가운데 약 558 s, 범위 약 361~756 s. 단순식 (10 + 1) × (hb_interval + RTO) = 693 s는 PF 상태를 빼먹어 늦게 잡힘. "
            "호스트 sysctl 값으로 계산한 것이라 OAI가 SCTP 소켓 옵션을 따로 정하면 실제와 다름 (실측은 근거 표)",
            "단절 중 5 s마다 호스트의 /proc/net/sctp/assocs에서 gNB의 NGAP 연결(상대 포트 38412)이 사라졌는지 확인 → 사라지면 FEEDER_LONG_HOLD초 더 끊은 뒤 복구 (상한 = 예상 범위의 상한 + 60 s). 끊김 시각은 gNB 로그의 SCTP_COMM_LOST로 다시 맞춤 (gNB가 끊김 처리 중 종료하면 연결 수로는 볼 수 없음)",
            "단절 중 gNB가 종료하면 종료 시점과 원인(assertion·segfault 줄)을 기록하고, 복구 뒤 확인은 하지 않음 (판정 표에 미시행으로 표시)",
            "복구 뒤 확인: NG Setup 재수립(과 걸린 시간), 기존 UE를 정리했는지(UE context 삭제·RRCRelease) 아니면 세션이 이어지는지, 새 UE 접속"]

NT31_STD = ["결론: 긴 단절 뒤 기존 세션을 반드시 이어야 한다는 요구는 표준에 없음. 표준이 정하는 것은 재연결 주체·순서, UE 문맥 보존(UE Retention)의 제안·수락, 정리 절차",
            dict(nest=dict(t="N2 (NGAP over SCTP)", c=[
                "SCTP association은 gNB가 맺음 (TS 38.412 §7) → SCTP가 끊기면 gNB가 다시 맺고 NG Setup부터 다시 함",
                "재연결 뒤 첫 절차는 NG Setup. 기본은 NG Reset처럼 UE 관련 문맥·시그널링 연결 삭제 (TS 38.413 §8.7.1)",
                "UE 문맥 보존(UE Retention): gNB가 NG SETUP REQUEST에 'ues-retained'로 제안하고, AMF가 응답에 같은 IE를 넣으면 수락(없으면 삭제). 한 번의 제안·수락이며, 양쪽이 단절 동안 UE 문맥을 지우지 않아야 의미 있음",
                "NGAP 문맥이 지워져도 AMF 등록·SMF PDU 세션은 남을 수 있음 → UE가 RRCRelease로 idle이 된 뒤 Service Request로 재개. gNB가 UE를 방치하지 않고 정리해야 이 경로가 동작"])),
            dict(nest=dict(t="N3 (GTP-U)", c=[
                "경로 실패는 GTP-U Echo Request·Response로 검출 (TS 23.527 §5, TS 23.007 §20.3.1)",
                "검출 뒤 세션을 유지·재개해야 한다는 의무 조항은 확인한 범위에서 없음"])),
            dict(nest=dict(t="5GS의 위성 관련 규정 (TS 23.501 V20.3.0)", c=[
                "S&F 규정 없음",
                "§5.4.11.9: 계획된 경우 NG Removal로 N2를 통제된 방식으로 걷어냄. feeder link switchover 중 serving AMF 유지 가능, NTN gateway 변경 전 UE를 CM-IDLE로 해제하는 등 기존 절차 활용",
                "§5.4.13: 커버리지 가용 정보 = service link와 feeder link가 모두 연결되는 시간·지역 → feeder 단절도 커버리지 공백. AMF는 공백 동안 UE를 implicit deregistration하지 않도록 타이머 조정 가능",
                "예고 없는 긴 단절에 대한 전용 규정은 없음 → 일반 NGAP/SCTP 규칙이 기준"])),
            dict(nest=dict(t="EPS의 S&F (TS 23.401 V20.1.0 §4.13.9)", c=[
                "S&F 미지원 위성은 feeder link가 없으면 어떤 UE에도 서비스 불가, feeder link가 없는 위성은 S&F 모드로만 동작",
                "S&F 모드: eNB가 S&F 모드 방송, 위성 MME가 지상 정보가 필요한 NAS 절차를 S&F 원인값으로 거절, S&F Wait Timer·Monitoring List 제공",
                "EPS(IoT NTN) 규정이라 5GS gNB의 기대 동작으로 쓰지 않음"])),
            dict(nest=dict(t="이 TC 판정에 쓰는 법", c=[
                "단절·SCTP 끊김으로 gNB가 종료하는 것은 어떤 규격도 허용하지 않음 → Fail 근거",
                "기존 UE: 세션 복구 또는 정의된 정리(UE context 삭제·RRCRelease)면 합격, UE 문맥 보존(UE Retention)은 가점",
                "단절 중 셀 처리(방송 유지·중지·barring)는 5GS 규정이 없어 설계 결정 필요 항목"]))]

def rep_svg(focus):
    """NT-32·33·34·36 개념도: 반복 전송 (N=4). focus = 32(연속 슬롯 선점) | 33(반복 끝 기준 피드백 타이밍) | 34(RV 순환) | 36(DMRS bundling 윈도우)"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common()
    W, H, X0, S = 760, 330, 150, 34   # 슬롯 너비 S
    xs = lambda k: X0 + k * S
    hi = lambda f: acc if focus == f else sub
    op = lambda f: "1" if focus == f else ".45"
    g = [T(W - 10, 14, "개념도 (OAI에 반복 구성 없음), 반복 계수 N = 4", "end", sub, 600, 11)]
    for k in range(17):   # 슬롯 눈금
        g.append(f'<line x1="{xs(k)}" y1="28" x2="{xs(k)}" y2="250" style="stroke:{sub};stroke-width:.5;opacity:.3"/>')
        if k < 16: g.append(T(xs(k) + S / 2, 266, f"{k}", c=sub, sz=10))
    g.append(T(xs(8), 282, "슬롯", c=sub, sz=10.5))
    # DL 반복: DCI 슬롯 0, PDSCH 1~4
    g += [T(X0 - 10, 58, "DL PDSCH", "end", ink, 650, 11.5),
          f'<rect x="{xs(0) + 4}" y="44" width="{S - 8}" height="22" rx="3" style="fill:{sub};opacity:.35"/>', T(xs(0) + S / 2, 59, "DCI", c=ink, sz=10)]
    for i, rv in enumerate((0, 2, 3, 1)):
        k = 1 + i
        g += [f'<rect x="{xs(k) + 1}" y="44" width="{S - 2}" height="22" rx="3" style="fill:{hi(32) if focus != 34 else acc};opacity:{".75" if focus in (32, 34) else ".35"}"/>',
              f'<g style="opacity:{op(34)}">' + T(xs(k) + S / 2, 82, f"RV{rv}", c=hi(34), w=700, sz=11) + "</g>"]
    g += [f'<g style="opacity:{op(32)}"><path d="M{xs(1)},38 h0 V34 H{xs(5)} V38" style="fill:none;stroke:{hi(32)};stroke-width:1.4"/>'
          + T((xs(1) + xs(5)) / 2, 30, "연속 4 슬롯 선점: 같은 UE에 다른 할당 금지 (충돌 0)", c=hi(32), w=600, sz=11) + "</g>",
          f'<g style="opacity:{op(34)}">' + T(xs(5) + 8, 82, "← 반복마다 RV 순환 (rv_id 0이면 0·2·3·1, TS 38.214)", "start", hi(34), 400, 10.5) + "</g>"]
    # HARQ-ACK: 반복 끝 + K1 + Koffset
    g += [T(X0 - 10, 128, "HARQ-ACK", "end", ink, 650, 11.5),
          f'<g style="opacity:{op(33)}"><line x1="{xs(5)}" y1="122" x2="{xs(9)}" y2="122" style="stroke:{hi(33)};stroke-width:1.8"/>'
          + T((xs(5) + xs(9)) / 2, 115, "K1 + Koffset", c=hi(33), w=650, sz=11)
          + f'<path d="M{xs(9)},122 l6,-6 l6,12 l6,-12 l6,6" style="fill:none;stroke:{hi(33)};stroke-width:1.4"/>'
          + f'<rect x="{xs(10) + 6}" y="112" width="{S * 2 - 12}" height="22" rx="3" style="fill:{hi(33)};opacity:.6"/>'
          + T(xs(11), 127, "PUCCH", c=ink, w=650, sz=10.5)
          + T(xs(5), 150, "기준 = 마지막 반복의 끝 (첫 반복이 아님)", "start", hi(33), 400, 10.5) + "</g>"]
    # UL 반복 + DMRS bundling 윈도우
    g += [T(X0 - 10, 208, "UL PUSCH", "end", ink, 650, 11.5)]
    for i in range(4):
        k = 9 + i
        g.append(f'<rect x="{xs(k) + 1}" y="194" width="{S - 2}" height="22" rx="3" style="fill:{hi(36) if focus == 36 else sub};opacity:{".75" if focus == 36 else ".35"}"/>')
    g += [f'<g style="opacity:{op(36)}"><path d="M{xs(9)},224 V230 H{xs(13)} V224" style="fill:none;stroke:{hi(36)};stroke-width:1.4"/>'
          + T((xs(9) + xs(13)) / 2, 244, "DMRS bundling 윈도우: 위상 연속 유지", c=hi(36), w=600, sz=11)
          + T(xs(13) + 8, 196, "윈도우를 끊는 일:", "start", hi(36), 600, 10.5)
          + T(xs(13) + 8, 210, "하향 슬롯·긴 간격,", "start", hi(36), 400, 10.5)
          + T(xs(13) + 8, 224, "다른 UL·취소·전력 변경", "start", hi(36), 400, 10.5) + "</g>"]
    note = {32: "반복 N이 설정되면 스케줄러가 N개의 연속 슬롯을 그 UE에 묶어 둬야 함 (중간에 같은 UE에 다른 할당을 주면 충돌)",
            33: "HARQ-ACK·SR 시점은 마지막 반복의 끝에서 K1(+ Koffset)만큼 뒤. N과 Koffset을 더하면 지시 범위를 넘을 수 있어 경계 조건이 필요",
            34: "피드백을 끄면 반복이 유일한 오류 보호 수단 → 반복마다 RV가 바뀌어야 결합 이득이 남 (RV0만 반복하면 이득 제한)",
            36: "DMRS bundling = 반복 구간의 DMRS를 묶어 채널 추정을 개선 (전력 제한 단말의 상향 커버리지). 대신 윈도우 안 연속성이 스케줄러를 강하게 제약"}[focus]
    g.append(T(W / 2, H - 18, note, "middle", sub, 400, 11))
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="반복 전송 개념도">'
            + "".join(g) + '</svg>')

def msg3rep_svg():
    """NT-35 개념도: 프리앰블 자원 분할 → RAR의 반복 지시 → Msg3 반복"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common()
    W, H = 760, 270
    g = [T(W / 2, 16, "개념도 (OAI에 Msg3 repetition 없음)", c=sub, w=600, sz=11.5),
         T(30, 48, "① PRACH 프리앰블 자원 분할 (RACH 구성)", "start", ink, 650, 12)]
    parts = [("일반 4단계 RA", 300, sub), ("RedCap 조기 식별", 190, up), ("Msg3 반복 요청", 190, acc)]
    x = 30
    for lab, w, c in parts:
        g += [f'<rect x="{x}" y="58" width="{w}" height="30" rx="3" style="fill:{c};opacity:.25;stroke:{c}"/>', T(x + w / 2, 78, lab, c=ink, w=600, sz=11.5)]
        x += w + 4
    g += [T(30, 106, "UE가 Msg3 반복이 필요하면 전용 자원으로 프리앰블을 보내 요청함 → 두 분할이 겹치면 RedCap 식별과 반복 요청이 섞임 (충돌 0건이 합격 기준)", "start", sub, 400, 10.5),
          T(30, 140, "② RAR UL grant에 반복 횟수 지시", "start", ink, 650, 12),
          f'<rect x="30" y="150" width="220" height="28" rx="3" style="fill:{acc};opacity:.25;stroke:{acc}"/>', T(140, 169, "RAR: grant + 반복 횟수", c=ink, w=600, sz=11.5),
          T(30, 212, "③ Msg3 PUSCH 반복", "start", ink, 650, 12)]
    for i in range(4):
        g += [f'<rect x="{270 + i * 52}" y="200" width="48" height="26" rx="3" style="fill:{acc};opacity:.55"/>', T(294 + i * 52, 218, f"Msg3 #{i + 1}", c=ink, w=600, sz=10.5)]
    g += [f'<line x1="250" y1="164" x2="300" y2="198" style="stroke:{acc};stroke-width:1.6" marker-end="url(#m3a)"/>',
          T(W / 2, H - 14, "Msg3는 전용 구성이 적용되기 전 단계라 링크 버짓상 가장 약함 → 위성 IoT의 접속 성공률을 좌우 (Rel-17 커버리지 향상)", "middle", sub, 400, 11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="Msg3 repetition 개념도">'
            f'<defs>{mk_("m3a", acc)}</defs>' + "".join(g) + '</svg>')

def la_svg():
    """NT-37 그림: 오류를 아는 곳 — DL은 UE(무선 피드백 필요), UL은 gNB 자신(피드백 불필요). OAI는 UL 갱신까지 멈춤"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common()
    W, H = 760, 444
    XG, XU = 120, 360   # 각 칸 안의 gNB·UE 세로선 (칸 시작 기준)
    ACT_C = {"ADD": ("var(--fail)", "var(--fail-bg)"), "MODIFY": ("var(--partial)", "var(--partial-bg)")}
    def fix(x0, tc, act, desc):
        """그림 칸 아래 '수정 방향': TC는 굵게, 코드 액션은 대시보드 배지와 같은 글자색·바탕색"""
        fc, bc = ACT_C[act]; cw = 9 + 7.2 * len(act)
        return (T(x0 + 30, 380, tc, "start", ink, 700, 11.5)
                + f'<rect x="{x0 + 76}" y="{368}" width="{cw:.0f}" height="17" rx="4" style="fill:{bc}"/>'
                + T(x0 + 76 + cw / 2, 380, act, "middle", fc, 700, 10.5)
                + T(x0 + 76 + cw + 8, 380, desc, "start", sub, 400, 10.5))
    def node(x, y, w, h, c, t1, t2=""):
        return (f'<rect x="{x - w / 2}" y="{y}" width="{w}" height="{h}" rx="5" style="fill:{c};opacity:.16;stroke:{c}"/>'
                + T(x, y + (h / 2 + 4 if not t2 else h / 2 - 3), t1, c=ink, w=650, sz=11) + (T(x, y + h / 2 + 12, t2, c=sub, sz=10) if t2 else ""))
    g = []
    # ---------- DL ----------
    x0 = 10
    g += [T(x0 + 180, 20, "DL: 오류를 아는 곳 = UE", c=ink, w=700, sz=12.5),
          T(x0 + XG - 60, 44, "gNB", c=ink, w=700, sz=11.5), T(x0 + XU - 60, 44, "UE", c=ink, w=700, sz=11.5),
          f'<line x1="{x0 + XG - 60}" y1="52" x2="{x0 + XG - 60}" y2="100" style="stroke:{ink};stroke-width:1.2"/>',
          f'<line x1="{x0 + XU - 60}" y1="52" x2="{x0 + XU - 60}" y2="100" style="stroke:{ink};stroke-width:1.2"/>',
          f'<line x1="{x0 + XG - 60}" y1="78" x2="{x0 + XU - 62}" y2="98" style="stroke:{ink};stroke-width:1.7" marker-end="url(#la)"/>', T(x0 + 180, 80, "PDSCH", c=ink, w=600, sz=11),
          node(x0 + XU - 60, 104, 120, 34, acc, "CRC 검사", "성공·실패를 UE만 앎"),
          f'<line x1="{x0 + XU - 62}" y1="160" x2="{x0 + XG - 58}" y2="190" style="stroke:{bad};stroke-width:1.8;stroke-dasharray:5 4" marker-end="url(#lb)"/>',
          T(x0 + 180, 166, "HARQ-ACK (무선 피드백)", c=bad, w=650, sz=11), T(x0 + 200, 196, "✕ 피드백 끔 → 안 옴", c=bad, w=700, sz=11),
          node(x0 + XG - 60, 206, 116, 34, sub, "BLER 추정", "입력 없음"),
          f'<line x1="{x0 + XG - 60}" y1="240" x2="{x0 + XG - 60}" y2="258" style="stroke:{ink};stroke-width:1.5" marker-end="url(#la)"/>',
          node(x0 + XG - 60, 260, 116, 34, up, "DL MCS", "마지막 값에 머묾"),
          T(x0 + 180, 322, "gNB는 무선 피드백 없이는 DL 오류를 알 수 없음", c=ink, w=600, sz=11),
          T(x0 + 180, 338, "→ 피드백을 끄면 고리가 끊김 (정책으로 정해야 함)", c=sub, sz=10.5),
          T(x0 + 180, 354, "이번 실행: 27~28에 머묾 (rfsim은 채널 오류가 없어 문제가 안 드러남)", c=sub, sz=10),
          fix(x0, "NT-37", "ADD", "피드백 없는 프로세스의 MCS·반복 정책 신설")]
    # ---------- UL ----------
    x0 = 390
    g += [f'<line x1="380" y1="14" x2="380" y2="392" style="stroke:{sub};stroke-width:.8;opacity:.5"/>',
          T(x0 + 180, 20, "UL: 오류를 아는 곳 = gNB 자신", c=ink, w=700, sz=12.5),
          T(x0 + XG - 60, 44, "gNB", c=ink, w=700, sz=11.5), T(x0 + XU - 60, 44, "UE", c=ink, w=700, sz=11.5),
          f'<line x1="{x0 + XG - 60}" y1="52" x2="{x0 + XG - 60}" y2="100" style="stroke:{ink};stroke-width:1.2"/>',
          f'<line x1="{x0 + XU - 60}" y1="52" x2="{x0 + XU - 60}" y2="100" style="stroke:{ink};stroke-width:1.2"/>',
          f'<line x1="{x0 + XU - 60}" y1="78" x2="{x0 + XG - 58}" y2="98" style="stroke:{ink};stroke-width:1.7" marker-end="url(#la)"/>', T(x0 + 180, 80, "PUSCH", c=ink, w=600, sz=11),
          node(x0 + XG - 60, 104, 116, 34, ok, "CRC 검사", "gNB가 디코딩하며 바로 앎"),
          f'<line x1="{x0 + XG - 60}" y1="138" x2="{x0 + XG - 60}" y2="154" style="stroke:{bad};stroke-width:1.8;stroke-dasharray:5 4" marker-end="url(#lb)"/>',
          node(x0 + XG - 60, 156, 116, 34, bad, "BLER 추정", "실패가 안 들어와 0에 고정"),
          T(x0 + 200, 132, "원래는 gNB 안에서 고리가 닫힘", "start", ok, 700, 11), T(x0 + 200, 147, "(HARQ 피드백을 꺼도 그대로여야 함)", "start", ok, 400, 10.5),
          T(x0 + 200, 168, "✕ OAI: disable_harq면", "start", bad, 700, 11), T(x0 + 200, 183, "CRC 결과를 보지 않음", "start", bad, 700, 11),
          T(x0 + 200, 198, "→ 실패가 BLER에 안 들어감", "start", bad, 400, 10.5),
          f'<line x1="{x0 + XG - 60}" y1="190" x2="{x0 + XG - 60}" y2="256" style="stroke:{bad};stroke-width:1.7" marker-end="url(#lb)"/>',
          T(x0 + XG - 50, 214, "BLER 0 → 목표보다 낮다고", "start", bad, 700, 11), T(x0 + XG - 50, 229, "보고 MCS를 계속 올림", "start", bad, 700, 11),
          node(x0 + XG - 60, 260, 116, 34, bad, "UL MCS", "발산 (이번: 27, 256QAM)"),
          T(x0 + 180, 322, "UL은 피드백을 꺼도 링크 adaptation을 유지할 수 있음", c=ink, w=600, sz=11),
          T(x0 + 180, 338, "→ OAI는 CRC 실패를 BLER에 넣지 않음 (BLER 0 고정)", c=bad, sz=10.5),
          T(x0 + 180, 353, "→ MCS가 올라가기만 함 → UL 손실 → RLF", c=bad, sz=10.5),
          fix(x0, "NT-17", "MODIFY", "PUSCH CRC 실패를 UL BLER 통계에 넣기")]
    g += [T(W / 2, H - 14, "HARQ 피드백 끄기는 UE → gNB의 HARQ-ACK(DL 결과 보고)를 없애는 것. UL 결과(PUSCH CRC)는 원래 gNB에 있으므로 영향이 없어야 함", "middle", sub, 400, 11)]
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="DL·UL 오류를 아는 곳과 링크 adaptation">'
            f'<defs>{mk_("la", ink)}{mk_("lb", bad)}{mk_("lo", ok)}</defs>' + "".join(g) + '</svg>')

REP_SEE = {
 32: ["반복 전송(슬롯 집성): 같은 전송 블록을 N개(n2·n4·n8)의 연속 슬롯에 되풀이해 보내, 위성 링크 버짓 부족을 시간으로 메우는 L2 수단",
      "질문: 반복 계수 구성(IE)이 만들어지고, 스케줄러가 그 N개 슬롯을 실제로 묶어 두는가 (그 구간에 같은 UE에 다른 할당 없음)",
      "구성 필드: PDSCH·PUSCH의 슬롯 집성(AggregationFactor), Rel-16·17의 시간 영역 할당별 반복 횟수 등 (TS 38.331·38.214)",
      "이 기능이 없으면 반복을 전제로 한 NT-33·34·36은 시험할 수 없음 → 미지원이면 gap으로 확정하고 후속 항목을 Blocked로 판정 (TC 합격 기준 3)"],
 33: ["반복 구간과 Koffset이 겹칠 때 HARQ-ACK·SR 시점 계산: 기준은 마지막 반복의 끝이고, 거기서 K1(+ NTN의 Koffset)만큼 뒤",
      "질문: 반복 종료 시점 기준으로 정확히 계산되는가, 반복 N과 Koffset을 더한 값이 지시 범위를 넘는 경계에서 넘침·음수 슬롯이 없는가",
      "반복 N과 LEO Koffset이 동시에 걸리는 것은 IoT-NTN 고유 조건 (각각은 범위 안이어도 합이 넘을 수 있음)",
      "반복(NT-32)이 없으면 시험할 수 없음. Koffset 단독의 타이밍은 NT-07·NT-25에서 확인"],
 34: ["피드백 없이 반복 전송할 때 반복마다 RV(redundancy version)를 바꿔 보내는가: rv_id 0이면 0 → 2 → 3 → 1 순서 (TS 38.214)",
      "질문: RV가 규격 순서대로 순환하는가, 같은 RV만 되풀이하지 않는가 (설정상 의도한 경우 제외)",
      "HARQ 피드백을 끄면 맹목 반복이 유일한 오류 보호 수단이고, 그 결합 이득은 RV가 순환할 때만 나옴",
      "선행: NT-17(HARQ 피드백 끄기)과 NT-32(반복)가 있어야 시험 가능"],
 36: ["DMRS(Demodulation Reference Signal, 복조 참조 신호): 데이터 채널(PDSCH·PUSCH) 안에 정해진 위치로 끼워 보내는, 받는 쪽이 미리 아는 신호. "
      "받는 쪽은 이 신호가 어떻게 일그러져 왔는지로 채널(감쇠·위상)을 추정해 같은 슬롯의 데이터를 복조함",
      "DMRS bundling: 반복 구간 여러 슬롯의 DMRS를 묶어 함께 채널 추정에 쓰는 Rel-17 수단. 신호가 약해도 추정이 정확해져, 전력이 제한된 IoT 단말의 상향 커버리지를 실제로 늘림",
      "질문: 지원하면 번들링 윈도우 안에서 스케줄링 갭·주파수 도약 규칙 위반이 없는가, 지원하지 않으면 그 사실과 도입 때 필요한 스케줄러 제약을 문서화",
      dict(sub="도입 때 필요한 스케줄러 제약 (TS 38.214 §6.1.7, 문서화 대상)"),
      "윈도우 안에서는 UE가 위상을 연속으로 유지해야 함 → 위상 연속을 깨는 일이 생기지 않게 스케줄링해야 함",
      dict(nest=dict(t="위상 연속을 깨는 이벤트 (TS 38.214 §6.1.7): 스케줄러가 윈도우 안에서 만들지 말아야 할 것", c=[
          "TDD 하향 슬롯·하향 수신·하향 모니터링, SBFD ↔ non-SBFD 전환",
          "연속한 두 전송 사이의 간격: 단말 능력이 있으면 13 심볼 초과, 없으면 0이 아닌 간격",
          "두 전송 사이에 끼어든 다른 상향 전송, 전송의 취소·드롭",
          "SRS 자원 세트 전환, PUCCH의 공간 관계·전력 제어 파라미터 변경"])),
      "주파수 도약은 금지되지 않음: DMRS bundling이 켜져 있으면 pusch-FrequencyHoppingInterval(N_FH) 슬롯 단위로 도약 (TS 38.214 §6.3.1)",
      "그래서 반복(NT-32)이 먼저 있어야 하고, 스케줄러가 윈도우 단위로 자원을 묶어 두는 기능이 필요"]}
NT35_SEE = ["Msg3 repetition(Rel-17 커버리지 향상): UE가 Msg3를 반복해 보내야 할 때 전용 PRACH 자원(프리앰블 분할)으로 요청하고, gNB가 RAR UL grant에 반복 횟수를 지시",
            "질문: gNB가 전용 자원의 프리앰블로 반복 요청을 알아보고, RAR에 반복을 반영하고, 반복된 Msg3를 받는가",
            "RedCap 조기 식별도 같은 프리앰블 분할 방식을 써서, 두 분할이 겹치지 않는지(자원 충돌 0건)도 합격 기준",
            "Msg3는 전용 구성이 적용되기 전 단계라 링크 버짓상 가장 약한 지점 → 위성 IoT의 접속 성공률을 좌우"]
NT37_SEE = ["링크 adaptation: 링크 품질(오류율·채널 상태)에 따라 MCS를 바꾸는 기능. 오류율(BLER)을 보고 MCS를 올리고 내림. DL은 UE의 HARQ ACK/NACK, UL은 gNB가 아는 PUSCH CRC가 입력",
            "HARQ 피드백을 끄면(NT-17) DL은 입력이 사라지고, LEO에서는 CSI 보고가 도착할 때 이미 기하 조건이 변해 있음 → 링크 adaptation이 성립하지 않음",
            "질문: 피드백 없는 조건에서 MCS가 발산하거나 최저값에 고착되지 않는가, 고정 MCS·반복 계수 정책을 정의하고 적용 결과가 안정적인가",
            "UL은 피드백을 꺼도 gNB가 PUSCH CRC로 오류를 알 수 있으므로, 링크 adaptation을 유지해야 함"]

# ---------- 그림이 없는 TC의 개념도 (판정과 무관, legend 끝에 덧붙임) ----------
def _wrap(W, H, label, g, defs=""):
    return (f'<svg viewBox="0 0 {W} {H}" width="100%" style="max-width:{W}px;height:auto;display:block;margin:6px auto 4px" role="img" aria-label="{label}">'
            f'<defs>{defs}</defs>' + "".join(g) + '</svg>')
def _box(T, x, y, w, h, c, t1, t2="", ink="var(--ink)", sub="var(--ink3)", op=".16"):
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5" style="fill:{c};opacity:{op};stroke:{c}"/>'
            + T(x + w / 2, y + (h / 2 + 4 if not t2 else h / 2 - 3), t1, c=ink, w=650, sz=11.5) + (T(x + w / 2, y + h / 2 + 13, t2, c=sub, w=400, sz=10.5) if t2 else ""))
def _arr(x1, y1, x2, y2, c, m, dash=False):
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" style="stroke:{c};stroke-width:1.7{";stroke-dasharray:5 4" if dash else ""}" marker-end="url(#{m})"/>'

def fig00():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 230
    g = [_box(T, 20, 60, 170, 56, sub, "위성체 탑재 컴퓨터", "GNSS·궤도 결정, 시각(PPS)"),
         _box(T, 290, 60, 180, 56, acc, "on-board gNB", "SIB19 생성 (epochTime·ephemeris)", op=".2"),
         _box(T, 560, 60, 190, 56, sub, "UE", "자기 위치 + 위성 위치 → TA·Doppler"),
         _arr(190, 78, 288, 78, acc, "f0a"), T(239, 70, "위성 위치", c=acc, w=650, sz=11),
         _arr(190, 100, 288, 100, acc, "f0a"), T(239, 115, "시각", c=acc, w=650, sz=11),
         _arr(470, 88, 558, 88, ink, "f0b"), T(514, 80, "SIB19 방송", c=ink, w=600, sz=11),
         f'<path d="M180,44 h120" style="stroke:{acc};stroke-width:1"/>',
         T(240, 38, "이 TC의 대상: 탑재 컴퓨터 → gNB 입력 인터페이스", c=acc, w=650, sz=11.5),
         T(W / 2, 160, "gNB는 위성 위치를 스스로 알 수 없음 → 탑재 컴퓨터가 준 위치를 epochTime에 맞춰 SIB19에 실어야 함", c=sub, sz=11),
         T(W / 2, 180, "위치의 시각(epoch)과 gNB의 SFN이 대응돼야 UE가 같은 시점의 위성 위치로 계산함 (시각 입력 인터페이스)", c=sub, sz=11),
         T(W / 2, 205, "rfsim 시험에서는 이 입력을 채널 모델이 대신 넣어 줌 → 실제 탑재 환경의 입력 경로는 정적 검색으로 확인", c=sub, sz=11)]
    return _wrap(W, H, "위성 정보 공급 경로", g, mk_("f0a", acc) + mk_("f0b", ink))

def fig01():
    """NT-01 그림: si-Periodicity(주기) 안에 길이 si-WindowLength(w)인 창이 차례로 놓이고, si-WindowPosition-r17(k)번째 창에서 SIB19를 보냄"""
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 204
    X0, X1, NP, NW, K = 40, 720, 2, 6, 2   # 주기 2개, 주기 안의 창 6개, SIB19는 2번째 창
    Pw = (X1 - X0) / NP; Ww = Pw * 0.12
    px = lambda i: X0 + Pw * i
    wx = lambda i, j: px(i) + Ww * j
    g = [T(X0, 22, "시간 (슬롯) →", "start", sub, 400, 10.5)]
    for i in range(NP):
        g.append(f'<rect x="{px(i)}" y="58" width="{Pw - 3}" height="34" rx="2" style="fill:{sub};opacity:.08;stroke:{sub}"/>')
        for j in range(NW):
            sel = (j + 1 == K)
            g.append(f'<rect x="{wx(i, j) + 1}" y="62" width="{Ww - 2}" height="26" rx="2" style="fill:{acc if sel else sub};opacity:{".28" if sel else ".14"};stroke:{acc if sel else sub};stroke-width:{1.4 if sel else .8}"/>')
            g.append(T(wx(i, j) + Ww / 2, 54, f"창 {j + 1}", c=acc if sel else sub, w=650 if sel else 400, sz=10))
            if sel:
                g += [f'<rect x="{wx(i, j) + Ww * 0.25}" y="66" width="{Ww * 0.3}" height="18" rx="2" style="fill:{acc};opacity:.9"/>',
                      T(wx(i, j) + Ww * 0.4, 108, "SIB19", c=acc, w=700, sz=10.5)]
        g.append(T(px(i) + Ww * NW + (Pw - Ww * NW) / 2, 80, "…", c=sub, sz=12))
    # si-Periodicity
    g += [f'<path d="M{px(0)},126 v6 H{px(1)} v-6" style="fill:none;stroke:{ink};stroke-width:1.3"/>',
          T((px(0) + px(1)) / 2, 148, "si-Periodicity: SI 메시지가 돌아오는 주기 (무선 프레임 단위)", c=ink, w=650, sz=11)]
    # si-WindowLength
    g += [f'<path d="M{wx(1, 2)},96 v-4 M{wx(1, 2)},100 H{wx(1, 3)} M{wx(1, 3)},96 v-4" style="fill:none;stroke:{up};stroke-width:1.3"/>',
          f'<line x1="{wx(1, 2)}" y1="100" x2="{wx(1, 3)}" y2="100" style="stroke:{up};stroke-width:1.3"/>',
          T(wx(1, 3) + 8, 118, "si-WindowLength (w): 창 하나의 길이 (슬롯)", "start", up, 650, 11),
          f'<line x1="{(wx(1, 2) + wx(1, 3)) / 2}" y1="102" x2="{wx(1, 3) + 4}" y2="112" style="stroke:{up};stroke-width:1"/>']
    # si-WindowPosition-r17
    g += [f'<line x1="{px(0)}" y1="186" x2="{wx(0, K - 1)}" y2="186" style="stroke:{acc};stroke-width:1.6" marker-end="url(#f1a)"/>',
          f'<path d="M{px(0)},180 v12 M{wx(0, K - 1)},180 v12" style="stroke:{acc};stroke-width:1.2"/>',
          T((px(0) + wx(0, K - 1)) / 2, 178, "(k − 1) × w", c=acc, w=650, sz=10.5),
          f'<line x1="{wx(0, K - 1)}" y1="90" x2="{wx(0, K - 1)}" y2="180" style="stroke:{acc};stroke-width:1.2;stroke-dasharray:3 3"/>',
          T(wx(0, K - 1) + Ww + 10, 192, f"si-WindowPosition-r17 (k = {K}): 주기 안에서 SIB19가 실린 SI 메시지의 창 순번", "start", acc, 650, 11)]
    return _wrap(W, H, "SI 주기·창 길이·창 위치와 SIB19", g, mk_("f1a", acc))
FIG01_NOTE = [   # 그림 아래 설명 (일반 글자, 왼쪽 맞춤 목록)
    dict(nest=dict(t="창 시작 위치 (TS 38.331 §5.2.2.3.2)", c=[
        "x = (si-WindowPosition − 1) × w (슬롯)",
        "SFN mod T = ⌊x / N⌋인 프레임의 슬롯 x mod N에서 창이 시작",
        "T = si-Periodicity (무선 프레임), N = 프레임당 슬롯 수"])),
    dict(nest=dict(t="세 값을 알리는 곳 (모두 SIB1, TS 38.331)", c=[
        "si-WindowLength: si-SchedulingInfo (모든 SI 메시지에 공통인 창 길이)",
        "si-Periodicity-r17·si-WindowPosition-r17: si-SchedulingInfo-v1700의 schedulingInfoList2-r17 (SchedulingInfo2-r17, SI 메시지마다)",
        "SIB19는 SIB-TypeInfo-v1700으로만 매핑되므로 늘 schedulingInfoList2로 스케줄되고, 창 위치는 si-WindowPosition으로 정해짐"])),
    "gNB는 그 창 안에서 SIB19를 보내야 함 (창 안에서는 여러 번 보낼 수 있음)",
    dict(nest=dict(t="확인", c=["SIB19 송출 간격 = si-Periodicity", "송출 위치 = k번째 창 안", "디코딩 오류 0"]))]

def fig02():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 270
    cx, cy, r = 170, 170, 80
    # 위성 위치 벡터 p와 속도 v: 원 궤도라 v ⊥ p (판정 표의 'r·v 방향 코사인'). 화면 좌표(y 아래)에서 계산
    px, py = 150, -110; R = math.hypot(px, py); ux, uy = px / R, py / R; tx, ty = -uy, ux   # t = p를 시계 방향으로 90° 돌린 접선
    sx, sy = cx + px, cy + py; L = 72; a = 9
    arc = lambda d: (cx + R * math.cos(math.radians(d)), cy + R * math.sin(math.radians(d)))
    a0, a1 = arc(-66), arc(-18)
    g = [f'<circle cx="{cx}" cy="{cy}" r="{r}" style="fill:{ok};opacity:.12;stroke:{ok}"/>', T(cx, cy + 4, "지구 (ECEF 원점)", c=ink, w=600, sz=11),
         f'<path d="M{a0[0]:.1f},{a0[1]:.1f} A{R:.1f},{R:.1f} 0 0 1 {a1[0]:.1f},{a1[1]:.1f}" style="fill:none;stroke:{sub};stroke-width:1;stroke-dasharray:4 4"/>',
         T(a0[0] - 6, a0[1] + 12, "궤도 (원)", "end", sub, 400, 10),
         _arr(cx, cy, sx - 9 * ux, sy - 9 * uy, acc, "f2a"), T(cx + 0.45 * px - 18, cy + 0.45 * py - 10, "위치 (x, y, z)", c=acc, w=600, sz=11),
         f'<path d="M{sx - a * ux:.1f},{sy - a * uy:.1f} L{sx - a * ux + a * tx:.1f},{sy - a * uy + a * ty:.1f} L{sx + a * tx:.1f},{sy + a * ty:.1f}" style="fill:none;stroke:{sub};stroke-width:1"/>',
         _arr(sx, sy, sx + L * tx, sy + L * ty, up, "f2b"), T(sx + L * tx + 8, sy + L * ty + 4, "속도 (vx, vy, vz)", "start", up, 600, 11),
         T(sx - 2.6 * a * ux + 1.2 * a * tx, sy - 2.6 * a * uy + 1.2 * a * ty + 4, "90°", c=sub, w=600, sz=10),
         f'<circle cx="{sx}" cy="{sy}" r="8" style="fill:{acc}"/>', T(sx, sy - 14, "위성", c=acc, w=650, sz=11.5),
         f'<circle cx="{cx - 30}" cy="{cy - r + 2}" r="5" style="fill:{ink}"/>', T(cx - 30, cy - r - 8, "UE", c=ink, w=600, sz=10.5)]
    rows_ = [("ephemeris", "위성 위치·속도 (ECEF) 또는 궤도 요소"), ("epochTime", "그 위치가 맞는 시각 (SFN·subframe)"), ("ta-Common", "공통 TA (재생형: 기준점 = 위성 → 0)"),
             ("cellSpecificKoffset", "스케줄 오프셋 (왕복 지연 슬롯)"), ("ntn-UlSyncValidityDuration", "위 값이 유효한 시간 (필수)")]
    for i, (k, v) in enumerate(rows_):
        g += [T(482, 52 + 30 * i, k, "start", ink, 700, 11.5), T(482, 66 + 30 * i, v, "start", sub, 400, 10.5)]
    g += [T(W / 2, H - 10, "NTN-Config 값이 궤도 시나리오의 계산값과 맞는지 확인: 위성 반지름·속도, epoch, ta-Common, 필수 필드", c=sub, sz=11)]
    return _wrap(W, H, "NTN-Config 필드", g, mk_("f2a", acc) + mk_("f2b", up))

def fig03():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 220
    g = [_box(T, 20, 30, 330, 56, acc, "positionVelocity-r17 (상태 벡터)", "위치 x·y·z + 속도 vx·vy·vz, 정해진 단위로 양자화", op=".18"),
         _box(T, 410, 30, 330, 56, sub, "orbital-r17 (궤도 요소)", "장반경·이심률·경사각·승교점·근지점·평균 근점이각"),
         T(W / 2, 112, "양자화 오차가 TA 오차로 이어지는 연쇄", c=ink, w=650, sz=12)]
    chain = ["위치 양자화 오차", "+ 속도 오차 × 유효시간", "= 위성 위치 오차 (m)", "× 2 ÷ 빛의 속도", "= TA 오차 (ns)"]
    x = 20; w = 128
    for i, s in enumerate(chain):
        c = acc if i == len(chain) - 1 else sub
        g += [f'<rect x="{x}" y="126" width="{w}" height="34" rx="5" style="fill:{c};opacity:.14;stroke:{c}"/>', T(x + w / 2, 147, s, c=ink, w=600, sz=10.5)]
        if i < len(chain) - 1: g.append(_arr(x + w + 1, 143, x + w + 15, 143, ink, "f3a"))
        x += w + 17
    g.append(T(W / 2, 196, "Ephemeris 형식은 하나 이상만 정상 인코딩되면 되며, 그 형식의 양자화 오차가 타이밍 요구조건(TA 허용 오차) 안이어야 함", c=sub, sz=11))
    return _wrap(W, H, "ephemeris 형식과 양자화", g, mk_("f3a", ink))

def fig04():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 250
    X0, X1, N = 200, 730, 3
    xs = lambda i: X0 + (X1 - X0) * i / N
    g = []
    for i in range(N):
        g += [f'<rect x="{xs(i)}" y="30" width="{xs(i + 1) - xs(i) - 2}" height="18" rx="2" style="fill:{sub};opacity:.10;stroke:{sub}"/>', T((xs(i) + xs(i + 1)) / 2, 43, f"수정 주기 {i + 1}", c=sub, sz=10.5)]
    g += [T(X0 - 10, 84, "SIB19의 4개 필드", "end", ink, 650, 11.5), T(X0 - 10, 98, "(ephemeris·epoch·ta·유효시간)", "end", sub, 400, 9.5)]
    for k in range(12):
        x = X0 + 12 + k * (X1 - X0 - 24) / 11
        g.append(f'<rect x="{x - 5}" y="76" width="10" height="16" rx="2" style="fill:{acc};opacity:{0.35 + 0.05 * (k % 3)}"/>')
    g += [T((X0 + X1) / 2, 116, "내용이 SIB19마다 바뀌어도 valueTag 그대로, 변경 통지 없음 (TS 38.331 NTN-Config 필드 설명)", c=acc, w=600, sz=11),
          T(X0 - 10, 160, "그 밖의 SI 변경", "end", ink, 650, 11.5),
          f'<rect x="{xs(0) + 40}" y="148" width="90" height="20" rx="3" style="fill:{up};opacity:.30;stroke:{up}"/>', T(xs(0) + 85, 162, "변경 통지", c=ink, w=600, sz=10.5),
          T(xs(0) + 85, 184, "Short Message (P-RNTI)", c=sub, sz=10),
          _arr(xs(0) + 130, 158, xs(1) + 6, 158, up, "f4a"),
          f'<rect x="{xs(1) + 8}" y="148" width="150" height="20" rx="3" style="fill:{up};opacity:.30;stroke:{up}"/>', T(xs(1) + 83, 162, "새 SI 적용, valueTag + 1", c=ink, w=600, sz=10.5),
          T(W / 2, 218, "위성 위치처럼 계속 바뀌는 값은 통지 없이 갱신하고, 나머지 SI 변경은 앞 주기에 통지한 뒤 다음 주기부터 적용", c=sub, sz=11),
          T(W / 2, 236, "그래서 UE는 SIB19 내용 변화로는 valueTag가 바뀌지 않는 것을 정상으로 받아들여야 함", c=sub, sz=11)]
    return _wrap(W, H, "SIB19 갱신과 SI 변경 통지", g, mk_("f4a", up))

def fig05():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 210
    X0, X1 = 40, 720
    sf = [1020, 1021, 1022, 1023, 0, 1, 2, 3]
    xs = lambda i: X0 + (X1 - X0) * (i + 0.5) / len(sf)
    g = [f'<line x1="{X0}" y1="70" x2="{X1}" y2="70" style="stroke:{ink};stroke-width:1.2"/>']
    for i, s in enumerate(sf):
        g += [f'<line x1="{xs(i)}" y1="64" x2="{xs(i)}" y2="76" style="stroke:{ink}"/>', T(xs(i), 92, f"SFN {s}", c=sub, sz=10.5)]
        if i % 2 == 0:
            g += [f'<rect x="{xs(i) - 22}" y="34" width="44" height="20" rx="3" style="fill:{acc};opacity:.75"/>', T(xs(i), 48, "SIB19", c="#fff", w=700, sz=10),
                  T(xs(i), 116, f"epoch = {s}", c=acc, w=600, sz=10.5)]
    g += [f'<path d="M{(xs(3) + xs(4)) / 2},58 v24" style="stroke:{bad};stroke-width:1.5;stroke-dasharray:3 3"/>',
          T((xs(3) + xs(4)) / 2, 132, "SFN 롤오버 (1023 → 0)", c=bad, w=600, sz=11),
          T(W / 2, 166, "epochTime = 그 SIB19의 위성 위치가 맞는 시점. 이번 구현은 '보내는 프레임'을 epoch로 씀 (epoch − 송출 SFN = 0)", c=sub, sz=11),
          T(W / 2, 186, "롤오버 전후에도 epoch가 SFN을 따라 끊김 없이 이어져야 UE가 위치를 잘못 외삽하지 않음", c=sub, sz=11)]
    return _wrap(W, H, "epochTime과 SFN 롤오버", g)

def fig06():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 260
    X0 = 40
    g = [f'<line x1="{X0}" y1="60" x2="{X0 + 312}" y2="60" style="stroke:{ink};stroke-width:1.2"/>',
         f'<rect x="{X0}" y="50" width="12" height="20" rx="2" style="fill:{acc}"/>', T(X0 + 6, 42, "SIB19 수신", c=acc, w=650, sz=11),
         f'<rect x="{X0 + 12}" y="54" width="300" height="12" rx="2" style="fill:{acc};opacity:.25;stroke:{acc}"/>', T(X0 + 162, 86, "T430 = ntn-UlSyncValidityDuration (다음 SIB19를 받으면 다시 시작)", c=acc, w=600, sz=10.5),
         f'<path d="M{X0 + 312},46 v28" style="stroke:{bad};stroke-width:2"/>', T(X0 + 318, 50, "만료", "start", bad, 700, 11),
         T(X0 + 318, 64, "UL 동기 잃음 → UE UL 중단", "start", bad, 400, 10.5)]
    br = [("default (OAI 원래)", "SIB19를 다시 받아도 회복 안 함 → gNB가 UL 실패로 해제", bad),
          ("resume", "UL 재개 → SR 한도 → C-RNTI RA로 회복", ok),
          ("ra", "곧바로 C-RNTI RA로 회복", ok)]
    for i, (a, b, c) in enumerate(br):
        y = 122 + 38 * i
        g += [_arr(X0 + 330, 76, 440, y + 14, c, "f6" + ("b" if c == bad else "o")), _box(T, 444, y, 296, 32, c, a, b, op=".14")]
    g += [T(W / 2, H - 12, "gNB 쪽 기준: 만료로 UE의 UL이 끊겨도 crash 없이, 정의된 처리(UL 실패 해제 또는 context 유지 뒤 RA 수용)를 해야 함", c=sub, sz=11)]
    return _wrap(W, H, "T430 만료와 회복 경로", g, mk_("f6b", bad) + mk_("f6o", ok))

def fig07():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H, X0, S = 760, 220, 120, 27
    xs = lambda k: X0 + k * S
    g = []
    for k in range(23):
        g.append(f'<line x1="{xs(k)}" y1="30" x2="{xs(k)}" y2="160" style="stroke:{sub};stroke-width:.5;opacity:.3"/>')
    def row(y, lab, a, b, la, lb, mid):
        return [T(X0 - 8, y + 15, lab, "end", ink, 650, 11.5),
                f'<rect x="{xs(a) + 1}" y="{y}" width="{S - 2}" height="22" rx="2" style="fill:{sub};opacity:.5"/>', T(xs(a) + S / 2, y - 4, la, c=sub, sz=10),
                f'<rect x="{xs(b) + 1}" y="{y}" width="{S - 2}" height="22" rx="2" style="fill:{acc};opacity:.8"/>', T(xs(b) + S / 2, y - 4, lb, c=acc, w=650, sz=10),
                f'<path d="M{xs(a + 1)},{y + 30} v5 H{xs(b)} v-5" style="fill:none;stroke:{acc};stroke-width:1.3"/>', T((xs(a + 1) + xs(b)) / 2, y + 48, mid, c=acc, w=600, sz=10.5)]
    g += row(46, "DL", 1, 1 + 4 + 14, "PDSCH", "ACK", "K1 + Koffset (HARQ-ACK)")
    g += row(104, "UL", 1, 1 + 6 + 14, "DCI", "PUSCH", "k2 + Koffset")
    g += [T(W / 2, 186, "NTN에서는 기준 슬롯 계산(K1, k2)에 Koffset을 더해, UE가 위성 왕복만큼 늦게 보낼 수 있게 함 (그림은 Koffset 14 예)", c=sub, sz=11),
          T(W / 2, 204, "실제 스케줄 슬롯 = 기준 슬롯 + Koffset인지, 모든 grant에서 위반이 없는지 확인", c=sub, sz=11)]
    return _wrap(W, H, "Koffset 적용", g)

def fig08():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 240
    def scene(x0, title, gnb_sat, note1, note2):
        s = [T(x0 + 170, 22, title, c=ink, w=700, sz=12),
             f'<circle cx="{x0 + 170}" cy="62" r="9" style="fill:{acc}"/>', T(x0 + 170, 46, "위성" + (" (gNB 탑재)" if gnb_sat else ""), c=acc, w=600, sz=10.5),
             f'<circle cx="{x0 + 50}" cy="150" r="6" style="fill:{ink}"/>', T(x0 + 50, 172, "UE", c=ink, w=600, sz=10.5),
             f'<line x1="{x0 + 52}" y1="146" x2="{x0 + 166}" y2="68" style="stroke:{ink};stroke-width:1.3"/>', T(x0 + 92, 100, "서비스 링크", c=sub, sz=10)]
        if gnb_sat:
            s += [f'<rect x="{x0 + 262}" y="138" width="56" height="24" rx="3" style="fill:{sub};opacity:.3"/>', T(x0 + 290, 154, "5GC", c=ink, w=600, sz=10.5),
                  f'<line x1="{x0 + 176}" y1="68" x2="{x0 + 286}" y2="138" style="stroke:{sub};stroke-width:1.3;stroke-dasharray:4 3"/>', T(x0 + 250, 100, "N2·N3", c=sub, sz=10)]
        else:
            s += [f'<rect x="{x0 + 262}" y="138" width="56" height="24" rx="3" style="fill:{up};opacity:.35"/>', T(x0 + 290, 154, "gNB", c=ink, w=600, sz=10.5),
                  f'<line x1="{x0 + 176}" y1="68" x2="{x0 + 286}" y2="138" style="stroke:{up};stroke-width:1.8"/>', T(x0 + 250, 100, "feeder 링크", c=up, w=600, sz=10)]
        s += [T(x0 + 170, 196, note1, c=ink, w=600, sz=11), T(x0 + 170, 214, note2, c=sub, sz=10.5)]
        return "".join(s)
    g = [scene(20, "투과형 (transparent)", False, "K_mac = DL·UL 정렬 기준점 ↔ gNB 왕복", "gNB에서 DL·UL 프레임이 어긋나는 만큼 (보통 feeder 링크)"),
         scene(400, "재생형 (regenerative, 이 시험)", True, "K_mac = 0 (보낼 필요 없음)", "gNB가 위성에 있어 DL·UL 프레임이 그 자리에서 맞음")]
    return _wrap(W, H, "K_mac: 투과형 대 재생형", g)

def fig09():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 220
    g = [f'<circle cx="80" cy="120" r="6" style="fill:{ink}"/>', T(80, 142, "UE", c=ink, w=600, sz=11),
         f'<circle cx="380" cy="60" r="9" style="fill:{acc}"/>', T(380, 44, "위성 (재생형 gNB)", c=acc, w=600, sz=11),
         f'<circle cx="680" cy="120" r="6" style="fill:{sub}"/>', T(680, 142, "기준점 (투과형이면 지상 쪽)", c=sub, sz=10.5),
         f'<line x1="84" y1="116" x2="372" y2="64" style="stroke:{acc};stroke-width:2"/>', T(200, 58, "UE 전용 TA", c=acc, w=650, sz=11), T(200, 72, "UE가 자기 위치 + ephemeris로 계산", c=sub, sz=10),
         f'<line x1="388" y1="64" x2="676" y2="116" style="stroke:{sub};stroke-width:2;stroke-dasharray:5 4"/>', T(560, 58, "공통 TA (ta-Common + drift)", c=sub, w=650, sz=11), T(560, 72, "기준점이 위성이면 0", c=sub, sz=10),
         T(W / 2, 176, "NTN TA = UE 전용 부분 + 공통 부분. 재생형은 기준점이 위성 안테나라 ta-Common·drift가 0이고 시간이 지나도 그대로여야 함", c=sub, sz=11),
         T(W / 2, 196, "0이 아니면 UE가 위성 너머 지연까지 더해 TA를 과하게 잡게 됨", c=sub, sz=11)]
    return _wrap(W, H, "TA 구성과 ta-Common", g)

def fig10():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 210
    X0, X1 = 60, 700
    g = [T(X0, 40, "최종 TA", "start", ink, 700, 12),
         f'<rect x="{X0}" y="52" width="{(X1 - X0) * 0.93}" height="30" rx="3" style="fill:{acc};opacity:.25;stroke:{acc}"/>',
         T(X0 + (X1 - X0) * 0.465, 72, "UE 사전 보정 (개루프): GNSS 위치 + ephemeris로 서비스 링크 왕복을 미리 앞당김", c=ink, w=600, sz=11),
         f'<rect x="{X0 + (X1 - X0) * 0.93 + 2}" y="52" width="{(X1 - X0) * 0.07}" height="30" rx="3" style="fill:{up};opacity:.5;stroke:{up}"/>',
         T(X1 + 4, 72, "잔차", "start", up, 650, 11),
         T(X0 + (X1 - X0) * 0.965, 102, "gNB TA 명령 (폐루프)", "end", up, 650, 11),
         T(X0 + (X1 - X0) * 0.965, 116, "PUSCH에서 잰 남은 오차만 고침", "end", sub, 400, 10.5),
         T(W / 2, 156, "gNB의 TA 명령은 사전 보정 뒤 남은 작은 오차만 고쳐야 함. 사전 보정을 모르는 지상망 로직이면 큰 TA를 0으로 되돌리려 해 서로 상쇄됨", c=sub, sz=11),
         T(W / 2, 176, "확인: gNB가 잰 TA 잔차가 거의 0 근처인지, 패스 전체에서 상향이 유지되는지", c=sub, sz=11)]
    return _wrap(W, H, "개루프 사전 보정과 폐루프 TA 명령", g)

def fig11():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 280
    import math
    L, Rr, Tp, B = 70, 700, 30, 210
    Re, h = 6371.0, 600.0
    def rtt(el):   # 경사거리 왕복 (ms)
        e = math.radians(el); d = -Re * math.sin(e) + math.sqrt((Re * math.sin(e)) ** 2 + 2 * Re * h + h * h)
        return 2 * d / 299.792458
    els = [i * 90 / 30 for i in range(31)] + [90 - i * 90 / 30 for i in range(1, 31)]
    ys = [rtt(e) for e in els]; ymax = 22
    X = lambda i: L + (Rr - L) * i / (len(els) - 1); Y = lambda v: B - (B - Tp) * v / ymax
    g = [f'<line x1="{L}" y1="{B}" x2="{Rr}" y2="{B}" style="stroke:{ink}"/>', f'<line x1="{L}" y1="{Tp}" x2="{L}" y2="{B}" style="stroke:{ink}"/>']
    for v in (0, 5, 10, 15, 20): g += [f'<line x1="{L}" y1="{Y(v)}" x2="{Rr}" y2="{Y(v)}" style="stroke:{sub};stroke-width:.5;opacity:.35"/>', T(L - 6, Y(v) + 4, str(v), "end", sub, 400, 10)]
    kfix = 20
    g.append(f'<polygon points="{" ".join(f"{X(i):.1f},{Y(v):.1f}" for i, v in enumerate(ys))} {X(len(ys) - 1):.1f},{Y(kfix):.1f} {X(0):.1f},{Y(kfix):.1f}" style="fill:{up};opacity:.18"/>')
    g.append(f'<polyline points="{" ".join(f"{X(i):.1f},{Y(v):.1f}" for i, v in enumerate(ys))}" style="fill:none;stroke:{acc};stroke-width:2.2"/>')
    g.append(f'<line x1="{L}" y1="{Y(kfix)}" x2="{Rr}" y2="{Y(kfix)}" style="stroke:{bad};stroke-width:2;stroke-dasharray:6 4"/>')
    stp = [math.ceil(v) + 1 for v in ys]
    g.append(f'<polyline points="{" ".join(f"{X(i):.1f},{Y(v):.1f}" for i, v in enumerate(stp))}" style="fill:none;stroke:{ok};stroke-width:1.6"/>')
    g += [T(Rr - 4, Y(kfix) - 6, "고정 Koffset 20", "end", bad, 650, 11), T((L + Rr) / 2, Y(3) + 2, "RTT (ms, 600 km 원궤도, 앙각 0° → 90° → 0°)", c=acc, w=600, sz=11),
          T((L + Rr) / 2, Y(8) - 2, "따라가는 Koffset (RTT 올림 + 여유)", c=ok, w=600, sz=11), T((L + Rr) / 2, Y(16), "낭비되는 스케줄 지연", c=up, w=650, sz=11),
          T((L + Rr) / 2, B + 18, "패스 진행 (시간)", c=sub, sz=10.5), T(L - 6, Tp - 8, "ms · slot", "start", sub, 400, 10),
          T(W / 2, 252, "RTT는 위성이 머리 위에 올 때 짧아짐. Koffset을 가장 긴 RTT(지평선)에 고정하면 중간 구간에서 스케줄이 그만큼 늦어짐", c=sub, sz=11),
          T(W / 2, 270, "동적 갱신: SIB19의 Koffset이 RTT를 따라 내려오고, 바뀌는 순간에도 grant가 끊기지 않아야 함", c=sub, sz=11)]
    return _wrap(W, H, "패스 동안 RTT와 Koffset", g)

def fig12():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 220
    import math
    L, Rr = 80, 720
    X = lambda ms: L + (Rr - L) * (math.log10(ms) + 1) / 4   # 0.1 ~ 1000 ms
    g = [f'<line x1="{L}" y1="90" x2="{Rr}" y2="90" style="stroke:{ink}"/>']
    for v, s in ((0.1, "0.1"), (1, "1"), (10, "10"), (100, "100"), (1000, "1000 ms")):
        g += [f'<line x1="{X(v)}" y1="86" x2="{X(v)}" y2="94" style="stroke:{ink}"/>', T(X(v), 110, s, c=sub, sz=10.5)]
    band = lambda a, b, c, lab, y: [f'<rect x="{X(a)}" y="{y}" width="{X(b) - X(a)}" height="18" rx="3" style="fill:{c};opacity:.3;stroke:{c}"/>', T((X(a) + X(b)) / 2, y - 6, lab, c=ink, w=600, sz=10.5)]
    g += band(0.1, 1, ok, "지상망 RTT", 60) + band(4, 19, acc, "LEO (이 시험 4~19 ms)", 60) + band(480, 560, up, "GEO ~541", 60)
    g += [T(W / 2, 140, "지상망에서 '몇 ms면 충분하다'고 고정값으로 정해 둔 상수(타이머·대기 시간·윈도우)는 LEO·GEO에서 짧을 수 있음", c=sub, sz=11),
          T(W / 2, 160, "전수 검색으로 그런 상수를 찾아, RTT에 따라 바꿔야 하는지(수정) 무관한지(무해) 하나씩 판정해 기록", c=sub, sz=11),
          T(W / 2, 180, "예: 핸드오버 때 송신 중지 시간, PDU 세션 요청 재시도 간격처럼 시간으로 정한 값", c=sub, sz=11)]
    return _wrap(W, H, "지상망 RTT 가정과 NTN RTT", g)

def fig14():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 220
    L, Rr = 60, 720
    g = [f'<line x1="{L}" y1="80" x2="{Rr}" y2="80" style="stroke:{ink}"/>']
    mid = (L + Rr) / 2
    g += [f'<path d="M{mid},64 v32" style="stroke:{bad};stroke-width:1.6;stroke-dasharray:3 3"/>', T(mid, 58, "SFN 1023 → 0", c=bad, w=650, sz=11),
          T(L + 40, 104, "SFN 1022", c=sub, sz=10.5), T(mid - 70, 104, "SFN 1023", c=sub, sz=10.5), T(mid + 70, 104, "SFN 0", c=sub, sz=10.5), T(Rr - 40, 104, "SFN 1", c=sub, sz=10.5),
          f'<rect x="{mid - 120}" y="68" width="16" height="24" rx="2" style="fill:{sub};opacity:.6"/>', T(mid - 112, 126, "DCI", c=ink, w=600, sz=10.5),
          f'<rect x="{mid + 110}" y="68" width="16" height="24" rx="2" style="fill:{acc};opacity:.85"/>', T(mid + 118, 126, "PUSCH", c=acc, w=650, sz=10.5),
          f'<path d="M{mid - 104},140 v6 H{mid + 110} v-6" style="fill:none;stroke:{acc};stroke-width:1.3"/>', T(mid + 3, 162, "k2 + Koffset 슬롯 뒤 (롤오버를 넘음)", c=acc, w=600, sz=11),
          T(W / 2, 192, "슬롯 번호는 (SFN × 슬롯 수 + 슬롯)을 10240 프레임 주기로 나머지 계산해야 함. 큰 Koffset이면 이렇게 롤오버를 넘는 스케줄이 자주 생김", c=sub, sz=11),
          T(W / 2, 210, "확인: 롤오버를 낀 구간에서 슬롯 차 위반·HARQ 오류·RLC 상태 불일치가 없는지", c=sub, sz=11)]
    return _wrap(W, H, "SFN 롤오버를 넘는 스케줄", g)

def _harq_fig(ul):
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H, X0, S, RT = 760, 250, 130, 15, 24
    xs = lambda k: X0 + k * S
    first = "grant → PUSCH → CRC → 다음 grant" if ul else "PDSCH → HARQ-ACK"
    g = [T(W / 2, 18, f"한 프로세스가 결과({first})를 기다리는 동안 다른 번호로 계속 보내야 함", c=sub, w=600, sz=11)]
    def row(y, n, lab):
        s = [T(X0 - 8, y + 14, lab, "end", ink, 650, 11.5)]
        for k in range(40):
            used = k < n or k >= RT
            pid = (k if k < n else (k - RT) % n) if used else None
            if used and (k < n or k >= RT):
                s += [f'<rect x="{xs(k) + 1}" y="{y}" width="{S - 2}" height="20" rx="2" style="fill:{acc if k < n else ok};opacity:.7"/>']
            else:
                s += [f'<rect x="{xs(k) + 1}" y="{y}" width="{S - 2}" height="20" rx="2" style="fill:{bad};opacity:.18"/>']
        if n < RT: s.append(T((xs(n) + xs(RT)) / 2, y + 36, "모든 번호가 결과 대기 → 못 보냄 (정지)", c=bad, w=600, sz=10.5))
        else: s.append(T((xs(0) + xs(RT)) / 2, y + 36, "첫 결과가 오기 전에 번호가 남아 끊김 없이 보냄", c=ok, w=600, sz=10.5))
        return "".join(s)
    g += [row(40, 16, "프로세스 16개"), row(110, 32, "프로세스 32개"),
          T(X0, 168, "칸 = 슬롯 ·", "start", sub, 400, 10), f'<rect x="{X0 + 58}" y="160" width="10" height="10" style="fill:{acc};opacity:.7"/>', T(X0 + 72, 168, "새 번호로 송신", "start", sub, 400, 10),
          f'<rect x="{X0 + 150}" y="160" width="10" height="10" style="fill:{bad};opacity:.25"/>', T(X0 + 164, 168, "못 보냄", "start", sub, 400, 10),
          f'<rect x="{X0 + 212}" y="160" width="10" height="10" style="fill:{ok};opacity:.7"/>', T(X0 + 226, 168, "결과 받은 번호 재사용", "start", sub, 400, 10),
          f'<path d="M{xs(0)},180 v6 H{xs(RT)} v-6" style="fill:none;stroke:{ink};stroke-width:1.2"/>', T((xs(0) + xs(RT)) / 2, 200, "첫 송신의 결과가 돌아오기까지 (RTT + 처리, 그림은 24 슬롯 예)", c=ink, w=600, sz=11),
          T(W / 2, 222, "필요한 프로세스 수 ≈ (RTT + 처리 시간) ÷ 슬롯. LEO RTT에서는 16개로는 부족해 32개(Rel-17)가 필요", c=sub, sz=11),
          T(W / 2, 240, "확인: 0~31번을 모두 쓰는지, 결과가 오기 전에 같은 번호를 다시 쓰지 않는지 (조기 재사용 0)", c=sub, sz=11)]
    return _wrap(W, H, ("UL" if ul else "DL") + " HARQ 프로세스 수와 RTT", g)
def fig15(): return _harq_fig(False)
def fig16(): return _harq_fig(True)

def fig19():
    ink, sub, acc, up, bad, ok, T, mk_ = _svg_common(); W, H = 760, 230
    L, Rr = 60, 700
    g = [T(L, 34, "RLC AM 송신 윈도우 (SN 공간의 절반: 12비트면 2,048, 18비트면 131,072)", "start", ink, 650, 11.5),
         f'<rect x="{L}" y="44" width="{Rr - L}" height="28" rx="3" style="fill:{sub};opacity:.10;stroke:{sub}"/>',
         f'<rect x="{L}" y="44" width="{(Rr - L) * 0.55}" height="28" rx="3" style="fill:{acc};opacity:.35;stroke:{acc}"/>',
         T(L + (Rr - L) * 0.275, 63, "보냈지만 아직 STATUS(확인)를 못 받은 PDU", c=ink, w=600, sz=11),
         T(L + (Rr - L) * 0.775, 63, "더 보낼 수 있는 여유", c=sub, sz=11),
         _arr(L + 4, 96, Rr - 4, 96, ink, "f19a"), T((L + Rr) / 2, 114, "STATUS는 RTT(+ 폴링·t-StatusProhibit) 뒤에야 옴", c=ink, w=600, sz=11),
         T(W / 2, 150, "처리율 × RTT 동안 보낸 PDU 수가 윈도우를 다 채우면, STATUS가 올 때까지 새 PDU를 못 보냄 = 윈도우 정지", c=sub, sz=11),
         T(W / 2, 170, "작은 SN(12비트) + 긴 RTT에서 생기기 쉬움 → 위험 구간에서 정지 때문에 처리율이 떨어지는지 정량 분석", c=sub, sz=11),
         T(W / 2, 190, "판정 기준: 윈도우 점유율(= RTT 동안 보낸 PDU ÷ 윈도우)이 50% 미만이면 정지 여유 있음", c=sub, sz=11)]
    return _wrap(W, H, "RLC AM 윈도우 정지", g, mk_("f19a", ink))

EXTRA_FIG = {0: ("위성 정보 공급 경로", fig00), 1: ("SI 주기·창 길이·창 위치와 SIB19", fig01, FIG01_NOTE), 2: ("NTN-Config 필드", fig02), 3: ("ephemeris 형식과 양자화", fig03),
             4: ("SIB19 갱신과 SI 변경 통지", fig04), 5: ("epochTime과 SFN 롤오버", fig05), 6: ("T430 만료와 회복 경로", fig06), 7: ("Koffset 적용", fig07),
             8: ("K_mac: 투과형 대 재생형", fig08), 9: ("TA 구성과 ta-Common", fig09), 10: ("개루프 사전 보정과 폐루프 TA 명령", fig10), 11: ("패스 동안 RTT와 Koffset", fig11),
             12: ("지상망 RTT 가정과 NTN RTT", fig12), 14: ("SFN 롤오버를 넘는 스케줄", fig14), 15: ("DL HARQ 프로세스 수와 RTT", fig15),
             16: ("UL HARQ 프로세스 수와 RTT", fig16), 19: ("RLC AM 윈도우 정지", fig19)}
EXTRA_SEC = {   # 그림 절 뒤에 붙이는 별도 설명 블록
 3: [dict(title="양자화 (quantization)", lines=[
     "연속된 값을 정해진 간격(스텝)의 배수로 맞춰 정수로 나타내는 것. SIB19는 위성 위치·속도를 실수가 아니라 정수로 보내고, 받는 쪽은 실제 값 = 정수 × 스텝으로 되돌림",
     dict(table=dict(head=["필드", "보내는 값", "스텝 (1 단위의 크기)", "축당 최대 오차"], rows=[
         ["positionX·Y·Z-r17", "정수", "1.3 m", "반올림이면 0.65 m, 0 쪽 절삭이면 1.3 m 미만"],
         ["velocityVX·VY·VZ-r17", "정수", "0.06 m/s", "반올림이면 0.03 m/s, 0 쪽 절삭이면 0.06 m/s 미만"]])),
     "스텝은 TS 38.331 PositionVelocity-r17 필드 설명의 값. 예: 이번 conf의 positionY-r17 = −2163827 → −2163827 × 1.3 m ≈ −2,813 km",
     "유효 자릿수(값에 비례하는 상대 정밀도)와 다름: 오차가 값의 크기와 상관없이 늘 스텝 이내인 절대 오차",
     dict(sub="TA 오차까지의 계산 (판정 표의 '양자화 상한')"),
     "gNB가 반올림 대신 0 쪽으로 절삭해도 넘지 않도록 축당 오차를 1 스텝으로 잡고, 세 축 오차가 한 방향으로 겹치는 최악을 가정 (× √3)",
     dict(nest=dict(t="위치 오차 1.3 m × √3 ≈ 2.25 m, 속도 오차 0.06 m/s × √3 ≈ 0.104 m/s", c=[
         "속도 오차는 유효 시간(ntn-UlSyncValidityDuration) 동안 위치 오차로 쌓임: 예) 5 s면 2.25 m + 0.104 m/s × 5 s ≈ 2.77 m",
         "TA 오차 = 왕복 거리 오차 ÷ 빛의 속도: 2 × 2.77 m ÷ (3 × 10⁸ m/s) ≈ 18.5 ns",
         "판정: 이 값이 NTN 상향 타이밍 허용 오차 Te_NTN(TS 38.133)보다 작아야 함"]))])]}
def _has_svg(o):
    if isinstance(o, dict): return "svg" in o or any(_has_svg(v) for v in o.values())
    if isinstance(o, list): return any(_has_svg(v) for v in o)
    return False
def add_missing_figs(V):   # 그림이 없는 TC에만 legend 끝에 그림 절을 덧붙임 (기존 내용은 그대로)
    for n, (title, fn, *note) in EXTRA_FIG.items():   # note: 그림 아래 설명 줄 (선택)
        if n not in V or _has_svg(V[n].get("legend")): continue
        lg = V[n].get("legend") or []
        if isinstance(lg, dict): lg = [lg]
        V[n]["legend"] = list(lg) + [dict(title=title + " (개념도)", lines=[dict(svg=fn())] + (list(note[0]) if note else []))] + EXTRA_SEC.get(n, [])

NT21_RULE = [
    dict(title="이 TC가 보는 것", lines=[
        "PDCP 순서 맞춤: RLC가 빠진 PDU를 되살려 올 때까지 PDCP가 기다려 순서대로 위로 넘기는가 (t-Reordering이 충분히 긴가)",
        "COUNT 안정성 (NTN): 긴 RTT 동안 처리 중인 PDU가 PDCP 재정렬 창(Window_Size) 안에 있어, 받는 쪽이 HFN(COUNT 상위 비트)을 맞게 계산하는가"]),
    dict(title="PDCP 순서 맞춤과 t-Reordering", lines=[
        "NR에서는 RLC가 순서를 맞추지 않고 받은 대로 PDCP에 넘김. 순서를 맞춰 위로 넘기는(순차 전달) 일은 PDCP가 함",
        "PDCP는 번호가 빈 채로 뒤 번호가 먼저 오면, 빈 번호가 RLC 재전송으로 도착하기를 t-Reordering 동안 기다림",
        "끝까지 안 오면 그 번호는 잃은 것으로 보고 받아 둔 것들을 위로 넘김 → t-Reordering = RLC가 빠진 PDU를 되살려 오는 시간을 기다려 주는 시간",
        dict(svg=pdcp_reorder_svg())]),
    dict(title="COUNT와 PDCP 재정렬 창 (NTN 관련)", lines=[
        "COUNT: PDCP 패킷마다 붙는 32비트 번호 = HFN(상위) + SN(하위). PDU에는 SN만 실리고, HFN은 받는 쪽이 계산함 (TS 38.323 §5.2.2)",
        dict(sub="① 재정렬 창(Window_Size)은 번호 공간의 절반"),
        dict(table=dict(head=["SN 길이", "번호 공간", "Window_Size (절반)"], rows=[["12비트", "4,096", "2,048"], ["18비트", "262,144", "131,072"]])),
        "설정하는 것은 SN 길이(pdcp-SN-SizeDL·UL)이고, Window_Size는 거기서 정해지는 규격 상수 2^(SN−1) (TS 38.323 §7.2). 시간이 아니라 번호 수",
        dict(sub="② '처리 중'은 개수가 아니라 번호 폭"),
        "비교하는 값은 아직 위로 넘기지 못한 가장 오래된 번호(RX_DELIV)와 지금 도착한 패킷 번호 사이의 거리. 보관 버퍼에 든 패킷 개수가 아님",
        "예 (12비트): 번호 100이 빠져 기다리는 중에 번호 2,200이 도착하면, 그 사이 실제로 받은 개수와 상관없이 거리는 2,100 → 2,048을 넘어 HFN을 잘못 붙임",
        dict(sub="③ 왜 절반인가 — 받는 쪽의 판단 (TS 38.323 §5.2.2.1)"),
        dict(nest=dict(t="도착한 SN을 RX_DELIV의 SN과 비교해 그 패킷의 바퀴(RCVD_HFN)를 정함", c=[
            "Window_Size 넘게 작으면 → 다음 바퀴 (HFN + 1): 번호가 한 바퀴 돌아 작아진 새 패킷",
            "Window_Size 이상 크면 → 앞 바퀴 (HFN − 1): 지난 바퀴에서 늦게 온 패킷",
            "그 사이면 → 같은 바퀴"])),
        "즉 RX_DELIV를 가운데 두고 앞뒤로 절반씩 씀: 앞서 온 새 패킷과 늦게 온 옛 패킷이 모두 이 범위 안이어야 바퀴를 맞게 붙임. "
        "넘으면 COUNT가 어긋나 복호·무결성 검사가 깨짐 (편지에 '분'만 찍혀 있어도 30분 넘게 늦지만 않으면 '시'를 맞게 붙일 수 있는 것과 같음)",
        dict(sub="④ 판정 계산"),
        "처리 중 번호 폭 ≈ 패킷률 × (최대 RTT + t-Reordering): 빠진 번호를 t-Reordering 동안 기다리는 사이에도 새 패킷이 계속 들어오므로, "
        "RX_DELIV가 멈춘 동안 벌어질 수 있는 폭. RTT는 재전송이 오가는 시간",
        "NTN은 RTT가 길고 t-Reordering도 늘려야 해서 이 폭이 커짐 → 이 폭 < Window_Size인지 확인 (이번 실행 값은 위 근거 표의 'PDCP 재정렬 창' 행)",
        "예: GEO(RTT 약 541 ms)에서 40 Mbit/s면 폭 약 4,000 → SN 12비트(창 2,048)는 부족, 18비트(창 131,072)는 충분"]),
    dict(title="n8 시험 방법 (ntn_hooks.sh pdcp 훅)", lines=[
        "순서 맞춤(n8r): OAI_TEST_RLC_RX_DROP=N:MIN을 UE에 걸어, UE RLC가 MIN 바이트 이상 DL 데이터 PDU를 N번째마다 버림 (STATUS는 건드리지 않음) → "
        "RLC 재전송과 PDCP 순서 맞춤이 실제로 돎. UDP DL은 N8_UDP_BW(기본 10 Mbit/s)로 보냄: "
        "n3 회차(HARQ·L2 부하)의 포화 부하 40 Mbit/s보다 낮게 두어, 버림 주입과 무관한 혼잡 손실이 섞이지 않게 함",
        "훅 넣기: ./ntn_hooks.sh apply pdcp 뒤 OAI 다시 빌드. 환경 변수가 없으면 원래 동작과 같음"]),
    dict(title="용어 구분 (혼동하기 쉬운 용어)", lines=[
        dict(table=dict(head=["용어", "뜻", "계층·규격", "이 TC에서"], rows=[
            ["HFN (Hyper Frame Number, 하이퍼 프레임 번호)", "PDCP SN의 윗자리. HFN + SN = COUNT (32비트). PDU에 실리지 않고 받는 쪽이 SN으로 계산", "PDCP, 38.323", "NT-21 (SN 롤오버 때 HFN이 1 오름)"],
            ["H-SFN (Hyper System Frame Number, 하이퍼 SFN)", "SFN의 윗자리. SFN 한 바퀴(1,024 프레임 = 10.24초)마다 1 오름 (0~1023, 약 2.9시간)", "idle·eDRX, 36.304·38.304", "NT-21과 무관. NR-NTN SIB19 epoch 시각에는 안 씀"],
            ["PDCP SN", "PDCP PDU 번호 (12·18비트). 순서 맞춤·암호화·무결성", "PDCP", "NT-21, RC-12, RN-07"],
            ["RLC SN", "RLC PDU 번호 (12·18비트). 재전송·재조립. PDCP SN과 따로 셈", "RLC", "NT-19·20, RC-11"],
            ["SFN 롤오버", "시간 번호가 한 바퀴 (늘 10.24초마다)", "물리 계층", "NT-14"],
            ["SN 롤오버", "PDCP SN이 한 바퀴 → HFN 1 증가. 트래픽에 따라 자주 일어남. 지연·재정렬이 겹치면 받는 쪽이 HFN을 잘못 계산할 수 있음", "PDCP", "NT-21 원래 의도 (무결성 오류 0건)"],
            ["COUNT 롤오버", "32비트 COUNT 전체가 0으로 돌아감. 그 전에 키 갱신이 필요 (같은 키로 같은 COUNT 재사용 금지)", "PDCP·RRC, 33.501", "NT-21 범위 아님 (NTN 무관 NR 공통 기능)"]])),
        "HFN이라는 이름은 3G(UMTS)의 흔적: 당시 RLC 투명 모드 암호화의 COUNT가 HFN + 연결 프레임 번호(CFN)여서 실제로 '프레임 번호의 윗자리'였음. "
        "LTE·NR에서 암호화가 PDCP로 옮겨 아랫자리가 패킷 번호(SN)로 바뀌었지만 이름은 그대로 남음",
        "NR PDCP에는 LTE의 RX_HFN 같은 HFN 상태 변수가 없음 (상태 변수 TX_NEXT·RX_NEXT·RX_DELIV·RX_REORD가 COUNT 값). HFN 개념은 그대로 쓰며, PDU를 받을 때 RCVD_HFN으로 계산함 (38.323 §5.2.2.1)"])]
def nt21_rows(tro, tr, rtt_max, need, ok21, env, cfg_):
    """NT-21 근거 표: t-Reordering 계산, PDCP 재정렬 창(Window_Size) 계산, n8r 순서 맞춤 실측"""
    R8 = {r["tag"]: r for r in rows("n8_result.csv")} if os.path.exists(f"{D}/n8_result.csv") else {}
    rows_ = [crow(mk(ok21), "t-Reordering", f"{tro:g} ms {'≥' if ok21 else '<'} t-Reassembly {tr:g} + 최대 RTT {rtt_max:.0f} = {need:.0f} ms",
                  f"t-Reordering {tro:g} ms\nt-Reassembly {tr:g} ms", "≥ RLC가 빠진 PDU를 되살려 오는 시간 (t-Reassembly + 최대 RTT)"
                  "\n(NOTE) t-Reassembly를 늘리면(NT-20) 이 기준도 함께 커짐", ph="n3",
                  brief=f"t-Reordering {tro:g} ms {'≥' if ok21 else '<'} {need:.0f} ms")]
    # SN 재정렬 창: 처리 중 PDU ≈ 최대 패킷률 × (최대 RTT + t-Reordering) < 2^(SN−1)
    sn = num(re.sub(r"\D", "", str(cfg_.get("pdcp_sn", ""))))
    pps, psrc = 0.0, ""
    for f_ in sorted(glob.glob(f"{D}/data_*.json")):   # 실측 UDP 중 가장 높은 패킷률 (TCP JSON에는 packets 없음)
        try: s_ = json.load(open(f_))["end"]["sum"]
        except Exception: continue
        p_ = (s_.get("packets") or 0) / max(s_.get("seconds") or 0, 1e-9)
        if p_ > pps: pps, psrc = p_, os.path.basename(f_)
    if not pps:   # 실측 없으면 설정 부하로 (UDP 1,448 B)
        m_ = re.match(r"([\d.]+)\s*([kKmMgG]?)", env.get("N3_UDP_DL_BW", "") or "")
        if m_: pps, psrc = float(m_.group(1)) * {"": 1, "k": 1e3, "m": 1e6, "g": 1e9}[m_.group(2).lower()] / (1448 * 8), "N3_UDP_DL_BW 설정"
    if sn and pps:
        sn = int(sn); win = 2 ** (sn - 1); dt = (rtt_max + tro) / 1000; infl = pps * dt; okw = infl < win
        cap = win / dt * 1448 * 8 / 1e6
        rows_.append(crow(mk(okw), "PDCP 재정렬 창 (Window_Size = 2^(SN−1))",
            f"처리 중 번호 폭 약 {infl:,.0f} = {pps:,.0f} pkt/s × (최대 RTT {rtt_max:.0f} + t-Reordering {tro:g} ms) {'<' if okw else '≥'} Window_Size {win:,} "
            f"(번호 공간 {2 * win:,}의 {100 * infl / (2 * win):.2g}%, 기준 50%)"
            f"\n패킷률: {psrc}",
            f"pdcp-SN-Size {cfg_.get('pdcp_sn', '')} ({sn}비트)\n→ Window_Size {win:,} (설정값이 아니라 SN 길이로 정해지는 규격 상수 2^(SN−1), TS 38.323 §7.2)\nt-Reordering {tro:g} ms",
            "처리 중 번호 폭 < Window_Size (번호 공간의 절반): 넘으면 받는 쪽이 HFN을 잘못 계산해 COUNT가 어긋남 (TS 38.323 §5.2.2)"
            "\n(NOTE) 번호 폭 = 아직 못 넘긴 가장 오래된 번호(RX_DELIV)와 도착 번호 사이의 거리 (개수가 아님). t-Reordering(시간) 동안 벌어질 수 있는 폭으로 어림"
            f"\n(참고) 이 구성이 감당할 수 있는 처리율 상한 ≈ {cap:,.0f} Mbit/s (1,448 B 패킷, 최대 RTT {rtt_max:.0f} ms 기준)", ph="n3",
            brief=f"PDCP 재정렬 창 {'여유' if okw else '부족'} (번호 폭 {infl:,.0f} / Window_Size {win:,})"))
    else:
        rows_.append(crow("△", "PDCP 재정렬 창 (Window_Size = 2^(SN−1))", f"계산 불가: {'PDCP SN 길이 모름' if not sn else '패킷률 모름'}", "–",
                          "처리 중 번호 폭 < Window_Size", ph="n3", brief="PDCP 재정렬 창 계산 불가"))
    skip = env.get("n8_skip", "")
    r = R8.get("n8r")
    if r and r["attach_ok"] == "1" and r["lost_pct"] != "":
        dr = int(r["drops"] or 0); lost = float(r["lost_pct"]); ooo = int(r["out_of_order"] or 0)
        m = "△" if dr == 0 else ("✓" if ooo == 0 and lost < 0.5 else "✗")
        rows_.append(crow(m, "순서 맞춤 실제 동작 (n8r)",
            f"UE RLC가 DL 데이터 PDU {dr}개를 일부러 버림\nUDP DL {r['udp_mbps']} Mbps (wall), 손실 {lost:.2f}%, 순서 뒤바뀜 {ooo}개",
            f"OAI_TEST_RLC_RX_DROP={env.get('N8_DROP', '?')}\nUDP DL {env.get('N8_UDP_BW', '?')}bit/s",
            "버린 PDU를 RLC 재전송이 되살리고 PDCP가 순서대로 전달: 손실 거의 0%, 순서 뒤바뀜 0개"
            + ("\n(NOTE) 버린 PDU가 0개: 훅이 동작하지 않았거나 PDU가 기준 크기보다 작음" if dr == 0 else ""), ph="n8",
            brief={"✓": "순서 맞춤 정상 (버림 주입)", "✗": f"순서 맞춤 실패 (손실 {lost:.1f}%, 뒤바뀜 {ooo})", "△": "순서 맞춤 확인 불가 (버린 PDU 0)"}[m]))
    else:
        rows_.append(crow("△", "순서 맞춤 실제 동작 (n8r)",
            ("미시행: 훅 없음 (ntn_hooks.sh apply pdcp → 다시 빌드 필요)" if skip == "no_hook" else
             "미시행: 이 실행의 회차에 n8이 없음 (회차: " + (" ".join(sorted(phases)) or "?") + ")" if "n8" not in phases else
             ("n8은 돌았지만 n8_result.csv가 없음: 업로드 묶음이면 묶음에 빠졌는지, 결과 디렉터리면 runner.log의 n8 부분 확인" if not R8 else
              "n8은 돌았지만 n8r 결과 줄이 없음 (n8_result.csv에는 " + ", ".join(R8) + "만): gNB 기동(NGSetup) 실패로 n8r을 건너뛴 것 → runner.log·gnb_n8r.log 확인") if not r else
             "n8r 접속 또는 부하 실패 (접속 " + ("O" if r.get("attach_ok") == "1" else "X") + ", UDP 결과 " + ("있음" if r.get("lost_pct") else "없음") + ") → ue_n8r.log 확인"),
            "–", "버린 PDU를 RLC 재전송이 되살리고 PDCP가 순서대로 전달", ph="n8", brief="순서 맞춤 실제 동작 미시행"))
    mk_ = {t["mark"] for t in rows_} - {"–"}
    res = "Fail" if "✗" in mk_ else ("Partial" if "△" in mk_ else "Pass")
    snbad = any(t["item"].startswith("PDCP 재정렬 창") and t["mark"] == "✗" for t in rows_)
    act = "CONFIG" if "✗" in mk_ else "KEEP"
    todo = "; ".join(x for x in [
        "" if ok21 else f"권장: t-Reordering ≥ {need:.0f} ms",
        "DRB PDCP SN 18비트 (sn-SizeDL·sn-SizeUL = len18bits)" if snbad else "",
        "n8 회차 시행 (./ntn_hooks.sh apply pdcp → OAI 다시 빌드 → ntn_test.sh run n8)" if any(t["item"].startswith("순서 맞춤") and t["mark"] == "△" for t in rows_) else ""] if x)
    return rows_, res, act, todo
def kmac_rtt_row():
    """UE-gNB RTT = TA (kmac 0이 맞는가).
    정밀: gNB가 PUSCH에서 잰 TA 잔차가 31(보정 없음) ±2 → UE가 미리 맞춘 TA가 실제 RTT와 일치 (NT-10과 같은 근거).
    보조: RAR 창이 앙각 0°의 RTT보다 짧은데 RA 성공 → UE가 창을 PRACH + RTT(= TA) 뒤에 엶 (38.321 NTN)"""
    tav, _, srcs = ta_residual()
    n2_ = [c for c in cyc if c["phase"] == "n2"]
    rw_ = int(cfg.get("ra_rw_v1700") or cfg.get("ra_rw") or 0)
    rtt0 = rtt_e(0, ALT, 6377.9) * (1 << MU)
    ok_ = sum(c["attach_ok"] == "1" for c in n2_)
    unit_us = 16 * 64 / (480e3 * 4096) / (1 << MU) * 1e6   # T_A 1단위 (15 kHz에서 약 0.52 µs)
    lines, marks = [], []
    if tav:
        n_ = sum(tav.values()); near = sum(c for v, c in tav.items() if abs(v - 31) <= 2); fr = near / n_
        lines.append(f"gNB가 PUSCH에서 잰 TA {n_}건 중 31±2(보정 거의 0) {fr * 100:.1f}%"
                     f" → UE가 미리 맞춘 TA가 실제 RTT와 ±2 단위(±{2 * unit_us:.1f} µs) 안에서 일치 ({', '.join(re.sub(r'^gnb_', '', g) for g in srcs)})")
        marks.append("✓" if fr >= 0.99 else "✗")
    if n2_ and rw_:
        if rw_ < rtt0:
            lines.append(f"RAR 창 {rw_} slot < 앙각 0°의 RTT {rtt0:.1f} slot인데 n2 접속 {ok_}/{len(n2_)}회 RA 성공 → UE가 창을 RTT(= TA)만큼 늦춤")
            marks.append("✓" if ok_ > 0 else "✗")
        else:
            lines.append(f"RAR 창 {rw_} slot ≥ RTT {rtt0:.1f} slot이라 RAR 창으로는 가릴 수 없음")
    cfg_ = f"kmac 없음 (0), ra-ResponseWindow sl{rw_ or '?'}"
    exp_ = ("UE-gNB RTT = TA + kmac = TA: UE가 미리 맞춘 TA가 실제 RTT와 같아 gNB가 잰 TA 잔차가 0 근처 (31 = 보정 없음)"
            "\n(NOTE) UE는 이 RTT로 RAR 창(PRACH + RTT 뒤)·경합 해소 타이머(Msg3 + RTT 뒤) 시작을 잡음 (38.321 NTN)")
    if not lines:
        return crow("△", "UE-gNB RTT = TA 일치", "확인 불가 (MAC debug TA 기록·n2 회차 없음)", cfg_, exp_, ph="n2")
    mark_ = "✗" if "✗" in marks else ("✓" if marks else "△")
    return crow(mark_, "UE-gNB RTT = TA 일치", "\n".join(lines), cfg_, exp_, ph="n2",
                brief={"✓": "UE-gNB RTT = TA 일치 (TA 잔차 0 근처)", "✗": "UE-gNB RTT ≠ TA (kmac 필요 의심)"}.get(mark_, "UE-gNB RTT = TA 확인 불가"))
KMAC_RULE = [dict(title="kmac이 필요한 경우", lines=[
    "38.331: gNB에서 DL·UL 프레임 타이밍이 정렬되지 않을 때 주는 스케줄 offset (없으면 UE는 0). UE는 UE-gNB RTT = TA + kmac으로 RAR 창 시작·MAC CE 적용 시점을 계산",
    "재생형: gNB가 위성에 있어 UL 타이밍 기준점이 gNB → DL·UL 정렬 → kmac 0 (보내지 않음)",
    "투과형, 기준점을 gNB에 둠 (OAI 방식): UE TA에 서비스 링크 + 피더 링크 전체를 담고 피더 몫은 ta-Common으로 알림 → 정렬 → kmac 0",
    "투과형, 기준점을 위성 등 중간에 둠: UE TA·ta-Common은 작아지지만 gNB에서 피더 링크 왕복만큼 어긋남 → 그만큼 kmac을 보내야 함",
    "OAI gNB에 kmac 코드가 없는 것은 기준점 = gNB 설계와 일관됨. 기준점을 위성에 두는 투과형 설계를 쓸 때만 kmac 송출 기능 추가 필요"])]
def nt05_rows(eo, esf, e_ok, eseg):
    """NT-05 근거 표: epochTime 기준 프레임, SFN 롤오버 (n1 gNB SIB19, UE 연결 구간).
    연결 중 epochTime 유무·위치 변화는 NT-02·NT-04, 연결 전후 SIB19 고정(rfsim 밖 공급 경로 없음)은 NT-00이 봄"""
    dur = (eseg or {}).get("during") or {}; nd = dur.get("n", 0)
    per_f = int(re.sub(r"\D", "", str(si_sched.get("si_periodicity_r17") or "")) or 0)
    cfg_ = "– (rfsim 위성 모델: gNB가 SIB19를 갱신할 때 송출 SFN으로 채움)"
    # SFN 롤오버 횟수: n1 gNB SIB19 중 연결 구간(epoch − SFN이 연결 구간 값과 같은 행)에서 SFN이 앞 행보다 작아진 횟수
    k0 = next(iter(eo)) if len(eo) == 1 else None; nwrap = 0; prev = None
    for r in rows("obs/sib19.tsv"):
        if not (r.get("src", "").startswith("gnb_n1") and r.get("kind", "").startswith("gnb")): continue
        sf, ep = r.get("sfn", ""), r.get("epoch_sfn", "")
        if not (sf.isdigit() and ep.isdigit() and int(sf) < 1024): continue
        if k0 is not None and str((int(ep) - int(sf)) % 1024) != k0: prev = None; continue
        if prev is not None and int(sf) < prev: nwrap += 1
        prev = int(sf)
    seg_ = f" (UE 연결 구간 표본 {nd}개)" if nd else ""
    if len(eo) == 1:
        k_ = next(iter(eo)); m1 = f"epoch − 송출 SFN = {k_} ({'UE 연결 구간 ' if nd else ''}표본 {eo[k_]}개 모두)"
    else:
        m1 = "epoch − 송출 SFN 값 " + ", ".join(f"{k} ({v}개)" for k, v in sorted(eo.items(), key=lambda kv: -kv[1])) + seg_
    rows_ = [
        crow(mk(e_ok), "epoch 기준 프레임", m1 + f"\nsubFrameNR = {', '.join(esf) or '?'}", cfg_,
             "epoch = SIB19 송출 프레임 시작 (차이 한 값, subFrameNR 0)"
             "\n(NOTE) 38.331: 서빙 셀 epochTime의 SFN은 현재 SFN 또는 메시지를 받은 프레임 다음 SFN", ph="n1"),
        crow(mk(len(eo) == 1), "SFN 롤오버",
             (f"epoch − 송출 SFN = {next(iter(eo))} (UE 연결 구간 롤오버 {nwrap}회 전후 모두)" if len(eo) == 1 else
              f"UE 연결 구간에서 epoch − 송출 SFN이 {len(eo)}가지 값 (롤오버 {nwrap}회): " + ", ".join(sorted(eo))),
             "–", "SFN이 1023 → 0으로 돌아가도 epoch − 송출 SFN 값이 바뀌지 않음"
             "\n(NOTE) 차이는 mod 1024로 계산 (예: SFN 1023에 epoch 0이면 −1023이 아니라 1)", ph="n1")]
    return rows_
def nt04_rows(vt, vts, poss, prnti, h4, few, n19=0, dur=None):
    """NT-04 근거 표.
    SIB19 갱신 때 valueTag·변경 통지가 없어야 함(38.331 예외)을 보지만, OAI가 valueTag를 상수로 고정하거나
    Short Message를 아예 만들지 않으면 결과가 기대와 같아도 SI 변경 관리 기능 자체가 없는 것이므로 ✗(기능 누락).
    △는 실측·코드로 성공·실패를 아직 가릴 수 없을 때만 씀. 통상 SI 변경 통지(NTN과 무관한 일반 기능)와 eDRX는 따로 판정"""
    # 정적 검색 4건 (gNB 통지 송출, gNB valueTag, UE Short Message 처리, NR eDRX)
    S4 = {r_["item"]: r_ for r_ in scan.get("NT-04", [])}
    def _s(key):
        r_ = next((v for k, v in S4.items() if key in k), None)
        return (r_["hits"], r_["samples"]) if r_ else (None, [])
    loc = lambda t: t.split("  ")[0].rsplit("/", 1)[-1]
    hg, sg = _s("송출 (gNB)"); hv, sv = _s("valueTag"); hu, su = _s("(UE)"); he, se = _s("eDRX")
    scanned = None not in (hg, hv, he)
    g_gen = [t for t in sg if re.search(r"short_messages\s*=", t) or ("short_messages_indicator" in t and "PAGING_SCHED_ONLY" not in t)]
    v_set = [t for t in sv if "calloc" not in t]
    v_const = sorted({m.group(1) for t in v_set for m in [re.search(r"valueTag(?:_r17)?\s*=\s*(\d+)\s*;", t)] if m})
    vt_fixed = bool(v_set) and bool(v_const) and all(re.search(r"=\s*\d+\s*;", t) for t in v_set)
    no_notify = scanned and not g_gen
    # 1. SIB1 valueTag 변화
    nvt = sum(vt.values()); srcs = sorted({k.split(":")[0] for k in vt})
    vt_txt = (f"SIB1 {nvt}개 모두 valueTag {next(iter(vts))} 불변" if len(vts) == 1 else
              f"SIB1 {nvt}개에서 valueTag {len(vts)}가지: {', '.join(sorted(vts))}" if vts else "SIB1 valueTag 디코딩 없음")
    vt_ph = ", ".join(sorted({m.group(1) for x in srcs for m in [re.search(r"_(n\d+)", x)] if m}, key=lambda p_: int(p_[1:]))) or "n1"
    vt_exp = "SIB19 내용이 바뀌어도 SIB1 valueTag는 그대로 유지\n(NOTE) 기대 동작의 근거: TS 38.331 NTN-Config 필드 설명 (아래 SI 변경 절차 참고)"
    if few or not vts:
        rows_ = [crow("–", "SIB1 valueTag 변화", vt_txt, "–", vt_exp, ph=vt_ph)]
    elif len(vts) > 1:
        rows_ = [crow("✗", "SIB1 valueTag 변화", vt_txt, "–", vt_exp, ph=vt_ph)]
    elif vt_fixed:
        rows_ = [crow("✗", "SIB1 valueTag 변화", vt_txt, f"– (OAI가 valueTag를 {', '.join(v_const)}으로 고정: {loc(v_set[-1])})",
                      vt_exp + "\n(NOTE) 결과는 기대와 같지만 valueTag가 상수 고정이라 어떤 SI가 바뀌어도 불변: SI 변경 판단·SIB19 예외 처리 코드 없음 (기능 누락)",
                      ph=vt_ph, brief=f"SIB1 valueTag {', '.join(v_const)} 고정 (valueTag 관리 기능 없음)")]
    else:
        rows_ = [crow("✓", "SIB1 valueTag 변화", vt_txt, "–", vt_exp, ph=vt_ph)]
    if not few:
        # 2. SIB19 내용 변화: UE 연결 구간만 셈 (연결 전후는 rfsim 채널 모델이 SIB19를 갱신하지 않음)
        p_, n_, seg_ = (dur.get("pos", 0), dur.get("n", 0), "UE 연결 구간 ") if dur else (poss, n19, "")
        rows_.append(crow(mk(p_ > 1), "SIB19 내용 변화 (n1 gNB)", f"서로 다른 위성 위치 값 {p_}개 ({seg_}표본 {n_}개)",
                          "– (rfsim 위성 모델: gNB가 SIB19를 갱신할 때 새로운 ephemeris 값으로 채움)",
                          "위성 이동에 따라 SIB19의 ephemeris가 계속 바뀜", ph="n1"))
        # 3. SIB19 변경 통지
        pr_ph = ", ".join(re.sub(r"^gnb_", "", k) for k in sorted(prnti)) or "n1"
        pr_exp = "SIB19 갱신 때 Short Message 변경 통지를 보내지 않음\n(NOTE) 기대 동작의 근거: TS 38.331 NTN-Config 필드 설명"
        if not prnti:
            rows_.append(crow("△", "SIB19 변경 통지", "P-RNTI 관측 없음 (gNB 기록 없음)", "–", pr_exp, ph=pr_ph))
        else:
            pr_txt = f"P-RNTI 프레임 {sum(prnti.values())}개 (" + ", ".join(f"{re.sub(r'^gnb_', '', k)} gNB {v}" for k, v in sorted(prnti.items())) + ")"
            if sum(prnti.values()) == 0 and no_notify:
                rows_.append(crow("✗", "SIB19 변경 통지", pr_txt, "–",
                                  pr_exp + "\n(NOTE) 결과는 기대와 같지만 OAI gNB는 Short Message를 전혀 만들지 않음(아래 통상 SI 변경 통지): SIB19 예외 처리 코드 없음 (기능 누락)",
                                  ph=pr_ph, brief="SIB19 변경 통지 없음 (통지 기능 없음)"))
            else:
                rows_.append(crow(mk(sum(prnti.values()) == 0), "SIB19 변경 통지", pr_txt, "–", pr_exp, ph=pr_ph))
    # 4. 통상 SI 변경 통지 (NTN과 무관한 일반 NR 기능)
    si_exp = "SIB2 등 일반 SI가 바뀌면 SIB1 valueTag를 올리고 P-RNTI Short Message(systemInfoModification) 송출, UE는 다음 modification period에 SI 재획득 (38.331 5.2.2.2.2)"
    if not scanned:
        rows_.append(crow("△", "통상 SI 변경 통지", "정적 검색 결과 없음 (scan 다시 실행 필요)", "–", si_exp, ph="scan"))
    else:
        g_txt = ("Short Message 생성 코드 있음 (" + loc(g_gen[0]) + ")" if g_gen else
                 "Short Message 생성 코드 없음" + (f" (P-RNTI DCI는 페이징 스케줄만: {loc(sg[0])})" if any("PAGING_SCHED_ONLY" in t for t in sg) else ""))
        v_txt = (f"valueTag {', '.join(v_const)} 고정 ({loc(v_set[-1])})" if vt_fixed
                 else f"valueTag 설정 {hv}건" + (f" ({loc(v_set[0])})" if v_set else ""))
        u_txt = (f"Short Message 해석 {hu}건" + (f" ({loc(su[0])})" if su else "")) if hu else "Short Message 처리 코드 없음"
        rows_.append(crow("✓" if g_gen and not vt_fixed else "✗", "통상 SI 변경 통지", sub=[
            (f"gNB 통지: {g_txt}", "–", "일반 SI가 바뀌면 P-RNTI Short Message(systemInfoModification) 송출"),
            (f"gNB valueTag: {v_txt}", "–", "SI 내용이 바뀌면 SIB1 valueTag 증가"),
            (f"UE: {u_txt}", "–", "systemInfoModification을 받으면 다음 modification period에 SI 재획득")], ph="scan"))
    # 5. eDRX
    ed_exp = "eDRX 설정 시 H-SFN 기준 eDRX 획득 주기로 SI 변경 통지·재획득 (38.331 5.2.2.2.2)"
    if not scanned:
        rows_.append(crow("△", "eDRX", "정적 검색 결과 없음 (scan 다시 실행 필요)", "–", ed_exp, ph="scan"))
    else:
        rows_.append(crow("✓" if he else "✗", "eDRX",
                          (f"NR eDRX 코드 {he}건 ({loc(se[0])})" if he and se else f"NR eDRX 코드 {he}건") if he else "NR eDRX 코드 없음 (LTE·eMTC 코드만 있음)",
                          "–", ed_exp, ph="scan"))
    return rows_
def nt04_n9_row():
    """NT-04 ② 실측: n9에서 훅이 SIB2를 바꾼 전후 (obs/si_change.json)"""
    it = "통상 SI 변경 실측 (n9, SIB2 변경 훅)"
    ex = ("SIB2가 바뀌면 SIB1 valueTag 증가 + P-RNTI Short Message(systemInfoModification) → UE가 SI 재획득 (38.331 5.2.2.2)"
          "\n(NOTE) Short Message만 실은 P-RNTI DCI는 MAC pcap에 남지 않음 → P-RNTI 프레임이 없으면 UE의 SIB2 재획득으로 통지 여부를 봄")
    if "n9" not in phases: return crow("–", it, "미시행 (run n9)", "–", ex, ph="n9", brief="통상 SI 변경 실측 미시행")
    if env.get("n9_skip"): return crow("–", it, "미시행: SIB2 변경 훅(OAI_TEST_SIB2_CHANGE_AFTER)이 빌드에 없음 (./ntn_hooks.sh apply sib2chg)", "–", ex, ph="n9",
                                       brief="통상 SI 변경 실측 미시행 (훅 없음)")
    SIC = js("obs/si_change.json", {}) or {}; g_ = SIC.get("gnb") or {}; u_ = SIC.get("ue") or {}
    cfg_ = f"OAI_TEST_SIB2_CHANGE_AFTER={env.get('N9_CHANGE_AFTER', '?')}"
    if (g_.get("versions") or 0) < 2:
        return crow("△", it, f"gNB가 보낸 SIB2 {g_.get('sib2_n', 0)}개의 내용 {g_.get('versions', 0)}가지 (출처 {g_.get('src') or g_.get('note', '?')}, SI-RNTI {g_.get('si_n', 0)}개) → pcap에서 SIB2 변경을 못 봄 (훅 로그·pcap 확인)"
                    + (f"\n훅 로그 {g_.get('hook_lines')}" if g_.get("hook_lines") else ""), cfg_, ex, ph="n9", brief="SIB2 변경이 일어나지 않음")
    vb, va = g_.get("vt_before") or [], g_.get("vt_after") or []
    vt_up = bool(vb and va and va != vb); pr = g_.get("prnti_after") or 0; ure = (u_.get("versions") or 0) >= 2
    ok_ = vt_up and (pr > 0 or ure)
    return crow(mk(ok_), it,
                f"SIB2 내용 {g_['versions']}가지, q-Hyst {g_.get('q_hyst')} (바뀐 SFN {g_.get('change_sfn')}, 출처 {g_.get('src')})"
                f"\nSIB1 valueTag 변경 전 {vb or '?'} → 뒤 {va or '?'}"
                f"\n변경 뒤 P-RNTI 프레임 {pr}개 (변경 전 {g_.get('prnti_before', 0)}개), UE 로그 Short Message 줄 {u_.get('short_msg_lines', '?')}"
                f"\nUE가 받은 SIB2 내용 {u_.get('versions', '?')}가지 → SI 재획득 {'있음' if ure else '없음'}",
                cfg_, ex, ph="n9",
                brief="SI 변경 시 valueTag 증가·통지" if ok_ else ("valueTag 불변·통지 없음 → UE가 바뀐 SI를 모름" if not vt_up else "valueTag는 오르나 통지·재획득 없음"))
def nt02_rows(x, dur, ep_n, ep_d, fields, val_ok, on_orbit, v_ok, tac0, rad, spd_):
    """NT-02 근거 표: 판정 | 항목 | 실측 | 설정 | 기대 동작 (실측은 n1 SIB19 디코딩, 설정은 gnb_ntn.conf)"""
    R_ORB = (6377.9 + ALT) * 1000; V_ORB = math.sqrt(3.986004418e14 / R_ORB)
    ks = [int(k) for k in (x.get("koffset") or []) if str(k).isdigit()]
    eph = ", ".join(x.get("eph") or []) or "없음"
    rows_ = [
        # 38.331 NTN-Config-r17: SIB19에서 필수는 ntn-UlSyncValidityDuration(Cond SIB19) 하나, 나머지는 OPTIONAL(Need R)
        crow(mk(val_ok), "필수 필드 (ntn-UlSyncValidityDuration-r17)", f"{', '.join(x.get('validity') or []) or '없음'}",
             ncf("ntn-UlSyncValidityDuration-r17"),
             "SIB19 서빙 셀 NTN-Config에 반드시 있음 (38.331 Cond SIB19), 같은 값으로 송출"
             + "\n(NOTE) UE는 이 시간 안에 새 SIB19를 못 받으면 T430 만료; T430 만료 동작 시험(NT-06)", ph="n1"),
        crow("✓" if ep_d and ep_n == ep_d else "△", "epochTime (선택)",
             (f"SIB19 {ep_d}개 모두 epochTime 있음" if ep_d and ep_n == ep_d else f"SIB19 {ep_d}개 중 {ep_n}개 epochTime 있음")
             + f" ({'UE 연결 구간 ' if dur else ''}표본 {ep_d}개)",
             "– (rfsim 위성 모델: gNB가 SIB19를 갱신할 때 송출 SFN으로 채움)",
             "SIB19에 epochTime이 있으면 그 SFN·서브프레임이 epoch"
             "\nSIB19에 epochTime이 없으면 그 SIB19가 실린 SI window 끝이 epoch (38.331 NTN-Config epochTime 설명)"
             + (f"\n(NOTE) 전 구간 {x.get('epoch_present', 0)}/{x.get('n', 0)}: UE 연결 전후는 채널 모델이 SIB19를 갱신하지 않음 (NT-05)" if dur else ""),
             ph="n1"),
        crow(mk(bool(x.get("eph"))), "ephemeris (선택)", eph,
             "positionX~Z-r17, velocityVX~VZ-r17 (gnb_ntn.conf)",
             "위성 위치·속도 송출\n(NOTE) 규격상 선택 필드지만 없으면 UE는 갖고 있던 ephemeris도 버리므로(38.331 6.1.2 Need R) TA·도플러를 미리 보정할 수 없음", ph="n1"),
        crow(mk(on_orbit), "위성 반지름",
             f"{rad['min']:,.0f} ~ {rad['max']:,.0f} m" if rad else "위치 디코딩 없음",
             f"고도 {ALT:.0f} km (rfsim 위성 모델), 지구 반지름 6,377,900 m (UE position0 z)",
             f"{R_ORB:,.0f} m ± 2 km (위치 표현 단위 1.3 m)", ph="n1"),
        crow(mk(v_ok), "위성 속도", f"중앙값 {spd_['med']:,.0f} m/s" if spd_ else "속도 디코딩 없음",
             f"고도 {ALT:.0f} km 원 궤도", f"√(GM/r) = {V_ORB:,.0f} m/s ± 30", ph="n1"),
        crow(mk(tac0), "ta-Common", f"{', '.join(x.get('ta_common') or []) or '없음'}",
             ncf("ta-Common-r17") + ", 재생형", "0 (재생형은 피더 링크 지연이 UE TA에 안 들어감)", ph="n1"),
    ]
    ob = x.get("orbit") or {}; ve = ob.get("vel_err_pct") or {}
    if not ob.get("pairs"):
        rows_.append(crow("△", "궤도 정합 (자체 계산)", "계산 불가 (연속 SIB19 없음)", "", "위치·속도·시간이 서로 맞음", ph="n1"))
    else:
        rc, kd = ob.get("rv_cos_max") or 0, (ob.get("kepler_dev_pct") or {}).get("med") or 0
        rows_.append(crow(mk(ve.get("max", 99) < 1.0 and rc < 0.01), "궤도 정합 (자체 계산)", sub=[
            (f"위치 차이 / epoch 시간 차이 vs 보고된 속도: 오차 최대 {ve.get('max', 0):.2f} %, 중앙값 {ve.get('med', 0):.2f} % ({ob['pairs']}쌍 비교 결과)"
             + (f"\n1% 넘는 쌍 {ob['bad_n']}개: " + "; ".join(
                 f"SFN {b_['a']['sfn']}.{b_['a']['slot']}→{b_['b']['sfn']}.{b_['b']['slot']} (epoch {b_['a']['epoch']}→{b_['b']['epoch']}, {b_['dt_s']} s) 위치 {b_['dpos_m']:,} m 이동 (기대 {b_['expect_m']:,} m)"
                 + (", 궤도 반대 방향" if b_["back"] else "") for b_ in [x for x in (ob.get("bad") or []) if not x.get("why")][:2]) if ob.get("bad_n") else ""), "", "오차 < 1% (위치·속도·시간이 서로 맞음)"),
            (f"r·v 방향 코사인 최대 {rc:.4f}", "", "< 0.01 (원 궤도면 속도가 반지름에 수직)"),
            *([(("판정에서 뺀 쌍 [rfsim 한계]: " + ", ".join(
                  {"wrap": f"패스 반복 경계 {n}쌍 (채널 모델이 궤도를 처음부터 다시 돎)", "first": f"채널 모델 첫 갱신 값 이상 {n}쌍"}[k] for k, n in ob["excl"].items())
                 + "".join(f"\n  SFN {b_['a']['sfn']}→{b_['b']['sfn']} (epoch {b_['a']['epoch']}→{b_['b']['epoch']}): 위치 {b_['dpos_m']:,} m 이동 (기대 {b_['expect_m']:,} m)"
                           for b_ in (ob.get("bad") or []) if b_.get("why") == "first")
                 + ("\n  (NOTE) 첫 갱신 값은 위치·속도가 서로 맞는 궤도 위의 다른 시각 값: 채널 모델이 접속 직후 패스 시작 시각을 맞추기 전에 계산한 것으로 추정. 다음 갱신부터 정상"
                    if ob["excl"].get("first") else "")), "", "시험 도구(rfsim) 동작이라 gNB 판정에 넣지 않음")] if ob.get("excl") else []),
            (f"케플러 원 궤도 속도 대비 {kd:+.2f}%", "", "0% 근처 (참고, 판정에 안 씀)")], ph="n1"))
    # epoch–위치 시각 정합: rfsim 궤도 로그(기준 궤적)에 투영한 시각 − epoch 프레임/100 이 일정한가 (관측 단계 epoch_truth)
    et = sib.get("epoch_truth") or {}
    et_exp = ("SIB19 위치가 epoch 프레임 시각의 실제 위성 위치와 같음: 위치 오차 ≤ 양자화(약 2.3 m), 시각 차이 흩어짐 < 1 ms"
              "\n(NOTE) 상대 검증: epoch 라벨과 위치 계산 시각의 일정한 어긋남(예: 1 프레임)은 rfsim 시각 원점을 몰라 확인 불가 (절대 시각 기준은 NT-00)")
    if not et.get("n"):
        rows_.append(crow("△", "epoch–위치 시각 정합 (rfsim 궤도 대조)",
                          "확인 불가: " + ("gNB 로그에 'Satellite orbit' 줄 없음" if not et.get("nlog") else f"궤도 로그 {et['nlog']}줄 안에 대조할 SIB19 없음")
                          + (f" ({et['error']})" if et.get("error") else ""),
                          "– (rfsim 위성 모델 궤도가 기준값)", et_exp, ph="n1"))
    else:
        ok_et = et["spread_ms"] < 1.0 and et["res_max_m"] < 5.0
        rows_.append(crow(mk(ok_et), "epoch–위치 시각 정합 (rfsim 궤도 대조)",
                          f"SIB19 {et['n']}개를 rfsim 궤도 로그 {et['nlog']}줄(1초 간격 실제 위성 위치)과 대조"
                          f"\n위치 오차 최대 {et['res_max_m']:.1f} m, epoch 기준 시각 차이 흩어짐 {et['spread_ms']:.2f} ms"
                          + (f"\n판정에서 뺀 값 [rfsim 한계]: {len(et['drop'])}개, 다른 값들과 {', '.join(f'{d:+.1f}' for d in et['drop'])} s 차이"
                             " (궤도 위 다른 시각의 위치: 위 '궤도 정합'의 '채널 모델 첫 갱신 값'과 같은 원인)" if et.get("drop") else ""),
                          "– (rfsim 위성 모델 궤도가 기준값)", et_exp, ph="n1"))
    if not ks:
        rows_.append(crow("△", "Koffset (선택)", "디코딩 없음", ncf("cellSpecificKoffset_r17"), f"{K_RFSIM}\n(NOTE) SIB19에 Koffset이 없으면 UE는 0으로 봄 (38.331)", ph="n1"))
    else:
        rows_.append(crow(mk(ks == [K_RFSIM]), "Koffset (선택)", ", ".join(map(str, ks)), ncf("cellSpecificKoffset_r17"),
            f"rfsim 시험값 {K_RFSIM}: 연결마다 앙각 0° 시작, RTT {rtt_e(0, ALT, 6377.9):.2f} ms → {K_RFSIM - KMG} + 여유 {KMG}"
            f"\n(NOTE) 설계값 {K_ADOPT}: EN-03 최소 앙각 {EMIN:.0f}° RTT {rtt_e(EMIN):.2f} ms → {K_ADOPT - KMG} + 여유 {KMG}; 설계값 {K_ADOPT}에서의 접속 여부 시험(NT-07)", ph="n1"))
    return rows_
def koff_line(x):
    ks = [int(k) for k in (x.get("koffset") or []) if str(k).isdigit()]
    if not ks: return "△ Koffset 디코딩 없음"
    return (f"{mk(ks == [K_RFSIM])} Koffset {ks} = rfsim 시험값 {K_RFSIM} (연결마다 앙각 0° 시작, RTT {rtt_e(0, ALT, 6377.9):.2f} ms → {K_RFSIM - KMG} + 여유 {KMG}). "
            f"설계값 {K_ADOPT}(EN-03: 고도 {ALT:.0f} km, 최소 앙각 {EMIN:.0f}° RTT {rtt_e(EMIN):.2f} ms → {K_ADOPT - KMG} + 여유 {KMG})의 접속 가능 여부는 NT-07 스윕")
gsrc = next((k for k, v in s19.items() if k.startswith("gnb_n1") and v.get("kind", "").startswith("gnb")), None)
usrc = next((k for k, v in s19.items() if k.startswith("ue_n1")), None)
n1c = next((c for c in cyc if c["phase"] == "n1"), None)
per = si_sched.get("si_periodicity_r17") or ""
exp_gap = int(re.sub(r"\D", "", per)) * SPF if re.search(r"\d", per) else None
if "n1" in phases and (gsrc or usrc):
    g = s19.get(gsrc) or {}; u = s19.get(usrc) or {}
    gaps = {int(k): v for k, v in (g.get("gaps") or {}).items()}
    gap_ok = bool(gaps) and exp_gap is not None and set(gaps) == {exp_gap}
    urx = int(n1c["sib19_rx"]) if n1c and n1c["sib19_rx"].isdigit() else 0
    SIORD = json.loads(rd("obs/si_order.json") or "{}")
    early = []   # 첫 SI가 첫 SIB1보다 먼저 + 그 기동의 UE가 SI를 하나도 못 받음
    for g_, o_ in SIORD.items():
        if not o_.get("early"): continue
        tags_ = [c["tag"] for c in cyc if c.get("gnb") == g_]
        si0 = [t for t in tags_ if (UESI.get(t) or {}).get("sib1", 0) > 0 and (UESI.get(t) or {}).get("si", 0) == 0]
        early.append((g_, o_, si0))
    bad_order = [e for e in early if e[2]]
    res1 = "Pass" if gap_ok and (urx or u.get("n")) and sum(derr.values()) == 0 else ("Partial" if gaps or u.get("n") else "Fail")
    # 근거: 항목마다 실측 | 설정 | 설정에 따른 기대 동작 (crow)
    #   디코딩 오류는 전 pcap 합계, 송출 간격·송출 위치는 n1 gNB pcap
    def _int(x):
        d = re.sub(r"\D", "", str(x or "")); return int(d) if d else None
    per_n, win_w, wpos = _int(per), _int(si_sched.get("si_window_length")), _int(si_sched.get("si_window_position_r17"))
    ck = []
    # 1. 디코딩 오류
    derr_bad = {k: v for k, v in derr.items() if v}
    dph = sorted({m.group(1) for k in derr for m in [re.search(r"_(n\d+)", k)] if m}, key=lambda x: int(x[1:]))
    dph_txt = (f"{dph[0]}~{dph[-1]}" if dph and [int(x[1:]) for x in dph] == list(range(int(dph[0][1:]), int(dph[-1][1:]) + 1))
               else ", ".join(dph))
    ck.append(crow(mk((urx or u.get("n")) and sum(derr.values()) == 0), "SIB19 디코딩 오류",
        f"{sum(derr.values())}건 ({dph_txt + ' ' if dph_txt else ''}pcap 캡처 {len(derr)}개 분석)"
        + (f", 오류 있는 pcap {derr_bad}" if derr_bad else "")
        + f"\nn1: gNB 송출 {g.get('n', 0)}개, UE 기록 {u.get('n', 0)}개 디코딩"
        + ("" if urx == u.get("n", 0) else f", UE 로그 수신 {urx}회"),
        "", "모든 pcap에서 SI 프레임 디코딩 오류(malformed·expert warning 이상) 0건", ph=dph_txt))
    # 2. 송출 간격
    per_cfg = f"si-Periodicity-r17={per or '?'}"
    per_exp = f"{exp_gap} slot ({per_n}프레임 × {SPF}슬롯)마다 1번 송출" if per_n else "SI 주기마다 1번 송출"
    if not gsrc:
        ck.append(crow("△", "SIB19 송출 간격", "gNB 쪽 SIB19 기록 없음 (UE 기록만으로는 전 송출 기회 확인 불가)", per_cfg, per_exp, ph="n1"))
    else:
        ck.append(crow(mk(gap_ok), "SIB19 송출 간격 (n1 gNB)",
            f"{sum(gaps.values())}개 모두 {exp_gap} slot" if gap_ok else
            ", ".join(f"{k} slot {v}개" for k, v in sorted(gaps.items())) if gaps else "간격 없음 (SIB19 송출 1개 이하)",
            per_cfg, per_exp, ph="n1"))
    # 3. 송출 위치: SIB1이 알린 SI window(38.331 5.2.2.3.2: x = (si-WindowPosition − 1) × w)와
    #    n1 gNB pcap의 실제 송출 슬롯(SFN mod 주기로 구한 주기 안 위치)을 대조
    period_sl = per_n * SPF if per_n else None
    win_x = (wpos - 1) * win_w if wpos and win_w else None
    win_cfg = f"si-WindowPosition-r17={wpos or '?'}, si-WindowLength={si_sched.get('si_window_length') or '?'}"
    offs = collections.Counter()
    if gsrc and period_sl:
        for r in rows("obs/sib19.tsv"):
            if f"{r.get('src')} ({r.get('kind')})" != gsrc: continue
            sf, sl = r.get("sfn", ""), r.get("slot", "")
            if sf.isdigit() and int(sf) < 1024 and sl.isdigit():
                offs[(int(sf) % per_n) * SPF + int(sl)] += 1
    if win_x is None or not period_sl:
        ck.append(crow("△", "SIB19 송출 위치", "확인 불가", win_cfg + " (SIB1에서 읽지 못함)", "SI 주기 안 지정된 창 안에서 송출", ph="n1"))
    else:
        fits = win_x + win_w <= period_sl
        pos_exp = (f"SI 주기 {period_sl} slot 안 {wpos}번째 창 = 주기 시작 뒤 {win_x}~{win_x + win_w - 1} slot 안에서 송출"
                   + ("" if fits else " (그러나 창이 SI 주기를 넘음)"))
        if not offs:
            ck.append(crow("△" if fits else "✗", "SIB19 송출 위치 (n1 gNB)", "송출 기록 없음", win_cfg, pos_exp, ph="n1"))
        else:
            out_ = sum(c for o, c in offs.items() if not win_x <= o < win_x + win_w)
            ks = sorted(offs)
            seen = ", ".join(f"{o} slot {c}개" for o, c in sorted(offs.items())) if len(ks) <= 3 else f"{ks[0]}~{ks[-1]} slot"
            ck.append(crow(mk(fits and not out_), "SIB19 송출 위치 (n1 gNB)",
                (f"{sum(offs.values())}개 모두 창 안: 주기 시작 뒤 {seen}" if not out_ else
                 f"{sum(offs.values())}개 중 {out_}개 창 밖: 주기 시작 뒤 {seen}"), win_cfg, pos_exp, ph="n1"))
    put(1, res1, "KEEP" if res1 == "Pass" else "", ck, f"{RUN}: obs/sib19.tsv ({gsrc or usrc})")   # 기동 순서 결함은 NT-07
    any_ = g or u
    rad = (any_.get("radius_m") or {}); spd_ = (any_.get("speed_mps") or {})
    on_orbit = rad and abs(rad["min"] - 6977900) < 2000 and abs(rad["max"] - 6977900) < 2000
    v_ok = spd_ and abs(spd_["med"] - 7558) < 30
    tac0 = set(any_.get("ta_common") or []) <= {"0"}
    dur = (eseg or {}).get("during") or {}
    ep_n, ep_d = (dur.get("epoch", 0), dur.get("n", 0)) if dur else (any_.get("epoch_present", 0), any_.get("n", 0))
    fields = bool(any_.get("eph"))   # epochTime·Koffset은 선택 필드 (Koffset 값은 k_ok가 따로 봄), ephemeris는 UE 사전 보정에 필요
    val_ok = bool(any_.get("validity"))
    ob = any_.get("orbit") or {}; ve = (ob.get("vel_err_pct") or {}).get("max")
    orb_ok = ve is not None and ve < 1.0 and (ob.get("rv_cos_max") or 0) < 0.01
    k_ok = [int(k) for k in (any_.get("koffset") or []) if str(k).isdigit()] == [K_RFSIM]   # 필드 = rfsim 시험값 (설계값은 산식·n7)
    all2 = on_orbit and v_ok and tac0 and fields and val_ok and orb_ok and k_ok
    rows2 = nt02_rows(any_, dur, ep_n, ep_d, fields, val_ok, on_orbit, v_ok, tac0, rad, spd_)
    r02 = next(iter(scan.get("NT-02", [])), None)
    if r02:   # 시험 도구(rfsim)의 epoch 라벨: gNB 판정에는 넣지 않고 참고로 기록 (실제 입력 경로의 시각 정합은 NT-00)
        rows2.append(crow("–", "epoch 라벨과 위치 계산 시각 (rfsim, 정적 검색) [rfsim 한계]",
            ("rfsim이 epoch를 다음 프레임(F+1)으로 붙이고 위치는 이번 블록(프레임 F 시작) 시각으로 계산 → 위치가 epoch보다 10 ms 이른 값"
             f"\n위성 속도 7.56 km/s × 10 ms ≈ 76 m\n{r02['samples'][0] if r02['samples'] else ''}") if r02["hits"] else
            "검색 0건: '라벨 = 다음 프레임' 코드가 없음 (rfsim 코드가 바뀌었으면 위치 계산 시각과 다시 대조)",
            "– (시험 도구 rfsim의 위성 모델)",
            "SIB19 위치는 epochTime 시각의 위성 위치 (38.331 NTN-Config epochTime)"
            "\n(NOTE) 일정한 어긋남은 위 '궤도 정합'·'epoch–위치 시각 정합'의 상대 검증으로는 상쇄되어 드러나지 않아 코드로 확인"
            "\n(NOTE) 시험 도구 문제라 gNB 판정에 넣지 않음. 실제 위성체 입력에서 같은 어긋남이 없어야 하는 조건은 NT-00",
            ph="scan", brief="rfsim epoch 라벨 10 ms 어긋남 (시험 도구, 참고)" if r02["hits"] else "rfsim epoch 라벨 정상 (참고)"))
    all2 = all2 and not any(t["mark"] == "✗" for t in rows2)
    put(2, "Pass" if all2 else "Partial", "KEEP" if all2 else ("CONFIG" if not k_ok and on_orbit and v_ok and tac0 and fields and orb_ok else "MODIFY"),
        rows2, f"{RUN}: obs/sib19.tsv, obs/sib.json, gnb_n1.log (Satellite orbit)")
    V[2]["legend"] = NEED_CODES
    eph = set(any_.get("eph") or [])
    ok3, rows3 = nt03_rows(any_, eph)
    mk3 = {t["mark"] for t in rows3}
    # – = 참고 행 (쓰지 않은 형식): Partial로 세지 않음
    put(3, "Fail" if "✗" in mk3 else ("Partial" if mk3 - {"✓", "–"} else "Pass"), "ADD" if "✗" in mk3 else "KEEP", rows3, f"{RUN}: obs/sib19.tsv, nt_code_scan.md",
        "")
    vts = {k.split(":")[1] for k in vt}; poss = any_.get("distinct_positions", 0)
    h4, _ = sc("NT-04")
    few = not gsrc and (u.get("n") or 0) < 2   # gNB 쪽 수집은 방송(SI-RNTI)을 담지 않음, OAI UE는 SIB19를 접속 전 1회만 디코딩
    FEW = "△ 표본 부족: gNB 송출 SIB19 기록 없음(gNB opt·T pcap에 SI-RNTI 없음), UE는 SIB19를 접속 전 1회만 디코딩 → gNB SIB19 덤프 필요"
    rows4 = nt04_rows(vt, vts, poss, prnti, h4, few, any_.get("n", 0), (eseg or {}).get("during"))
    rows4.append(nt04_n9_row())
    if few:
        put(4, "확인 필요", "", rows4 + [FEW], f"{RUN}: obs/sib.json")
    else:
        mk4 = {t["mark"] for t in rows4}
        put(4, "Fail" if "✗" in mk4 else ("Partial" if mk4 - {"✓"} else "Pass"), "ADD" if "✗" in mk4 else "KEEP", rows4,
            f"{RUN}: obs/sib19.tsv, obs/sib.json, nt_code_scan.md",
            (f"{'·'.join(miss4)} 구현 필요. 구현 뒤 SIB2 변경 회차(통지·valueTag 증가 기대)와 SIB19 갱신 회차(통지 없음 기대)를 대조해야 SIB19 예외 처리를 판별할 수 있음"
             if (miss4 := [t["item"] for t in rows4 if t["mark"] == "✗" and t["item"] in ("통상 SI 변경 통지", "eDRX")]) else ""))
    V[4]["legend"] = SI_CHANGE_RULE
    eo_all = any_.get("epoch_minus_sfn") or {}; esf = any_.get("epoch_sf") or []
    eo = ((eseg or {}).get("during") or {}).get("off") or eo_all    # 연결 구간 (UE 연결 전후는 갱신 없음이 rfsim 구조상 정상)
    e_ok = len(eo) == 1 and esf == ["0"]
    if few:
        put(5, "확인 필요", "", [FEW, f"– UE가 받은 1개: epoch − 송출 SFN {eo or '?'}, subFrameNR {esf}"], f"{RUN}: obs/sib19.tsv")
    else:
     rows5 = nt05_rows(eo, esf, e_ok, eseg)
     mk5 = {t["mark"] for t in rows5}
     put(5, "Fail" if "✗" in mk5 else ("Partial" if mk5 - {"✓"} else "Pass"),
         "MODIFY" if "✗" in mk5 else ("" if mk5 - {"✓"} else "KEEP"), rows5, f"{RUN}: obs/sib19.tsv, obs/sib.json")
    # NT-08 kmac 미송출 확인 (재생형): kmac은 DL·UL 프레임 타이밍이 gNB에서 정렬되지 않을 때만 주는 값이고,
    # 없으면 UE는 0으로 본다 (38.331 kmac 필드). 재생형 gNB는 정렬되어 있으므로 보내지 않는 것이 요구.
    km = any_.get("kmac") or []; h8, ex8 = sc("NT-08")
    cfk = []
    for f_ in sorted(glob.glob(f"{D}/gnb*.conf")):
        for l_ in open(f_, errors="replace"):
            if re.match(r"\s*kmac[\w-]*\s*=", l_.split("#")[0]): cfk.append(os.path.basename(f_)); break
    k8_exp = ("재생형 gNB는 kmac을 보내지 않음 → UE는 kmac 0으로 봄 (UE-gNB RTT = TA)"
              "\n(NOTE) 38.331 kmac: gNB에서 DL·UL 프레임 타이밍이 정렬되지 않을 때 주는 스케줄 offset, 없으면 UE는 0으로 봄")
    ck8 = [crow(mk(not km), "SIB19의 kmac (n1 gNB)",
                f"SIB19 {any_.get('n', 0)}건 모두 kmac 없음" if not km else f"SIB19에 kmac 있음 (값 {', '.join(map(str, km))})",
                "–", k8_exp, ph="n1", brief="SIB19에 kmac 없음" if not km else "SIB19에 kmac 있음"),
           crow(mk(not cfk), "gNB conf의 kmac", "kmac 설정 없음" if not cfk else f"kmac 설정 있음 ({', '.join(cfk)})",
                "gnb*.conf (gnb_ntn.conf와 파생 사본)", "kmac 설정 없음", ph="n1",
                brief="gNB conf에 kmac 없음" if not cfk else "gNB conf에 kmac 있음"),
           crow("✓" if h8 == 0 else "△", "gNB 코드의 kmac 경로 (정적 검색)",
                f"gNB RRC·설정 코드에서 kmac을 채우는 곳 {h8}건" + (f" ({ex8})" if ex8 else ""), "–",
                "kmac을 채우는 코드 없음 (있으면 어떤 조건에서 넣는지 확인)", ph="scan",
                brief="gNB 코드에 kmac 경로 없음" if h8 == 0 else f"gNB 코드에 kmac 경로 {h8}건 (확인 필요)"),
           kmac_rtt_row()]
    mk8 = {t["mark"] for t in ck8}
    r8 = "Fail" if "✗" in mk8 else ("Partial" if "△" in mk8 else "Pass")
    put(8, r8, "KEEP" if r8 == "Pass" else "MODIFY", ck8, f"{RUN}: obs/sib19.tsv, gnb*.conf, nt_code_scan.md")
    V[8]["legend"] = KMAC_RULE
    allg = [v for k, v in s19.items() if k.startswith(("gnb_n1", "gnb_n4"))] or [any_]
    tac0 = all(set(v.get("ta_common") or []) <= {"0"} for v in allg)
    dr = set().union(*[set(v.get("drift") or []) | set(v.get("variant") or []) for v in allg])
    tvals = sorted(set().union(*[set(v.get("ta_common") or []) for v in allg]))
    srcs9 = [re.sub(r"^gnb_| \(.*\)$", "", k) for k in s19 if k.startswith(("gnb_n1", "gnb_n4"))]
    n9 = sum(v.get("n", 0) for v in allg)
    ck9 = [crow(mk(tac0), "ta-Common", f"{', '.join(tvals) or '없음'} ({' + '.join(srcs9) or 'n1'} gNB SIB19 전 구간)",
                ncf("ta-Common-r17") + ", 재생형",
                "0 (재생형은 피더 링크 지연이 UE TA에 안 들어감)\n(NOTE) 38.331: ta-Common 0 값 지원", ph="n1, n4",
                brief="ta-Common 0" if tac0 else "ta-Common 0 아님"),
           crow(mk(dr <= {"0"}), "ta-CommonDrift·DriftVariant", "없음" if not dr else ", ".join(sorted(dr)), "–",
                "없음 또는 0 (ta-Common이 0으로 변하지 않으므로 변화율도 0)\n(NOTE) 38.331: ta-CommonDriftVariant가 없으면 UE는 0으로 봄", ph="n1, n4",
                brief="drift·driftVariant 없음 (= 0)" if dr <= {"0"} else "drift·driftVariant 0 아님"),
           crow(mk(tac0 and len(tvals) <= 1), "시간 경과에 따른 ta-Common",
                f"SIB19 {n9}개({' + '.join(srcs9)} gNB) 동안 값 {'불변' if len(tvals) <= 1 else str(len(tvals)) + '가지'}", "–",
                "패스 전 구간(n4 앙각 0° → 90° → 0°)에서 0 유지", ph="n1, n4",
                brief="ta-Common 시간 경과에도 불변" if len(tvals) <= 1 else "ta-Common 시간 경과에 따라 바뀜")]
    mk9 = {t["mark"] for t in ck9}
    put(9, "Fail" if "✗" in mk9 else "Pass", "MODIFY" if "✗" in mk9 else "KEEP", ck9, f"{RUN}: obs/sib19.tsv (n1·n4)")
else:
    for n in (1, 2, 3, 5, 8, 9): notrun(n, "n1 미시행 또는 SIB19 디코딩 없음 (tshark·UE_PCAP 확인)")
    if "n9" in phases:   # n1 없이 n9만 돌린 경우: NT-04 ②(통상 SI 변경)만 판정
        r9 = nt04_n9_row(); m9 = r9["mark"]
        put(4, {"✓": "Pass", "✗": "Fail", "△": "Partial"}.get(m9, "확인 필요"), {"✓": "KEEP", "✗": "ADD"}.get(m9, ""),
            [r9, "– ① 주기 갱신·SI 일정은 n1 미시행이라 판정하지 않음 (이 결과는 ② 통상 SI 변경만)"], f"{RUN}: obs/si_change.json (n9)")
    else:
        notrun(4, "n1 미시행 또는 SIB19 디코딩 없음 (tshark·UE_PCAP 확인)")
if 8 not in V: notrun(8, "n1 미시행")

# ---------- n6 ----------
n6 = [c for c in cyc if c["phase"] == "n6"]
if n6:
    rows6 = nt06_rows(n6, [r for r in rows("n6_recovery.csv")] if os.path.exists(f"{D}/n6_recovery.csv") else [])
    mk6 = {t["mark"] for t in rows6}
    ref_ok = [t["item"].split(":")[1].split("(")[0].strip() for t in rows6 if t["item"].startswith("참고") and "성공" in t["brief"]]
    # 실패 원인이 모두 UE 결함이면 코드 액션은 UE (gNB 코드 수정이 아니라 UE 수정 대상). 판정은 시험 결과대로 Fail
    ue6 = "✗" in mk6 and all("UE 결함" in t["exp"] for t in rows6 if t["mark"] == "✗")
    put(6, "Fail" if "✗" in mk6 else ("Partial" if mk6 - {"✓", "–"} else "Pass"), ("UE" if ue6 else "ADD") if "✗" in mk6 else "KEEP",
        rows6, f"{RUN}: cycles.csv (n6), n6_recovery.csv",
        ("UE: T430 만료 뒤 SIB19 재획득 시 UL 동기 회복 구현 (38.321 5.2a 상향 재개 또는 C-RNTI RA)"
         + (f". gNB 수용은 UE 훅({'·'.join(ref_ok)})에서 확인됨" if ref_ok else "")) if "✗" in mk6 else "")
    V[6]["legend"] = N6_METHOD
else:
    notrun(6, "n6 미시행 (UE 훅 필요: ntn_hooks.sh apply t430 → UE 다시 빌드)" + (lambda o: f"; △ 다른 회차에서 T430 자연 만료 관찰: {o} (UE: UL SYNC LOSS → SIB19 재획득 뒤에도 회복 없음, gNB 30 s(무선) 뒤 해제)" if o else "")(", ".join(f"{t} {d['t430_expired']}회" for t, d in UESI.items() if d.get("t430_expired"))))

# ---------- NT-07: Koffset 스윕 (n7) · NT-25: n7 + 기본 구성 (n2 debug) ----------
bg = kchk.get("by_gnb") or {}
sw = {g: c for g, c in bg.items() if g.startswith("gnb_n7")}
src7 = sw   # NT-07은 n7 Koffset 스윕으로만 판정
if src7:
    rows7, res, act, todo7 = nt07_rows(src7)
    put(7, res, act, rows7, f"{RUN}: obs/koffset.json, obs/sched_alloc.csv.gz (MAC debug 전수), obs/si_order.json, obs/ue_si.json", todo7)
    V[7]["legend"] = KOFF_RULE + ([UE_DEFECTS] if any(r_["mark"] == "◆" or "근거 아님" in json.dumps(r_, ensure_ascii=False) for r_ in rows7) else [])
else:
    notrun(7, "n7 미시행 (Koffset 스윕, MAC debug 필요)")
k2c = set(cfg.get("k2_common") or []); d_ = [2, 3, 4, 6][MU]
m3src = {g: c for g, c in bg.items() if c.get("msg3_minus_koff")}
if m3src or rasum.get("rar_msg3_minus_koff"):
    rows25 = []; ok25 = True; exp_ = ", ".join(str(x + d_) for x in sorted(k2c)) or "?"
    byk = {}
    for g, c in m3src.items(): byk.setdefault(c.get("koffset_slots"), []).append((g, c))
    for kv in sorted(byk, key=lambda x: x or 0):   # Koffset 값마다 한 행 (같은 값의 회차를 묶음)
        gs = byk[kv]; vals = sorted({x for _, c in gs for x in c["msg3_minus_koff"]}); nra = sum(c.get("ra_n") or 0 for _, c in gs)
        o = bool(vals) and (not k2c or all((x - d_) in k2c for x in vals)); ok25 &= o
        rows25.append(crow(mk(o), f"Koffset {kv}", f"RAR→Msg3 − Koffset = {vals} slot (RA {nra}건: {', '.join(g.replace('gnb_', '') for g, _ in gs)})",
                           f"cellSpecificKoffset {kv}\nk2 {sorted(k2c) or '?'}, Δ {d_}",
                           f"RAR→Msg3 = k2 + Δ + 2^μ · Koffset (15 kHz면 μ = 0) → Koffset을 빼면 k2 + Δ = {exp_} (TS 38.213 §8.3)",
                           ph="n7" if any(g.startswith("gnb_n7") for g, _ in gs) else "n2",
                           brief=f"Koffset {kv}: RAR→Msg3 − Koffset = {vals}"))
    km3 = rasum.get("rar_msg3_minus_koff") or []
    if km3:
        o = all((x - d_) in k2c for x in km3) if k2c else bool(km3); ok25 &= o
        rows25.append(crow(mk(o), "기본 구성 전 회차", f"RAR→Msg3 − Koffset = {km3} slot", f"Koffset {rasum.get('koffset_slots', '?')} (gnb_ntn.conf)",
                           f"k2 + Δ = {exp_}", ph="n2", brief=f"기본 구성 RAR→Msg3 − Koffset {km3}"))
    nra_all = (rasum.get("total") or {}).get("n") or 0
    rows25.append(crow(mk(nra_all > 0), "Msg3 수신", f"RA 완결(Msg4 ACK) {nra_all}건", "–",
                       "Msg4는 Msg3를 받아야 나가므로, RA 완결 = Msg3를 지시한 슬롯에서 정상 수신", ph="n2", brief=f"RA 완결 {nra_all}건"))
    put(25, "Pass" if ok25 else "Fail", "KEEP" if ok25 else "MODIFY", rows25, f"{RUN}: obs/ra.csv, obs/koffset.json")
    V[25]["legend"] = acc_rule(25, dict(pr=(rasum.get("prach_rar") or {}).get("med"), rm=(rasum.get("rar_msg3") or {}).get("med"),
                                        m3=(rasum.get("msg3_ack") or {}).get("med"), k2=min(k2c) if k2c else "?", d=d_,
                                        koff=rasum.get("koffset_slots"), rw=cfg.get("ra_rw_v1700") or cfg.get("ra_rw"),
                                        crt=int(cfg.get("ra_crt_v1700") or cfg.get("ra_crt") or 0) * (1 << MU) or "?"))
else:
    notrun(25, "RA 기록 없음")

# ---------- n2: 반복 접속 ----------
n2 = [c for c in cyc if c["phase"] == "n2"]
koff_sl = kchk.get("koffset_slots") if kchk else rasum.get("koffset_slots")
if n2:
    ok = sum(c["attach_ok"] == "1" for c in n2); N = len(n2)
    rarf = sum(int(c["rar_window_fail"] or 0) for c in n2); crf = sum(int(c["cr_failures"] or 0) for c in n2)
    t300 = sum(int(c["t300_expiry"] or 0) for c in n2); tries = [int(c["ra_attempts"] or 0) for c in n2]
    rw = int(cfg.get("ra_rw_v1700") or cfg.get("ra_rw") or 0); crt = int(cfg.get("ra_crt_v1700") or cfg.get("ra_crt") or 0) * (1 << MU)
    pr = rasum.get("prach_rar") or {}; m3 = rasum.get("msg3_ack") or {}; rm = rasum.get("rar_msg3") or {}
    up = fail_upper(N - ok, N) * 100 if N else None   # 실패율의 한쪽 95% 신뢰 상한 (%)
    h10, _ = sc("NT-10"); hb = sum(x["hits"] for x in scan.get("NT-10", []) if "분기" in x["item"])
    # NT-10: gNB가 PUSCH에서 잰 TA(T_A, 31 = 보정 없음)의 분포. UE가 SIB19로 RTT를 스스로 보정하면 폐루프 TA는 잔차(31 근처)만 다룬다.
    tav, tasch, srcs = ta_residual()
    ROWS10 = nt10_rows(tav, tasch, srcs, hb)
    put10(ROWS10)
    rows13 = nt13_rows()
    mk13 = {t["mark"] for t in rows13}
    put(13, "Fail" if "✗" in mk13 else ("Partial" if "△" in mk13 else "Pass"), "MODIFY" if "✗" in mk13 else "KEEP", rows13,
        f"{RUN}: obs/rrc_cfg.json, obs/koffset.json, obs/attach_geo.csv")
    V[13]["legend"] = NT13_RULE + [NT13_TERMS]
    if NT13_LAG or NT13_STALL:
        V[13]["legend"].append(dict(title="참고 행(n7 Koffset별 실측) 읽는 법", lines=[
            "Koffset을 작게 한 회차의 실측 결과는 UE 결함과 rfsim 동작 때문에 위의 여유 계산과 다르게 나옴 (자세한 내용은 NT-07)",
            "UE는 상향 슬롯의 샘플을 그 슬롯보다 D = 3 + Koffset 슬롯 먼저 만들기 시작함. D − TA(왕복 지연, 약 19슬롯)가 약 1슬롯보다 작으면 보낼 시각이 지난 뒤에 샘플이 만들어짐 (UE 상향 샘플 생성 시점 결함)",
            "w49 이전 rfsim은 늦게 만든 샘플도 받아 줘 접속되고, w49부터는 UE 송신 링이 늦은 샘플을 버려 접속 실패. 아주 늦으면 gNB·UE가 서로 기다리다 멈춤",
            ] + ([f"Koffset {'·'.join(map(str, sorted(set(NT13_LAG))))}의 '접속 성공'은 늦게 만든 상향 샘플을 rfsim이 받아 준 결과라, 실제 장비에서도 된다는 근거로 쓰지 않음"] if NT13_LAG else [])
              + ([f"Koffset {'·'.join(map(str, sorted(set(NT13_STALL))))}의 '접속 실패'는 늦음이 너무 커서 첫 PRACH 직후 UE·gNB가 함께 멈춘 것이라, 여유 계산과 무관함"] if NT13_STALL else [])))
    inw = bool(pr) and (not rw or pr["max"] <= rw)
    # rar_window_fail = UE의 RAR 창 만료(= 프리앰블 재전송) 수. 검출된 프리앰블의 RAR이 모두 창 안이면, 만료는 gNB 미검출 등
    # 다른 원인일 수 있으므로 Fail이 아니라 Partial로 두고 obs/ra.csv에서 만료된 프리앰블을 확인한다.
    # RAR 창 만료를 UE·gNB 로그로 PRACH 시도마다 분류 (uetx):
    #   첫 프리앰블 미검출 = 첫 PRACH가 gNB 검출 기록 없이 RAR 창 만료 (SIB19 직후 송신 타임라인 전환, UE 결함 ①)
    #   RAPID 불일치 = gNB가 같은 루트의 옆 번호(+1)로 검출 (도착이 지연 0 경계 바로 앞: 검출 구간이 −C_v부터 양의 지연 쪽만, nr_prach.c)
    per = []; n_first = n_first_c = 0; mis = []; n_other = 0
    for c in n2:
        ux = uetx(c["tag"], c.get("gnb")); att = []
        for k_, p in enumerate(ux["prach"]):
            dd_ = p["det"]
            if p["out"] == "ok": att.append(f"{p['f']} {p['idx']}→{dd_[0] if dd_ else '?'}({dd_[1] if dd_ else '?'}) ✓")
            elif p["out"] == "mis":
                mis.append((c["tag"], p["idx"], p["rx"], dd_[1] if dd_ else None)); att.append(f"{p['f']} {p['idx']}→{p['rx']}({dd_[1] if dd_ else '?'}) 불일치")
            elif p["out"] == "norar" and k_ == 0 and not dd_:
                n_first += 1; att.append(f"{p['f']} {p['idx']}→미검출")
            elif p["out"] in ("norar", None):
                n_other += p["out"] == "norar"; att.append(f"{p['f']} {p['idx']}→" + (f"{dd_[0]}({dd_[1]}) RAR 못 받음" if dd_ else "미검출"))
        if ux["prach"] and ux["prach"][0]["out"] == "norar" and not ux["prach"][0]["det"]: n_first_c += 1
        per.append([c["tag"], f"{ux['sib_f']}" if ux["sib_f"] is not None else "?", f"{ux['K']}" if ux["K"] is not None else "?",
                    f"{ux['ramp']}" if ux["ramp"] else "–", " · ".join(att) or "?", c["rar_window_fail"]])
    # 실행 전체: 첫 PRACH가 gNB에 검출되지 않은 회차
    allf = []
    for c in cyc:
        if not c.get("gnb"): continue
        ux = uetx(c["tag"], c["gnb"])
        if ux["prach"] and ux["sib_f"] is not None: allf.append((c["tag"], ux["prach"][0]["det"] is None))
    a_miss = sum(1 for _, x in allf if x); a_ok = [t for t, x in allf if not x]
    # 창 만료가 모두 gNB L2 밖의 원인으로 설명되면(첫 PRACH 미송신 = UE 결함, RAPID 불일치 = gNB L1 PRACH 검출) 이 TC(창 설정·RAR 시점)는 Pass.
    # 설명되지 않는 만료가 남으면 Partial
    expl = rarf > 0 and n_other == 0 and n_first + len(mis) >= rarf
    r23 = ("Pass" if rarf == 0 or expl else "Partial") if ok == N and inw else "Fail"
    VRA = dict(pr=pr.get("med"), rm=rm.get("med"), m3=m3.get("med"), k2=min(k2c) if k2c else "?", d=d_, koff=koff_sl, rw=rw or "?", crt=crt or "?")
    split = (f" = 첫 프리앰블 미검출 {n_first}건 ({n_first_c}/{N}회차)" if n_first else "") + (f" + RAPID 불일치 {len(mis)}건" if mis else "") + (f" + 기타 {n_other}건" if n_other else "")
    rows23 = [crow(mk(not rw or (pr and pr["max"] <= rw)), "RAR 수신 시점 (Msg1 → Msg2)",
                   f"PRACH→RAR {pr.get('min')}~{pr.get('max')} slot (중앙값 {pr.get('med')}, gNB 기준, {pr.get('n')}건)",
                   f"ra-ResponseWindow sl{rw or '?'}" + (" (v1700)" if cfg.get("ra_rw_v1700") else "") + "\n(RACH-ConfigCommon)",
                   "RAR이 확장 창 안에 수신. UE는 창을 'PRACH 끝 + UE-gNB RTT'부터 열므로 창은 gNB 처리 시간(PRACH→RAR)만 담으면 됨", ph="n2",
                   brief=f"PRACH→RAR 최대 {pr.get('max')} slot ≤ 창 sl{rw or '?'}"),
              crow(("✓" if inw else "✗") if rarf == 0 or expl else ("△" if inw else "✗"), "RAR 창 만료 (창이 짧아서 생긴 것)",
                   (f"창 밖에 온 RAR 0건 (검출된 프리앰블 {pr.get('n')}건 모두 창 안)" if inw else "창 밖에 온 RAR 있음")
                   + (f"\n창 만료 {rarf}건 (= 프리앰블 재전송)은 모두 아래 참고 두 줄의 원인" if expl else
                      f"\n창 만료 {rarf}건 (= 프리앰블 재전송){split}" + (f" — 원인 모를 만료 {n_other}건" if n_other else "") if rarf else ""), "–",
                   "정상 조건에서 창 때문에 생긴 만료 0건 (창이 gNB 처리 시간을 담음)"
                   + ("\n(NOTE) 창 만료가 있어도 원인이 UE 결함·gNB L1이면 이 TC(창 설정·RAR 시점)는 정상으로 봄" if expl else ""),
                   ph="n2", brief=("창 때문에 생긴 만료 0건" if rarf == 0 or expl else f"RAR 창 만료 {rarf}건 (원인 모를 만료 {n_other}건)"))]
    if n_first:   # 참고: UE 결함 (판정 밖)
        rows23.append(crow("◆", "참고: 첫 PRACH 미송신 → 창 만료 [UE 결함]",
                           f"{n_first}건 ({n_first_c}/{N}회차): 첫 PRACH가 gNB 검출 기록 없이 RAR 창 만료, 두 번째 이후 PRACH는 검출"
                           + (f"\n실행 전체 {a_miss}/{len(allf)}회차" if allf else ""), "–",
                           "SIB19 직후 송신 타임라인 전환(D 3 → 3 + Koffset 슬롯) 구간의 PRACH 기회를 고르지 않음 (UE 결함 ①, 아래 'UE 쪽 결함')", ph="n2",
                           brief=f"첫 PRACH 미송신 {n_first}건 (참고)"))
    if mis:       # 참고: gNB L1 PRACH 검출 (판정 밖, 구현 개선 후보)
        rows23.append(crow("–", "참고: RAPID 불일치 → 창 만료 [gNB 개선 (구현)]",
                           f"{len(mis)}건: gNB가 같은 루트의 옆 번호로 검출 ("
                           + ", ".join(f"{tg} 보냄 {s_} → 검출 {r_}" + (f" 지연 {dl}" if dl is not None else "") for tg, s_, r_, dl in mis) + ")", "–",
                           "조금 일찍 도착한 프리앰블도 제 번호로 검출 (PRACH 검출 구간에 조기 도착 여유, nr_prach.c). 규격 위반이 아닌 구현 품질", ph="n2",
                           brief=f"RAPID 불일치 {len(mis)}건 (L1·gNB 개선 후보, 참고)"))
    why23 = []
    if rarf:
        why23.append({"table": {"head": ["회차", "첫 SIB19 프레임", "Koffset", "TA 올리기 (무송신 슬롯)", "PRACH 시도 (프레임 보낸 번호→gNB 검출 번호(지연))", "UE 창 만료"],
                                "rows": per}})
    if n_first:
        why23 += [dict(nest=dict(t=f"첫 프리앰블 미검출 {n_first}건 ({n_first_c}/{N}회차): 첫 PRACH가 gNB 검출 기록 없이 RAR 창 만료 (두 번째 이후 PRACH는 검출)", c=[
                      "첫 PRACH는 SIB19를 받은 프레임의 기회를 골라 보냄. SIB19 반영 직후 UE의 송신 타임라인이 바뀌는 구간(D 3 → 3 + Koffset 슬롯, TA를 NTN 값으로 옮김)이라 송신되지 않음",
                      "UE 결함 ① (아래 'UE 쪽 결함'). gNB 결함 아님"]))]
    if mis:
        why23 += [dict(nest=dict(t=f"RAPID 불일치 {len(mis)}건: gNB가 같은 루트의 옆 번호로 검출 ("
                                   + ", ".join(f"{tg} 보냄 {s_} → 검출 {r_}" + (f" 지연 {dl}" if dl is not None else "") for tg, s_, r_, dl in mis) + ")", c=[
                      "프리앰블 v의 검출 구간은 −C_v(순환 이동만큼 음의 방향)부터 양의 지연 쪽만 봄 (nr_prach.c) → v가 경계보다 조금 일찍 오면 v+1 구간 끝, 곧 '옆 번호 + 지연 최대 근처'로 판정",
                      "성공 건의 gNB 지연은 0: UE 도착이 지연 0 경계에 붙어 있어, 조금 일찍 오면 옆 번호가 됨. UE 오차는 NTN 허용 오차(Te_NTN) 안",
                      "gNB 개선 후보: PRACH 검출 구간에 조기 도착 여유 (규격 위반이 아닌 구현 품질)"]))]
    if n_other:
        why23.append(f"기타 {n_other}건: 회차별 표의 'RAR 못 받음'·'미검출' 시도 확인")
    todo23 = "; ".join(x for x in (
        "UE: SIB19 직후 송신 타임라인 전환이 끝난 뒤의 PRACH 기회를 고르도록 수정 (UE 결함 ①, 판정 밖)" if n_first else "",
        "gNB L1: PRACH 검출 구간에 조기 도착 여유 추가 검토 (RAPID 불일치, 판정 밖 개선 후보)" if mis else "") if x)
    mk23 = {t["mark"] for t in rows23}
    r23 = "Fail" if "✗" in mk23 else ("Partial" if "△" in mk23 else "Pass")   # 참고 행(◆·–)은 판정 밖
    put(23, r23, "KEEP" if r23 == "Pass" else "MODIFY", rows23,
        f"{RUN}: obs/ra.csv, cycles.csv, ue_n2*.log (PRACH·RAR), gnb_n2*.log (Initiating RA: 검출 번호·지연)", todo23)
    V[23]["legend"] = acc_rule(23, VRA)
    if why23: V[23]["legend"].append(dict(title="RAR 창 만료의 원인 (회차별)", lines=why23))
    if n_first:   # UE 결함은 판정표가 아니라 아래 'UE 쪽 결함' 상자에 이번 실행 값과 함께
        ue_ = json.loads(json.dumps(UE_DEFECTS))
        ue_["lines"][0]["nest"]["c"].insert(0, f"이번 실행: 첫 PRACH 미송신 n2 {n_first_c}/{N}회차"
                                            + (f", 실행 전체 {a_miss}/{len(allf)}회차 (첫 PRACH가 gNB 검출 기록 없이 RAR 창 만료)" if allf else ""))
        V[23]["legend"].append(ue_)
    m4fail = any(d.get("cr_expired") or (d.get("msg4_nack") and not d.get("msg4_ack")) for d in RAG.values())
    r24 = "Pass" if crf == 0 and m3 and (not crt or m3["max"] < crt) else "Fail"
    if r24 == "Pass" and m4fail: r24 = "Partial"   # n2 밖(n7 등) 회차의 Msg4 단계 실패
    rows24 = [crow(mk(crf == 0), "경합 해소 실패", f"{crf}건 (RA {pr.get('n')}건 중)", "–", "정상 조건에서 contention resolution 실패 0건", ph="n2",
                   brief=f"경합 해소 실패 {crf}건"),
              crow(mk(not crt or (m3 and m3["max"] < crt)), "Msg3 → Msg4 시간",
                   f"Msg3→Msg4 ACK {m3.get('min')}~{m3.get('max')} slot (gNB 기준, Msg4 전달·ACK 회신 왕복 포함)",
                   f"ra-ContentionResolutionTimer {crt or '?'} slot (UE, 표준)"
                   + (f"\nRA 감시 시간 (gNB, OAI 구현) 64 + 2×(k2 + Koffset) = {crt + 2 * (min(cfg.get('k2_all') or [0]) + (koff_sl or 0))} slot" if crt else ""),
                   "타이머 안에 Msg4 수신. UE는 타이머를 'Msg3 끝 + UE-gNB RTT'부터 시작하므로 gNB 기준 측정값과의 비교는 보수적", ph="n2",
                   brief=f"Msg3→Msg4 ACK 최대 {m3.get('max')} < {crt or '?'} slot")]
    for s_ in rag_line():   # Msg4 단계 실패만 판정 표에 (n2 밖 회차 포함). 번호 오검출 RA는 그림 아래 참고로
        if s_.startswith("✗"):
            rows24.append(crow("✗", "Msg4 단계 실패", s_[2:], "–", "Msg4 HARQ-ACK NACK·gNB 감시 시간 만료 없이 경합 해소", ph="n2", brief=s_[2:60]))
    put(24, r24, "KEEP" if r24 == "Pass" else "MODIFY", rows24, f"{RUN}: obs/ra.csv, obs/ra_ghost.json")
    V[24]["legend"] = acc_rule(24, VRA)
    gh24 = [t_ for t_, d_g in RAG.items() if d_g.get("ghost")]
    # UE 쪽 RAPID 불일치(UE 로그)와 대조: 같은 사건을 양쪽에서 본 것
    uemis = {}
    for c in cyc:
        if c.get("gnb"):
            k_ = sum(1 for p in uetx(c["tag"], c["gnb"])["prach"] if p["out"] == "mis")
            if k_: uemis[c["tag"]] = k_
    nfa = rasum.get("false_alarm") or 0
    if gh24 or uemis or nfa:
        gpd = "; ".join(f"{t_} " + ", ".join(f"번호 {x[0]} 지연 {x[1]}" for x in (RAG[t_].get("ghost_pd") or []) if x) for t_ in gh24 if RAG[t_].get("ghost_pd"))
        same_ = sorted(set(gh24) & set(uemis)); only_g = sorted(set(gh24) - set(uemis)); only_u = sorted(set(uemis) - set(gh24))
        V[24]["legend"][-1]["lines"] += [dict(sub="참고: 번호를 잘못 검출한 RA")]
        if gh24 or uemis:
            V[24]["legend"][-1]["lines"] += [
                f"gNB 기준 {len(gh24)}/{len(RAG)}회차 ({', '.join(gh24) or '없음'}): 30 dB 이상으로 검출해 RAR을 보내고 Msg3 자리를 예약했으나 Msg3가 오지 않아 실패 처리 (RA failed at state WAIT_Msg3)"
                + (f". 검출 번호·지연: {gpd}" if gpd else ""),
                "UE가 보낸 프리앰블을 gNB가 같은 루트의 옆 번호로 검출한 것 (조기 도착, NT-23 RAPID 불일치). UE는 RAR의 번호가 달라 무시하고 Msg3를 보내지 않음 → UE가 보내지 않은 프리앰블이 아님",
                (f"UE 로그의 RAPID 불일치와 회차 일치 ({', '.join(same_)})" if same_ and not only_g and not only_u else
                 "UE 로그의 RAPID 불일치와 대조: " + "; ".join(x for x in (
                     f"양쪽 모두 {', '.join(same_)}" if same_ else "",
                     f"gNB에만 {', '.join(only_g)} (UE 로그 확인 필요)" if only_g else "",
                     f"UE에만 {', '.join(only_u)} (gNB 집계 확인 필요)" if only_u else "") if x)),
                "경합 해소 판정과는 무관. 그 RA의 Msg3 자리 예약·재전송이 UL 자원을 잠시 차지함 (obs/ra_ghost.json)"]
        if nfa:
            V[24]["legend"][-1]["lines"] += [
                f"별개로, 에너지 30 dB 미만의 잡음 검출(오검출) {nfa}건: UE 없이 gNB 검출 문턱값(로그 'thres 120')을 넘은 것으로, 이것도 RAR을 보내고 Msg3 자리를 예약했다가 실패함 (obs/ra.csv의 false_alarm)"]
    fo_, fi_, fu_, ek_ = fail_class([c["tag"] for c in n2 if c["attach_ok"] != "1"], koff_sl)
    els = [x for x in (num(AG[c["tag"]].get("elev_attach")) if num(AG[c["tag"]].get("elev_attach")) is not None else num(AG[c["tag"]].get("elev_first")) for c in n2 if c["tag"] in AG) if x is not None]
    geo_line = (f"– 접속 시점 앙각 {min(els):.0f}~{max(els):.0f}° (RA 완료 시점의 gNB 궤도 로그), 실패 분류: 수용 범위 밖(앙각 < {ek_:.1f}°) {fo_ or '없음'}, 범위 안 {fi_ or '없음'}, 앙각 모름 {fu_ or '없음'}"
                if els or fo_ or fi_ else "– 접속 시점 앙각: UE MAC pcap SIB19 없음")
    reg_ = [num(r["reg_ms"]) for r in ngap if r["tag"].startswith("n2")]; pdu_ = [num(r["pdu_ms"]) for r in ngap if r["tag"].startswith("n2")]
    med_ = lambda xs: st.median([x for x in xs if x] or [0])
    ngs_ = [num(r.get("ngsetup_ms")) for r in rows("obs/ngsetup.csv")]
    VAT = dict(t300=cfg.get("t300", "?"), reg=f"중앙값 {med_(reg_):.0f} ms", pdu=f"중앙값 {med_(pdu_):.0f} ms",
               ngs=(f"응답 {med_(ngs_):.1f} ms" if [x for x in ngs_ if x is not None] else "?"))
    rows26 = [crow(mk(ok == N), "RRC Setup·접속 성공률",
                   f"{ok}/{N} 성공" + (f"\n→ 이 횟수로 말할 수 있는 것: 실패율 {up:.1f}% 미만 (한쪽 95% 신뢰 상한, 이항분포)" if up is not None else ""),
                   f"반복 접속 n2 (N2_CYCLES {N})",
                   "성공률 목표치 이상. TC에 목표 수치가 없음 → 목표가 정해지면 시도 횟수를 그에 맞게 늘림 (예: 99%면 약 300번)", ph="n2",
                   brief=f"RRC Setup·접속 {ok}/{N}"),
              crow(mk(t300 == 0), "절차 중 타이머 만료", f"T300 만료 {t300}건", f"T300 {cfg.get('t300', '?')} ms", "절차 중 타이머 만료 0건", ph="n2",
                   brief=f"T300 만료 {t300}건"),
              crow("–", "단계별 지연",
                   f"RA: PRACH→RAR {pr.get('med')} · RAR→Msg3 {rm.get('med')} · Msg3→Msg4 ACK {m3.get('med')} slot (RA 전체 중앙값 {(rasum.get('total') or {}).get('med')} slot)"
                   f"\n등록 {med_(reg_):.0f} ms · PDU 세션 {med_(pdu_):.0f} ms (NGAP 중앙값), UE 기동 → IP 할당 {med_([num(c['attach_s']) for c in n2]):.1f} s (wall)",
                   "–", "각 단계의 지연을 측정해 기록", ph="n2", brief="단계별 지연 (참고)"),
              crow("–", "접속 시점 앙각·실패 분류", geo_line[2:], "–", "운용 최소 앙각(EN-03) 밖의 실패는 결함으로 보지 않음", ph="n2", brief="접속 시점 앙각 (참고)")]
    put(26, "Pass" if ok == N and t300 == 0 else ("Partial" if not fi_ and not fu_ and t300 == 0 else "Fail"), "KEEP" if ok == N or (not fi_ and not fu_) else "MODIFY",
        rows26, f"{RUN}: cycles.csv, obs/ra.csv, obs/ngap.csv, obs/attach_geo.csv",
        "수용 범위 밖 실패만 있으면 결함 아님 (rfsim 패스가 앙각 0°부터 시작, EN-03 운용 최소 앙각 10°)" if fo_ and not fi_ else "")
    V[26]["legend"] = acc_rule(26, VAT)
    rar_t = 0 if (bool(pr) and (not rw or pr["max"] <= rw)) else rarf   # 타이머 부족으로 볼 RAR 창 만료
    exp = rar_t + crf + t300
    rtt_ref = 2 * 2830.0 / 299.792458   # 지평선 거리 약 2,830 km (원 궤도 600 km) 왕복 ≈ 19 ms
    rows27 = [crow(mk(exp == 0), "타이머 부족에 의한 만료", f"RAR 창 {rar_t} · 경합 해소 {crf} · T300 {t300}", "–",
                   "권장값(여기서는 기본값) 적용 시 정상 조건에서 RRC 타이머 만료 0건", ph="n2", brief=f"타이머 부족 만료 {exp}건")]
    if rarf and not rar_t:
        rows27.append(crow("–", "RAR 창 만료 (참고)", f"{rarf}건: 검출된 프리앰블의 RAR이 모두 창 안이므로 타이머 부족이 아님 (첫 프리앰블 미검출 등, NT-23)", "–",
                           "타이머 부족 만료에서 제외", ph="n2", brief="RAR 창 만료는 타이머 부족 아님"))
    rows27 += [crow(mk(t300 == 0), "T300 (RRCSetupRequest 응답 대기)", f"만료 {t300}건 / {N}회", f"T300 {cfg.get('t300', '?')} ms",
                    f"RTT(최대 약 {rtt_ref:.0f} ms) + gNB 처리보다 충분히 김", ph="n2", brief=f"T300 {cfg.get('t300', '?')} ms: 만료 {t300}건"),
               crow("–", "T301·T319 (재수립·재개 응답 대기)", "절차가 일어나지 않아 관찰 없음", f"T301 {cfg.get('t301', '?')} ms\nT319 {cfg.get('t319', '?')} ms",
                    f"T300과 같은 기준: RTT(최대 약 {rtt_ref:.0f} ms) + gNB 처리보다 김", ph="n2", brief="T301·T319 관찰 없음 (참고)"),
               crow("–", "T310·T311 (RLF 판정·셀 선택)", "동기 손실 유도가 필요해 만료 관찰 불가", f"T310 {cfg.get('t310', '?')} ms\nT311 {cfg.get('t311', '?')} ms",
                    "RTT보다 링크 단절·위성 가시 시간과 관계", ph="n2", brief="T310·T311 관찰 불가 (참고)"),
               crow("–", "T304 (핸드오버)", "해당 없음", "–", "핸드오버를 두지 않음 (DC-16)", ph="n2", brief="T304 해당 없음"),
               crow("–", "권장값 도출·재시험", "미시행: 기본값에서 만료 0이라 조정할 근거가 없음", "–",
                    "만료가 생기면 그 지점에서 권장값을 도출해 재시험", ph="n2", brief="권장값 재시험 미시행 (참고)")]
    put(27, "Pass" if exp == 0 else "Fail", "KEEP" if exp == 0 else "CONFIG", rows27, f"{RUN}: cycles.csv, obs/rrc_cfg.json", "권장값 문서화는 n4·n5 결과와 함께")
    V[27]["legend"] = acc_rule(27, VAT)
    n2g = [g for g in gruns if g["gnb"].startswith("gnb_n2")]
    ngok = all(g["ngsetup_ok"] == "1" for g in n2g)
    reg = [num(r["reg_ms"]) for r in ngap if r["tag"].startswith("n2")]; pdu = [num(r["pdu_ms"]) for r in ngap if r["tag"].startswith("n2")]
    regok = len([x for x in reg if x is not None]) >= ok
    rows28 = [crow(mk(ngok), "NG Setup", f"{sum(g['ngsetup_ok'] == '1' for g in n2g)}/{len(n2g)} (gNB 기동마다), {VAT['ngs']}", "–",
                   "NG Setup 성공", ph="n2", brief=f"NG Setup {sum(g['ngsetup_ok'] == '1' for g in n2g)}/{len(n2g)}"),
              crow(mk(regok), "Registration 완결", f"{len([x for x in reg if x])}건 / 접속 {ok}, 중앙값 {st.median([x for x in reg if x] or [0]):.0f} ms (InitialUEMessage → InitialContextSetup)",
                   "–", "Registration 절차 완결", ph="n2", brief=f"등록 완결 {len([x for x in reg if x])}/{ok}"),
              crow("✓" if ok == N else "△", "절차 중 타임아웃", "0 (재시도 없음)" if ok == N else "일부 회차 접속 실패", "–", "절차 중 타임아웃 0건", ph="n2",
                   brief="타임아웃 0" if ok == N else "일부 접속 실패")]
    put(28, "Pass" if ngok and regok else ("Partial" if ngok else "Fail"), "KEEP" if ngok and regok else "MODIFY", rows28,
        f"{RUN}: obs/ngap.csv, obs/ngsetup.csv, gnb_runs.csv")
    V[28]["legend"] = acc_rule(28, VAT)
    pl = [num(re.search(r"([\d.]+)% packet loss", rd(f"data_{c['tag']}_ping.txt") or "").group(1)) if re.search(r"([\d.]+)% packet loss", rd(f"data_{c['tag']}_ping.txt") or "") else None for c in n2 if c["attach_ok"] == "1"]
    pl0 = [x for x in pl if x is not None]
    N3I = js("obs/n3_icmp.json", {}) or {}
    # ping 손실·정지가 모두 코어 쪽(N3에서도 응답이 1 s 넘게 늦음)이면 무선 구간 문제가 아님 → 시험 환경 요인
    lossy = [c["tag"] for c in n2 for m in [re.search(r"([\d.]+)% packet loss", rd(f"data_{c['tag']}_ping.txt") or "")] if m and float(m.group(1)) > 0]
    core_ok = bool(lossy) and all((N3I.get(t) or {}).get("over1s") for t in lossy)
    ok29a = len([x for x in pdu if x]) >= ok; ok29b = bool(pl0) and (max(pl0) == 0 or core_ok)
    n3r = {k: v_ for k, v_ in N3I.items() if k.startswith("n2")}
    rows29 = [crow(mk(ok29a), "PDU Session 수립", f"{len([x for x in pdu if x])}건 / 접속 {ok}, 중앙값 {st.median([x for x in pdu if x] or [0]):.0f} ms", "–",
                   "PDU Session 수립 성공", ph="n2", brief=f"PDU 세션 {len([x for x in pdu if x])}건"),
              crow(mk(ok29b), "end-to-end 데이터 전달", f"ping 손실 {sorted(set(pl0)) or '측정 없음'}% ({len(pl0)}회차, UE ↔ DN)"
                   + (f"\n손실 회차 {', '.join(lossy)}는 N3에서도 응답이 1 s 넘게 늦음: 코어(UPF·DN) 쪽 지연, 무선 구간 정상" if core_ok else ""), "–",
                   "end-to-end 데이터 전달 성공", ph="n2", brief=f"ping 손실 {max(pl0) if pl0 else '?'}%")]
    if n3r:
        noans = sum(int(x.get("no_reply") or 0) for x in n3r.values()); nreq = sum(int(x.get("n_rep") or 0) for x in n3r.values())
        rows29.append(crow(mk(noans == 0), "N3 터널 상태 (GTP-U)",
                           f"ICMP 요청 {nreq}개가 N3를 지나 응답이 모두 돌아옴 (응답 없음 {noans}), N3 기준 왕복 최대 {max(float(x.get('max_ms') or 0) for x in n3r.values()):.1f} ms ({len(n3r)}회차)",
                           "–", "터널이 양방향 사용자 트래픽을 나름 (터널 상태 확인)", ph="n2", brief=f"N3 응답 없음 {noans}/{nreq}"))
    stalls = [(c["tag"], float(m.group(1))) for c in n2 for m in [re.search(r"rtt min/avg/max/mdev = [\d.]+/[\d.]+/([\d.]+)", rd(f"data_{c['tag']}_ping.txt") or "")] if m and float(m.group(1)) > 1000]
    if stalls:
        rows29.append(crow("△", "데이터 경로 일시 정지", "ping 최대 RTT > 1 s: " + ", ".join(f"{t} {m:.0f} ms" + (f" (N3 왕복 최대 {N3I[t]['max_ms']:.0f} ms → 코어 쪽)" if (N3I.get(t) or {}).get("max_ms") and N3I[t]["max_ms"] > 1000 else "") for t, m in stalls),
                           "–", "정지가 끝나면 쌓인 ping이 한꺼번에 돌아옴(RTT가 0.2 s씩 줄어듦). 정지가 측정 끝까지 이어지면 손실로 보임", ph="n2", brief="데이터 경로 일시 정지"))
    put(29, "Pass" if ok29a and ok29b else "Partial", "KEEP" if ok29b else "", rows29,
        f"{RUN}: obs/ngap.csv, data_n2c*_ping.txt, obs/n3_icmp.json", "손실·정지 원인 확인 전까지 액션 보류" if pl0 and max(pl0) > 0 and not core_ok else "")
    V[29]["legend"] = acc_rule(29, VAT)
else:
    for n in (13, 23, 24, 26, 27, 28, 29): notrun(n, "n2 미시행")
    if any(c["phase"] == "n4" for c in cyc):   # NT-10의 본 시험(패스 중 폐루프 추종)은 n4/n4e → n2 없이도 판정
        tav_, tasch_, srcs_ = ta_residual()
        ROWS10 = nt10_rows(tav_, tasch_, srcs_, sum(x["hits"] for x in scan.get("NT-10", []) if "분기" in x["item"]))
        if not tav_:   # 접속 직후 잔차(n2 앞 회차·n7 MAC debug)는 이번 실행에 없음 → 참고 표시만, 판정은 n4·n4e로
            ROWS10[0] = crow("–", "TA 잔차 (접속 직후, MAC debug)", "이번 실행에 없음 (n2·n7 미시행)", "–",
                             "UE 사전 보정이 지연을 담아, gNB가 잰 오차는 31(조정 없음) ±2 안에 99% 이상"
                             "\n(NOTE) 접속 직후 잔차는 n4e 추종 행의 첫 구간(앙각 0~10°)에도 포함됨", ph="n2, n7", brief="접속 직후 잔차 (이번 실행 없음)")
        put10(ROWS10)
    else:
        notrun(10, "n2·n4 미시행")

# ---------- n3: HARQ·L2 ----------
def pids(g, d):
    p = sorted({int(h["pid"]) for h in harq if h["gnb"] == g and h["dir"] == d}); return p
n3g = next((x for x in ("gnb_n3a", "gnb_n3") if any(g["gnb"] == x for g in gruns)), None)   # gnb_n3: 이전 이름
n3b = "gnb_n3b" if any(g["gnb"] == "gnb_n3b" for g in gruns) else None
skip = env.get("n3b_skip", "")
def thr(tag, k):
    t = rd(f"data_{tag}_{k}.json")
    try:
        e = json.loads(t)["end"]
        return (e["sum"]["bits_per_second"] / 1e6, e["sum"]["lost_percent"]) if k.startswith("udp") else (e["sum_received"]["bits_per_second"] / 1e6, e["sum_sent"].get("retransmits"))
    except Exception: return None
sp = {r["gnb"]: num(r["speed_x"]) for r in spd}
if n3g:
    for n, d in ((15, "DL"), (16, "UL")):
        a = pids(n3g, d); b = pids(n3b, d) if n3b else []
        hv = cfg.get("n3b_harq_dl" if d == "DL" else "n3b_harq_ul")
        rows_, res_, act_ = nt1516_rows(d, a, b, hv, skip)
        put(n, res_, act_, rows_, f"{RUN}: obs/harq.csv ({n3b or n3g}), data_n3a·n3b_*.json")
        V[n]["legend"] = harq_rule(d)
    wraps = sum(int(r["sfn_wraps"] or 0) for r in spd if re.match(r"gnb_n[234]", r["gnb"]))
    UEH = json.loads(rd("obs/ue_health.json") or "{}")
    def ue_bad(c):
        u_ = UESI.get(c["tag"]) or {}
        return ((c.get("ue_exit") or "-") not in ("", "-") or (UEH.get(c["tag"]) or {}).get("ul_failure", 0) > 0
                or u_.get("t430_expired", 0) or u_.get("ul_tbs_mismatch", 0))
    ecyc = [(c, sum(int(c[k]) for k in ("dl_errors", "ul_errors") if c[k].isdigit())) for c in cyc if c["phase"] in ("n2", "n3", "n3a", "n3b", "n4")]
    # HARQ 오류가 SFN 롤오버 구간에서 났는지: gNB 로그에서 오류 수가 늘어난 통계 줄과 그 직전 통계 줄 사이에
    # "Frame.Slot 0.0"(프레임 1023→0)이 있었는지 본다. 롤오버와 무관한 오류는 NT-14 판정에서 빼고 따로 적는다.
    def err_events(c):
        g = c.get("gnb") or ""; txt_ = rd(f"{g}.log") or rd(f"{g}.log.gz", True) or ""
        L = txt_.splitlines()
        try: a, b = int(c.get("log_line0") or 0), int(c.get("log_line1") or len(L))
        except ValueError: a, b = 0, len(L)
        if c.get("phase") == "n4":   # 패스 반복(궤도 시각이 패스 처음으로 돌아감) 뒤는 위성 순간 이동 구간이라 빼고 그 앞까지만 (NT-11과 같은 기준)
            lo_ = None
            for i_ in range(a, min(b, len(L))):
                m_ = re.search(r"Satellite orbits?: time (-?[\d.]+) s", L[i_])
                if not m_: continue
                v_ = float(m_.group(1))
                if lo_ is not None and v_ < lo_ - 30: b = i_; break
                lo_ = v_
        rn = c.get("rnti") or ""; last = {"dlsch": None, "ulsch": None}; wrap = {"dlsch": False, "ulsch": False}
        fr = {"dlsch": None, "ulsch": None}; cur_f = None; ev = []
        for l in L[a:b]:
            m = re.search(r"Frame\.Slot (\d+)\.", l)
            if m:
                cur_f = int(m.group(1))
                if cur_f == 0: wrap = {k: True for k in wrap}
                continue
            m = re.search(r"UE ([0-9a-f]+): (dlsch|ulsch)_rounds [\d/]+, (?:dlsch|ulsch)_errors (\d+).*?MCS \(\d\) (\d+)", l)
            if not m or (rn and m.group(1) != rn): continue
            k, n, mcs = m.group(2), int(m.group(3)), m.group(4)
            if last[k] is not None and n > last[k]:
                ev.append(dict(kind=k[:2].upper(), n=n - last[k], wrap=wrap[k], frames=f"{fr[k]}~{cur_f}", mcs=mcs))
            last[k], wrap[k], fr[k] = n, False, cur_f
        return ev
    EV = {c["tag"]: err_events(c) for c, e in ecyc if e and not ue_bad(c)}
    errs = sum(x["n"] for v in EV.values() for x in v if x["wrap"])
    errs_other = [(t, x) for t, v in EV.items() for x in v if not x["wrap"]]
    def why_ue(c):
        u_ = UESI.get(c["tag"]) or {}; w = []
        if (c.get("ue_exit") or "-") != "-": w.append(c["ue_exit"])
        if (UEH.get(c["tag"]) or {}).get("ul_failure"): w.append(f"gNB UL Failure {UEH[c['tag']]['ul_failure']}회")
        if u_.get("ul_tbs_mismatch"): w.append(f"UE DL 재전송 TBS 불일치 {u_['ul_tbs_mismatch']}회 (DCI 누락 의심)")
        if u_.get("t430_expired"): w.append(f"UE T430 만료 {u_['t430_expired']}회")
        return ", ".join(w)
    errs_ue = [(c["tag"], e, why_ue(c)) for c, e in ecyc if e and ue_bad(c)]
    rows14 = nt14_rows(spd, EV, errs_other, errs_ue)
    mk14 = {t["mark"] for t in rows14}
    put(14, "미시험" if not wraps else ("Fail" if "✗" in mk14 else ("Partial" if "△" in mk14 else "Pass")),
        "MODIFY" if "✗" in mk14 else "KEEP", rows14,
        f"{RUN}: obs/speed.csv, cycles.csv, obs/koffset.json, obs/ue_health.json")
    tag = "n3a" if any(c["tag"] == "n3a" for c in cyc) else "n3c01"; u_dl = thr(tag, "udp_dl"); t_dl = thr(tag, "tcp_dl"); sx = sp.get(n3g)
    rtts = [num(p["rtt_ms"]) for p in pas if num(p["rtt_ms"])]
    rtt_max = max(rtts) if rtts else 2 * 2830.0 / 299.792458   # 지평선 거리 약 2,830 km (원 궤도 600 km) 왕복
    air = (u_dl[0] / sx) if u_dl and sx else None
    snb = max(cfg.get("rlc_sn_all") or [18]); win = 2 ** (snb - 1)   # DRB AM SN (SRB1은 12비트)
    tsp = int(cfg.get("t_status") or 0)                       # t-StatusProhibit만큼 상태 보고가 늦어질 수 있음
    try: blk = int(json.loads(rd(f"data_{tag}_udp_dl.json") or "{}")["start"]["test_start"]["blksize"])   # iperf3 UDP 데이터그램 크기
    except Exception: blk = None
    pdu_b = blk + 28 if blk else 1500   # RLC SDU ≈ IP 패킷 (데이터그램 + IP 20 B + UDP 8 B), 모르면 이더넷 MTU 1,500 B
    occ = (air * 1e6 / 8 / pdu_b * (rtt_max + tsp) / 1000 / win) if air else None   # 미확인 PDU 수 / 윈도우
    # ---- NT-19~22: 설정값 적합성을 규칙으로 판정 (기준을 근거에 함께 적음) ----
    slot_ms = 1.0 / (1 << MU)
    dmax = max(map(int, kchk.get("dl_delta", {}) or {0: 0}))      # PDSCH→HARQ-ACK 최대 슬롯 차 (k1 + Koffset, MAC debug 실측)
    dsrc = "MAC debug 실측 최대"
    if not dmax:   # MAC debug 회차(n2·n7)가 없으면 RRC 구성의 최소 K1 + Koffset (재전송 간격의 하한)
        k1m = min(cfg.get("k1_set") or [0]) or None
        kof_ = num((re.search(r"cellSpecificKoffset[\w-]*\s*=\s*(\d+)", rd("gnb_ntn.conf") or "") or [None, None])[1])
        if k1m and kof_: dmax = int(k1m + kof_ * (1 << MU)); dsrc = f"RRC 최소 k1 {k1m} + Koffset {kof_:g} (하한)"
    R_ = 4                                                          # OAI gNB DL HARQ 최대 전송 횟수 (통계 dlsch_rounds 4칸)
    t_harq = (R_ - 1) * dmax * slot_ms if dmax else None            # 재전송을 모두 마치는 데 걸리는 최소 시간 (재전송 간격 ≥ PDSCH→ACK)
    tp, tr, ts = (num(cfg.get(k)) for k in ("t_poll", "t_reasm", "t_status"))
    tro = num(cfg.get("t_reord")); dis = cfg.get("discard")
    # NT-19 RLC AM 윈도우: 미확인 PDU가 윈도우의 절반을 넘지 않으면 정지 없음
    if u_dl and occ is not None:
        ok19 = occ < 0.5
        npdu = occ * win; occ100 = air * 1e6 / 8 / pdu_b * 0.1 / win   # ACK 대기 시간을 넉넉히 100 ms로 잡았을 때
        rows19 = [crow(mk(ok19), "윈도우 점유율", f"윈도우 점유율 {occ * 100:.3f}% {'<' if ok19 else '≥'} 50% (판정 기준)",
                       f"RLC AM SN {snb}비트\nt-StatusProhibit {tsp} ms", "윈도우 점유율 < 50% (송신 정지 없음)", ph="n3",
                       brief=(f"윈도우 점유율 {occ * 100:.3f}% < 50%" if ok19 else f"윈도우 점유율 {occ * 100:.1f}% ≥ 50%")),
                  crow("–", "참고: TCP DL", f"{t_dl[0]:.1f} Mbps (wall), TCP 재전송 {t_dl[1]}회" if t_dl else "TCP 데이터 없음", "TCP 제한 없음 20 s", "–", ph="n3",
                       brief="TCP DL (참고)")]
        put(19, "Pass" if ok19 else "Fail", "KEEP" if ok19 else "CONFIG", rows19,
            f"{RUN}: data_{tag}_*.json, obs/rrc_cfg.json, obs/pass.csv", "실제 서비스 처리율이 정해지면 다시 계산")
        win12 = 2 ** 11
        pdu_src = (f"iperf3 UDP 데이터그램 {blk:,} B + IP·UDP 머리 28 B (RLC PDU 하나에 IP 패킷 하나가 실린다고 봄)" if blk
                   else "iperf3 결과에 데이터그램 크기가 없어 이더넷 MTU 1,500 B로 가정 (RLC PDU 하나에 IP 패킷 하나가 실린다고 봄)")
        n_rtt = (f"최대 RTT = {rtt_max:.1f} ms (앙각 0° 부근, n4 패스 기록 obs/pass.csv에서)" if rtts
                 else f"최대 RTT = {rtt_max:.1f} ms (패스 기록이 없어 지평선 거리로 계산)")
        n_tsp = (f"t-StatusProhibit = {tsp} ms (받는 쪽이 STATUS를 보낸 뒤 다음 STATUS를 보내지 않는 시간: "
                 + ("0이면 바로 다시 보낼 수 있어 ACK이 늦어지지 않음)" if tsp == 0 else "그만큼 다음 ACK이 늦어질 수 있음)"))
        n_wait = dict(nest=dict(t=f"ACK 기다리는 시간 = 최대 RTT + t-StatusProhibit = {rtt_max:.1f} ms + {tsp} ms", c=[n_rtt, n_tsp]))
        n_speed = (f"무선 속도 = n3 UDP DL {u_dl[0]:.1f} Mbps(wall) ÷ rfsim 배속 {sx} = {air:.1f} Mbps "
                   "(rfsim이 실제보다 빨리 돌아, 무선 시간 1초에 실린 데이터는 wall 기준보다 적음)")
        n_pdu = f"PDU 크기 = {pdu_b:,} B ({pdu_src})"
        n_cnt = dict(nest=dict(t=f"ACK 대기 PDU 개수 = 무선 속도 × ACK 기다리는 시간 ÷ PDU 크기 = {air:.1f} Mbps × ({rtt_max:.1f} ms + {tsp} ms) ÷ ({pdu_b:,} B × 8) ≈ {npdu:,.0f}개",
                               c=[n_speed, n_wait, n_pdu], fold=True))   # 하위 계산은 펼쳐야 보임
        n_win = dict(nest=dict(t=f"RLC 윈도우 크기 = 2^({snb}−1) = {win:,} PDU", fold=True, c=[   # SN 길이별 계산은 펼쳐야 보임
            f"SN 18비트일 때 = 2^(18−1) = 131,072 PDU" + (" ← 이번 구성" if snb == 18 else ""),
            f"SN 12비트일 때 = 2^(12−1) = 2,048 PDU" + (" ← 이번 구성" if snb == 12 else ""),
            "근거: 38.322 7.2 AM_Window_Size (윈도우 = SN이 나타낼 수 있는 번호 수의 절반)"]))
        n_top = dict(nest=dict(t=f"윈도우 점유율 = ACK 대기 PDU 개수 ÷ RLC 윈도우 크기 = {npdu:,.0f} ÷ {win:,} = {occ * 100:.3f}%", c=[n_cnt, n_win]))
        V[19]["legend"] = NT19_RULE + [dict(title="실측 계산", lines=[
            n_top,
            dict(sub="계산의 한계"),
            "ACK 대기 시간을 RTT(+ t-StatusProhibit)로만 잡음: 실제 STATUS는 poll을 받거나 t-Reassembly가 끝날 때 나오므로 더 길어질 수 있음 "
            f"(넉넉히 100 ms로 잡아도 {occ100 * 100:.2f}%)",
            "PDU 크기를 IP 패킷 하나로 봄: 전송 블록이 작아 SDU가 여러 조각(segment)으로 나뉘면 PDU 수가 늘어 점유율이 커짐",
            dict(sub="앞으로 달라지는 것"),
            "실제 서비스 처리율이 정해지면 그 값으로 다시 계산: 점유율은 무선 속도에 비례",
            f"SN이 12비트이면 윈도우가 {win12:,}로 줄어 점유율이 {win // win12}배 ({occ * win / win12 * 100:.2f}%)" if snb == 18 else
            "SN이 18비트이면 윈도우가 131,072로 늘어 점유율이 64분의 1"])]
    else:
        put(19, "확인 필요", "", ["– 처리율 또는 배속 데이터 없음 → 윈도우 점유 계산 불가"], f"{RUN}: obs/rrc_cfg.json")
    # NT-20 RLC 타이머: t-Reassembly ≥ HARQ 재전송 완료 시간, t-PollRetransmit ≥ 2×RTT 최대
    if tr is not None and t_harq:
        ok_r = tr >= t_harq; ok_p = tp is not None and tp >= 2 * rtt_max
        fg = lambda v: "?" if v is None else f"{v:g}"
        rows20 = [
            crow(mk(ok_r), "t-Reassembly", f"{tr:g} ms {'≥' if ok_r else '<'} HARQ 재전송 완료 {t_harq:.0f} ms", f"t-Reassembly {tr:g} ms",
                 "≥ HARQ 재전송 완료 시간 (HARQ가 아직 살리는 중인 PDU를 RLC가 먼저 NACK하지 않음)"
                 "\n(NOTE) HARQ 피드백을 끈 구성(NT-17)에서는 HARQ 재전송이 없어 해당 없음", ph="n2, n7",
                 brief=f"t-Reassembly {tr:g} ms {'≥' if ok_r else '<'} HARQ 재전송 완료 {t_harq:.0f} ms"),
            crow(mk(ok_p), "t-PollRetransmit", f"{fg(tp)} ms {'≥' if ok_p else '<'} 2 × 최대 RTT {2 * rtt_max:.0f} ms",
                 f"t-PollRetransmit {fg(tp)} ms", "≥ 2 × 최대 RTT (STATUS가 돌아오기 전에 poll을 또 보내지 않음)", ph="n4",
                 brief=f"t-PollRetransmit {fg(tp)} ms {'≥' if ok_p else '<'} 2 × 최대 RTT {2 * rtt_max:.0f} ms"),
            crow("–", "참고: t-StatusProhibit", f"{fg(ts)} ms", f"t-StatusProhibit {fg(ts)} ms",
                 "(NOTE) 0이면 STATUS를 연달아 보낼 수 있어 ACK이 늦어지지 않음", ph="n2", brief=f"t-StatusProhibit {fg(ts)} ms (참고)")]
        put(20, "Pass" if ok_r and ok_p else "Fail", "KEEP" if ok_r and ok_p else "CONFIG", rows20,
            f"{RUN}: obs/rrc_cfg.json, obs/koffset.json, obs/pass.csv",
            "" if ok_r else f"권장: t-Reassembly ≥ {t_harq:.0f} ms (38.331 선택값 중 ms{next((v for v in (40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 110, 120, 130, 140, 150, 160, 170, 180, 190, 200) if v >= t_harq), 200)} 이상)")
        sdelay = rtt_max + t_harq     # HARQ 재정렬 뒤로 STATUS가 미뤄질 때 돌아오는 시간
        n_rounds = dict(nest=dict(t=f"HARQ 재전송 완료 시간 = (최대 전송 {R_} − 1) × PDSCH→HARQ-ACK {dmax} slot × {slot_ms:g} ms = {t_harq:.0f} ms", fold=True, c=[
            f"최대 전송 = {R_}번 (첫 전송 + 재전송 {R_ - 1}번, OAI gNB DL HARQ 통계 dlsch_rounds 4칸)",
            f"PDSCH→HARQ-ACK = {dmax} slot ({dsrc}, = k1 + Koffset)",
            f"slot = {slot_ms:g} ms (부반송파 간격 {15 * (1 << MU)} kHz)"]))
        n_rtt = dict(nest=dict(t=f"2 × 최대 RTT = 2 × {rtt_max:.1f} ms = {2 * rtt_max:.0f} ms", fold=True, c=[
            (f"최대 RTT = {rtt_max:.1f} ms (앙각 0° 부근, n4 패스 기록 obs/pass.csv에서)" if rtts else f"최대 RTT = {rtt_max:.1f} ms (패스 기록이 없어 지평선 거리로 계산)"),
            "2배: poll이 가고 STATUS가 오는 한 번의 왕복에 여유를 더한 기준"]))
        V[20]["legend"] = [
            dict(title="이 TC가 보는 것", lines=[
                "RLC AM 타이머가 NTN의 긴 왕복 시간과 HARQ 재전송 시간을 담을 만큼 긴가: 짧으면 아직 오는 중인 PDU를 사라졌다고 보고 쓸데없이 재전송",
                "판정: t-Reassembly ≥ HARQ 재전송 완료 시간, t-PollRetransmit ≥ 2 × 최대 RTT (설정값을 계산값과 비교)"]),
            dict(title="타이머 정의 (38.322 7.3)", lines=[
                dict(table=dict(head=["타이머", "쓰는 쪽", "정의", "목적"], rows=[
                    ["t-Reassembly", "받는 쪽", "빈 번호(누락 의심)가 생기면 시작하여, 그 PDU가 오면 멈추고 끝까지 안 오면 만료되는 타이머",
                     "하위 계층에서 PDU가 정말 사라졌는지 판단: 늦게 오는 PDU를 기다려 준 뒤에야 누락으로 확정해 STATUS로 NACK"],
                    ["t-PollRetransmit", "보내는 쪽", "poll을 보내면 시작하여, 그 poll에 대한 STATUS가 오면 멈추고 안 오면 만료되는 타이머",
                     "poll이나 STATUS가 사라져도 재전송 절차가 멈추지 않게: 만료되면 poll을 다시 실어 보내 STATUS를 받아 냄"],
                    ["t-StatusProhibit", "받는 쪽", "STATUS를 보내면 시작하여, 도는 동안 다음 STATUS를 보내지 못하게 하는 타이머",
                     "STATUS를 지나치게 자주 보내 상향 자원을 낭비하지 않게"]]))]),
            dict(title="타이머와 HARQ의 관계", lines=[
                dict(svg=rlc_timer_svg(tr, t_harq, tp, rtt_max, sdelay)),
                "t-Reassembly(받는 쪽): 빈 번호가 생기는 흔한 이유는 PDU가 사라져서가 아니라 아래층 HARQ가 아직 재전송 중이라 늦게 오기 때문. "
                "HARQ보다 먼저 끝나면 HARQ가 살려 낼 PDU를 RLC가 NACK해 한 번 더 보냄 (대역 낭비·지연, 연결이 끊기지는 않음)",
                "t-PollRetransmit(보내는 쪽): poll을 보낸 뒤 STATUS를 기다리는 시간. STATUS가 돌아오기 전에 끝나면 poll을 또 보냄"]),
            dict(title="실측 계산", lines=[n_rounds, n_rtt,
                dict(sub="계산의 한계"),
                "HARQ 재전송 간격을 PDSCH→HARQ-ACK로만 잡음: gNB가 NACK을 받고 재전송을 다시 스케줄하는 시간은 빠져 있어 실제로는 더 김",
                "불필요 poll 재전송·t-Reassembly 만료가 실제로 몇 번 생겼는지는 RLC debug 로그가 있어야 셀 수 있음 (자동 집계 안 함)"]),
            dict(title="주의: t-PollRetransmit 기준", lines=[
                "받는 쪽은 poll을 받아도 HARQ 재정렬이 끝날 때까지 STATUS를 미룰 수 있음 (38.322 5.3.4)",
                f"그 경우 STATUS는 최대 RTT + HARQ 재전송 완료 시간 ≈ {rtt_max:.1f} + {t_harq:.0f} = {sdelay:.0f} ms 뒤에 옴 → 이 기준이면 t-PollRetransmit {fg(tp)} ms는 짧음",
                "지금 판정은 2 × 최대 RTT 기준을 그대로 씀. 불필요 poll 재전송이 실측(RLC debug)으로 확인되면 기준을 RTT + HARQ 재전송 완료 시간으로 높임"])]
    else:
        put(20, "확인 필요", "", [f"– RLC 타이머 {cfg.get('t_reasm', '?')} ms 또는 HARQ 시점(MAC debug) 없음 → 판정 불가"], f"{RUN}: obs/rrc_cfg.json")
    # NT-21 PDCP t-Reordering ≥ t-Reassembly + RTT 최대 (RLC 재전송 한 번을 기다릴 수 있어야 함)
    if tro is not None and tr is not None:
        need = tr + rtt_max; ok21 = tro >= need
        rows21, res21, act21, todo21 = nt21_rows(tro, tr, rtt_max, need, ok21, env, cfg)
        put(21, res21, act21, rows21, f"{RUN}: obs/rrc_cfg.json, n8_result.csv, ue_n8r.log", todo21)
        V[21]["legend"] = NT21_RULE
    else:
        put(21, "확인 필요", "", ["– PDCP t-Reordering 또는 RLC 타이머 값 없음"], f"{RUN}: obs/rrc_cfg.json")
    # NT-22 PDCP discardTimer ≥ HARQ + RLC 재전송을 마칠 시간 (infinity면 조기 폐기 없음)
    if dis:
        dv = None if str(dis).lower().startswith("inf") else num(re.sub(r"\D", "", str(dis)))
        need22 = (t_harq or 0) + rtt_max + (tr or 0)
        ok22 = dv is None or dv >= need22
        def disc_row():   # 폐기 건수 실측 가능 여부: scan의 만료 처리 코드 (OAI UE가 실제로 버리는가)
            k = next((x for x in scan.get("NT-22", []) if x["item"].startswith("discardTimer 만료 처리")), None)
            if k is None:
                return crow("–", "폐기 건수 실측", "미측정 (만료 처리 구현 여부 모름: ./ntn_test.sh scan 다시 실행)", "–",
                            "실측하려면 discardTimer 만료 처리를 구현한 UE가 필요", ph="scan", brief="폐기 건수 미측정 (참고)")
            if k["hits"] == 0:
                return crow("–", "폐기 건수 실측",
                            "측정 불가: OAI는 discardTimer를 설정·RRC 전달·엔티티 저장만 하고 만료 처리가 없음 (PDCP 송신 코드에서 사용 0건)"
                            "\n→ OAI UE는 어떤 값에서도 폐기하지 않아, 폐기율이 늘 0 (기능이 없어서 0)",
                            "nt_code_scan.md (NT-22)",
                            "시험 대상은 gNB: gNB는 값을 UE에 설정하고, 실제로 버리는 것은 UE. infinity면 규격대로 동작하는 어떤 UE도 만료로 폐기하지 않아 "
                            "합격 기준(부당 폐기율 0)이 설정으로 충족됨\n(NOTE) 폐기율 실측과 조정 후 재측정은 discardTimer를 구현한 UE가 있어야 함 (OAI UE의 한계, gNB 결함 아님)",
                            ph="scan", brief="폐기 건수 실측 불가 (OAI UE에 만료 처리 없음)")
            return crow("–", "폐기 건수 실측", f"만료 처리 코드 있음 ({k['samples'][0].split('  ')[0] if k['samples'] else ''}) → 실측 회차는 아직 없음",
                        "nt_code_scan.md (NT-22)", "유한 값으로 폐기율 실측·재측정 가능 (PDCP debug로 폐기 건수)", ph="scan", brief="폐기 건수 미측정 (참고)")
        rows22 = [
            crow(mk(ok22), "discardTimer (UE 상향, DRB)",
                 ("infinity: 만료가 없음 → 조기 폐기 없음" if dv is None else
                  f"{dis} {'≥' if ok22 else '<'} HARQ 재전송 {t_harq or 0:.0f} + RTT {rtt_max:.0f} + t-Reassembly {tr or 0:g} = {need22:.0f} ms"),
                 f"discardTimer {dis}\n(RRCReconfiguration DRB PDCP-Config)",
                 "만료 전에 전송을 끝낼 수 있어야 함 (짧으면 정상 패킷을 조기 폐기)\ninfinity면 만료 자체가 없음", ph="n3",
                 brief=f"discardTimer {dis}: " + ("조기 폐기 없음" if ok22 else "조기 폐기 위험")),
            disc_row()]
        put(22, "Pass" if ok22 else "Fail", "KEEP" if ok22 else "CONFIG", rows22, f"{RUN}: obs/rrc_cfg.json, nt_code_scan.md (NT-22)")
        V[22]["legend"] = NT22_RULE
    else:
        put(22, "확인 필요", "", ["– PDCP discardTimer 값 없음"], f"{RUN}: obs/rrc_cfg.json")
else:
    for n, w in ((14, "n3 미시행"), (15, "n3 미시행"), (16, "n3 미시행"), (19, "n3 미시행"), (20, "n3 미시행"), (21, "n3 미시행"), (22, "n3 미시행")): notrun(n, w)

# ---------- n4: 패스 전체 (연결 하나 유지) ----------
n4 = [p for p in pas if p["tag"] != "sib19"]
END4 = num(env.get("N4_END_T")) or 380.0
def in_pass(tag):   # n4: 패스 반복(궤도 시각이 패스 처음으로 돌아감) 전까지의 UL Failure 사건 수·RA 절차 수와, 패스 끝 이후 수
    out = dict(ulf_in=0, ulf_after=0, ra_in=0, ra_after=0, first_ulf_t=None, end_t=None)
    for who, pat, key in (("gnb", r"Detected UL Failure on PUSCH after 10 PUSCH DTX", "ulf"), ("ue", r"Initialization of \d-Step", "ra")):
        t_ = rd(f"{who}_{tag}.log") or rd(f"{who}_{tag}.log.gz", True) or ""
        last = None; wrapped = False
        for l in t_.splitlines():
            m = re.search(r"Satellite orbits?: time (-?[\d.]+) s", l)
            if m:
                v = float(m.group(1))
                if last is not None and v < last - 30: wrapped = True
                if not wrapped: out["end_t"] = max(out["end_t"] or v, v)
                last = v; continue
            if re.search(pat, l):
                if not wrapped and (last is None or last < END4): out[key + "_in"] += 1   # END4 = n4 종료 궤도 시각 (패스 끝)
                else: out[key + "_after"] += 1
                if key == "ulf" and out["first_ulf_t"] is None: out["first_ulf_t"] = last
    return out
IP4 = in_pass("n4") if any(c["tag"] == "n4" for c in cyc) else {}
trk_all = rows("obs/pass_track.csv")
trk = [r for r in trk_all if r.get("gnb", "gnb_n4") == "gnb_n4"]
def link_span(R_):   # 상승 쪽 첫 ping 성공 앙각, 하강 쪽 마지막 ping 성공 앙각
    up_ = [num(r["elev_deg"]) for r in R_ if (num(r["orbit_t"]) or 0) < 0 and int(r["ping_rcvd"] or 0) > 0]
    dn_ = [num(r["elev_deg"]) for r in R_ if (num(r["orbit_t"]) or 0) > 0 and int(r["ping_rcvd"] or 0) > 0]
    return (min(up_) if up_ else None), (min(dn_) if dn_ else None)
if n4 or trk:
    ko = sorted({p["koffset"] for p in pas if p["koffset"]})
    rt = [2 * num(r["ul_delay_ms"]) for r in trk if num(r["ul_delay_ms"]) is not None] or [num(p["rtt_ms"]) for p in pas if num(p["rtt_ms"])]
    el = [num(r["elev_deg"]) for r in trk if num(r["elev_deg"]) is not None] or [num(p["elev_deg"]) for p in pas if num(p["elev_deg"]) is not None]
    ots = [num(r["orbit_t"]) for r in trk if num(r["orbit_t"]) is not None]
    cov = (max(ots) - min(ots)) / 771.3 * 100 if ots else 0
    c4 = next((c for c in cyc if c["phase"] == "n4"), {})
    alive = c4.get("attach_ok") == "1" and c4.get("ue_exit") in ("-", "")
    reRA = max(0, int(c4.get("ra_attempts") or 0) - 1); ulf = int(c4.get("ul_failure") or 0)
    if IP4:   # 패스가 끝난 뒤(패스 반복·위성 지평선 아래)의 UL Failure·재RA는 연결 유지 판정에서 뺀다
        reRA = max(0, IP4["ra_in"] - 1); ulf = IP4["ulf_in"]
    bins = [(0, 10), (10, 30), (30, 60), (60, 91)]; bl_ = []
    for a, b in bins:
        s_ = sum(int(r["ping_sent"] or 0) for r in trk if a <= (num(r["elev_deg"]) or -1) < b); r_ = sum(int(r["ping_rcvd"] or 0) for r in trk if a <= (num(r["elev_deg"]) or -1) < b)
        if s_: bl_.append(f"{a}~{min(b, 90)}° {100 - r_ / s_ * 100:.1f}%({s_})")
    loss_all = (lambda S, Rr: 100 - Rr / S * 100 if S else None)(sum(int(r["ping_sent"] or 0) for r in trk), sum(int(r["ping_rcvd"] or 0) for r in trk))
    var = (max(rt) - min(rt)) if rt else 0; need = math.ceil(max(rt)) if rt else None
    hold_ok = alive and reRA == 0 and ulf == 0 and loss_all is not None and loss_all < 5
    rows11 = []
    kos = ", ".join(ko) or "?"
    # 1. 동적 갱신 (판정): 패스 중 RTT가 1 ms 넘게 바뀌는데 SIB19의 Koffset 값이 하나뿐이면 ✗
    dyn_ok = len(ko) > 1
    rows11.append(crow("✓" if dyn_ok else ("✗" if var > 1 else "△"), "Koffset 동적 갱신 (n4)",
        (f"패스 중 SIB19의 Koffset 값 {len(ko)}가지 ({kos}), RTT {min(rt):.1f}~{max(rt):.1f} ms·앙각 {min(el):.0f}~{max(el):.0f}°"
         if rt else f"SIB19의 Koffset 값 {kos}, RTT 계산 불가"),
        ncf("cellSpecificKoffset_r17") + " (conf 고정값)",
        "RTT가 줄면 Koffset도 줄임 (SIB19 셀 Koffset 갱신 또는 UE별 Koffset 조정)", ph="n4",
        brief="Koffset 동적 갱신 있음" if dyn_ok else "Koffset 동적 갱신 없음 (패스 내내 고정)"))
    # 2. 고정 Koffset의 비용 (실측)
    if rt and el and ko:
        waste = int(min(int(k) for k in ko) - min(rt))
        rows11.append(crow("–", "참고: 고정 Koffset의 비용", f"최소 RTT {min(rt):.1f} ms(앙각 {max(el):.0f}°)에서도 Koffset {kos} 그대로\n→ 최대 {waste} slot의 스케줄링 지연 낭비", ncf("cellSpecificKoffset_r17"),
                           "동적 갱신이 있으면 Koffset ≈ 그때의 RTT (낭비 거의 0)\n(NOTE) 낭비만큼 상향 grant → PUSCH, PDSCH → HARQ-ACK, HARQ 왕복 시간이 늘어남",
                           ph="n4", brief=f"고정 Koffset 비용: 최대 {waste} slot 지연 (참고)"))
    # 4·5. 참고: 연결 유지·접속 앙각 (rfsim은 손실이 거의 없어 동적 갱신의 필요성 판단에는 쓰지 않음)
    rf_note = "\n(NOTE) rfsim은 경로 손실·페이딩이 없어 재전송이 거의 없음: 연결이 유지된다고 동적 갱신이 필요 없다고 볼 수 없음"
    rows11.append(crow("–", "참고: 고정 Koffset으로 연결 유지",
        f"패스 {cov:.0f}% 구간, UE 생존 {'O' if alive else 'X'}, 재RA {reRA}회, gNB UL 실패 {ulf}"
        + ((" (패스 끝 이후 UL 실패 " + str(IP4['ulf_after']) + "건·재RA " + str(IP4['ra_after']) + "건은 제외)") if IP4 and (IP4['ulf_after'] or IP4['ra_after']) else "")
        + "\nping 손실 " + (f"{loss_all:.1f}% (앙각별 {', '.join(bl_)})" if loss_all is not None else "측정 없음"),
        ncf("cellSpecificKoffset_r17"), "고정 Koffset으로도 패스 전체에서 연결 유지" + rf_note, ph="n4",
        brief="고정 Koffset으로 연결 유지 (참고)" if hold_ok else "고정 Koffset으로 연결 끊김 (참고)"))
    for k_, (u_, d_) in sorted(((r["koffset"], link_span([x for x in trk_all if x["gnb"] == g_])) for g_, r in {x["gnb"]: x for x in trk_all}.items()), key=lambda z: -int(z[0] or 0)):
        rows11.append(crow("–", f"참고: Koffset {k_} 패스의 접속 앙각",
            f"상승 쪽 첫 ping 성공 앙각 {u_ if u_ is not None else '없음'}°, 하강 쪽 마지막 {d_ if d_ is not None else '없음'}°",
            f"cellSpecificKoffset_r17={k_}", f"수용 계산 {e_of_k(int(k_)):.2f}° 이하까지 접속 (설계 최소 앙각 {EMIN:.0f}°)" + rf_note, ph="n4",
            brief=f"Koffset {k_} 접속 앙각 {u_}°~{d_}° (참고)"))
    mk11 = {t["mark"] for t in rows11}
    put(11, "Fail" if "✗" in mk11 else ("Partial" if "△" in mk11 else "Pass"), "ADD" if "✗" in mk11 else "KEEP", rows11,
        f"{RUN}: obs/pass_track.csv, data_n4*_ping_cont.txt",
        ("Koffset 동적 갱신 추가 (SIB19 셀 Koffset 갱신 또는 UE별 Koffset 조정)" if "✗" in mk11 else "")
        + ("" if cov >= 95 else f"; 패스 {cov:.0f}%만 덮음 → N4_WALL 늘려 재시험"))
    V[11]["legend"] = KOFF_DYN_RULE
    # NT-10 보강: 접속 직후 TA 잔차(MAC debug) + n4에서 패스 전체 동안 상향이 유지되었는지
    if 10 in V and "ROWS10" in globals():
        ok_p = alive and ulf == 0 and loss_all is not None and loss_all < 5 and cov >= 95
        if rt:
            ROWS10[1] = crow(mk(ok_p), "패스 전체의 정합 (n4)",
                             f"패스 {cov:.0f}% 구간(RTT {min(rt):.1f}~{max(rt):.1f} ms) 동안 상향 유지"
                             f"\ngNB UL 실패 {ulf}, ping 손실 " + (f"{loss_all:.1f}%" if loss_all is not None else "?"),
                             "Koffset 20, 연결 하나로 패스 전체 유지 (MAC debug 꺼짐)",
                             "RTT가 계속 바뀌어도 폐루프 명령과 UE 사전 보정이 엇갈리지 않아 상향 유지"
                             "\n(NOTE) n4는 MAC debug가 꺼져 있어 TA 값 자체는 보지 않음", ph="n4",
                             brief="패스 전체에서 사전 보정·폐루프 정합" if ok_p else "패스 중 상향 끊김 (정합 의심)")
            put10(ROWS10)
else:
    notrun(11, "n4 미시행")
def n4e_rapid(c_):
    """n4e 접속 실패 진단: UE가 보낸 프리앰블과 gNB가 검출한 RAPID가 다르면, 같은 루트 안의 순환 이동 차이와 gNB 지연으로 실제 도착 시각을 역산
    (짧은 시퀀스 L=139 가정; 도착 = v_검출·Ncs + 지연 − v_보냄·Ncs, (−L/2, L/2]로 접음. 음수 = 일찍 도착)"""
    out = {"pairs": [], "toff": [], "ncs": None, "zc": None, "ts": 0.0}
    tu = rd(f"ue_{c_['tag']}.log") or rd(f"ue_{c_['tag']}.log.gz", True) or ""
    out["pairs"] = [(int(b), int(a)) for a, b in re.findall(r"Received RAR preamble \((\d+)\) doesn't match the intended RAPID \((\d+)\)", tu)]
    if not out["pairs"]: return out
    cf = rd("gnb_ntn.conf") or ""
    zc = num((re.search(r"zeroCorrelationZoneConfig\s*=\s*(\d+)", cf) or [None, None])[1])
    scs = num((re.search(r"msg1_SubcarrierSpacing\s*=\s*(\d+)", cf) or [None, "0"])[1]) or 0
    NCS = [0, 2, 4, 6, 8, 10, 12, 13, 15, 17, 19, 23, 27, 34, 46, 69]
    if zc is None or not (0 < int(zc) < 16): return out
    L = 139; ncs = NCS[int(zc)]; npr = L // ncs; ts_us = 1e6 / (L * 15000 * (1 << int(scs))); ta_us = 1024 / (480000 * 4096) * 1e6 / (1 << int(scs))
    out.update(ncs=ncs, zc=int(zc), ts=ts_us)
    tg = rd(f"{c_['gnb']}.log") or rd(f"{c_['gnb']}.log.gz", True) or ""
    DLY = collections.defaultdict(list)
    for r_, d_ in re.findall(r"preamble_index\(RAPID\) (\d+), timing_offset = (\d+)", tg): DLY[int(r_)].append(int(d_))
    used = collections.Counter()
    for snt, det in out["pairs"]:
        if snt // npr != det // npr or not DLY.get(det) or used[det] >= len(DLY[det]): out["toff"].append(None); continue
        d_ = DLY[det][used[det]]; used[det] += 1
        x = ((det % npr) * ncs + d_ * ta_us / ts_us - (snt % npr) * ncs) % L
        if x > L / 2: x -= L
        out["toff"].append(x * ts_us)
    return out
def nt10_track():
    """NT-10 n4e: UE 위치 오차를 넣은 패스에서 gNB가 잰 TA 잔차의 시간 변화와 TA 명령 (MAC debug)"""
    c_ = next((c for c in cyc if c.get("tag") == "n4e"), None)
    it = "위치 오차 패스의 폐루프 TA 추종 (n4e, MAC debug)"
    exp_ = ("사전 보정 오차가 패스 동안 바뀌어도 폐루프 TA 명령이 따라가 gNB가 잰 잔차가 31±2 안 (95% 이상), 상향 유지"
            "\n(NOTE) rfsim 위성 모델의 UE는 북극 고정이라 ue conf의 위치를 옮기면 UE 사전 보정만 어긋남 (실제 채널 지연은 그대로)")
    if not c_: return None, crow("–", it, "미시행 (n4e: N4E_POS_ERR_M이 비었거나 n4 미시행)", "–", exp_, ph="n4", brief="위치 오차 패스 미시행")
    if c_.get("attach_ok") != "1":   # 접속 실패는 추종 실패가 아님 → 미측정(△). 대표 원인: 이른 도착이 다른 순환 이동으로 검출되는 RAPID 불일치
        d0 = num((re.findall(r"poserr_y=(-?[\d.]+)", c_.get("note") or "") or [env.get("N4E_POS_ERR_M")])[0]) or 0.0
        mm_, why_ = n4e_rapid(c_), ""
        if mm_["pairs"]:
            ts_ = [x for x in mm_["toff"] if x is not None]
            why_ = (f"\nRAPID 불일치 {len(mm_['pairs'])}건 (보낸→gNB 검출: " + ", ".join(f"{a}→{b}" for a, b in mm_["pairs"][:4]) + ")"
                    + (f"\n→ 실제 도착 {min(ts_):+.1f} ~ {max(ts_):+.1f} µs (Ncs {mm_['ncs']} = {mm_['ncs'] * mm_['ts']:.1f} µs, zeroCorrelationZoneConfig {mm_['zc']})" if ts_ else "")
                    + "\n→ 일찍 도착한 프리앰블을 gNB가 다른 순환 이동(다른 RAPID)으로 검출해 UE가 RAR을 버림"
                    + "\n(NOTE) gNB 검출 창은 늦은 도착 0~Ncs만 받음: 사전 보정이 과하면(일찍 도착) 작은 오차도 실패 → N4E_POS_ERR_M을 음수(늦은 쪽)로")
        else:
            why_ = f"\n시작 앙각 0°에서 사전 보정 오차 약 {2 * abs(d0) * 0.95 / 299792458 * 1e6:.0f} µs → PRACH 검출 범위를 넘었을 수 있음"
        return None, crow("△", it, f"접속 실패 → TA 추종은 측정 못 함 (RA 시도 {c_.get('ra_attempts', '?')}건, RAR 창 만료 {c_.get('rar_window_fail', '?')}건){why_}",
                          f"position0 y + {d0:g} m", exp_, ph="n4",
                          brief="위치 오차 사본 접속 실패: RAPID 불일치 (이른 도착)" if mm_["pairs"] else "위치 오차 사본 접속 실패 (추종 미측정)")
    t_ = rd(f"{c_['gnb']}.log") or rd(f"{c_['gnb']}.log.gz", True) or ""
    ORB = [(float(a), float(b), float(y), float(z)) for a, b, y, z in
           re.findall(r"(?m)^(\d+\.\d+) .*?Satellite orbits?: time (-?[\d.]+) s, Position = \(-?[\d.]+, (-?[\d.]+), (-?[\d.]+)\)", t_)]
    TA = [(float(a), int(v)) for a, v in re.findall(r"(?m)^(\d+\.\d+) .*?Received ULSCH sdu from PHY \(rnti \w+\) ul_cqi \d+ TA (\d+)" if "Received ULSCH sdu" in t_ else r"(?m)^(\d+\.\d+) .*?NR MAC CE timing advance command = (\d+)", t_) if int(v) != 65535]
    ncmd = t_.count("TA scheduled") or t_.count("timing advance command =")
    d_ = num(env.get("N4E_POS_ERR_M")) or 0.0; Re = 6377900.0
    errs = [2 * (math.hypot(y - d_, z - Re) - math.hypot(y, z - Re)) / 299792458 * 1e6 for _, _, y, z in ORB if z > Re]   # 사전 보정 오차 (µs, 지평선 위)
    if not TA: return None, crow("△", it, "MAC debug 로그에 PUSCH TA 값 없음", f"position0 y + {d_:g} m", exp_, ph="n4", brief="TA 값 없음")
    n_ = len(TA); near = sum(1 for _, v in TA if abs(v - 31) <= 2); fr = near / n_; mx = max(abs(v - 31) for _, v in TA)
    ups = [o[0] for o in ORB]; worst = ""
    import bisect as _b
    if ORB:   # 앙각 구간별 잔차 (궤도 로그 시각에 맞춤)
        B = collections.defaultdict(lambda: [0, 0])
        for up_, v in TA:
            i = _b.bisect_right(ups, up_) - 1
            if i < 0: continue
            y, z = ORB[i][2], ORB[i][3]; el = math.degrees(math.asin((z - Re) / math.hypot(y, z - Re))) if z > Re else -1
            k_ = ("상승 " if ORB[i][1] < 0 else "하강 ") + ("0~10°" if el < 10 else "10~30°" if el < 30 else "30~60°" if el < 60 else "60~90°")
            B[k_][0] += 1; B[k_][1] += int(abs(v - 31) <= 2)
        if B:
            k_, (a_, b_) = min(B.items(), key=lambda kv: kv[1][1] / kv[1][0]); worst = f"\n가장 나쁜 구간 {k_}: {b_ / a_ * 100:.1f}% ({a_}건)"
    ulf = int(c_.get("ul_failure") or 0); kv_ = (re.findall(r"koffset=(\d+)", c_.get("note") or "") or ["?"])[0]
    # UL 실패와 TA의 관계: 실패 사건(5 s 안에 몰린 줄은 하나로)마다 앙각과 직전 10 s의 TA 잔차를 봄
    #   직전 잔차가 ±2 안이면 TA가 원인이 아님 (추종은 됨, 끊김 원인은 따로) / ±2를 넘었으면 TA 추종 실패로 봄
    fts = [float(x) for x in re.findall(r"(?m)^(\d+\.\d+) .*?Detected UL Failure", t_)]; ev = []
    for x in fts:
        if not ev or x - ev[-1] > 5: ev.append(x)
    evd = []
    tas_ = [a for a, _ in TA]
    # rfsim 위성 모델은 패스 끝(하강 0°, 궤도 시각 +385.7 s)에서 궤도 시각을 패스 처음(상승 0°, −385.7 s)으로 되돌림:
    # 위성이 한쪽 지평선에서 반대쪽 지평선으로 순간 이동 → 지연 변화율·Doppler 부호가 한 번에 뒤집혀 UE 사전 보정이 어긋남 = 시험 도구의 경계 (n4의 in_pass와 같은 기준)
    wrap_t = next((ORB[k][0] for k in range(1, len(ORB)) if ORB[k][1] < ORB[k - 1][1] - 30), None)
    for x in ev:
        i = _b.bisect_right(ups, x) - 1 if ORB else -1
        el_ = (lambda y, z: math.degrees(math.asin((z - Re) / math.hypot(y, z - Re))) if z > Re else -1)(ORB[i][2], ORB[i][3]) if i >= 0 else None
        side = ("상승" if ORB[i][1] < 0 else "하강") if i >= 0 else ""
        j1 = _b.bisect_right(tas_, x); j0 = _b.bisect_left(tas_, x - 10)
        pre = [v for _, v in TA[j0:j1]]
        edge = (wrap_t is not None and x >= wrap_t - 10) or (side == "하강" and el_ is not None and el_ < 2)   # 패스 끝 전환 (rfsim)
        evd.append((el_, side, max((abs(v - 31) for v in pre), default=None), len(pre), edge))
    ta_cause = any(m_ is not None and m_ > 2 and not e_ for _, _, m_, _, e_ in evd)
    ev_in = [e for e in evd if not e[4]]; ev_edge = [e for e in evd if e[4]]
    ok_ = fr >= 0.95 and not ev_in and (bool(evd) or ulf == 0)
    bad = fr < 0.8 or ta_cause
    evtxt = ""
    if evd:
        evtxt = (f"\nUL 실패 사건 {len(evd)}건 (gNB 'Detected UL Failure' {len(fts)}줄): "
                 + ", ".join(f"{sd} {e:.0f}°" + (f" 직전 10 s 잔차 최대 {m_} ({k_}건)" if m_ is not None else " 직전 10 s TA 기록 없음")
                             + (" ← 패스 끝 전환" if ed_ else "")
                             for e, sd, m_, k_, ed_ in evd[:5] if e is not None)
                 + ("\n→ 끊기기 직전 잔차가 ±2를 넘음: TA 추종 실패로 봄" if ta_cause else
                    "\n→ 패스 끝에서 rfsim이 위성을 반대쪽 지평선(패스 처음)으로 되돌린 순간의 끊김: 지연 변화율·Doppler 부호가 한 번에 뒤집혀 UE 사전 보정이 어긋남. "
                    "시험 도구의 경계라 판정에서 뺌 (NT-11도 같은 기준으로 패스 끝 이후 UL 실패를 뺌)" if not ev_in else
                    "\n→ 끊기기 직전에도 잔차는 ±2 안: 끊김은 TA 추종과 다른 원인 (별도 확인)"))
    mark = "✓" if ok_ else ("✗" if bad else "△")
    return (ok_ if ok_ or bad else None), crow(mark, it,
                     (f"사전 보정 오차 (계산) {min(errs):+.1f} ~ {max(errs):+.1f} µs 사이에서 변함\n" if errs else "")
                     + f"gNB가 잰 TA {n_}건 중 31±2 {fr * 100:.1f}%, 최대 |T_A − 31| {mx}{worst}\nTA 명령 로그 {ncmd}줄, gNB UL 실패 {ulf}{evtxt}",
                     f"ue_ntn_poserr.conf (position0 y + {d_:g} m), Koffset {kv_}, MAC debug",
                     exp_, ph="n4",
                     brief=("위치 오차 패스에서 폐루프 TA가 추종" + (" (패스 끝 전환 끊김은 rfsim 경계라 제외)" if ev_edge else "")) if ok_ else
                           ("폐루프 TA가 사전 보정 오차를 못 따라감" if bad else f"잔차는 추종, 패스 중 상향 끊김 {len(ev_in) or ulf}건 (TA와 무관, 원인 확인 필요)"))
if 10 in V and "ROWS10" in globals():
    tok10, trow10 = nt10_track()
    hb10 = sum(x["hits"] for x in scan.get("NT-10", []) if "분기" in x["item"])
    s10 = next((x for x in scan.get("NT-10", []) if "분기" in x["item"]), {})
    # TA 명령 경로의 NTN 분기(합격 기준 ②): 분기가 없어도 위치 오차 패스에서 추종하면 운용상 문제 없음 → 참고, 추종 결과가 없으면 △, 못 따라가면 ✗
    m10 = "–"   # 기준 ② 교체(2026.12.02.)로 분기 유무는 판정 밖 참고 행. 판정은 아래 n4e 추종 행이 냄
    ROWS10 += [crow(m10, "TA 명령 경로의 NTN 분기 (정적 검색)",
                    f"TA 명령(MAC CE) 경로에 NTN 분기 {hb10}건" + (f" (검색 결과는 SIB19 ta-Info 설정: {s10['samples'][0]})" if s10.get("samples") else "")
                    + "\n→ 폐루프 TA는 지상망과 같은 루프 (UE 사전 보정 뒤 잔차만 다룸)",
                    "–", "TA 명령에 NTN 분기가 있어 사전 보정을 상쇄하지 않음 (TC 합격 기준 ②)"
                    "\n(NOTE) 판정 기준에서 뺌 (2026.12.02.): 분기는 대리 지표일 뿐, 운용 적합성은 아래 n4e 추종 행으로 판단",
                    ph="scan", brief="TA 명령 경로 NTN 분기 없음" + (" (추종 확인, 참고)" if tok10 else "")), trow10]
    put10(ROWS10)

# ---------- n5: feeder link ----------
fd = [c for c in cyc if c["phase"] == "n5a"]
if fd:
    dl = []; first_fail = None; inval = []
    for c in fd:
        d = int(re.search(r"rtt_add=(\d+)", c["note"]).group(1)); okc = c["attach_ok"] == "1"
        if not okc and str(c.get("sib19_rx")) in ("0", "") and str(c.get("ra_attempts")) in ("0", "") and "ngsetup_fail" not in c["note"]:
            inval.append(d); continue   # UE가 SIB19를 받기 전에 멈춤: feeder 지연과 무관 (UE 쪽 무효)
        dl.append((d, okc, c["attach_s"]))
        if not okc and first_fail is None: first_fail = d
    design = num(env.get("FEEDER_DESIGN_RTT")) or 30
    in_design = [x for x in dl if x[0] <= design]
    okd = all(x[1] for x in in_design) and in_design
    maxok = max([x[0] for x in dl if x[1]] or [None]) if any(x[1] for x in dl) else None
    ngr = {g_["gnb"]: num(g_["ngsetup_s"]) for g_ in gruns}
    ngp = {r_["tag"]: r_ for r_ in ngap}
    per = []   # (d, 등록 ms, NG Setup s, PDU ms, N3 왕복 최대 ms, ping 평균 ms)
    for d, o_, _ in dl:
        tg = f"n5a{d:03d}"; pm = re.search(r"rtt min/avg/max/mdev = [\d.]+/([\d.]+)/", rd(f"data_{tg}_ping.txt") or "")
        per.append((d, num((ngp.get(tg) or {}).get("reg_ms")), ngr.get(f"gnb_{tg}"), num((ngp.get(tg) or {}).get("pdu_ms")),
                    (N3I_ := (js("obs/n3_icmp.json", {}) or {}).get(tg) or {}).get("max_ms"), float(pm.group(1)) if pm else None))
    f_ = lambda x, k=0: "–" if x is None else f"{x:,.{k}f}"
    rows30 = [crow(mk(okd), "설계 지연 범위의 NG 절차",
                   f"추가 RTT {', '.join(f'{d} ms' for d, _, _ in in_design)}: NG Setup·등록·PDU 세션 " + ("모두 성공" if okd else "실패 있음")
                   + f" (지연마다 1회)", f"FEEDER_DESIGN_RTT {design:.0f} ms (설계 범위)",
                   "설계 지연 범위에서 NG 절차 성공률 목표치 이상", ph="n5", brief=f"설계 범위(≤ {design:.0f} ms) NG 절차 " + ("성공" if okd else "실패")),
              crow("✓" if first_fail is None or first_fail > design else "✗", "임계 지연",
                   (f"시험 범위 {dl[0][0]}~{dl[-1][0]} ms에서 실패 없음 → 임계값은 {maxok} ms 이상 (더 큰 지연은 미시험)" if first_fail is None
                    else f"성공 최대 {maxok} ms, 첫 실패 {first_fail} ms → 임계값 {maxok}~{first_fail} ms 사이"),
                   f"FEEDER_DELAYS {' '.join(str(d) for d, _, _ in dl)} ms", "임계값 문서화", ph="n5",
                   brief=(f"임계 지연 {maxok} ms 이상" if first_fail is None else f"임계 지연 {maxok}~{first_fail} ms")),
              crow("–", "지연 단계별 절차 시간",
                   "추가 RTT " + " / ".join(str(x[0]) for x in per) + " ms"
                   + "\n등록 " + " / ".join(f_(x[1]) for x in per) + " ms"
                   + "\nNG Setup (gNB 기동 → 응답) " + " / ".join(f_(x[2], 2) for x in per) + " s"
                   + "\nPDU 세션 " + " / ".join(f_(x[3]) for x in per) + " ms", "–",
                   "지연 단계마다 각 절차의 시간을 기록. 늘어나는 모양은 그림 참고", ph="n5", brief="지연 단계별 절차 시간 (참고)"),
              crow(mk(all(x[4] is not None and abs(x[4] - x[0]) <= max(2, 0.05 * x[0]) for x in per)), "지연 인가 확인",
                   "N3에서 본 ICMP 왕복 최대 " + " / ".join(f_(x[4], 1) for x in per) + " ms"
                   + "\nUE ping 평균 " + " / ".join(f_(x[5]) for x in per) + " ms", "5GC → gNB 방향 netem (AMF·UPF 컨테이너)",
                   "N3 왕복이 인가값과 같아야 실제로 지연이 걸린 것", ph="n5", brief="인가한 지연이 실제로 걸림")]
    fm = [m_ for m_ in re.findall(r"feeder rtt_add=(\d+) loss=(\d+) containers_ok=(\d+)", rd("feeder_marks.txt") or "") if m_[1] == "0"]   # 지연 단계 (단절 제외)
    nct = len((env.get("FEEDER_CONTAINERS") or "oai-amf oai-upf").replace("\\ ", " ").split())
    if fm:
        okf = all(int(c_) == nct for _, _, c_ in fm)
        rows30.insert(3, crow(mk(okf), "지연 인가 범위 (gNB행 패킷만)",
                              f"지연 {len(fm)}단계 모두 컨테이너 {nct}개에 필터 설치: " + ", ".join(f"{d_} ms {c_}/{nct}" for d_, _, c_ in fm),
                              f"FEEDER_CONTAINERS {(env.get('FEEDER_CONTAINERS') or '').replace(chr(92) + ' ', ' ')}\n필터: 목적지 = gNB NG 주소 (eth0 송신)",
                              "지연은 5GC → gNB 패킷에만. 코어 내부·UPF ↔ DN·도커 브리지에는 걸지 않음", ph="n5",
                              brief="지연은 gNB행 패킷에만" if okf else "일부 단계 필터 설치 실패"))
    if inval:
        rows30.append(crow("△", "무효 단계", f"{inval} ms: UE가 SIB19 수신 전에 멈춤", "–", "feeder 지연과 무관 → 재시험 필요", ph="n5", brief=f"무효 단계 {inval} ms"))
    put(30, "Pass" if okd else "Fail", "KEEP" if okd else "MODIFY", rows30, f"{RUN}: cycles.csv (n5a), obs/ngap.csv, gnb_runs.csv, obs/n3_icmp.json, data_n5a*_ping.txt")
    base = per[0] if per and per[0][0] == 0 else None
    dpts = [(x[0], (x[1] - base[1]) if base and x[1] is not None and base[1] is not None else None,
             ((x[2] - base[2]) * 1000) if base and x[2] is not None and base[2] is not None else None,
             (x[3] - base[3]) if base and x[3] is not None and base[3] is not None else None) for x in per]
    V[30]["legend"] = [dict(title="이 TC가 보는 것", lines=NT30_SEE),
                       dict(title="feeder 지연에 따른 NG 절차 시간", lines=[dict(svg=feeder_delay_svg(dpts))] if base else ["지연 0 ms 단계가 없어 그림 생략"])]
else:
    notrun(30, "n5 미시행")
if fo:
    alive = all(o["gnb_alive"] == "1" for o in fo); re_ = all(o["reattach_ok"] == "1" for o in fo)
    rec = int(num(env.get("FEEDER_RECOVER")) or 30)
    cont = []   # (단절 s, 관찰 s, 연속 ping 손실 %, 복구 직후 ping 손실 %)
    for o in fo:
        m_ = re.search(r"([\d.]+)% packet loss", rd(f"data_{o['tag']}_ping_cont.txt") or "")
        cont.append((int(float(o["outage_s"])), int(float(o["outage_s"])) + rec + 5, round(float(m_.group(1)), 1) if m_ else None, o["ping_after_loss"]))
    sess_ok = all(o["ping_after_loss"] in ("0", "0.0") for o in fo)
    kept = all(o["ngsetup_again"] == "0" and o["sctp_events"] == "0" and o["ue_ctx_removed"] == "0" for o in fo)
    rows31 = [crow(mk(alive), "단절 중 crash 없음", ", ".join(f"단절 {o['outage_s']} s: gNB {'생존' if o['gnb_alive'] == '1' else '종료'}" for o in fo),
                   f"FEEDER_OUTAGES {' '.join(o['outage_s'] for o in fo)} s\n(5GC → gNB 방향 100% 손실)", "단절 중 crash 없음", ph="n5",
                   brief="단절 중 gNB 생존" if alive else "단절 중 gNB 종료"),
              crow(mk(sess_ok), "복구 후 세션 복구 (기존 UE)",
                   "; ".join(f"단절 {o_} s: 연속 ping 손실 {l_ if l_ is not None else '?'}% (단절 구간 비율 {100 * o_ / tot:.0f}%), 복구 직후 손실 {pa}%"
                             for o_, tot, l_, pa in cont), "–",
                   "복구 후 세션 복구 또는 정의된 정리 동작 수행 → 손실이 단절 구간만큼이고 복구 직후 0%면 같은 세션으로 재개", ph="n5",
                   brief="복구 후 같은 세션으로 통신 재개" if sess_ok else "복구 후 통신 재개 안 됨"),
              crow("–", "N2 연결 상태", ", ".join(f"단절 {o['outage_s']} s: NG Setup 재수립 {o['ngsetup_again']}, SCTP 끊김 표지 {o['sctp_events']}, UE context 삭제 {o['ue_ctx_removed']}" for o in fo),
                   "–", ("N2(SCTP) 연결이 단절 동안 유지돼 NG Setup 재수립 없이 이어짐" if kept else "재수립·정리 동작이 있었음: gNB 로그 확인"), ph="n5",
                   brief="N2 연결 유지 (재수립 불필요)" if kept else "NG 재수립·정리 발생"),
              crow(mk(re_), "복구 후 새 UE 접속", ", ".join(f"단절 {o['outage_s']} s 뒤: {'성공' if o['reattach_ok'] == '1' else '실패'}" for o in fo), "–",
                   "복구 뒤 새 접속이 정상", ph="n5", brief="복구 후 새 UE 접속 성공" if re_ else "복구 후 새 UE 접속 실패")]
    FL = rows("feeder_long.csv"); long_box = None; todo31 = []; add31 = False
    for L_ in FL:   # 긴 단절 (n5c): SCTP가 연결을 끊을 때까지
        pm_ = dict(x.split("=") for x in L_["sctp_params"].split(";") if "=" in x)
        sc_c, sc_lo, sc_hi = sctp_model(pm_) if pm_ else (None, None, None)
        par_ = (f"hb_interval {int(pm_.get('hb', 0)):,} ms, rto_min {int(pm_.get('rto_min', 0)):,} ms, rto_max {int(pm_.get('rto_max', 0)):,} ms, "
                f"association_max_retrans {pm_.get('amr', '?')}, path_max_retrans {pm_.get('pmr', '5(기본)')}, pf_enable {pm_.get('pf', '1(기본)')}, pf_retrans {pm_.get('pfr', '0(기본)')}") if pm_ else L_["sctp_params"]
        al = L_["gnb_alive"] == "1"; ngn = int(num(L_["ngsetup_again"]) or 0); est_ = num(L_["est_s"]); ow_ = num(L_["outage_wall_s"])
        lost_s = num(L_["sctp_lost_s"]); src_ = L_.get("sctp_lost_src") or "NA"
        die_s = num(L_.get("gnb_exit_s")) if L_.get("gnb_exit_s") not in (None, "", "NA") else (ow_ if not al else None)
        exmsg = L_.get("gnb_exit_msg") if L_.get("gnb_exit_msg") not in (None, "", "NA") else None
        glog = (rd("gnb_n5c.log") or rd("gnb_n5c.log.gz", True) or "") if (not al or lost_s is None) else ""
        comm = "SCTP_COMM_LOST" in glog
        if not exmsg and not al and glog:   # 옛 결과(csv에 종료 원인 칸 없음): gNB 로그에서 찾음
            m_ = re.search(r"^(Assertion.*|.*Segmentation fault.*)\n(.*)", glog, re.M)
            exmsg = " ".join((m_.group(1) + " " + m_.group(2)).split()) if m_ else None
        rng = None
        if lost_s is None and not al and comm and ow_ is not None:
            # 옛 결과: COMM_LOST 직후 gNB가 죽어 연결 수 확인으로는 못 봄 → 5 s 확인 간격으로 범위만 (종료 감지 = 단절 끝)
            rng = (max(0.0, ow_ - 5), ow_); src_ = "log"
        lost = lost_s is not None or rng is not None
        lost_txt = f"{lost_s:.0f} s" if lost_s is not None else (f"{rng[0]:.0f}~{rng[1]:.0f} s 사이" if rng else "")
        how = "gNB 로그 SCTP_COMM_LOST" if src_ == "log" else "/proc/net/sctp/assocs 연결 수"
        lost_at = lost_s if lost_s is not None else (rng[1] if rng else None)
        if lost:
            m31 = f"단절 {lost_txt}에 gNB의 NGAP SCTP 연결이 끊김 ({how}, 예상 {L_['est_s']} s)"
            if rng: m31 += f"\n5 s마다 확인: {rng[0]:.0f} s 확인 때 gNB 생존, {rng[1]:.0f} s 확인 때 종료"
            if sc_lo is not None and lost_at is not None:
                m31 += (f"\n예상 범위({sc_lo:.0f}~{sc_hi:.0f} s, 가운데 {sc_c:.0f} s) 안 → 커널 SCTP 기본 동작대로 끊김" if sc_lo <= lost_at <= sc_hi + 5
                        else f"\n예상 범위({sc_lo:.0f}~{sc_hi:.0f} s) 밖 (예상은 호스트 sysctl 값 기준, OAI가 SCTP 소켓 옵션을 따로 정하면 달라짐)")
            mk31_, br31 = "✓", f"SCTP 끊김 {lost_txt}"
        elif not al:
            m31 = f"단절 {die_s:.0f} s에 gNB 종료, SCTP 끊김 표지 없음 → 재수립 경로는 확인 못 함" if die_s is not None else "gNB 종료, SCTP 끊김 표지 없음"
            mk31_, br31 = "△", "SCTP 끊김 전 gNB 종료"
        else:
            m31 = f"상한 {L_['max_s']} s까지 SCTP 연결이 끊기지 않음 → 아래 재수립 경로는 확인 못 함"
            mk31_, br31 = "△", "SCTP 안 끊김 (조건 미달)"
        rows31.append(crow(mk31_, "긴 단절: SCTP 연결 끊김", m31,
                           (f"SCTP 끊김 예상 {sc_c:.0f} s (범위 {sc_lo:.0f}~{sc_hi:.0f} s): 하트비트 응답이 없을 때마다 RTO 두 배, 오류 {pm_.get('amr', '?')}번이면 끊음. "
                            f"PF 상태(오류 1~{pm_.get('pmr', 5)})에서는 hb_interval 없이 RTO 간격, 타이머마다 ±RTO/2\n({par_})" if sc_c is not None
                            else f"SCTP 끊김 예상 {L_['est_s']} s\n({par_})"),
                           "시험 조건: 단절이 SCTP를 끊을 만큼 길어야 재수립·정리 경로가 시험됨", ph="n5", brief=br31))
        where = (re.search(r"([\w.]+\.c:\d+)", exmsg or "") or [None, None])[1] if exmsg else None
        if al:
            rows31.append(crow("✓", "긴 단절 중 crash 없음", "gNB 생존", "–", "단절 중 crash 없음", ph="n5", brief="긴 단절 중 gNB 생존"))
        else:
            mm = f"gNB 종료 (단절 {die_s:.0f} s 확인)" if die_s is not None else "gNB 종료"
            if lost: mm += "\nSCTP 끊김(COMM_LOST) 직후 종료" if comm or src_ == "log" else "\nSCTP 끊김 뒤 종료"
            mm += f"\n원인 (gNB 로그): {exmsg}" if exmsg else "\n원인: gNB 로그에서 assertion·segfault 줄을 찾지 못함"
            asrt = bool(exmsg and exmsg.startswith("Assertion"))
            if exmsg and "ngap_amf_pending_nb" in exmsg:
                mm += ("\n해석: SCTP 작업이 COMM_LOST를 NGAP에 '연결 실패(SHUTDOWN이 아닌 상태)'로 알림 → NGAP은 이를 처음 접속 때의 NG Setup 실패로 보고 "
                       "'대기 중인 NG Setup 수'(ngap_amf_pending_nb)를 줄이려 함 → 이미 NG Setup이 끝나 0이라 assertion으로 종료 [L3 (NGAP)]")
            rows31.append(crow("✗", "긴 단절 중 crash 없음", mm, "–",
                               "단절 중 crash 없음. SCTP가 끊기면 AMF 연결과 UE context를 정리하고 SCTP 재연결·NG Setup을 다시 시도", ph="n5",
                               brief=("SCTP 끊김 처리 중 gNB 종료 (assertion)" if lost and asrt else "긴 단절 중 gNB 종료")))
            add31 = add31 or lost   # SCTP 끊김 처리(재연결·NG Setup·UE 정리)가 아예 없음 → 수정이 아니라 새 기능 (ADD)
            todo31.append(("gNB: 운용 중 N2 SCTP가 끊기면(COMM_LOST) AMF·UE context를 정리하고 SCTP 재연결·NG Setup을 다시 시도하는 처리 구현"
                           + (f" (지금은 {where}에서 종료)" if where else "") + ". 끊김 처리 경로 자체가 없어 새로 구현해야 함 (재연결 타이머, AMF 상태 관리, UE context 정리·UE Retention). 구현 뒤 n5c 재시험 (NG Setup 재수립·기존 UE 처리·새 UE 접속)")
                          if lost else "긴 단절 중 gNB 종료 원인 확인 (gnb_n5c.log 끝부분) 뒤 n5c 재시험")
        if lost and al:
            rows31.append(crow(mk(ngn > 0), "복구 후 NG Setup 재수립",
                               (f"{ngn}회, 복구 뒤 {float(L_['ngsetup_after_s']):.1f} s" if ngn > 0 and L_["ngsetup_after_s"] not in ("", "NA") else f"{ngn}회")
                               + f" (gNB 로그 SCTP 표지 {L_['sctp_events']})", f"FEEDER_LONG_RECOVER {env.get('FEEDER_LONG_RECOVER') or 90} s 대기",
                               "SCTP가 끊긴 뒤 복구되면 gNB가 SCTP를 다시 맺고 NG Setup을 다시 함", ph="n5",
                               brief="NG Setup 재수립" if ngn > 0 else "NG Setup 재수립 안 함"))
            pl_ = num(L_["ping_after_loss"]); clean = int(num(L_["ue_ctx_removed"]) or 0) > 0 or int(num(L_["ue_rrc_release"]) or 0) > 0
            okue = (pl_ == 0) or clean
            rows31.append(crow(mk(okue), "기존 UE 처리",
                               f"UE context 삭제 {L_['ue_ctx_removed']}, UE의 RRCRelease 수신 {L_['ue_rrc_release']}, 복구 뒤 ping 손실 {L_['ping_after_loss']}%",
                               "–", "세션 복구(복구 뒤 ping 정상) 또는 정의된 정리 동작(UE context 삭제·RRCRelease)", ph="n5",
                               brief="기존 UE " + ("세션 복구" if pl_ == 0 else "정리(해제)" if clean else "방치 (복구도 정리도 안 됨)")))
        elif not al:
            for it_, ex_ in (("복구 후 NG Setup 재수립", "SCTP가 끊긴 뒤 복구되면 gNB가 SCTP를 다시 맺고 NG Setup을 다시 함"),
                             ("기존 UE 처리", "세션 복구(복구 뒤 ping 정상) 또는 정의된 정리 동작(UE context 삭제·RRCRelease)")):
                rows31.append(crow("–", it_, "확인 불가: 단절 중 gNB 종료", "–", ex_, ph="n5", brief=f"{it_} 확인 불가 (gNB 종료)"))
        if al:
            rows31.append(crow(mk(L_["reattach_ok"] == "1"), "긴 단절 뒤 새 UE 접속", "성공" if L_["reattach_ok"] == "1" else "실패", "–",
                               "복구 뒤 새 접속이 정상", ph="n5", brief="긴 단절 뒤 새 UE 접속 " + ("성공" if L_["reattach_ok"] == "1" else "실패")))
        else:   # gNB가 죽으면 시도하지 않음 (옛 csv는 reattach_ok가 0으로 남아 있어도 미시행)
            rows31.append(crow("–", "긴 단절 뒤 새 UE 접속", "미시행: 단절 중 gNB 종료", "–", "복구 뒤 새 접속이 정상", ph="n5",
                               brief="긴 단절 뒤 새 UE 접속 미시행 (gNB 종료)"))
        long_box = (f"이번 시험: SCTP {lost_txt.replace(' 사이', '')}에 끊김 → gNB 종료" if lost and not al
                    else f"이번 시험: SCTP {lost_txt}에 끊김, NG Setup 재수립 {ngn}회" if lost
                    else "이번 시험: SCTP 끊김 전 gNB 종료" if not al else "이번 시험: 상한까지 안 끊김")
    if not FL and kept:
        rows31.append(crow("–", "긴 단절 (SCTP가 끊기는 경우)", f"미시험: {max(int(float(o['outage_s'])) for o in fo)} s까지는 SCTP 연결이 유지됨", "–",
                           "SCTP가 연결을 끊을 만큼 긴 단절에서 NG Setup 재수립·UE context 정리 동작은 n5c(FEEDER_LONG=1)로 시험", ph="n5", brief="긴 단절 미시험 (참고)"))
    mk31 = {r_["mark"] for r_ in rows31} - {"–"}
    res31 = "Fail" if "✗" in mk31 else ("Partial" if "△" in mk31 else "Pass")
    if not todo31 and "△" in mk31:
        todo31.append("긴 단절에서 SCTP가 끊기지 않음: FEEDER_LONG_MAX를 늘려 재시험")
    put(31, res31, "KEEP" if res31 == "Pass" else (("ADD" if add31 else "MODIFY") if res31 == "Fail" else ""), rows31,
        f"{RUN}: feeder_outage.csv, feeder_long.csv, data_n5b*_ping_cont.txt, data_n5c_ping_cont.txt"
        + (", gnb_n5c.log (SCTP_COMM_LOST·종료 원인)" if any(L_["gnb_alive"] != "1" for L_ in FL) else ""),
        "; ".join(todo31))
    V[31]["legend"] = [dict(title="이 TC가 보는 것", lines=NT31_SEE),
                       dict(title="feeder 단절과 복구", lines=[dict(svg=feeder_outage_svg([(o_, tot, l_ if l_ is not None else "?", "복구 직후 손실 " + str(pa) + "%")
                                                                                         for o_, tot, l_, pa in cont], long_box))])]
    V[31]["legend"].append(dict(title="요약: 표준 관점의 긴 feeder 단절 처리", lines=NT31_STD))
else:
    notrun(31, "n5 단절 시험 미시행")

# ---------- 코드 점검 기반 ----------
rows12, todo12 = nt12_rows()
if rows12:
    mk12 = {t["mark"] for t in rows12}
    put(12, "Fail" if "✗" in mk12 else ("Partial" if "△" in mk12 else "Pass"), "MODIFY" if "✗" in mk12 else ("" if "△" in mk12 else "KEEP"), rows12,
        "nt_code_scan.md, gnb_*.log ('TransmissionActionIndicator with Stop')", todo12)
    V[12]["legend"] = NT12_RULE
else:
    notrun(12, "정적 검색 결과 없음 (scan 다시 실행 필요)")
h17, ex17 = sc("NT-17")
c3c = next((c for c in cyc if c["tag"] == "n3c"), None)
def rss_seg(tag):   # n3 부하 구간의 gNB VmRSS (MB): 시작·끝·최대
    t_ = rd(f"data_{tag}_rss.txt") or ""; mk_ = rd(f"data_{tag}_marks.txt") or ""
    pts = [(float(a), int(b)) for a, b in re.findall(r"(?m)^([\d.]+) (\d+)$", t_)]
    if len(pts) < 5: return None
    ms_ = {k: float(v) for k, v in re.findall(r"(?m)^(\w+_(?:start|end)) ([\d.]+)", mk_)}
    t0 = min([v for k, v in ms_.items() if k.endswith("_start")], default=pts[0][0]); t1 = max([v for k, v in ms_.items() if k.endswith("_end")], default=pts[-1][0])
    sg = [p for p in pts if t0 <= p[0] <= t1] or pts
    return dict(start=sg[0][1] / 1024, end=sg[-1][1] / 1024, peak=max(p[1] for p in sg) / 1024, dur=sg[-1][0] - sg[0][0])
def nt17_extra():
    """NT-17 합격 기준 '즉시 해제'·'무한 대기/누수 없음'·부분 비활성: n3d(MAC debug)와 n3a·n3c 메모리"""
    out = []
    H = next(iter((kchk.get("harq_fbdis") or {}).values()), None)
    mask = env.get("n3d_mask", "")
    dis = None
    if mask and mask != "all":
        try: bits = int(mask, 16); dis = {i for i in range(32) if bits >> (31 - i) & 1}
        except ValueError: dis = None
    exp_r = "피드백을 끈 번호는 HARQ-ACK을 기다리지 않고 바로 다시 쓸 수 있음 (결과 슬롯 전에 재사용) → 번호가 모자라 송신이 멈추지 않음"
    if H:
        bp = {int(k): v for k, v in H["by_pid"].items()}; tmeth = H.get("method") == "T 기록"
        off = {k for k, v in bp.items() if v[2] and not v[3]}; on_ = {k for k, v in bp.items() if v[3] and not v[2]}
        mixed = {k for k, v in bp.items() if v[2] and v[3]}
        p_dis = sum(bp[k][0] for k in off); e_dis = sum(bp[k][1] for k in off)
        okr = e_dis > 0
        out.append(crow(("✓" if okr else ("✗" if p_dis >= 100 else "△")), f"피드백 끈 번호의 즉시 해제 (n3d, {H.get('method', 'MAC debug')})",
                        (f"DL 송신 중 비트맵상 끈 번호 {H['tx_fbdis']}건, 켠 번호 {H['tx_fben']}건 (전용 구성 적용 전 송신 포함)" if tmeth else
                         f"피드백 끈 송신 {H['tx_fbdis']}건 (HARQ-ACK 자리 없음 = PUCCH allocation −1), 켠 송신 {H['tx_fben']}건") +
                        f"\n끈 번호의 연속 송신 {p_dis}쌍 중 결과 시점(기준 {H['ref_slots']} slot = Koffset + 최소 k1) 전 재사용 {e_dis}건",
                        f"gnb_ntn_noharq.conf{'' if tmeth else ' + MAC debug'}, UDP DL {env.get('N3D_TIME', '?')} s", exp_r, ph="n3",
                        brief="피드백 끈 번호 즉시 재사용" if okr else "피드백 끈 번호도 결과 시점까지 붙잡음"))
        if dis is not None:
            used = set(bp); dis = dis & used if used else dis   # 구성에 있는 HARQ 번호만 (16개 구성이면 16번 이상 비트는 무의미)
            e_en = sum(bp[k][1] for k in on_); p_en = sum(bp[k][0] for k in on_)
            rb = (cfg.get("n3d_fbdis") or "").upper()
            match = (rb[:8] == mask.upper()[:8]) if tmeth else (off == dis and not mixed)
            out.append(crow(mk(match) if (rb if tmeth else (off or on_)) else "△", "부분 비활성: 비트맵대로 번호별 처리 (n3d)",
                            (f"비트맵 {mask}: RRC가 UE에 보낸 downlinkHARQ-FeedbackDisabled-r17 = {rb or '디코딩 없음'}"
                             "\n(T 기록에는 송신별 PUCCH 유무가 없어 스케줄 일치는 MAC debug(N3D_DEBUG=1)로만 확인)") if tmeth else
                            (f"비트맵 {mask}: 끈 번호 {len(dis)}개 → 스케줄러가 HARQ-ACK 자리 없이 보낸 번호 {sorted(off)}"
                             + (f"\n섞여 처리된 번호 {sorted(mixed)}" if mixed else "")),
                            f"OAI_TEST_HARQ_FB_MASK={mask}", "비트가 1인 번호만 HARQ-ACK 없이 보냄 (RRC 비트맵 = gNB 스케줄)", ph="n3",
                            brief="부분 비활성 비트맵대로 처리" if match else "비트맵과 스케줄 불일치"))
            out.append(crow(mk(e_en == 0) if p_en else "△", "피드백 켠 번호는 결과 뒤 재사용 (n3d 부분 비활성)",
                            f"켠 번호의 연속 송신 {p_en}쌍 중 " + (f"가장 이른 결과 시점({H['ref_slots']} slot) 전 재사용 {e_en}건" if tmeth else f"HARQ-ACK 슬롯 전 재사용 {e_en}건"),
                            f"OAI_TEST_HARQ_FB_MASK={mask}", "피드백을 켠 번호는 HARQ-ACK 슬롯이 지난 뒤에만 다시 씀 (켠·끈 번호가 섞여도 각자 규칙대로)", ph="n3",
                            brief="켠 번호 규칙 유지" if p_en and e_en == 0 else "켠 번호 조기 재사용"))
    elif "n3" in phases:
        out.append(crow("△", "피드백 끈 번호의 즉시 해제 (n3d)", "n3d 기록 없음 (" + (env.get("n3c_skip") or "N3D_TIME=0 또는 T 기록·MAC debug 없음") + ")",
                        "–", exp_r, ph="n3", brief="즉시 해제 확인 안 됨"))
    if mask == "all":
        out.append(crow("–", "부분 비활성 (일부 번호만 끔)", "미시행: 부분 비활성 훅(OAI_TEST_HARQ_FB_MASK)이 빌드에 없어 32개 전부 끈 구성만 시험 (disable_harq)",
                        "–", "켠·끈 번호가 섞인 운용에서 각자 규칙대로 동작 (./ntn_hooks.sh apply harqmask)", ph="n3", brief="부분 비활성 미시행 (훅 없음)"))
    ra_, rc_ = rss_seg("n3a"), rss_seg("n3d") or rss_seg("n3c")
    ctag = "n3d" if rss_seg("n3d") else "n3c"   # n3c는 RLF·재수립이 반복돼 UE context가 계속 새로 생김 → 피드백 끔 자체의 누수와 섞임
    if rc_:
        ga = (ra_["end"] - ra_["start"]) if ra_ else None; gc = rc_["end"] - rc_["start"]
        leak = ga is not None and gc - ga > max(20.0, 2 * max(ga, 1.0))
        out.append(crow(("✗" if leak else "✓") if ga is not None else "△", "부하 중 gNB 메모리 (누수)",
                        f"{ctag} VmRSS {rc_['start']:.0f} → {rc_['end']:.0f} MB (최대 {rc_['peak']:.0f}, {rc_['dur']:.0f} s)"
                        + ("" if ctag == "n3d" else " ← RLF·재수립 반복 포함")
                        + (f"\nn3a VmRSS {ra_['start']:.0f} → {ra_['end']:.0f} MB (최대 {ra_['peak']:.0f}) → 증가 차이 {gc - ga:+.0f} MB" if ra_ else "\nn3a 기록 없음 (비교 불가)"),
                        "RSS_SAMPLE=1 (1 s 간격 /proc VmRSS)", "피드백을 끈 구성에서 HARQ 버퍼가 풀리지 않아 메모리가 계속 느는 일 없음 (n3a 대비 증가 차이 20 MB 이하)"
                        "\n(NOTE) 20 s 부하라 느린 누수는 못 봄: 의심되면 N3_TIME을 늘려 재시험", ph="n3",
                        brief="메모리 누수 의심" if leak else ("메모리 증가 n3a와 비슷" if ga is not None else "메모리 비교 불가")))
    return out
def gstats(g, rn):   # gNB 통계 줄: DL rounds·BLER·MCS 추이, UL rounds
    t_ = rd(f"{g}.log") or rd(f"{g}.log.gz", True) or ""
    dl, ul, mcs, bler, umcs, usnr = None, None, [], [], [], []
    for m in re.finditer(r"UE " + rn + r": dlsch_rounds ([\d/]+), dlsch_errors \d+.*?BLER ([\d.]+) MCS \(\d\) (\d+)", t_):
        dl = [int(x) for x in m.group(1).split("/")]; bler.append(float(m.group(2))); mcs.append(int(m.group(3)))
    for m in re.finditer(r"UE " + rn + r": ulsch_rounds ([\d/]+).*?MCS \(\d\) (\d+) \(Qm (\d+).*?SNR ([\d.]+)", t_):
        ul = [int(x) for x in m.group(1).split("/")]; umcs.append((int(m.group(2)), int(m.group(3)))); usnr.append(float(m.group(4)))
    return dl, ul, mcs, bler, umcs, usnr
if c3c and c3c.get("attach_ok") == "1":
    dl3, ul3, mcs3, bler3, um3, us3 = gstats(c3c.get("gnb") or "gnb_n3c", c3c.get("rnti") or "")
    c3a = next((c for c in cyc if c["tag"] == "n3a"), None)
    um_a = gstats(c3a.get("gnb") or "gnb_n3a", c3a.get("rnti") or "")[4] if c3a else []
    ulmx = max(um3, key=lambda x: (x[1], x[0])) if um3 else None; snr_m = st.median(us3) if us3 else None
    QAM = {2: "QPSK", 4: "16QAM", 6: "64QAM", 8: "256QAM"}
    qn = QAM.get(ulmx[1], f"Qm {ulmx[1]}") if ulmx else "?"
    # disable_harq이면 gNB가 UL HARQ 처리(오류 집계·BLER 갱신)를 건너뛰어 UL 링크 adaptation이 근거를 잃는다 → MCS가 최대로 오르면 CRC 실패가 조용히 손실됨
    ULD = js("obs/ul_delivery.json", {}) or {}
    dlv3, dlva = (ULD.get("n3c") or {}).get("ratio"), (ULD.get("n3a") or {}).get("ratio")
    # 전달률이 100%를 넘으면(gNB 수신 > UE 생성) UE 쪽 캡처(ue_*_mac.pcap)가 일부만 기록된 것 → 같은 방식의 n3c 값도 믿을 수 없어 판정에 쓰지 않음
    dlv_raw = (dlv3, dlva)
    if (dlv3 is not None and dlv3 > 1.05) or (dlva is not None and dlva > 1.05): dlv3 = dlva = None
    # UL 손실 판단: 전달률이 있으면 그것으로 (n3a 대비 크게 낮음), 없으면 MCS·SNR 정황으로
    ul_hi = (dlv3 is not None and dlv3 < 0.8 and (dlva is None or dlv3 < dlva - 0.1)) if dlv3 is not None else \
            (bool(ulmx) and ulmx[1] >= 8 and snr_m is not None and snr_m < 25)
    dlv_txt = (f"; UL 전달률(gNB 수신/UE 생성) n3c {dlv3:.0%}" + (f" · n3a {dlva:.0%}" if dlva is not None else "")) if dlv3 is not None else ""
    # 상향 손실의 직접 증거: TCP UL 처리율 (iperf 받는 쪽 값: gNB MAC 통계·UE 캡처와 무관)
    #   disable_harq이면 gNB가 handle_nr_ul_harq에서 PUSCH 결과를 보지 않아 ulsch_errors·DTX가 늘 0 → MAC 통계로는 손실이 안 보임
    tu3, tua = thr("n3c", "tcp_ul"), thr("n3a", "tcp_ul")
    tratio = (tu3[0] / tua[0]) if tu3 and tua and tua[0] else None
    tcp_bad = tratio is not None and tratio < 0.5
    def udp_rx(tag):   # UDP UL 받는 쪽 값 (iperf가 sum_received를 줄 때만; sum은 보내는 쪽이라 손실이 안 보임)
        try:
            e = json.loads(rd(f"data_{tag}_udp_ul.json"))["end"]; r_ = e.get("sum_received")
            return (r_["bits_per_second"] / 1e6, (e.get("sum_sent") or e.get("sum") or {}).get("bits_per_second", 0) / 1e6) if r_ else None
        except Exception: return None
    uu3 = udp_rx("n3c")
    if dlv3 is None and tratio is not None:   # 캡처 전달률이 무효·없음 → TCP 비율로 상향 손실 판단
        ul_hi = tcp_bad
        dlv_txt = f"; TCP UL n3c {tu3[0]:.2f} Mbps (TCP 재전송 {tu3[1]}) · n3a {tua[0]:.2f} Mbps → {tratio:.0%}"
    fb = cfg.get("n3c_fbdis", "")
    dl_rtx = sum(dl3[1:]) if dl3 else None; ul_rtx = sum(ul3[1:]) if ul3 else None
    ue_ab = c3c.get("ue_exit", "") not in ("", "-")
    ut3 = rd("ue_n3c.log") or rd("ue_n3c.log.gz", True) or ""
    def rlf_chain(t, gap=3.0):
        """UE 로그의 RLC 최대 재전송(→ RLF)을 연쇄로 묶음: 앞 끊김에서 gap 초 안에 다시 끊기면 같은 사건 (재수립 직후 또 끊긴 것)
        → dict(n 끊김 수, ev 사건 수, first UE 기동 뒤 첫 끊김 s, longest 가장 긴 연쇄의 끊김 수, gaps 연쇄 안 간격, held 마지막 끊김 뒤 UE 정지까지 s)"""
        ts = [float(m) for m in re.findall(r"^(\d+\.\d+) .*RLC reached max retransmissions", t, re.M)]
        t0 = re.search(r"^(\d+\.\d+) ", t, re.M); tl = re.findall(r"^(\d+\.\d+) ", t[-20000:], re.M)
        if not ts:
            return dict(n=0, ev=0)
        ev, gaps = [[ts[0]]], []
        for a, b in zip(ts, ts[1:]):
            (ev[-1].append(b), gaps.append(b - a)) if b - a <= gap else ev.append([b])
        return dict(n=len(ts), ev=len(ev), longest=max(map(len, ev)), gaps=gaps,
                    first=ts[0] - float(t0.group(1)) if t0 else None, held=float(tl[-1]) - ts[-1] if tl else None)
    INTERMIT17 = ("\n(NOTE) 간헐적: 같은 빌드·같은 설정에서도 끊김 횟수와 연쇄 길이가 실행마다 크게 달라짐 (재수립 직후 다시 끊기면 수십 회가 됨)"
                  " → 비교는 '끊김이 있었나'와 사건 수로, 한 번의 횟수로 판단하지 말 것")
    INTERMIT18 = ("\n(NOTE) 간헐적: 같은 빌드·같은 설정에서도 끊기기도 하고 유지되기도 함 → 한 번의 결과로 판단하지 말 것"
                  " (끊김 여부는 NT-17 상향 결함이 SRB1 손실로 이어지느냐의 타이밍에 달림)")
    def chain_txt(c):
        """'끊김 사건 1회 (연쇄 30회, 0.5~1.1 s 간격) · 첫 끊김 UE 기동 27.0 s 뒤 · 마지막 끊김 뒤 37 s 유지'"""
        if not c["n"]:
            return ""
        s_ = f"끊김 사건 {c['ev']}회" + (f" (연쇄: 한 사건에 최대 {c['longest']}번 끊김, {min(c['gaps']):.1f}{'' if f"{min(c['gaps']):.1f}" == f"{max(c['gaps']):.1f}" else f"~{max(c['gaps']):.1f}"} s 간격)" if c["longest"] > 1 else "")
        if c.get("first") is not None: s_ += f" · 첫 끊김 UE 기동 {c['first']:.1f} s 뒤"
        if c.get("held") is not None: s_ += f" · 마지막 끊김 뒤 {c['held']:.0f} s 유지 (UE 정지까지)"
        return s_
    reest = ut3.count("Received RRCReestablishment")      # 재수립 = RLF 뒤 복구. 38.331 5.3.7.2: 재수립 시작 때 UE는 spCellConfig(피드백 비활성 비트맵 포함)를 해제
    skipped = ut3.count("skipping DLSCH ACK/NACK")
    rlcmax = ut3.count("RLC reached max retransmissions")   # UE 송신 RLC AM이 최대 재전송 → RLF → 재수립
    rlcwho = collections.Counter(re.findall(r"max RETX reached on ((?:SRB|DRB) \d+)", ut3))
    ch3 = rlf_chain(ut3)
    # NT-17: HARQ 피드백 비활성 동작 (n3c, gnb_ntn_noharq.conf). 하향 피드백만 꺼지고 상향은 그대로여야 함
    um_a_max = max(um_a)[0] if um_a else None
    mcs_hi = bool(ulmx) and um_a_max is not None and ulmx[0] > um_a_max      # 피드백 켠 n3a보다 높이 오름
    med_c = (lambda v: f"{st.median(v):g}" if v else "?")([m for m, _ in um3]); med_a = (lambda v: f"{st.median(v):g}" if v else "?")([m for m, _ in um_a])
    dlv_bad = dlv3 is not None and dlv3 < 0.8 and (dlva is None or dlv3 < dlva - 0.1)
    loss_bad = dlv_bad or tcp_bad
    pc = lambda v: f"{v * 100:.0f}%" if v is not None else "?"
    rows17 = [
        crow(mk(bool(fb)), "RRC의 HARQ 피드백 비활성 구성",
             f"downlinkHARQ-FeedbackDisabled-r17 " + (f"비트맵 {fb}" if fb not in ("", "present") else ("있음" if fb else "없음")),
             "gnb_ntn_noharq.conf (n3c)", "RRC로 HARQ 번호별 피드백 비활성 비트맵을 알림 (비트 1 = 그 번호는 HARQ-ACK을 보내지 않음)", ph="n3",
             brief="피드백 비활성 구성 있음" if fb else "피드백 비활성 구성 없음"),
        crow("✓" if skipped else "△", "UE의 하향 HARQ-ACK", f"UE 로그 'skipping DLSCH ACK/NACK' {skipped}건", "–",
             "비활성 번호의 HARQ-ACK을 보내지 않음", ph="n3",
             brief="UE가 하향 HARQ-ACK 생략" if skipped else "UE 하향 HARQ-ACK 생략 흔적 없음"),
        crow(mk(dl_rtx == 0), "gNB 하향 HARQ 재전송",
             f"{dl_rtx if dl_rtx is not None else '?'}건 (dlsch_rounds {'/'.join(map(str, dl3)) if dl3 else '?'})", "–",
             "없음 (첫 전송 round 0만)", ph="n3",
             brief="하향 HARQ 재전송 없음" if dl_rtx == 0 else f"하향 HARQ 재전송 {dl_rtx}건"),
        crow(("✗" if mcs_hi and ul_hi else "✓") if ulmx else "△", "상향 링크 adaptation (UL MCS)",
             (f"UL MCS 중앙값 n3c {med_c} · n3a {med_a}, 최대 n3c {ulmx[0]}({qn}) · n3a {um_a_max if um_a_max is not None else '?'}"
              f"\nPUSCH SNR 중앙값 {snr_m:.1f} dB"
              + ("\n→ gNB가 PUSCH 복호 실패를 반영하지 않아 MCS가 내려오지 않음" if mcs_hi and ul_hi else "")) if ulmx else "UL MCS 통계 없음",
             "n3a(피드백 켬)와 같은 부하",
             "PUSCH 복호에 실패하면 gNB가 MCS를 낮추고 재전송을 시켜, SNR이 받쳐 주는 MCS 근처에 머묾 (하향 피드백을 꺼도 n3a처럼)", ph="n3",
             brief=(f"UL MCS {ulmx[0]}까지 과상승 (n3a {um_a_max})" if mcs_hi and ul_hi else "상향 링크 adaptation 정상") if ulmx else "UL MCS 통계 없음"),
        (crow("✗" if tcp_bad else "✓", "상향 데이터 전달 (TCP UL)",
             f"TCP UL 받음 n3c {tu3[0]:.2f} Mbps (TCP 재전송 {tu3[1]}) · n3a {tua[0]:.2f} Mbps (재전송 {tua[1]}) → n3c/n3a {tratio:.0%}"
             + (f"\nUDP UL 받음 n3c {uu3[0]:.2f} / 보냄 {uu3[1]:.2f} Mbps" if uu3 else "")
             + (f"\n참고: UE 캡처 기반 전달률 n3c {pc(dlv3)} · n3a {pc(dlva)}" if dlv3 is not None else
                (f"\n참고: UE 캡처 기반 전달률은 측정 무효 (n3c {pc(dlv_raw[0])} · n3a {pc(dlv_raw[1])})" if dlv_raw[0] is not None else "")),
             "TCP UL (n3a와 같은 부하)",
             "n3a(피드백 켬)와 비슷하게 전달: TCP UL 처리율이 n3a의 절반 이상"
             "\n(NOTE) iperf 받는 쪽 값이라 gNB MAC 통계·UE 캡처와 상관없음. disable_harq이면 MAC의 ulsch_errors·DTX는 세지 않아 손실이 있어도 0으로 보임"
             "\n(NOTE) 낮은 원인은 PUSCH 실패(재전송 없이 사라짐)만이 아닐 수 있음: 상향 grant를 제때 못 주면(gNB 통계 CCE fail) 처리율이 떨어지고 TCP 재전송도 늘어남 → n3a와 함께 볼 것",
             ph="n3", brief=f"TCP UL n3c {tu3[0]:.2f} Mbps (n3a의 {tratio:.0%})")
         if tratio is not None else
         crow(("✗" if dlv_bad else "✓") if dlv3 is not None else ("–" if dlv_raw[0] is not None else "△"), "상향 데이터 전달률",
             f"UL 전달률 n3c {pc(dlv3)} (cf. n3a {pc(dlva)})\n전달률 = gNB가 받은 상향 데이터 ÷ UE가 보낸 상향 데이터" if dlv3 is not None else
             (f"측정 무효: n3c {pc(dlv_raw[0])} · n3a {pc(dlv_raw[1])}\n100%를 넘는 값이 있어 UE 쪽 캡처(ue_*_mac.pcap)가 일부만 기록된 것으로 보임 → 같은 방식의 n3c 값도 믿을 수 없어 판정에 쓰지 않음"
              if dlv_raw[0] is not None else "측정 없음 (obs/ul_delivery.json)"),
             "UDP UL 고정 송신", "n3a(피드백 켬)와 비슷하게 거의 다 전달 (PUSCH가 조용히 사라지지 않음)", ph="n3",
             brief=(f"UL 전달률 {pc(dlv3)} (n3a {pc(dlva)})" if dlv3 is not None else ("UL 전달률 측정 무효 (UE 캡처 누락)" if dlv_raw[0] is not None else "UL 전달률 측정 없음")))),
        crow("✗" if (rlcmax or reest or ue_ab) else "✓", "부하 중 연결 유지",
             ((f"연결 끊김: RLC 최대 재전송 도달 {rlcmax}회" + (f" ({', '.join(f'{k} {v}회' for k, v in rlcwho.items())})" if rlcwho else "")
               + f" → 무선 링크 실패(RLF) → RRC 재수립 {reest}회" + (f"\n{chain_txt(ch3)}" if ch3["n"] else "")) if (rlcmax or reest) else "연결 유지 (RLF·재수립 0회)")
             + (f"\nUE 중단: {c3c.get('ue_exit')}" if ue_ab else ""),
             "UDP·TCP 부하 (n3과 같음)",
             "부하가 끝날 때까지 연결이 끊기지 않음"
             + (("\n(NOTE) 원인: " + (f"SNR {snr_m:.1f} dB로는 복호할 수 없는 MCS {ulmx[0]}로 계속 보내 " if ulmx and snr_m is not None else "")
                 + "PUSCH가 복호에 실패했고, gNB가 실패를 무시해 재전송도 없이 상향 데이터가 사라짐" + (f"(UL 전달률 {pc(dlv3)})" if dlv3 is not None else "")
                 + ". 그 안의 RRC 제어 메시지(SRB1)를 RLC가 최대 재전송까지 다시 보내도 끝내 전달하지 못함") if (mcs_hi or loss_bad) and (rlcmax or reest) else "")
             + ("\n(NOTE) 연결은 유지되나 상향 전달이 n3a보다 크게 낮음 (위 '상향 데이터 전달'): RLF까지 가지 않았을 뿐 상향 결함은 그대로" if loss_bad and not (rlcmax or reest) else "")
             + (INTERMIT17 if ch3["n"] else "")
             + ("\n(NOTE) 재수립하면 UE는 피드백 끄기 설정을 버리고 HARQ 피드백을 다시 켬(38.331 5.3.7.2): 재수립 뒤 구간은 피드백이 켜진 채로 동작한 결과" if reest else ""),
             ph="n3", brief=(f"부하 중 연결 끊김 (사건 {ch3['ev'] or 1}회, RLF {max(rlcmax, reest)}회)" if (rlcmax or reest) else ("UE 중단" if ue_ab else "부하 중 연결 유지"))),
        crow("–", "참고: gNB 상향 HARQ 재전송 통계", f"{ul_rtx if ul_rtx is not None else '?'}건 (ulsch_rounds {'/'.join(map(str, ul3)) if ul3 else '?'})", "–",
             "(NOTE) OAI는 disable_harq이면 상향 HARQ 처리(handle_nr_ul_harq)를 건너뛰어 실패가 통계에 잡히지 않음 → 그래서 0"
             "\n(NOTE) 같은 함수에서 세는 ulsch_errors·ulsch_DTX도 0으로 보임: 0은 '실패 없음'이 아니라 '세지 않음' (손실은 위 TCP UL로 확인)", ph="n3",
             brief="상향 HARQ 재전송 통계 (참고)")]
    rows17 += nt17_extra()
    mk17 = {t["mark"] for t in rows17}
    put(17, "Fail" if "✗" in mk17 else ("Partial" if "△" in mk17 else "Pass"), "MODIFY" if "✗" in mk17 else "KEEP", rows17,
        f"{RUN}: gnb_n3c.log, ue_n3c.log, obs/gnb_n3c_rrc_full.txt.gz, obs/ul_delivery.json",
        "L2(gNB MAC) 수정: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c"
        if (mcs_hi and ul_hi) or dlv_bad else "")
    cmp = harq_off_cmp(dict(skipped=skipped, dl_rtx=dl_rtx, ul_bad=bool(mcs_hi and ul_hi) or dlv_bad, ulmcs=ulmx[0] if ulmx else None,
                            rlf=bool(rlcmax or reest), med_a=med_a))
    V[17]["legend"] = [dict(title="실측과 기대 동작", lines=[cmp])] + NT17_RULE
    if (mcs_hi and ul_hi) or dlv_bad:   # 수정 방향 상자 (대시보드: 근거 파일 위, 바탕색). 지금 코드·L1 확인은 실행 때 그 OAI 소스에서 읽은 oai_disable_harq.json
        DH = js("oai_disable_harq.json", None)
        dtag = (DH or {}).get("tag") or env.get("oai_tag") or "?"
        blk = {b_["func"]: b_ for b_ in (DH or {}).get("ulsch", [])}
        pp = blk.get("post_process_ulsch")
        l1h = (DH or {}).get("l1")
        l1_line = ("L1(openair1)은 고칠 것 없음: disable_harq를 쓰는 곳이 없음 (이 실행의 OAI " + dtag + " 소스에서 찾음)" if l1h == [] else
                   f"L1(openair1)에도 disable_harq를 쓰는 곳 {len(l1h)}곳 → 함께 확인: " + "; ".join(l1h[:3]) if l1h else
                   "L1(openair1) 확인 안 됨: 이 실행에 oai_disable_harq.json 없음 (기능 추가 전 실행)")
        pp_code = ("\n".join(" " + l for l in pp["code"].splitlines()) if pp else
                   "   if (cell->radio_config.disable_harq) {\n     finish_nr_ul_harq(sched_ctrl, harq_id);\n   } else {\n"
                   "     add_tail_nr_list(&sched_ctrl->feedback_ul_harq, harq_id);\n     cur_harq->feedback_slot = sched_pusch->slot;\n     cur_harq->is_waiting = true;\n   }")
        V[17]["fix"] = dict(
            title="수정 방향 — gNB MAC (L2)", file="openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c",
            lines=["① handle_nr_ul_harq(): disable_harq이면 PUSCH CRC 결과를 보지 않고 바로 return → 복호 실패가 오류·UL BLER에 잡히지 않아 상향 MCS가 최대"
                   + (f"({ulmx[0]})" if ulmx else "") + "까지 오름 ← 고칠 곳",
                   "② post_process_ulsch(): disable_harq이면 상향 HARQ 번호를 PUSCH 결과를 기다리지 않고 스케줄 직후 바로 반납(finish_nr_ul_harq) "
                   "→ 재전송이 일어나지 않음. 실패한 PUSCH는 MAC에서 조용히 사라지고 RLC 재전송에만 기대게 되어, 결국 RLC 최대 재전송 → RLF",
                   "②는 그대로 둠: 위성 RTT 동안 HARQ 번호가 결과를 기다리며 묶이면 번호가 모자라 송신이 멈춤 (하향 피드백을 끄는 이유와 같음). "
                   "①을 고쳐 MCS가 SNR에 맞게 내려오면 복호 실패 자체가 드물어져 RLC 재전송으로 충분. ①만 고친 뒤에도 RLF가 남으면 그때 ②의 상향 재전송을 살리는 것을 검토",
                   "고칠 내용: ①만 — 하향 HARQ 피드백 끄기(disable_harq)와 상향 처리를 분리해, 상향 재전송은 하지 않더라도 CRC 실패는 오류·BLER 통계에 넣어 상향 링크 adaptation 유지",
                   l1_line],
            code=("@@ ① handle_nr_ul_harq() — 수정안\n"
                  " static void handle_nr_ul_harq(nr_cell_sched_t *cell, NR_UE_info_t *UE, rnti_t rnti, int crc_harq_id, bool crc_status)\n"
                  " {\n"
                  "   if (cell->radio_config.disable_harq) {\n"
                  "-    LOG_D(NR_MAC, \"skipping UL feedback handling as HARQ is disabled\\n\");\n"
                  "+    /* disable_harq는 하향 HARQ 피드백만 끔. 상향 HARQ 번호는 이미 반납했지만(post_process_ulsch)\n"
                  "+     * CRC 결과는 링크 adaptation에 필요 → 복호 실패를 오류·BLER 통계에 넣음 (재전송은 하지 않음) */\n"
                  "+    if (crc_status) {                  /* ※ 확인 1 */\n"
                  "+      UE->mac_stats.ul.errors++;\n"
                  "+      UE->mac_stats.ul.rounds[1]++;    /* ※ 확인 2 */\n"
                  "+    }\n"
                  "     return;\n"
                  "   }\n"
                  "@@ ② post_process_ulsch() — 지금 코드, 그대로 둠\n" + pp_code),
            note="빌드 전 확인 ① crc_status의 뜻: 이 함수 아래쪽에서 crc_status가 참일 때 재전송·abort로 가면 참 = 복호 실패 (반대면 조건을 !crc_status로). "
                 "② UL BLER 계산이 읽는 값: ul.rounds[] 차이로 BLER을 내면 rounds[1]++로 '재전송 1회'와 같게 셈, errors를 읽으면 rounds[1]++은 빼도 됨. "
                 + (f"②의 지금 코드는 이 실행의 OAI {dtag}에서 읽음. " if pp else "②의 코드는 2026.w35 발췌 (이 실행에 oai_disable_harq.json 없음). ")
                 + "수정 뒤 n3c 회차로 UL MCS가 n3a 근처로 내려오고 RLF가 사라지는지 확인")
    # NT-18: 피드백 비활성 → RLC AM 재전송 위임
    a_, c_ = {k: thr("n3a", k) for k in ("udp_dl", "tcp_dl")}, {k: thr("n3c", k) for k in ("udp_dl", "tcp_dl")}
    tok = bool(c_["tcp_dl"]) and c_["tcp_dl"][0] > 0
    n8f = next((r for r in rows("n8_result.csv") if r.get("kind") == "noharq_reorder"), None)
    n8r_ = next((r for r in rows("n8_result.csv") if r.get("kind") == "reorder"), None)
    if n8f and n8f.get("attach_ok") == "1":   # NT-18 본 시험: 피드백 끔 + 손실 주입 (n8f)
        uf_ = rd("ue_n8f.log") or rd("ue_n8f.log.gz", True) or ""
        rmx = uf_.count("RLC reached max retransmissions"); rre = uf_.count("Received RRCReestablishment")
        who8 = collections.Counter(re.findall(r"max RETX reached on ((?:SRB|DRB) \d+)", uf_))
        ch8 = rlf_chain(uf_)
        drp = int(n8f.get("drops") or 0); lost = num(n8f.get("lost_pct")); ooo = num(n8f.get("out_of_order"))
        dl_ok = drp > 0 and lost is not None and lost < 1 and not ooo   # 하향 RLC 위임 자체는 성공
        ok18 = dl_ok and not rmx and not rre
        rows18 = [crow(("✓" if dl_ok else "✗") if drp else "△", "하향: 버린 PDU를 RLC AM 재전송으로 복구 (n8f: 피드백 끔 + PDU 버림)",
                       f"UE RLC가 버린 DL 데이터 PDU {drp}개, UDP DL {n8f.get('udp_mbps') or '?'} Mbps (wall), 손실 {lost if lost is not None else '?'}%, 순서 뒤바뀜 {n8f.get('out_of_order') or '?'}",
                       f"gnb_ntn_noharq.conf + OAI_TEST_RLC_RX_DROP={env.get('N8_DROP', '?')}",
                       "HARQ 재전송 없이도 버려진 PDU를 RLC AM이 되살림: 손실 1% 미만, 순서 뒤바뀜 0", ph="n8",
                       brief="하향 RLC 위임 동작" if dl_ok else "하향 RLC 복구 실패")]
        if rmx or rre:
            rows18.append(crow("✗", "연결 유지 (n8f) [원인 NT-17]",
                       f"UE RLC 최대 재전송 {rmx}회 ({', '.join(f'{k} {v}회' for k, v in who8.items()) or '베어러 미상'}), RRC 재수립 {rre}회"
                       + (f"\n{chain_txt(ch8)}" if ch8["n"] else "")
                       + "\n→ UE 송신(상향) RLC가 최대 재전송에 도달: 하향 위임이 아니라 상향 HARQ 결함(NT-17)으로 끊김",
                       "gnb_ntn_noharq.conf (상향 HARQ도 꺼짐)", "피드백을 끈 구성에서도 RLF 없이 연결 유지"
                       "\n(NOTE) disable_harq가 상향 HARQ까지 꺼서 상향 손실을 RLC만 메워야 함 → NT-17 수정 뒤 재시험" + INTERMIT18, ph="n8",
                       brief="상향 결함(NT-17)으로 RLF"))
        else:   # RLF 없음: 연결 유지도 행으로 보여 줌 (상향 결함은 NT-17에 그대로 있으나 이 실행에서는 최대 재전송까지 가지 않음)
            rows18.append(crow("✓", "연결 유지 (n8f)", "RLC 최대 재전송·RRC 재수립 0회",
                       "gnb_ntn_noharq.conf (상향 HARQ 처리도 생략됨, NT-17)", "피드백을 끈 구성에서도 RLF 없이 연결 유지"
                       "\n(NOTE) 상향 HARQ 결함(NT-17)은 코드에 그대로: 상향으로 가는 STATUS·SRB1이 사라져도 이번 실행에서는 RLC 재전송이 최대치 전에 메움" + INTERMIT18, ph="n8",
                       brief="n8f 연결 유지"))
        if n8r_: rows18.append(crow("–", "참고: 피드백 켠 같은 시험 (n8r)", f"버린 PDU {n8r_.get('drops')}개, 손실 {n8r_.get('lost_pct')}%, 순서 뒤바뀜 {n8r_.get('out_of_order')}", "gnb_ntn.conf", "–", ph="n8", brief="피드백 켠 대조 (참고)"))
        if rlcmax: rows18.append(crow("–", "참고: n3c 부하 시험", f"RLC 최대 재전송 {rlcmax}회 → RLF ({chain_txt(ch3).split(' · ')[0]}, 원인 NT-17: UL MCS 과상승, RLC 위임과 별개)", "–", "–", ph="n3", brief="n3c RLF는 NT-17 결함 (참고)"))
        res18 = ("Pass" if ok18 else ("Partial" if dl_ok else "Fail")) if drp else "확인 필요"
        put(18, res18, {"Pass": "KEEP", "Fail": "MODIFY"}.get(res18, ""), rows18, f"{RUN}: n8_result.csv (n8f), ue_n8f.log",
            "NT-17(상향 HARQ) 수정 뒤 n8f 재시험" if res18 == "Partial" else "")
    elif n8r_ and n8r_.get("attach_ok") == "1" and int(n8r_.get("drops") or 0) > 0:   # n8f 없음: n8r(피드백 켬)로 RLC 복구 기능만 확인 → Partial
        lr = num(n8r_.get("lost_pct")); okr = lr is not None and lr < 1
        rows18 = [crow(mk(okr), "RLC AM 복구 기능 (n8r: 피드백 켬 + PDU 버림)",
                       f"UE RLC가 버린 DL 데이터 PDU {n8r_.get('drops')}개, 손실 {n8r_.get('lost_pct')}%, 순서 뒤바뀜 {n8r_.get('out_of_order')}",
                       f"gnb_ntn.conf + OAI_TEST_RLC_RX_DROP={env.get('N8_DROP', '?')}",
                       "버림은 HARQ 성공 뒤 RLC 수신 단계라 HARQ로는 메울 수 없는 손실 → RLC AM 재전송이 메움", ph="n8",
                       brief="RLC AM 복구 기능 확인" if okr else "RLC AM 복구 실패"),
                  crow("△", "피드백 끈 구성에서의 복구 (n8f)", "미시험 (n8f 없음: run n8, N8F=1, 피드백 끈 사본 필요)", "gnb_ntn_noharq.conf + 같은 버림",
                       "피드백을 끈 실제 운용 구성에서도 손실 1% 미만, RLF 없음"
                       "\n(NOTE) RLC STATUS가 실리는 상향에 NT-17 결함(UL MCS 과상승)이 있어 n8r 결과만으로는 단정할 수 없음", ph="n8", brief="피드백 끈 구성 미시험")]
        if rlcmax: rows18.append(crow("–", "참고: n3c 부하 시험", f"RLC 최대 재전송 {rlcmax}회 → RLF ({chain_txt(ch3).split(' · ')[0]}, 손실 주입 시험이 아니라 NT-17 결함의 결과)", "–", "–", ph="n3", brief="n3c RLF는 NT-17 결함 (참고)"))
        put(18, "Partial" if okr else "Fail", "KEEP" if okr else "MODIFY", rows18, f"{RUN}: n8_result.csv (n8r), ue_n3c.log", "n8f(피드백 끔 + PDU 버림)로 실제 운용 구성 확인")
    elif rlcmax:   # 손실 주입 시험(n8f·n8r)이 없고 n3c가 NT-17 결함으로 끊김 → 사전조건(NT-17 통과) 미충족
        rows18 = [crow("–", "선행 항목", "NT-17 Fail: n3c 부하에서 UL MCS 과상승으로 연결이 끊겨 RLC 위임 자체를 볼 수 없음", "–", "선행 항목이 통과해야 시험 가능",
                       ph="n3", brief="선행 미충족: NT-17"),
                  crow("–", "참고: n3c에서 본 것", f"UE RLC AM 최대 재전송 {rlcmax}회 ({', '.join(f'{k} {v}회' for k, v in rlcwho.items()) or '베어러 미상'}) → RLF·RRC 재수립",
                       "–", "(NOTE) 손실을 일부러 넣은 시험이 아니라 NT-17 결함의 결과. 하향은 n8f(피드백 끔 + PDU 버림)로 지금도 시험 가능", ph="n3", brief="n3c RLF (NT-17 결함, 참고)")]
        put(18, "Blocked", "", rows18, f"{RUN}: ue_n3c.log", "n8f 회차(run n8, pdcp 훅)로 하향 RLC 위임 시험; 상향은 NT-17 수정 뒤")
    elif ue_ab and not tok:
        put(18, "Blocked", "", [crow("△", "부하 시험", f"NT-17 회차(n3c)에서 UE 중단으로 미완료 ({c3c.get('ue_exit')})", "–",
                                     "피드백 없이 부하를 끝까지 보내며 RLC 재전송 관찰", ph="n3")], f"{RUN}: ue_n3c.log")
    else:
        rows18 = [crow(mk(tok), "피드백 없이 TCP DL 처리",
                       f"TCP DL {c_['tcp_dl'][0]:.1f} Mbps (wall), TCP 재전송 {c_['tcp_dl'][1]}" if c_["tcp_dl"] else "TCP DL 결과 없음", "TCP 제한 없음 20 s",
                       "HARQ 재전송 없이도 RLC가 손실을 메워 TCP가 동작", ph="n3"),
                  crow("△", "RLC AM 재전송 실측", "rfsim 채널(잡음 −100 dB)은 블록 오류가 거의 없어 RLC 재전송이 일어나지 않음", "–",
                       "잡음을 넣은 회차에서 RLC AM 재전송으로 복구되는지 확인", ph="n3", brief="RLC 재전송 실측 불가 (오류 없음)"),
                  crow("–", "참고: n3a(HARQ 켬)와 비교",
                       (f"TCP DL n3c {c_['tcp_dl'][0]:.1f} · n3a {a_['tcp_dl'][0]:.1f} Mbps" if c_["tcp_dl"] and a_["tcp_dl"] else "TCP 비교 없음")
                       + f"\nUDP DL 손실 n3c {format(c_['udp_dl'][1], '.2f') if c_['udp_dl'] else '?'}% · n3a {format(a_['udp_dl'][1], '.2f') if a_['udp_dl'] else '?'}%",
                       "–", "–", ph="n3", brief="n3a와 처리율 비교 (참고)")]
        put(18, "Partial" if tok else "Fail", "KEEP" if tok else "MODIFY", rows18, f"{RUN}: data_n3c_*.json, data_n3a_*.json")
    if 18 in V: V[18]["legend"] = NT18_RULE
    med = st.median(mcs3) if mcs3 else None
    ul_hi = ul_hi and rlcmax > 0   # 링크가 실제로 끊긴 경우에만 (HARQ 켠 n3a도 TCP UL 중엔 Qm 8까지 오름)
    rows37 = []
    if ul_hi:
        rows37.append(crow("✗", "UL MCS (피드백 끔)", f"UL MCS가 {ulmx[0]}({qn})까지 오름 (SNR 중앙값 {snr_m:.1f} dB)" + (f"\n결과: {dlv_txt.lstrip('; ')}" if dlv_txt else "") + "\n→ SRB1 RLC 최대 재전송 → RLF",
                           "disable_harq (n3c)",
                           "MCS가 발산하거나 최저값에 고착되지 않음. UL은 피드백을 꺼도 gNB가 PUSCH CRC로 오류를 알 수 있으므로 BLER 갱신을 계속해야 함"
                           "\n(NOTE) 원인은 NT-17과 같음 (disable_harq에서 UL HARQ 처리 생략). 코드 수정은 NT-17(MODIFY)에서 함께 처리",
                           ph="n3", brief=f"UL MCS {ulmx[0]}({qn})까지 발산 → RLF (원인·수정 NT-17)"))
    rows37 += [crow("–", "DL MCS (피드백 끔)", f"통계 {len(mcs3)}회: 최소 {min(mcs3) if mcs3 else '?'} · 중앙값 {med if med is not None else '?'} · 최대 {max(mcs3) if mcs3 else '?'} · 마지막 {mcs3[-1] if mcs3 else '?'}"
                    f"\nBLER 표시값 {sorted(set(bler3))[:6] if bler3 else '?'}\n정책이 없어 마지막 값에 머묾", "disable_harq (n3c)",
                    "피드백이 꺼진 DL 프로세스의 MCS는 정한 정책(고정값 또는 상한)대로 정해짐. 오류를 알 수 없는 상태로 마지막 값에 머물거나 최고값으로 올라가지 않음"
                    "\n(NOTE) rfsim은 채널 오류가 없어 높은 MCS에서도 문제가 드러나지 않으므로 판정하지 않음 (그림 아래 설명)", ph="n3", brief="DL MCS 마지막 값에 머묾 (참고)"),
               crow("✗", "고정 MCS·반복 정책", "정책 없음, 구현 없음 → 정책을 적용해 결과를 확인하는 시험을 할 수 없음"
                    "\nMCS 상한·하한 설정은 있으나 모든 HARQ 프로세스에 똑같이 걸림 (피드백이 꺼진 프로세스만 따로 정할 수 없음)"
                    "\nPDSCH 반복 전송은 gNB에 구현 없음 (아래 '참고: 기존 수단')", "–",
                    "피드백이 꺼진 DL 프로세스는 정한 고정 MCS(또는 상한) 이하로만, 정한 반복 횟수만큼 전송됨"
                    "\n채널이 나빠져도 MCS가 발산하지 않고, 피드백 없이도 정한 목표 오류율 안에서 데이터가 전달됨",
                    ph="n3", brief="피드백 없는 프로세스의 MCS·반복 정책 없음")]
    # 이 TC의 본래 주제(피드백 없는 DL 프로세스의 MCS·반복 정책)는 기능이 없어 신규 구현 → ADD. UL 링크 adaptation 수정은 NT-17(MODIFY)
    # 본래 주제(정책·구현 없음)가 늘 ✗ → n3c RLF 여부와 상관없이 Fail(ADD). UL MCS→RLF 행은 근거로만 (w49는 RLF 없음)
    put(37, "Fail", "ADD", rows37, f"{RUN}: gnb_n3c.log, nt_code_scan.md (NT-37)",
        "피드백이 꺼진 DL 프로세스의 MCS 정책(고정값·상한)과 반복 계수를 설계 문서로 정의 → 구현 (ADD: 프로세스별 정책, PDSCH 반복)"
        "; 임시: MACRLCs dl_min_mcs = dl_max_mcs로 MCS 고정 가능 (CONFIG, 단 피드백을 켠 프로세스에도 일괄 적용)"
        "; UL 링크 adaptation 유지는 NT-17 수정으로 해결")
    V[37]["legend"] = [dict(title="이 TC가 보는 것", lines=NT37_SEE), dict(title="링크 adaptation 고리와 피드백", lines=[dict(svg=la_svg()),
                       dict(sub="참고: 링크 adaptation 코드"), f"BLER 기반 MCS 조정 코드 {sc('NT-37')[0]}건 (정적 검색, 예: {sc('NT-37')[1].split('  ')[0]})",
                       dict(sub="참고: 기존 수단 (OAI ceccfc8ffa 코드 확인)"),
                       "MCS 상한·하한: gNB 설정 파일의 MACRLCs 섹션(OAI에서 MAC·RLC 계층 설정을 모아 둔 블록)에 dl_min_mcs·dl_max_mcs·ul_min_mcs·ul_max_mcs가 있음 (MACRLC_nr_paramdef.h). "
                       "스케줄러는 UE별 상한(CSI 보고로 갱신)·MCS 표 상한·이 설정 중 가장 작은 값을 씀 (gNB_scheduler_dlsch.c). 모든 HARQ 프로세스에 똑같이 적용",
                       "→ dl_min_mcs = dl_max_mcs로 두면 MCS를 고정할 수는 있지만, 피드백을 켠 프로세스까지 같이 고정됨 (임시 수단, CONFIG)",
                       "PDSCH 반복 전송(같은 데이터를 여러 슬롯에 반복, RRC의 pdsch-AggregationFactor): RRC 메시지 정의(ASN.1)에만 있고 gNB가 설정·스케줄하는 코드는 없음. PUSCH 반복(pusch-AggregationFactor)도 늘 꺼 둠(NULL, nr_radio_config.c)"])]
elif h17 == 0:
    put(17, "Fail", "ADD", ["✗ gNB에 HARQ feedback disabled 구성·스케줄 코드 없음 (정적 검색 0건, UE 코드는 제외)"], "nt_code_scan.md", "미지원 → NT-18·34·37 Blocked")
    put(18, "Blocked", "", ["– NT-17 미지원으로 시험 불가"], "nt_code_scan.md")
else:
    put(17, "확인 필요", "", [f"△ gNB 관련 코드 {h17}건 ({ex17}) — n3c(HARQ 피드백 끈 사본) 회차로 실측 ({'n3c 생략: ' + env.get('n3c_skip') if env.get('n3c_skip') else 'n3c 미시행'})"], "nt_code_scan.md")
    notrun(18, "NT-17 구성 시험(n3c) 선행")
h32, ex32 = sc("NT-32")
s32 = [x for r_ in scan.get("NT-32", []) for x in r_["samples"]]
null32 = h32 > 0 and h32 <= 8 and all(re.search(r"=\s*NULL\s*;", x) for x in s32)   # 필드를 NULL로만 채움 = 구성 불가
rep_leg = lambda n, extra=(): [dict(title="이 TC가 보는 것", lines=REP_SEE[n]), dict(title="반복 전송 (개념도)", lines=[dict(svg=rep_svg(n))] + list(extra))]
sup17, sup32 = h17 > 0, not (h32 == 0 or null32)
st17 = "미지원" if not sup17 else V.get(17, {}).get("result", "확인 필요")
h36 = sc("NT-36")[0]
pre_row = lambda need: crow("–", "선행 항목", ", ".join(need), "–", "선행 항목이 통과해야 시험 가능", ph="scan", brief="선행 미충족: " + ", ".join(need))
if not sup32:
    put(32, "Fail", "ADD", [crow("✗", "반복 계수 구성 코드", ("정적 검색 0건" if h32 == 0 else f"관련 필드를 NULL로만 설정 ({ex32.split('  ')[0]}: {ex32.split('  ')[-1].strip()})"), "–",
                                 "반복 계수(n2·n4·n8) 구성 IE 생성 (PDSCH·PUSCH 슬롯 집성·반복 필드)", ph="scan", brief="반복 구성 코드 없음"),
                            crow("–", "연속 슬롯 선점·충돌 검사", "시험 불가 (구성할 수 없음)", "–", "설정한 반복 계수만큼 연속 슬롯 선점, 반복 구간 안 충돌 할당 0건",
                                 ph="scan", brief="선점·충돌 검사 불가"),
                            crow("✓", "미지원 처리", "gap으로 확정 → 반복을 전제로 한 NT-33·34·36은 Blocked", "–",
                                 "미지원 시 gap으로 확정하고 후속 반복 항목의 수행 가능 여부 판정", ph="scan", brief="gap 확정, 후속 Blocked")],
        "nt_code_scan.md (NT-32)", "미지원 → NT-33·34·36 Blocked")
    V[32]["legend"] = rep_leg(32)
    put(33, "Blocked", "", [pre_row(["NT-32 미지원 (반복 구간 없음)"])], "nt_code_scan.md", "")
    V[33]["legend"] = rep_leg(33)
    put(36, "Blocked", "", [pre_row(["NT-32 미지원 (반복 없음)"]),
                            crow("✗" if h36 == 0 else "–", "DMRS bundling 구성 코드", f"정적 검색 {h36}건" + (" → 미지원" if h36 == 0 else ""), "–",
                                 "미지원 시 그 사실과 도입 때 필요한 스케줄러 제약을 문서화 (설명 참고)", ph="scan", brief=f"DMRS bundling 코드 {h36}건")],
        "nt_code_scan.md (NT-36)", "도입 때 스케줄러 제약은 설명 참고")
    V[36]["legend"] = rep_leg(36)
else:
    put(32, "확인 필요", "", [crow("△", "반복 계수 구성 코드", f"관련 코드 {h32}건 ({ex32.split('  ')[0]})", "–", "구성 사본으로 n2·n4 시험", ph="scan", brief="반복 코드 있음, 시험 필요")], "nt_code_scan.md")
    V[32]["legend"] = rep_leg(32)
    notrun(33, "NT-32 구성 시험 선행")
    put(36, "Fail" if h36 == 0 else "확인 필요", "ADD" if h36 == 0 else "",
        [crow("✗" if h36 == 0 else "△", "DMRS bundling 구성 코드", f"정적 검색 {h36}건", "–", "지원 시 윈도우 안 갭 0건, 미지원 시 제약 문서화", ph="scan", brief=f"DMRS bundling 코드 {h36}건")], "nt_code_scan.md")
    V[36]["legend"] = rep_leg(36)
if 34 not in V:
    need = [f"NT-17 {st17}"] * (not sup17 or st17 != "Pass") + ["NT-32 미지원"] * (not sup32)
    rv_ex = sc("NT-34")[1]
    put(34, "Blocked" if not sup17 or not sup32 else "미시험", "", [pre_row(need or ["없음"])], "nt_code_scan.md (NT-34)")
    V[34]["legend"] = rep_leg(34, [dict(sub="참고: OAI의 RV 순서"),
                                   f"gNB는 HARQ 재전송 회차마다 RV를 0 → 2 → 3 → 1 순서로 바꿈 ({rv_ex.split('  ')[0]}: {rv_ex.split('  ')[-1].strip()}). 규격의 rv_id 0 순서와 같음",
                                   "다만 이것은 재전송(피드백 뒤) 순서이고, 피드백 없는 반복 전송의 RV 순환은 반복이 없어 확인할 수 없음"] if rv_ex else [])
h35, ex35 = sc("NT-35")
put(35, "Fail" if h35 == 0 else "확인 필요", "ADD" if h35 == 0 else "",
    [crow("✗" if h35 == 0 else "△", "Msg3 repetition 코드", f"정적 검색 {h35}건" + (f" ({ex35.split('  ')[0]})" if ex35 else ""), "–",
          "Msg3 반복 요청 식별 성공, RAR에 반복 지시 반영", ph="scan", brief=f"Msg3 repetition 코드 {h35}건"),
     crow("–", "RedCap 전용 자원과의 충돌", "해당 없음 (Msg3 반복 요청 자원이 없음)" if h35 == 0 else "미시험", "–", "RedCap 전용 자원과 충돌 0건", ph="scan",
          brief="자원 충돌 검사 해당 없음")],
    "nt_code_scan.md (NT-35)")
V[35]["legend"] = [dict(title="이 TC가 보는 것", lines=NT35_SEE), dict(title="Msg3 repetition (개념도)", lines=[dict(svg=msg3rep_svg())])]
if 37 in V:
    pass
elif not sup17:
    put(37, "Blocked", "", [pre_row(["NT-17 미지원: HARQ 피드백이 늘 켜져 있어 '링크 adaptation 부재' 조건이 생기지 않음"])], "nt_code_scan.md", "NT-17 구현 후 정책 결정")
    V[37]["legend"] = [dict(title="이 TC가 보는 것", lines=NT37_SEE), dict(title="링크 adaptation 고리와 피드백", lines=[dict(svg=la_svg())])]
else:
    put(37, "확인 필요", "", [crow("–", "고정 MCS·반복 정책", "미정 (설계 문서 필요)", "–", "피드백 없는 조건의 고정 MCS·반복 정책 결정", ph="scan", brief="정책 미정")], "nt_code_scan.md")
    V[37]["legend"] = [dict(title="이 TC가 보는 것", lines=NT37_SEE), dict(title="링크 adaptation 고리와 피드백", lines=[dict(svg=la_svg())])]
# NT-00 위성 정보 공급 인터페이스 (정적 검색): 위성체 위치(ephemeris) 입력 경로 + 위성체 시각 입력 경로
rows0 = nt00_rows()
mk0 = {t["mark"] for t in rows0}
put(0, "Fail" if "✗" in mk0 else ("Partial" if mk0 - {"✓"} else "Pass"), "ADD" if "✗" in mk0 else ("" if mk0 - {"✓"} else "KEEP"), rows0,
    "nt_code_scan.md",
    "; ".join(x for x in ["위성체 위치 입력 인터페이스 추가 (위성체 탑재 컴퓨터로부터 ephemeris 수신 → gNB가 epochTime에 맞춰 GNB_SAT_POSITION_UPDATE)"
                          if any(t["mark"] == "✗" and t["item"].startswith("위성체 위치 입력 인터페이스") for t in rows0) else "",
                          "위성체 시각 입력 인터페이스 추가 (PPS·GNSS 시각 ↔ SFN 대응)"
                          if any(t["mark"] == "✗" and t["item"].startswith("위성체 시각 입력") for t in rows0) else ""] if x))
for n in ITEM:
    if n not in V: notrun(n, "자동 판정 대상 아님")

add_missing_figs(V)
R = [V[n] for n in sorted(V)]
# ---------- BL 대조 (베이스라인 대시보드·엑셀 BL-03·04 기록 값) ----------
BL = {"prach_rar": "9", "rar_msg3": "8", "msg3_ack": "16~18", "total": "33~35"}
blc = []
for k, lab in (("prach_rar", "PRACH → RAR"), ("rar_msg3", "RAR → Msg3"), ("msg3_ack", "Msg3 → Msg4 HARQ-ACK"), ("total", "RA 전체")):
    s = rasum.get(k) or {}
    blc.append(dict(metric=lab, bl=BL[k], ntn=(f"{s['min']}~{s['max']}" if s.get("min") != s.get("max") else str(s.get("min"))) if s else "", unit="slot",
                    diff=(f"+{s['med'] - st.median([float(x) for x in BL[k].split('~')]):.0f}" if s else "")))
# ---------- 판정 밖 표시: 근거 행 끝 꼬리표 + TC 아래 설명 상자 ----------
#   [L1 관찰]: 원인이 gNB 물리 계층(검출·복호·측정)에 있어 판정에 쓰지 않고 관찰로 기록
#   [rfsim 한계]: rfsim에 현실적인 채널·잡음·시간이 없어 판단 범위가 제한됨
#   [UE 동작 포함]: 결과에 UE 동작이 섞여 있어 gNB 몫을 구분해 읽어야 함
TAG_T = {"L1 관찰": ("l1", "L1 관찰 (gNB 물리 계층, 판정에 쓰지 않음)"), "rfsim 한계": ("rf", "rfsim 한계 — 이 결과로 판단할 수 없는 것"),
         "UE 동작 포함": ("ue", "UE 동작 포함 (gNB 몫을 구분해 읽기)")}
_RF_OK = ("rfsim에는 경로 손실·페이딩·잡음이 없어 무선 구간에서 패킷이 깨지지 않음. 그래서 성공률 100%·손실 0이 보여 주는 것은 절차(메시지 순서·타이머·지연 보정)가 맞다는 데까지이고, "
          "실제 채널에서 신호가 약하거나 흔들릴 때도 그만큼 성공하는지는 알 수 없음")
def _slant():   # 앙각 0°와 머리 위의 거리 비 (자유공간 손실 차이 dB), 고도는 시나리오 값
    try:
        h = float(ALT) * 1e3; Re_ = 6371e3; d0 = math.sqrt((Re_ + h) ** 2 - Re_ ** 2)
        return f"고도 {float(ALT):.0f} km면 앙각 0° 쪽 거리가 머리 위의 약 {d0 / h:.1f}배라 자유공간 손실만 약 {20 * math.log10(d0 / h):.0f} dB 더 큼"
    except Exception:
        return "앙각이 낮을수록 거리가 멀어 신호가 크게 약해짐"
TAGS = {
    2: [("궤도 정합", "rfsim 한계", "rfsim은 위성 위치를 스스로 계산해 gNB에 주고, 비교 기준(궤도·epoch)도 같은 rfsim 계산임. 그래서 확인된 것은 'gNB가 받은 궤도를 SIB19로 맞게 옮기는가'까지이고, "
                                      "실제 위성 궤도 정보(TLE·궤도력)를 gNB에 넣는 경로가 OAI에 없어서(NT-00) 실제 입력에서도 맞는지는 이 결과로 알 수 없음"),
        ("epoch–위치 시각 정합", "rfsim 한계", None)],
    5: [("epoch 기준 프레임", "rfsim 한계", "epochTime을 채우는 값도 rfsim 위성 모델이 만든 것뿐 (실제 입력 경로 없음, NT-00). 그래서 epoch 기준 프레임·SFN 롤오버 처리는 rfsim이 주는 시각에서만 확인한 결과이고, "
                                          "실제 위성 시각을 받을 때도 같은지는 따로 확인해야 함"),
        ("SFN 롤오버", "rfsim 한계", None)],
    8: [("UE-gNB RTT = TA 일치", "L1 관찰", "'UE-gNB RTT = TA 일치'는 gNB L1이 PUSCH 도착 시점으로 잰 TA와 UE 사전 보정의 정확도. kmac(gNB 설정) 판정과 무관해 참고로 둠 (같은 측정: NT-10)")],
    10: [("참고: TA 잔차", "L1 관찰", "TA 잔차는 gNB L1이 잰 값. 판정 근거는 gNB MAC이 잔차만 보정하고 UE 사전 보정과 엇갈리지 않는 것 (L2)"),
         ("패스 전체의 정합", "rfsim 한계", "rfsim은 지연·Doppler만 위성처럼 바꾸고 신호 세기는 바꾸지 않음 (경로 손실·페이딩·잡음 없음). 실제 LEO에서는 " + _slant()
          + "인데, 이 시험에는 그 효과가 없음. 그래서 패스 전체 ping 손실 0이 보여 주는 것은 지연·Doppler가 계속 바뀌어도 TA·타이밍 보정이 엇갈리지 않았다는 데까지이고, "
          "낮은 앙각에서 링크가 버티는지(링크 예산)는 알 수 없음 → 앙각별 경로 손실을 넣은 채널 모델이나 실제 RF 시험으로 확인")],
    14: [("참고: 롤오버와 무관한 HARQ 오류", "L1 관찰", "롤오버와 무관한 HARQ 오류는 높은 MCS(27)의 복호 실패로, L1 복호 성능에 해당")],
    15: [("참고: 처리율 비교", "rfsim 한계", "rfsim은 실시간이 아니라 시험 PC가 처리하는 만큼 빨리(대략 2배속) 돌고, 그 속도가 CPU 부하에 따라 흔들림. 그래서 Mbps 절대값은 실제 무선 처리율이 아니고, "
                                          "같은 PC·같은 조건에서 HARQ 16개와 32개를 비교한 상대 차이로만 의미가 있음")],
    16: [("참고: 처리율 비교", "rfsim 한계", "rfsim은 실시간이 아니라 시험 PC가 처리하는 만큼 빨리(대략 2배속) 돌고, 그 속도가 CPU 부하에 따라 흔들림. 그래서 Mbps 절대값은 실제 무선 처리율이 아니고, "
                                          "같은 PC·같은 조건에서 HARQ 16개와 32개를 비교한 상대 차이로만 의미가 있음")],
    21: [("순서 맞춤 실제 동작", "UE 동작 포함", "n8r은 UE RLC가 하향 PDU를 일부러 버리게 한 시험. gNB 몫은 RLC 재전송이고, 순서 맞춤(t-Reordering)은 UE PDCP 동작")],
    23: [("참고: RAPID 불일치", "L1 관찰", "RAPID 불일치는 gNB PRACH 검출 구간(L1)에 조기 도착 여유가 없어 생김 (nr_prach.c). 판정에 쓰지 않고 개선 후보로만 기록")],
    26: [("RRC Setup·접속 성공률", "rfsim 한계", _RF_OK)],
    27: [("RAR 창 만료 (참고)", "L1 관찰", "RAR 창 만료의 원인은 NT-23: 첫 PRACH 미송신(UE 결함)과 RAPID 불일치(L1)")],
    28: [("Registration 완결", "rfsim 한계", _RF_OK)],
    29: [("end-to-end 데이터 전달", "rfsim 한계", _RF_OK)],
    37: [("DL MCS", "rfsim 한계", "rfsim은 채널 오류가 없어 하향 복호가 늘 성공 → 링크 adaptation이 DL MCS를 상한(27~28)까지 올리고 그대로 머묾. "
                                  "그래서 실제 채널 품질에 따라 MCS가 오르내리는지(HARQ 피드백을 끈 상태에서 CSI만으로 조정되는지)는 이 결과로 알 수 없음")],
}
def add_box(n, tag, line):
    tone, title = TAG_T[tag]
    lg = V[n].setdefault("legend", [])
    b = next((x for x in lg if x.get("title") == title), None)
    if not b: b = dict(title=title, tone=tone, lines=[]); lg.append(b)
    if line and line not in b["lines"]: b["lines"].append(line)
for n, specs in TAGS.items():
    if n not in V or not V[n].get("table"): continue
    hit = False
    for row in V[n]["table"]:
        for pre, tag, line in specs:
            if row["item"].startswith(pre) and f"[{tag}]" not in row["item"]:
                if n == 8:   # kmac 판정과 무관한 측정 → 참고로 내림
                    row["mark"] = "–"; row["item"] = "참고: " + row["item"]; row["brief"] = (row.get("brief") or "") + " (참고)"
                row["item"] += f" [{tag}]"; hit = True
                add_box(n, tag, line or next((l for p_, t_, l in specs if t_ == tag and l), None))
                break
    if hit:
        V[n]["checks"] = [crow_txt(t) for t in V[n]["table"]] + list(V[n].get("notes") or [])
if 24 in V and (any(d_.get("ghost") for d_ in RAG.values()) or rasum.get("false_alarm")):
    add_box(24, "L1 관찰", "번호를 잘못 검출한 RA와 30 dB 미만 잡음 검출은 gNB L1(PRACH 검출) 동작. 판정에 쓰지 않고 L2 영향(RA마다 RAR·Msg3 자원 사용)만 기록")
    add_box(24, "L1 관찰", "rfsim에는 현실적인 잡음이 없어, 오검출이 실제 장비에서 얼마나 생길지는 이 결과로 알 수 없음")
SICOL = js("obs/si_collision.json", {}) or {}
if SICOL:   # 부하 중 SIB19 재획득 실패 → T430 만료: NT-06에 별도 발견으로 (UE PHY 제약 + gNB가 SI 슬롯을 비우지 않음)
    hit = {t: v for t, v in SICOL.items() if v.get("t430")}
    val_ = {t: (f"ntn-UlSyncValidityDuration-r17={env['load_validity']} (부하 사본)" if re.match(r"n[38]", t) and env.get("load_validity") else ncf("ntn-UlSyncValidityDuration-r17")) for t in SICOL}
    meas_ = "\n".join(f"{t}: SI 버림 {v['si_replaced']}회, SI 창 놓침 {v['si_window_miss']}회, T430 만료 {v['t430']}회"
                       + (f" (만료 전 연속 SI 버림 {v['si_replaced_before_t430']})" if v.get("t430") else "") + f", {val_.get(t)}"
                       for t, v in sorted(SICOL.items()))
    r6 = crow("◆" if hit else "–", "부하 중 SIB19 재획득 실패 → T430 만료 (SI 슬롯 충돌) [UE 동작 포함]", meas_,
              "ntn-UlSyncValidityDuration (회차별 위 값)",
              "DL 부하 중에도 validity 안에 SIB19를 다시 받아 T430이 만료되지 않음"
              "\n(NOTE) UE PHY는 한 슬롯에 PDSCH 하나만 처리 → 같은 슬롯의 데이터 PDSCH가 SI(SI-RNTI)를 밀어냄 (UE 로그 'one PDSCH per slot')"
              "\n(NOTE) gNB는 SI 슬롯에도 이 UE의 데이터를 스케줄함: SI 기회와 데이터를 같은 슬롯에 두지 않으면 gNB 쪽에서 피할 수 있음"
              "\n(NOTE) 부하 회차(n3·n8)는 LOAD_VALIDITY 사본으로 돌려 부하 결과와 분리",
              ph="n3", brief=("부하 중 SI 충돌로 T430 만료 (" + ", ".join(sorted(hit)) + ")") if hit else "부하 중 SI 충돌 (T430 만료 없음)")
    if V.get(6, {}).get("result") in (None, "미시험"):
        put(6, "확인 필요", "UE" if hit else "", [r6, "– T430 만료 시 gNB 동작(합격 기준)은 n6에서 판정. 이 행은 부하 중 별도 발견"], f"{RUN}: obs/si_collision.json")
    else:
        V[6].setdefault("table", []).append(r6); V[6]["checks"].append(crow_txt(r6)); V[6]["evidence"] += ", obs/si_collision.json"
if 18 in V and V[18].get("result") == "Fail" and "n8f" not in V[18].get("evidence", ""):   # NT-17과 원인이 같음 (n8f 판정은 제외)
    for row in V[18].get("table") or []:
        if row["mark"] == "✗" and "NT-17" not in (row.get("brief") or ""): row["brief"] = (row.get("brief") or row["item"]) + " (원인 NT-17)"
    V[18]["todo"] = V[18].get("todo") or "원인이 NT-17과 같음 (상향 HARQ 처리 생략 → UL MCS 과상승): NT-17 수정 뒤 함께 재시험"

# ---------- OAI 수정 파일 (oai.diff) → 대시보드 '코드 수정' 표 (RC 대시보드와 같은 형식) ----------
def _hook_meta():   # run이 남긴 hook_meta.json, 없으면(예전 결과) 지금 패키지의 훅 패치 머리말
    p_ = os.path.join(D, "hook_meta.json")
    if os.path.exists(p_):
        try: return json.load(open(p_))
        except Exception: pass
    root = os.environ.get("HOOK_ROOT") or ""
    try:
        sys.path.insert(0, os.path.join(root, "common")); import hook_meta
        return hook_meta.scan(root)
    except Exception:
        return []
HOOKS_META = _hook_meta()
def _known_fix(fname, plus):   # 알려진 직접 수정 (RC 패치 등, common/hook_meta.py KNOWN_FIX)
    try:
        sys.path.insert(0, os.path.join(os.environ.get("HOOK_ROOT") or "", "common")); import hook_meta
        return hook_meta.known_fix(fname, plus)
    except Exception:
        return []
def _hooks_in(path, plus):
    ps = {l.strip() for l in plus if l.strip()}
    return [h for h in HOOKS_META if path in h.get("files", {}) and any(x in ps for x in h["files"][path])]
def code_files_of(diff_txt, base='', purpose=()):
    """파일마다: 시험용 훅(추가 줄이 모두 …-DIAG 표지) / 직접 수정 + 훅 / 직접 수정. purpose = [(파일, 추가 줄 표지, TC, 내용)]"""
    UEP = re.compile(r'NR_MAC_UE|RRC/NR_UE|NR_UE_|nr-ue\.c|nr-uesoftmodem|SCHED_NR_UE')
    MKD = re.compile(r'\b([A-Z0-9]+)-DIAG\b')
    out = []
    for blk in re.split(r'(?=^diff --git )', diff_txt or '', flags=re.M):
        m = re.search(r'^diff --git a/(\S+)', blk)
        if not m:
            continue
        path = m.group(1); f = os.path.basename(path)
        body = blk[blk.find('\n@@') + 1:] if '\n@@' in blk else ''
        plus = [l[1:] for l in body.splitlines() if l.startswith('+') and not l.startswith('+++')]
        minus = [l for l in body.splitlines() if l.startswith('-') and not l.startswith('---')]
        marks = sorted({x for l in plus for x in MKD.findall(l)})
        direct = [l for l in plus if l.strip() and not MKD.search(l)]
        side = 'nrUE' if UEP.search(path) else 'gNB'
        hm = ', '.join(f'{x}-DIAG' for x in marks)
        kind = f'시험용 훅 ({hm})' if marks and not direct else (f'직접 수정 + 훅 ({hm}, {side})' if marks else f'직접 수정 ({side})')
        hit = [(tc_, txt) for fn, sig, tc_, txt in purpose if fn == f and any(sig in l for l in plus)]
        hit += [x for x in _known_fix(f, plus) if x[1] not in {t for _, t in hit}]
        hk_ = _hooks_in(path, plus)   # 훅은 내용 칸에 이름 칩 + 제목 (hooks), 직접 수정은 같은 주제 한 줄씩 (purpose)
        hit += [(tc_, '') for h in hk_ for tc_ in (h.get('tcs') or [])]
        out.append(dict(file=f, path=path, kind=kind, added=len(plus), removed=len(minus), purpose='; '.join(dict.fromkeys(t for _, t in hit if t)),
                        hooks=[dict(name=h['short'], marker=h.get('marker', ''), title=h.get('title', '')) for h in hk_],
                        rcs=', '.join(dict.fromkeys(t for t, _ in hit if t)), diff=body.rstrip('\n'), base=base))
    return out
CODE = code_files_of(rd('oai.diff'), (env.get('oai', '') or '').split(' ')[0]) if rd('oai.diff') is not None else None
# ---------- 대시보드 데이터 ----------
def slim(c): return {k: c.get(k, "") for k in ("phase", "tag", "attach_ok", "attach_s", "release_ok", "release_s", "ra_attempts", "cr_failures", "rar_window_fail", "rar_rx_fail",
                                         "t300_expiry", "t430", "sib19_rx", "ul_failure", "dl_harq_retx", "dl_errors", "ul_harq_retx", "ul_errors", "ue_exit", "note", "gnb")}
data3 = {}
for t in ("n3a", "n3b", "n3c", "n3c01", "n3bc01"):
    data3[t] = {k: thr(t, k) for k in ("udp_dl", "udp_ul", "tcp_dl", "tcp_ul")}
try:   # 수정 패치(# kind: fix): 이 run에 들어 있었는지 판정에 표시 → 새 OAI 버전에서 아직 필요한지 가림 (common/hook_meta.py annotate)
    sys.path.insert(0, os.path.join(os.environ.get("HOOK_ROOT") or "", "common")); import hook_meta as _hm
    _hm.annotate(R, HOOKS_META, rd("oai.diff") or "")
except Exception as e_:
    sys.stderr.write(f"[경고] 수정 패치 표시 실패: {e_}\n")
dash = dict(
    schema=1, run=dict(name=RUN, partial=os.environ.get("SUMMARY_PARTIAL", ""), date=env.get("date", ""), oai=env.get("oai", ""), oai_desc=env.get("oai_desc", ""), phases=sorted(phases),
                       conf=(rd("conf_summary.txt") or "").splitlines()[:16], hooks=env.get("bin_hooks", env.get("src_hooks", "")), n3b_skip=env.get("n3b_skip", ""), n6_skip=env.get("n6_skip", "")),
    verdict=R, topics=[dict(name=n_, first=f"NT-{a_:02d}", last=f"NT-{b_:02d}") for n_, a_, b_ in TOPICS], bl_compare=blc, cycles=[slim(c) for c in cyc], gnb_runs=gruns, sib19=s19, si_sched=si_sched, sib1_valuetag=vt, rrc_cfg=cfg,
    decode_err=derr, prnti=prnti, epoch_seg=eseg, attach_geo=list(AG.values()),
    scenario=dict(alt_km=ALT, min_elev=EMIN, margin=KMG, koffset_adopt=K_ADOPT, koffset_rfsim=K_RFSIM, rtt_min_elev=round(rtt_e(EMIN), 3)),
    ra=rasum, ra_rows=ra_rows, koffset=kchk, harq=harq, data_n3=data3, speed=spd, ngap=ngap, ngsetup=ngsetup,
    pass_rows=pas, feeder=[dict(rtt_add=int(re.search(r"rtt_add=(\d+)", c["note"]).group(1)), attach_ok=c["attach_ok"], attach_s=c["attach_s"],
                                ngsetup_s=next((g["ngsetup_s"] for g in gruns if g["gnb"] == c["gnb"]), ""),
                                reg_ms=next((n["reg_ms"] for n in ngap if n["tag"] == c["tag"]), ""), pdu_ms=next((n["pdu_ms"] for n in ngap if n["tag"] == c["tag"]), ""),
                                note=c["note"]) for c in fd],
    outage=fo, code_scan=(js("nt_code_scan.json", {}) or {}).get("rows", []), code_files=CODE)
# 표준 조항 표기 통일: "38.322 7.2" → "38.322 §7.2" (표·Table 번호는 그대로). 그림(svg)과 파일 경로는 건드리지 않음
RSECT = re.compile(r"\b((?:TS )?3[678]\.\d{3}) (?!표|§|Table)(\d+(?:\.\d+)*[A-Za-z]?(?:\.\d+)*(?:-\d+)?)")
def sect_walk(o):
    if isinstance(o, dict):
        for k_, v_ in o.items():
            if k_ in ("svg", "evidence", "samples", "pattern"): continue
            if isinstance(v_, str): o[k_] = RSECT.sub(r"\1 §\2", v_)
            else: sect_walk(v_)
    elif isinstance(o, list):
        for i_, v_ in enumerate(o):
            if isinstance(v_, str): o[i_] = RSECT.sub(r"\1 §\2", v_)
            else: sect_walk(v_)
sect_walk(R)
json.dump(dash, open(f"{D}/nt_dash.json", "w"), ensure_ascii=False, default=str)



# ---------------------------------------------------------------- 결과표 (영문 칸 + 맨 끝 한글 근거 → 글꼴과 상관없이 열이 맞음)
RES_EN = {'미시험': 'Not run', '확인 필요': 'Check', 'N-A': 'N/A'}
SEV_ = {"✗": 0, "△": 1, "◆": 1.5}
def hl_ko(r):
    """근거 한 줄 (한글): ✗ → △ → 나머지 순으로 첫 항목, 같은 등급이 더 있으면 "외 n건" (대시보드 접힌 줄과 같은 규칙)"""
    def short(c):
        t = c.strip()[1:].strip(); t = re.split(r" \(|: | → | — ", t)[0]
        return t if len(t) <= 48 else t[:47] + "…"
    if r.get("table"):
        items = [(t["mark"], t.get("brief") or t["item"]) for t in r["table"]]
    else:
        items = [(c.strip()[:1], short(c) if c.strip()[:1] in "✓✗△◆–-" else c) for c in r.get("checks") or []]
    if not items: return ""
    rk = lambda m: SEV_.get(m, 3 if m in "–-" else 2)
    best = min(rk(m) for m, _ in items)
    same = [(m, t) for m, t in items if rk(m) == best]
    more = f" 외 {len(same) - 1}건" if best < 2 and len(same) > 1 else ""
    return f"{same[0][0]} {same[0][1]}{more}"
def table_en(grp, rows, phases, extra=()):
    """TC·Result·Action·Item은 영문(ASCII), 한글인 근거는 맨 끝 칸 → 글꼴과 상관없이 열이 맞음"""
    T = [(r['tc'], RES_EN.get(r['result'], r['result']), r['action'] or '-', ITEM_EN.get(r['tc'], r['tc']), hl_ko(r)) for r in rows]
    ws = [max(len(x[i]) for x in T + [('TC', 'Result', 'Action', 'Item', '')]) for i in range(4)]
    line = '  '.join('-' * x for x in ws) + '  ' + '-' * 40
    out = [f"{grp} summary  ({RUN}, phases: {phases})", '', '  '.join(h.ljust(ws[i]) for i, h in enumerate(('TC', 'Result', 'Action', 'Item'))) + '  근거', line]
    out += ['  '.join(t[i].ljust(ws[i]) for i in range(4)) + '  ' + t[4] for t in T]
    out.append(line)
    cnt = {}
    for r in rows:
        k = RES_EN.get(r['result'], r['result']); cnt[k] = cnt.get(k, 0) + 1
    ORDER = ['Pass', 'Partial', 'Fail', 'N/A', 'Check', 'Not run']
    out.append(f"Total {len(rows)}: " + ', '.join(f"{k} {v}" for k, v in sorted(cnt.items(), key=lambda kv: ORDER.index(kv[0]) if kv[0] in ORDER else 9))
               + f"  |  Pass {cnt.get('Pass', 0)}/{len(rows)}")
    return '\n'.join(out)
ITEM_EN = {f"NT-{i:02d}": t for i, t in enumerate([
    'Satellite info input interface', 'SIB19 generation & scheduling', 'ntn-Config-r17 contents', 'Ephemeris formats',
    'SIB19 update & SI change notification', 'epochTime label consistency', 'T430 expiry behaviour', 'cellSpecificKoffset',
    'No kmac (regenerative)', 'ta-Common / drift / driftVariation', 'Closed-loop TA vs UE pre-compensation', 'Dynamic Koffset update',
    'Fixed-RTT assumptions in code', 'k1/k2 + Koffset vs UE N1/N2', 'SFN / slot wrap-around', '32 DL HARQ processes', '32 UL HARQ processes',
    'HARQ feedback disabled', 'Feedback disabled -> RLC AM retx', 'RLC AM window stall', 'RLC timers for NTN', 'PDCP t-Reordering / COUNT',
    'PDCP discardTimer', 'ra-ResponseWindow extension', 'Contention resolution timer ext.', 'RAR grant with Koffset', 'Long-delay RRC setup',
    'RRC timers for NTN', 'NG setup & registration', 'PDU session & N3 tunnel', 'NG procedures with feeder delay', 'Feeder link outage & recovery',
    'Slot aggregation & slot pre-emption', 'Repetition vs feedback timing (Koffset)', 'RV cycling with feedback disabled',
    'Msg3 repetition request & RAR', 'DMRS bundling scheduler limits', 'Fixed MCS / repetition without link adaptation'])}
extra = ["BL vs NTN (slot): " + ", ".join(f"{b['metric']} BL {b['bl']} -> NTN {b['ntn'] or '-'}" for b in blc)]
extra.append("Check = items whose deliverable is a code review / analysis note. Dashboard evidence tags: L1 observation (gNB PHY cause, not used for verdict), rfsim limit, UE behaviour included")
txt = table_en('NT', R, env.get('phases', '?'), extra)
open(f"{D}/nt_summary.txt", "w").write(txt + "\n")
print(txt)
PY_SUM
}

# =============================== bundle ======================================
cmd_bundle() {
  need_run_dir bundle "${1:-}"
  local dir=${1%/}
  [[ -f $dir/nt_observations.md ]] || cmd_observe "$dir"
  [[ -f $dir/nt_code_scan.json ]] || cmd_scan "$dir" >/dev/null
  [[ -f $dir/nt_summary.txt && -f $dir/nt_dash.json ]] || cmd_summary "$dir" >/dev/null
  local up=$dir/upload name f; name=$(basename "$dir")
  rm -rf "$up"; mkdir -p "$up"
  shopt -s nullglob
  for f in nt_dash.json nt_summary.txt nt_observations.md nt_code_scan.md nt_code_scan.json conf_summary.txt run.env summary.env runner.log oai.diff hook_meta.json oai_disable_harq.json \
           gnb_runs.csv cycles.csv n6_recovery.csv n8_result.csv feeder_outage.csv feeder_long.csv feeder_marks.txt gnb_ntn.conf gnb_ntn_harq32.conf gnb_ntn_noharq.conf ue_ntn.conf ue_ntn_poserr.conf gnb.conf uecap.xml; do
    [[ -f $dir/$f ]] && cp "$dir/$f" "$up/"
  done
  cp "$dir"/data_* "$up/" 2>/dev/null
  cp "$dir"/gnb_ntn_k*.conf "$up/" 2>/dev/null   # n7·n4 Koffset 사본 (observe가 기동별 Koffset을 읽음)
  [[ -d $dir/obs ]] && cp -r "$dir/obs" "$up/"
  log "업로드 묶음 만드는 중: 로그 압축"
  for f in "$dir"/gnb_*.log "$dir"/ue_*.log "$dir"/*nr*_stats.log; do
    [[ $f == *.raw.log || $f == *.mac*.log || $f == *.replay.log ]] && continue
    if [[ $(basename "$f") == gnb_*dbg.log ]]; then
      log "  MAC debug 로그 정리: $(basename "$f") ($(du -h "$f" | cut -f1))"
      grep -v -E '\[[A-Z_]+\][[:space:]]+D ' "$f" | gzip >"$up/$(basename "$f" .log).nodebug.log.gz"
      continue
    fi
    gzip -c "$f" >"$up/$(basename "$f").gz"
  done
  if [[ -f $dir/ngap_gtpu.pcap ]] && command -v tcpdump >/dev/null; then
    tcpdump -r "$dir/ngap_gtpu.pcap" -w "$up/ngap_only.pcap" sctp >/dev/null 2>&1
  fi
  for f in "$dir"/ue_*_mac.pcap "$dir"/gnb_n1_opt.pcap "$dir"/gnb_n9_opt.pcap; do   # SIB 디코딩 원본 (작음, n9는 SI 변경 전후)
    [[ -f $f ]] && gzip -c "$f" >"$up/$(basename "$f").gz"
  done
  local tgz=$dir/${name}_upload.tar.gz
  tar czf "$tgz" -C "$up" .
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  log "업로드 묶음: $tgz ($(du -h "$tgz" | cut -f1), 파일 $(find "$up" -type f | wc -l)개)"
  if (( CLEAN_RAW )); then
    rm -f "$dir"/*.raw "$dir"/*.mac.pcap "$dir"/*.mac_udp.pcap "$dir"/*.T.txt; rm -rf "$dir/.tshark_cache"
    log "CLEAN_RAW: 원본 삭제"
  fi
}

# =============================== cn5g ========================================
cn5g_copy() {
  local dst=$1 cn=$CN5G_DIR/$CN5G_COMPOSE src
  [[ -f $cn ]] || return 1
  mkdir -p "$dst"; cp "$cn" "$dst/docker-compose.yaml"
  while read -r src; do
    [[ -e $CN5G_DIR/$src ]] || { log "[경고] compose가 참조하는 파일 없음: $CN5G_DIR/$src"; continue; }
    mkdir -p "$dst/$(dirname "$src")"; cp -a "$CN5G_DIR/$src" "$dst/$src"
  done < <(grep -oE '^[[:space:]]*-[[:space:]]*\./[^:]+' "$cn" | sed -E 's/^[[:space:]]*-[[:space:]]*\.\///' | sort -u)
}
cn_guard() {  # cn_guard <위치> — 코어망 컨테이너가 모두 살아 있는지 확인, 죽은 것은 compose up으로 살리고 run.env에 cn_event로 남김 (common/cn_check.sh)
  local out rc
  out=$(bash "${SCRIPT_DIR%/*}/common/cn_check.sh" "${AMF_CONTAINER:-oai-amf}" --fix "$(cn5g_compose_file)" --state "$RUN_DIR/.cn_state" 2>&1); rc=$?
  [[ $rc == 0 && $out == 정상* ]] && return 0
  while IFS= read -r l; do log "[코어망] $1 전: $l"; done <<<"$out"
  echo "cn_event=$1 rc=$rc $(tr '\n' ' ' <<<"$out" | cut -c1-300)" >>"$RUN_DIR/run.env"
  (( rc < 2 )) || die "코어망 이상, 자동 복구 실패 ($1 전): sudo $0 cn5g status 로 확인"
}
cn5g_compose_file() {
  if [[ -n ${CN5G_FILE:-} ]]; then echo "$CN5G_FILE"
  elif [[ -f $SCRIPT_DIR/cn5g/docker-compose.yaml ]]; then echo "$SCRIPT_DIR/cn5g/docker-compose.yaml"
  elif [[ -f ${SCRIPT_DIR%/*}/cn5g/docker-compose.yaml ]]; then echo "${SCRIPT_DIR%/*}/cn5g/docker-compose.yaml"   # 그룹 공용 (예: ~/etrisat2/cn5g)
  else echo "$CN5G_DIR/$CN5G_COMPOSE"; fi
}
dc() { if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi; }
cn5g_ready() {
  local st c
  [[ $(docker inspect -f '{{.State.Running}}' "${AMF_CONTAINER:-oai-amf}" 2>/dev/null) == true ]] || return 1
  for c in "$MYSQL_CONTAINER" "$DN_CONTAINER"; do
    st=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$c" 2>/dev/null)
    [[ $st == healthy || $st == running ]] || return 1
  done
}
cn5g_states() {  # compose 컨테이너별 상태 한 줄: "mysql healthy, oai-amf running, …" (healthcheck 있으면 health, 없으면 State)
  local id out=""
  for id in $(dc -f "$1" ps -q 2>/dev/null); do
    out+=$(docker inspect -f '{{.Name}} {{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id" 2>/dev/null | sed 's#^/##')", "
  done
  [[ -n $out ]] && echo "${out%, }" || echo "컨테이너 없음"
}
cmd_cn5g() {
  local act=${1:-status} f t
  if [[ $act == init ]]; then
    [[ -e ${SCRIPT_DIR%/*}/cn5g ]] && die "이미 있음: ${SCRIPT_DIR%/*}/cn5g"
    cn5g_copy "${SCRIPT_DIR%/*}/cn5g" || die "코어망 compose 없음: $CN5G_DIR/$CN5G_COMPOSE"
    chown -R "$REAL_USER": "${SCRIPT_DIR%/*}/cn5g" 2>/dev/null; log "가져옴: $CN5G_DIR/$CN5G_COMPOSE → ${SCRIPT_DIR%/*}/cn5g/"; return 0
  fi
  f=$(cn5g_compose_file); [[ -f $f ]] || die "코어망 compose 파일 없음: $f"
  case $act in
    up) log "코어망 올림: $f"; dc -f "$f" up -d || die "docker compose up 실패"
        log "코어망 준비 대기 (mysql·$DN_CONTAINER healthy, AMF 실행, 최대 ${CN5G_WAIT:-180}s)"
        local prev="" cur
        for (( t = 0; t < ${CN5G_WAIT:-180}; t += 5 )); do
          cur=$(cn5g_states "$f")
          [[ $cur != "$prev" ]] && { log "  ${t}s: $cur"; prev=$cur; }   # 바뀔 때만 출력
          cn5g_ready && { log "코어망 준비 완료 (${t}s)"; dc -f "$f" ps; return 0; }
          sleep 5
        done
        dc -f "$f" ps; die "코어망 준비 시간 초과 (${CN5G_WAIT:-180}s): 위 상태와 'docker logs <컨테이너>' 확인 (CN5G_WAIT로 늘릴 수 있음)" ;;
    down) feeder_clear; log "코어망 내림: $f"; dc -f "$f" down ;;
    restart) cmd_cn5g down; sleep 2; cmd_cn5g up ;;
    status) echo "compose: $f"; dc -f "$f" ps; cn5g_ready && echo "상태: 준비됨" || echo "상태: 준비 안 됨 (sudo $0 cn5g up)" ;;
    *) die "cn5g 다음은 up | down | restart | status | init: $act" ;;
  esac
}

# ================================ pack =======================================
cmd_pack() {
  local out=${1:-$PWD/ntn_test_pkg_$(date +%Y%m%d).tar.gz} tmp name=ntn_test_pkg f
  [[ $out == /* ]] || out=$PWD/$out
  tmp=$(mktemp -d); mkdir -p "$tmp/$name"
  for f in "$0" "$GNB_CONF" "$UE_CONF" "$UECAP"; do [[ -f $f ]] || die "파일 없음: $f"; cp "$f" "$tmp/$name/"; done
  for f in "$BL_GNB_CONF" "$BL_UE_CONF" "$SCRIPT_DIR/test_dashboard.html"; do [[ -f $f ]] && cp "$f" "$tmp/$name/"; done
  chmod +x "$tmp/$name/$(basename "$0")"
  if [[ -f ${SCRIPT_DIR%/*}/cn5g/docker-compose.yaml ]]; then cp -a "${SCRIPT_DIR%/*}/cn5g" "$tmp/$name/"
  else cn5g_copy "$tmp/$name/cn5g" || log "[경고] 코어망 compose 없음 → cn5g/ 없이 묶음"; fi
  cat >"$tmp/$name/ntn.env.example" <<'ENVX'
# ntn.env — ntn.env로 복사해 고치면 ntn_test.sh가 자동으로 읽음 (주석 처리된 값은 기본값)
OAI_DIR=/home/USER/openairinterface5g
#BUILD_DIR=$OAI_DIR/cmake_targets/ran_build/build
#NTN_REF_CONF=/path/to/gnb.ntn.leo-regen.n256.10mhz.conf   # init: NTN 줄을 옮겨 올 참조 conf
#UE_NTN_OPTS="--rfsimulator.options chanmod --time-sync-I 0.1 --ntn-initial-time-drift -23 --initial-fo 50332 --cont-fo-comp 3"
#FEEDER_DELAYS="0 20 50 100 200 400"
#DN_IP=192.168.70.135
#CN_IF=demo-oai
ENVX
  cat >"$tmp/$name/README.md" <<'README'
# NTN 시험(NT 그룹) 재현 패키지

OAI 5G NR, NTN 대역 n256(10 MHz, 52 PRB, 15 kHz), rfsim + 채널 모델 SAT_LEO_REGEN(재생형 LEO 600 km), gNB 1개 + nrUE.
베이스라인 셀(gnb.conf)에 NTN 블록만 더한 gnb_ntn.conf로 NT-01~NT-37을 시험한다.

1. `./ntn_test.sh init [참조 conf]` — gnb.conf·ue.conf에서 gnb_ntn.conf·ue_ntn.conf 생성 (이미 있으면 생략)
2. `sudo ./ntn_test.sh cn5g up` → `sudo ./ntn_test.sh check` (MISSING·구성 경고가 없을 때까지)
3. `sudo ./ntn_test.sh run` (n1~n9) 또는 `run n1 n7`처럼 일부
4. 결과: runs/nt_<시각>/nt_summary.txt, 업로드 묶음 nt_<시각>_upload.tar.gz
5. 대시보드 `test_dashboard.html`을 브라우저로 열고 [묶음 열기]로 업로드 묶음 선택

`./ntn_test.sh help`, `help n1`…`help n6`, `help env`로 회차·설정 상세.
README
  tar -C "$tmp" -czf "$out" "$name" || die "묶기 실패"
  rm -rf "$tmp"; log "재현 패키지: $out"; tar -tzf "$out" | sed 's/^/  /'
}

# ================================ info =======================================
cmd_info() {  # info --json — 웹 화면(test_web.py)이 쓰는 설정·파일·회차 구조 (root 불필요)
  local v args=() k
  for v in SCRIPT_DIR SITE_ENV OAI_DIR BUILD_DIR CONF_DIR OUT_ROOT TRACER_DIR HOOK_TOOL GNB_CONF UE_CONF UECAP BL_GNB_CONF BL_UE_CONF UE_NTN_OPTS \
           N1_PRE N1_HOLD N1_POST N2_CYCLES N2_DEBUG_CYCLES N3_TIME N3B_MACRLC N3C_GNB N3D_TIME N4_KOFFSETS N4_WALL N4E_POS_ERR_M \
           FEEDER_DELAYS FEEDER_OUTAGES N6_MODES N6_UE_DROP KOFFSET_SWEEP N8_DROP N8F LOAD_VALIDITY N9_CHANGE_AFTER N9_HOLD PHASES_DEFAULT; do
    args+=("$v=${!v-}")
  done
  for k in "H_UE_SIB19_DROP OAI_TEST_UE_SIB19_DROP nr-uesoftmodem" "H_SIB19_CUT OAI_TEST_SIB19_CUT_AFTER nr-softmodem" \
           "H_RLC_RX_DROP OAI_TEST_RLC_RX_DROP nr-uesoftmodem" "H_SIB2_CHANGE OAI_TEST_SIB2_CHANGE_AFTER nr-softmodem" \
           "H_HARQ_FB_MASK OAI_TEST_HARQ_FB_MASK nr-softmodem"; do
    set -- $k; bin_has "$3" "$2" && args+=("$1=1") || args+=("$1=0")   # 실행 파일 기준 (run과 같음)
  done
  args+=("SCRIPT=$SCRIPT_DIR/$(basename "$0")")
  python3 - "${args[@]}" <<'PY_INFO'
# info --json: 웹 화면(test_web.py)이 쓰는 설정·파일·회차 구조. 회차 설명은 help n1~n9와 같은 내용
import json, os, sys
A = dict(a.split('=', 1) for a in sys.argv[1:])
g = lambda k, d='': A.get(k, d)
ex = lambda p: bool(p) and os.path.exists(p)
B = lambda p: os.path.basename(p) if p else ''
h = lambda k: g(k) == '1'   # 훅이 실행 파일에 있는지 (bin_has)

gnb = B(g('GNB_CONF'))
UE = dict(label='UE', role='NTN UE', conf=B(g('UE_CONF')), uecap=B(g('UECAP')), note='position0 북극 고정, chanmod SAT_LEO_REGEN', opts=g('UE_NTN_OPTS') or '없음')
ue = lambda **k: dict(UE, **k)
one = lambda pid, title, mode, gn, ues, steps, **k: dict(id=pid, title=title, mode=mode, gnb=gn, ues=ues, steps=steps, **k)
G = lambda note, conf=None, copy=False: dict(conf=conf or gnb, note=note, copy=copy)
n6_ok = h('H_UE_SIB19_DROP') or h('H_SIB19_CUT')
# n3a·n8r은 기본 conf가 아니라 validity만 바꾼 사본(make_variants의 LOAD_BASE)으로 뜸 → 구성도 conf도 그 이름이어야 웹이 돌고 있는 gNB를 알아봄
LV = g('LOAD_VALIDITY')
GL = lambda: G(f"기본 conf에서 ntn-UlSyncValidityDuration만 {LV} s (사본)", f"gnb_ntn_val{int(LV):03d}.conf", True) if LV.isdigit() else G('기본 conf')
P = [
    dict(id='n1', title='SIB19 방송과 생애주기', tcs=['NT-00', 'NT-01', 'NT-02', 'NT-03', 'NT-04', 'NT-05', 'NT-08', 'NT-09'], variants=[one(
        'n1', 'UE 연결 전·중·후 SIB19', 'single', G('gNB MAC pcap으로 송출 SIB19 전수 기록'), [UE],
        [f"gNB 기동 → {g('N1_PRE', '20')} s (UE 연결 전)", 'UE 기동·접속·ping', f"{g('N1_HOLD', '60')} s 유지", 'UE 해제',
         f"{g('N1_POST', '20')} s (UE 연결 종료 뒤)", 'gNB 정지'])],
         looks=['SIB19 송출 간격·디코딩 오류', '필드(epoch·Koffset·validity·ta-Common·ephemeris), kmac 없음 (NT-08)',
                '궤도 정합·양자화 상한', 'SIB1 valueTag 불변·P-RNTI 없음 (NT-04 ①)', '생애주기 구간별 epoch (NT-05)']),
    dict(id='n2', title='반복 접속', tcs=['NT-10', 'NT-13', 'NT-23', 'NT-24', 'NT-25', 'NT-26', 'NT-27', 'NT-28', 'NT-29'], variants=[one(
        'n2', f"{g('N2_CYCLES', '10')}회 반복", 'repeat', G(f"앞 {g('N2_DEBUG_CYCLES', '2')}회는 MAC debug (DCI k·실제 슬롯)"), [UE],
        ['gNB 기동', '회차마다 UE 기동 → 접속 → ping (일부 회차 iperf UDP) → 해제', f"{g('N2_CYCLES', '10')}회 반복", 'gNB 정지'])],
         looks=['RA 단계별 슬롯과 RAR 창·경합 해소 여유', 'HARQ-ACK·PUSCH 슬롯 = k + Koffset', 'RAR grant의 Msg3 슬롯 (NT-25)',
                'RRC·등록·PDU 세션 완결과 시간 (NT-26~29), BL 대조']),
    dict(id='n3', title='HARQ·L2 부하', tcs=['NT-14', 'NT-15', 'NT-16', 'NT-17', 'NT-18', 'NT-19', 'NT-20', 'NT-21', 'NT-22'], variants=[
        one('n3a', '기본 (HARQ 16)', 'load', GL(), [UE], ['UE 1회 접속', f"UDP DL·UL 포화 → TCP DL·UL ({g('N3_TIME', '20')} s씩)", '해제']),
        one('n3b', 'HARQ 32', 'load', G('gNBs 블록에 num_dlharq·num_ulharq 32 (사본)', 'gnb_ntn_harq32.conf', True), [UE], ['n3a와 같은 부하'],
            skip='' if g('N3B_MACRLC') else 'N3B_MACRLC 비어 있음'),
        one('n3c', 'HARQ 피드백 끔', 'load', G('disable_harq = 1 (사본)', 'gnb_ntn_noharq.conf', True), [UE], ['n3a와 같은 부하'],
            skip='' if g('N3C_GNB') else 'N3C_GNB 비어 있음'),
        one('n3d', '피드백 끈 번호 즉시 해제', 'load', G('n3c 사본' + (' + HARQ_FB_MASK 훅 (일부 번호만 끔)' if h('H_HARQ_FB_MASK') else ''), 'gnb_ntn_noharq.conf', True), [UE],
            [f"UDP DL 포화 {g('N3D_TIME', '10')} s"], skip='' if g('N3C_GNB') and g('N3D_TIME', '10') != '0' else 'N3C_GNB 비어 있음 또는 N3D_TIME=0')],
         looks=['HARQ 프로세스 ID 분포 (16 vs. 32)', '처리율 wall·무선 환산', 'RLC·PDCP 타이머 vs. RTT', '피드백 끈 구성의 DL 재전송·메모리 (NT-17)']),
    dict(id='n4', title='패스 전체, 연결 하나 유지', tcs=['NT-11', 'NT-14', 'NT-10'], variants=[
        one('n4', 'Koffset ' + g('N4_KOFFSETS', '20').replace(' ', '·'), 'pass', G('Koffset 값마다 한 번 (기본 conf, 나머지는 사본)'), [UE],
            ['UE 1회 접속', f"연속 ping, 궤도 시각이 패스 끝에 이를 때까지 (최대 {g('N4_WALL', '900')} s)", '해제']),
        one('n4e', 'UE 위치 오차', 'pass', G('MAC debug'), [ue(conf='ue_ntn_poserr.conf', note=f"position0 y {g('N4E_POS_ERR_M', '-500')} m (사본)", copy=True)],
            ['패스 전체 한 번 더', 'gNB가 잰 TA 잔차·TA 명령 (폐루프 TA 추종)'], skip='' if g('N4E_POS_ERR_M', '-500') else 'N4E_POS_ERR_M 비어 있음')],
         looks=['앙각별 UL/DL 지연·Doppler, 앙각 구간별 ping 손실', '고정 Koffset으로 연결 유지·재RA·UL 실패 (NT-11)', 'SFN 롤오버 (NT-14)', 'TA 추종 (NT-10)']),
    dict(id='n5', title='feeder link 지연·단절', tcs=['NT-30', 'NT-31'], variants=[
        one('n5a', '추가 지연 단계', 'feeder', G('5GC 컨테이너에 netem 지연'), [UE],
            [f"지연 {g('FEEDER_DELAYS', '0 20 50 100 200 400').replace(' ', '·')} ms마다", 'gNB 기동(NG Setup) → UE 접속·ping → 해제 → gNB 정지']),
        one('n5b', '단절 복구', 'feeder', G('N2/N3 양방향 100% 손실'), [UE],
            ['gNB 1회 기동', f"단절 {g('FEEDER_OUTAGES', '10 60').replace(' ', '·')} s마다: UE 접속 → 연속 ping → 단절 → 복구 → 재접속"])],
         looks=['설계 범위 안 NG 절차 성공과 임계 지연', '단절 중 gNB 생존·SCTP·NG Setup 재수립·재접속']),
    dict(id='n6', title='T430 만료와 회복', tcs=['NT-06'], hook='t430', variants=[one(
        'n6', '모드 ' + g('N6_MODES', 'default resume ra').replace(' ', '·') if h('H_UE_SIB19_DROP') else 'gNB SIB19 송출 차단', 'single',
        G('SIB19는 그대로 송출' if h('H_UE_SIB19_DROP') else 'OAI_TEST_SIB19_CUT 훅으로 송출 차단'), [UE],
        [f"UE RRC가 SIB19를 {g('N6_UE_DROP', '30:15')} (무선 s) 동안 무시 → T430 만료", '연속 ping으로 회복 시간'] if h('H_UE_SIB19_DROP')
        else ['SIB19 N개 송출 차단', '만료·회복 관찰'])],
         looks=['T430 만료, gNB UL 실패 감지·해제', '크래시 없음, 만료 뒤 재동기']),
    dict(id='n7', title='Koffset 스윕', tcs=['NT-07', 'NT-25'], variants=[one(
        'n7', 'Koffset ' + g('KOFFSET_SWEEP', '').replace(' ', '·'), 'sweep', G('cellSpecificKoffset만 바꾼 사본, MAC debug', 'gnb_ntn_kNNN.conf', True), [UE],
        ['값마다 UE 1회 접속 → ping → UDP UL·DL', '해제'])],
         looks=['HARQ-ACK·PUSCH·Msg3 슬롯 차 = k + Koffset (전 grant 전수)', '접속 경계 (앙각 0°, RTT 18.89 ms)', '설계값 14의 SI PDCCH 문제 회피']),
    dict(id='n8', title='PDCP 순서 맞춤', tcs=['NT-21', 'NT-18'], hook='pdcp', variants=[
        one('n8r', 'RLC PDU 버림', 'load', GL(), [ue(opts=(g('UE_NTN_OPTS') or '') + f" + OAI_TEST_RLC_RX_DROP={g('N8_DROP', '50:1000')}")],
            ['UDP DL로 부하, UE RLC가 DL PDU를 일정 간격으로 버림']),
        one('n8f', '피드백 끈 사본 + 같은 버림', 'load', G('disable_harq = 1 (사본)', 'gnb_ntn_noharq.conf', True), [UE], ['HARQ 재전송 없이 RLC AM만으로 복구'],
            skip='' if g('N8F', '1') == '1' and g('N3C_GNB') else 'N8F=0 또는 피드백 끈 사본 없음')],
         looks=['손실 거의 0%·순서 뒤바뀜 0 (NT-21)', 'HARQ 없이 손실 1% 미만, RLC 최대 재전송·재수립 0 (NT-18)']),
    dict(id='n9', title='통상 SI 변경 (SIB2)', tcs=['NT-04'], hook='sib2chg', variants=[one(
        'n9', 'SIB2 q-Hyst 변경', 'single', G(f"훅: 첫 other-SI 뒤 {g('N9_CHANGE_AFTER', '60')} s에 SIB2 변경, gNB MAC pcap"), [UE],
        ['UE 1회 접속', f"{g('N9_HOLD', '60')} s 관찰", '해제'])],
         looks=['SIB2 판 수, 변경 전후 SIB1 valueTag, 변경 뒤 P-RNTI', 'UE가 바뀐 SIB2를 다시 받는지']),
]
NEED = {'n6': (n6_ok, '훅 없음: ./ntn_hooks.sh apply t430 → UE 다시 빌드'), 'n8': (h('H_RLC_RX_DROP'), '훅 없음: ./ntn_hooks.sh apply pdcp → 다시 빌드'),
        'n9': (h('H_SIB2_CHANGE'), '훅 없음: ./ntn_hooks.sh apply sib2chg → gNB 다시 빌드')}
for p in P:
    ok, why = NEED.get(p['id'], (True, ''))
    p['available'], p['skip'] = ok, ('' if ok else why)
files = [dict(role=r, path=p, exists=ex(p)) for r, p in (
    ('gNB conf', g('GNB_CONF')), ('UE conf', g('UE_CONF')), ('UE uecap', g('UECAP')), ('BL gNB conf', g('BL_GNB_CONF')), ('BL UE conf', g('BL_UE_CONF')))]
# 시험 항목 (웹 화면 '시험 항목' 탭): 주제별 그림 + TC별 보는 것. 그림 종류: seq bars matrix slots ntn(위성 구성)
_IT = {0: "위성 정보 공급 인터페이스", 1: "SIB19 생성 및 스케줄링", 2: "ntn-Config-r17 내용 정확성", 3: "ephemeris 표현 형식 지원", 4: "SIB19 주기 갱신 및 SI change notification",
       5: "epochTime 라벨 정합성", 6: "T430(ntn-UlSyncValidityDuration) 만료 시 동작", 7: "cellSpecificKoffset 적용", 8: "kmac 미송출 확인 (재생형)",
       9: "ta-Common / drift / driftVariation 처리", 10: "폐루프 TA 명령과 UE 사전 보정의 정합", 11: "동적 Koffset 갱신", 12: "고정 RTT 가정 코드 탐색·제거",
       13: "k1·k2 + Koffset의 UE 처리 시간(N1·N2) 여유", 14: "SFN / slot wrap-around 처리", 15: "32 DL HARQ process", 16: "32 UL HARQ process",
       17: "HARQ feedback disabled 동작", 18: "HARQ feedback disable → RLC AM 재전송 위임", 19: "RLC AM 윈도우 정지 정량 분석", 20: "RLC 타이머 NTN 적합성",
       21: "PDCP t-Reordering / COUNT 안정성", 22: "PDCP discardTimer 적합성", 23: "ra-ResponseWindow NTN 확장", 24: "contention resolution timer 확장",
       25: "RAR grant의 Koffset 반영", 26: "long-delay RRC Setup 절차", 27: "RRC 타이머 NTN 적합성", 28: "NG Setup 및 Registration 경로",
       29: "PDU Session 수립 및 N3 tunnel", 30: "feeder-link 지연 하 NG 절차", 31: "feeder-link 단절 및 복구", 32: "슬롯 집성(aggregation) 설정 및 슬롯 선점",
       33: "반복 구간과 피드백 타이밍의 정합 (Koffset 조합)", 34: "RV 순환 및 HARQ feedback disabled 조합", 35: "Msg3 repetition 요청 식별 및 RAR 반영",
       36: "DMRS bundling 윈도우의 스케줄러 제약", 37: "링크 적응 부재 하 고정 MCS·반복 정책 결정"}
_PH = {0: "n1", 1: "n1", 2: "n1", 3: "n1", 4: "n1", 5: "n1", 6: "n6", 7: "n7", 8: "n1", 9: "n1", 10: "n2", 11: "n4", 12: "scan", 13: "n2", 14: "n3",
       15: "n3", 16: "n3", 17: "n3", 18: "n3", 19: "n3", 20: "n3", 21: "n3", 22: "n3", 23: "n2", 24: "n2", 25: "n2", 26: "n2", 27: "n2",
       28: "n2", 29: "n2", 30: "n5", 31: "n5", 32: "scan", 33: "scan", 34: "scan", 35: "scan", 36: "scan", 37: "n3"}
_W = {0: '위성 위치·시각을 gNB에 넣는 경로 (rfsim 모델 밖 입력 통로 유무)', 1: 'SIB19 생성, si-SchedulingInfo 등재, 송출 주기',
      2: 'SIB19 필드값(epoch·Koffset·validity·ta-Common·ephemeris)과 conf 일치', 3: 'ephemeris 두 형식(위치·속도 / 궤도 요소) 지원',
      4: '내용 변경 시 valueTag 증가와 Short Message(P-RNTI) 통지', 5: 'epochTime 라벨과 실제 위치 계산 시각의 일치',
      6: '유효 기간 안에 SIB19를 못 받은 UE의 UL 중단, 재수신 뒤 회복', 7: 'PUSCH·PUCCH·Msg3 시점에 Koffset 가산',
      8: '재생형 탑재에서 kmac 미포함', 9: '공통 TA·변화율 생성과 UE 사전 보정 반영', 10: 'gNB TA 명령(MAC CE)과 UE 자체 보정의 중복·충돌 여부',
      11: '위성 이동에 따른 Koffset 갱신 경로 (패스 전체)', 12: '지상망 RTT를 상수로 가정한 코드 탐색 (정적 점검)',
      13: 'UE 처리 시간 N1·N2 대비 HARQ-ACK·PUSCH 시점 여유', 14: 'Koffset 가산 뒤 SFN 1023 → 0 넘김 처리',
      15: 'nrofHARQ-ProcessesForPDSCH n32 구성과 실제 사용', 16: 'UL HARQ 프로세스 32 구성과 실제 사용',
      17: '피드백 끈 프로세스의 ACK 생략과 즉시 재사용', 18: '피드백 끈 상태의 손실을 RLC AM이 복구', 19: '긴 RTT에서 RLC 송신 윈도우 정체 정량',
      20: 't-PollRetransmit·t-Reassembly·t-StatusProhibit 대 RTT', 21: '순서 바뀐 PDU 대기와 COUNT 연속성', 22: '긴 지연에서 SDU 폐기 시점 적정성',
      23: 'RAR 대기 창 v1700 확장 (기존 상한 sl80)', 24: 'Msg4 대기 타이머 v1700 확장', 25: 'RAR grant로 정한 Msg3 시점에 Koffset 반영',
      26: 'RTT가 긴 상태의 RRCSetup 완료', 27: 'T300·T301·T310·T311 등 대 RTT', 28: 'NG Setup, 등록(Registration) 경로',
      29: 'PDU Session 수립과 N3 터널 사용자 데이터', 30: 'N2·N3 추가 지연에서 NG 절차 성공 범위', 31: '피더 링크 단절 중 gNB 생존, SCTP·NG Setup 재수립',
      32: '슬롯 집성·반복 설정 유무 (정적 점검)', 33: '반복 구간과 피드백 시점 조합 (정적 점검)', 34: 'RV 순환과 피드백 끔 조합 (정적 점검)',
      35: 'Msg3 반복 요청 식별과 RAR 반영 (정적 점검)', 36: 'DMRS bundling 창의 스케줄러 제약 (정적 점검)', 37: '피드백 없는 프로세스의 MCS 고착·발산'}
_tcs = lambda a, b: [dict(tc=f'NT-{i:02d}', item=_IT[i], ph=_PH[i], what=_W[i]) for i in range(a, b + 1)]
T = dict(intro='LEO 위성(재생형, gNB 탑재) 구간을 rfsim 위성 채널로 흉내 내고, OAI가 Rel-17 NTN 절차를 따르는지 확인', topics=[
    dict(name='SIB19·위성 정보', sub='gNB가 위성 궤도·타이밍 정보를 SIB19로 알리고, UE가 그 유효 기간을 지키는지', tcs=_tcs(0, 6), figs=[
        dict(type='ntn', title='시험 구성과 SIB19 내용', input=dict(l='위성 정보 입력', tc=['NT-00']),
             service=dict(l='서비스 링크'), feeder=dict(l='피더 링크 (N2·N3)'),
             box=dict(title='SIB19 (ntn-Config-r17)', tc=['NT-01', 'NT-02'], items=[
                 dict(l='ephemeris: 위치·속도 / 궤도 요소', tc=['NT-03']), dict(l='epochTime', tc=['NT-05']),
                 dict(l='cellSpecificKoffset', tc=['NT-07']), dict(l='ta-Common · drift', tc=['NT-09']),
                 dict(l='kmac (재생형은 없음)', tc=['NT-08']), dict(l='ntn-UlSyncValidityDuration (T430)', tc=['NT-06'])])),
        dict(type='seq', title='SIB19 생애주기', lanes=['UE', 'gNB (위성)'], msgs=[
            dict(f=1, t=0, l='SIB19 (주기 송출)', tc=['NT-01', 'NT-02']),
            dict(f=0, t=0, l='위치·TA·Koffset 사전 보정, T430 시작'),
            dict(f=1, t=0, l='Short Message (P-RNTI)', sub='SI 변경 통지 → valueTag 증가', tc=['NT-04']),
            dict(f=0, t=0, l='T430 만료 → UL 중단', k='x', tc=['NT-06']),
            dict(f=1, t=0, l='SIB19 재수신 → UL 재개', tc=['NT-06'])])]),
    dict(name='타이밍·스케줄링', sub='긴 왕복 지연을 UL 시점(Koffset)과 TA로 메우는지', tcs=_tcs(7, 14), figs=[
        dict(type='slots', title='UL 시점에 Koffset 가산 (슬롯)', n=16, rows=[
            dict(l='DL (gNB → UE)', cells=[dict(s=0, l='DCI'), dict(s=2, l='PDSCH')]),
            dict(l='UL (UE → gNB)', cells=[dict(s=13, l='PUSCH', k='ul'), dict(s=15, l='ACK', k='ul')])],
             arrows=[dict(a=[0, 0], b=[1, 13], l='k2 + Koffset', tc=['NT-07', 'NT-13']), dict(a=[0, 2], b=[1, 15], l='k1 + Koffset', tc=['NT-13'])],
             note='가산 뒤 SFN이 1023을 넘으면 0으로 넘김 (NT-14)', tc=['NT-14']),
        dict(type='seq', title='TA: 사전 보정 + 폐루프', lanes=['UE', 'gNB (위성)'], msgs=[
            dict(f=0, t=0, l='사전 보정: 서비스 링크 RTT + ta-Common', tc=['NT-09']),
            dict(f=1, t=0, l='TA command (MAC CE)', sub='폐루프 미세 조정 — 사전 보정과 중복 여부', tc=['NT-10']),
            dict(f=1, t=0, l='SIB19 Koffset 갱신', sub='패스 동안 위성 거리 변화', tc=['NT-11'])])]),
    dict(name='재전송·순차 전달', sub='긴 RTT에서 HARQ 프로세스가 모자라거나 피드백을 끌 때 L2가 버티는지', tcs=_tcs(15, 22), figs=[
        dict(type='bars', title='HARQ 프로세스 수', unit='개', rows=[dict(l='기본', v=16), dict(l='NTN 확장 (Rel-17)', v=32, k='hl')],
             note='RTT 동안 보낼 수 있는 TB 수 = 프로세스 수 → 긴 RTT에서 처리율 상한', tc=['NT-15', 'NT-16']),
        dict(type='matrix', title='HARQ 피드백을 끄면 복구 책임이 위 계층으로', cols=['피드백 켬', '피드백 끔'], rows=[
            dict(l='MAC HARQ', tc=['NT-17'], cells=['ACK·NACK 대기 후 재전송', '!ACK 없이 프로세스 즉시 재사용']),
            dict(l='RLC AM', tc=['NT-18', 'NT-19', 'NT-20'], cells=['남은 손실만 재전송', '!손실 복구 전담, 윈도우·타이머 부담']),
            dict(l='PDCP', tc=['NT-21', 'NT-22'], cells=['거의 순서대로 도착', '!reordering 대기·폐기 타이머 영향'])])]),
    dict(name='접속 절차', sub='RTT가 긴 상태에서 RA·RRC·NAS 절차가 타이머 안에 끝나는지', tcs=_tcs(23, 29), figs=[
        dict(type='seq', title='접속부터 데이터까지', lanes=['UE', 'gNB (위성)', '5GC'], msgs=[
            dict(f=1, t=2, l='NG Setup', tc=['NT-28']),
            dict(f=0, t=1, l='Msg1 PRACH'),
            dict(f=1, t=0, l='Msg2 RAR', sub='ra-ResponseWindow 확장', tc=['NT-23']),
            dict(f=0, t=1, l='Msg3', sub='RAR grant 시점 + Koffset', tc=['NT-25']),
            dict(f=1, t=0, l='Msg4 RRCSetup', sub='contention resolution 타이머 확장', tc=['NT-24', 'NT-26']),
            dict(f=0, t=1, l='RRCSetupComplete', sub='T300 등 RRC 타이머 대 RTT', tc=['NT-27']),
            dict(f=0, t=2, l='Registration', tc=['NT-28']),
            dict(f=0, t=2, l='PDU Session · N3 터널', tc=['NT-29'])])]),
    dict(name='피더 링크', sub='위성과 지상 사이(N2·N3)가 늦어지거나 끊길 때', tcs=_tcs(30, 31), figs=[
        dict(type='ntn', title='피더 링크 지연·단절', hl='feeder', service=dict(l='서비스 링크'),
             feeder=dict(l='N2·N3 지연 0~400 ms / 단절 10~60 s', tc=['NT-30', 'NT-31']),
             box=dict(title='보는 것', items=[dict(l='지연 단계별 NG 절차 성공', tc=['NT-30']), dict(l='단절 중 gNB 생존', tc=['NT-31']),
                                             dict(l='복구 뒤 SCTP·NG Setup 재수립', tc=['NT-31'])]))]),
    dict(name='반복 전송·MCS 정책', sub='피드백 없이 신뢰도를 얻는 수단(반복·RV·고정 MCS)의 구현 여부', tcs=_tcs(32, 37), figs=[
        dict(type='slots', title='반복 전송 (예시, 대부분 정적 점검)', n=10, rows=[
            dict(l='PUSCH 반복', cells=[dict(s=0, l='RV0', k='ul'), dict(s=1, l='RV2', k='ul'), dict(s=2, l='RV3', k='ul'), dict(s=3, l='RV1', k='ul')]),
            dict(l='Msg3 반복', cells=[dict(s=6, l='Msg3', k='ul'), dict(s=7, l='Msg3', k='ul')])],
             spans=[dict(r=0, a=0, b=3, l='집성·RV 순환 · DMRS bundling 창', tc=['NT-32', 'NT-34', 'NT-36']), dict(r=1, a=6, b=7, l='Msg3 반복', tc=['NT-35'])],
             note='반복이 끝난 뒤 피드백 시점 (NT-33), 피드백이 없을 때 MCS 정책 (NT-37)', tc=['NT-33', 'NT-37'])])])
print(json.dumps(dict(
    group='NT', title='NTN 시험', script=g('SCRIPT'), script_dir=g('SCRIPT_DIR'), env_file=os.path.join(g('SCRIPT_DIR'), 'ntn.env'),
    site_env=g('SITE_ENV'), run_prefix='nt_', hook_tool=g('HOOK_TOOL'),
    paths=dict(OAI_DIR=g('OAI_DIR'), BUILD_DIR=g('BUILD_DIR'), CONF_DIR=g('CONF_DIR'), OUT_ROOT=g('OUT_ROOT')),
    bins={b: ex(os.path.join(g('BUILD_DIR'), b)) for b in ('nr-softmodem', 'nr-uesoftmodem')},
    tracer=ex(os.path.join(g('TRACER_DIR'), 'record')), files=files,
    default_phases=g('PHASES_DEFAULT').split(), phases=P, tests=T), ensure_ascii=False))
PY_INFO
}

# ================================ help =======================================
cmd_help() {
  case "${1:-}" in
  n1|n2|n3|n4|n5|n6|n7|n8|n9) sed -n "/^## $1 /,/^## /p" <<'HELP_PHASE' | sed '$d'
## n1 (NT-00~05, 08, 09) SIB19 방송과 생애주기
  gNB : gnb_ntn.conf (gNB MAC pcap gnb_n1_opt.pcap으로 송출 SIB19 전수 기록, GNB_OPT_PCAP=1)
  UE  : ue_ntn.conf + uecap.xml (UE MAC pcap으로 수신 SIB19 기록)
  순서: gNB 기동 → N1_PRE s (UE 연결 전) → UE 기동·rfsim 연결·접속·ping → N1_HOLD s → UE 해제·연결 종료 → N1_POST s (UE 연결 종료 뒤) → gNB 정지
  보는 것: SIB1 si-SchedulingInfo(주기·창), SIB19 송출 간격과 디코딩 오류(tshark malformed·expert),
           필드(epoch·Koffset·validity·ta-Common·drift·kmac·ephemeris; kmac 없음 = NT-08), 자체 궤도 계산(반지름·속도·위치 차/시간 차 vs. 속도·r⊥v),
           양자화 상한(TA 오차), SIB1 valueTag 불변·P-RNTI 없음(NT-04 ①), 생애주기 구간별 epoch(NT-05)
## n2 (NT-10, 13, 23~29) 반복 접속
  gNB : gnb_ntn.conf, 앞 N2_DEBUG_CYCLES회는 MAC debug 로그로 DCI k·실제 슬롯 추출
  UE  : 회차마다 기동 → 접속 → ping(PING_COUNT) → (N2_DATA_CYCLES 회차만 iperf UDP) → 해제. N2_CYCLES회
  보는 것: RA 단계별 슬롯(PRACH→RAR, RAR→Msg3, Msg3→Msg4 ACK)과 RAR 창·경합 해소 타이머(UE)·RA 감시 시간(gNB) 여유,
           HARQ-ACK·PUSCH 슬롯 = k1·k2 + Koffset (NT-07), RAR grant의 Msg3 슬롯 = k2 + Δ + 2^μ·Koffset (NT-25),
           RRC·등록·PDU 세션 완결과 시간 (NT-26~29), BL 기록과 대조
## n3 (NT-14~22) HARQ·L2 부하
  gNB : n3 gnb_ntn.conf / n3b gnb_ntn_harq32.conf (gNBs 블록에 N3B_MACRLC, OAI에 키가 있을 때만)
        n3c gnb_ntn_noharq.conf (gNBs 블록에 N3C_GNB = disable_harq = 1): HARQ 피드백 끈 상태의 같은 부하 → NT-17(RRC 비트맵·DL 재전송 0), NT-18(RLC 위임), NT-37(DL MCS 추이)
  UE  : 1회 접속 → UDP DL·UL 포화(N3_UDP_*_BW) → TCP DL·UL (N3_TIME s씩) → 해제
  보는 것: HARQ 프로세스 ID 분포(T 기록 MAC PDU의 harqid, 16 vs. 32), 처리율 wall·무선 환산,
           RLC·PDCP 타이머 vs. RTT(페이퍼 분석 입력), SFN 롤오버 중 오류
  n3d : n3c 사본, UDP DL 포화 N3D_TIME s → 피드백 끈 번호를 HARQ-ACK 시점 전에 다시 쓰는지(즉시 해제, NT-17)
        T 기록의 DL MAC PDU HARQ 번호·슬롯으로 분석 (N3D_DEBUG=1이면 MAC debug로 송신별 PUCCH 유무까지, 대신 로그 부하로 끊길 수 있음)
        훅 OAI_TEST_HARQ_FB_MASK가 있으면 N3D_FB_MASK(기본 FF000000 = 0~7번 끔)로 일부 번호만 끔 → 켠 번호는 결과 뒤에만 재사용하는지도
  메모리: n3a·n3c·n3d 부하 동안 gNB VmRSS 1 s 간격 (data_<tag>_rss.txt, RSS_SAMPLE=1) → 피드백 끈 구성의 누수 여부(NT-17)
## n4 (NT-11, 14) 패스 전체, 연결 하나 유지
  rfsim은 UE 연결마다 궤도를 앙각 0°부터 다시 시작 → 재접속 반복으로는 패스(pass, 위성 1회 통과)를 훑을 수 없어 연결 하나를 유지
  gNB : gnb_ntn.conf
  UE  : 1회 접속 → 연속 ping(N4_PING_INT s, -D -O) → gNB 로그 궤도 시각이 N4_END_T s(패스 끝 +385.7 s 직전)에 이르거나 패스 반복(궤도 시각이 −385.7 s로 돌아감)이 보이면 종료 (최대 N4_WALL s wall)
  Koffset: N4_KOFFSETS 값마다 한 번씩 (기본 "20"). "20 14"면 설계값 14 사본으로 한 번 더 → 상승 쪽 첫·하강 쪽 마지막 ping 성공 앙각 = 14가 덮는 범위
  보는 것: 궤도 시각별 앙각·UL/DL 지연·Doppler(gNB·UE 로그) → obs/pass_track.csv, 앙각 구간별 ping 손실,
           고정 Koffset으로 연결이 유지되는지·재RA·UL 실패(NT-11), SFN 롤오버(NT-14)
  n4e : ue_ntn_poserr.conf(position0 y + N4E_POS_ERR_M, 기본 -500 m: UE가 늦게 도착하는 쪽) + gNB MAC debug로 패스 전체 한 번 더 (NT-10)
        rfsim 위성 모델의 UE는 북극 고정이라 UE 사전 보정만 어긋남 → 사전 보정 오차(앙각 따라 변함)를 폐루프 TA가 따라가는지:
        gNB가 잰 TA 잔차 31±2 비율(앙각 구간별), TA 명령, UL 실패. N4E_POS_ERR_M을 비우면 생략
## n5 (NT-30, 31) feeder link
  a: FEEDER_DELAYS(추가 RTT ms)마다 netem 적용 → gNB 기동(NG Setup) → UE 1회 접속·ping → 해제 → gNB 정지
     지연은 5GC 컨테이너(FEEDER_CONTAINERS) 안에서 gNB 주소로 가는 패킷에만 (캡처 시각 = gNB 관점)
  b: gNB 1회 기동 → FEEDER_OUTAGES(s)마다 UE 접속 → 연속 ping → N2/N3 양방향 100% 손실 → 복구 → FEEDER_RECOVER s 관찰 → 재접속
  보는 것: 설계 범위(FEEDER_DESIGN_RTT) 안 NG 절차 성공과 임계 지연, 단절 중 gNB 생존·SCTP·NG Setup 재수립·재접속
## n6 (NT-06) T430 만료와 회복
  훅: ntn_t430.patch (./ntn_hooks.sh apply t430 뒤 UE 다시 빌드, 상태는 ./ntn_hooks.sh status). 실행 파일에 훅이 없으면 회차를 생략
  UE 훅이 있으면: gNB는 SIB19를 그대로 보내고 UE RRC가 N6_UE_DROP(무선 s, 기본 30:15) 동안 무시 → T430 만료.
    N6_MODES(default·resume·ra)마다 1회: default=OAI 원래 동작, resume=38.321 5.2a 상향 재개(SR → sr-TransMax → C-RNTI RA),
    ra=SIB19 재획득 즉시 C-RNTI RA. 연속 ping으로 회복 시간, n6_recovery.csv에 만료·SIB19·RA·gNB UL Failure·해제 시각
  UE 훅이 없고 gNB 훅(OAI_TEST_SIB19_CUT_AFTER/_COUNT)이 있으면: N6_CUT_COUNTS개(기본 40, 75) 송출 차단
  보는 것: T430 만료, gNB UL 실패 감지·해제, 크래시 없음, 만료 뒤 재동기
## n7 (NT-07, 25) Koffset 스윕
  모든 접속이 앙각 0°(RTT 18.89 ms)에서 일어남 → 20(rfsim 시험값)·19·18(경계)·14(설계값)·10·40으로 실제 접속 경계를 실측
  gNB : gnb_ntn_kNNN.conf (cellSpecificKoffset만 KOFFSET_SWEEP 값으로 바꾼 사본), MAC debug
  UE  : 값마다 1회 접속 → ping → UDP UL·DL 각 N7_TIME s → 해제
  UE 접속 최대 대기 N7_ATTACH_TIMEOUT(90 s): OAI UE는 RA 실패 뒤 재시도하지 않음. 접속 앙각은 RA 완료 시점의 gNB 궤도 로그로 기록
  보는 것: HARQ-ACK·PUSCH·Msg3 슬롯 차 = k + Koffset (전 grant 전수, 위반 0), Koffset 10의 접속 여부(SIB19 수신 여부로 원인 구분),
           EN-03 채택값 14가 같은 SI PDCCH 문제를 피하는지, 접속 실패는 접속 시점 앙각으로 수용 범위 밖인지 구분
## n8 (NT-21) PDCP 순서 맞춤
  훅: ntn_pdcp.patch (./ntn_hooks.sh apply pdcp 뒤 gNB·UE 다시 빌드, 상태는 ./ntn_hooks.sh status). 실행 파일에 훅이 없으면 회차를 생략
  n8r : UE에 OAI_TEST_RLC_RX_DROP=N8_DROP → UE RLC가 DL 데이터 PDU를 일정 간격으로 버림 → UDP DL N8_UDP_BW로 N8_TIME s
        보는 것: 손실 거의 0%·순서 뒤바뀜 0 (RLC 재전송과 PDCP 순서 맞춤이 버린 PDU를 메움)
  n8f : gnb_ntn_noharq.conf(HARQ 피드백 끔) + 같은 버림 (N8F=1) → HARQ 재전송 없이 RLC AM만으로 복구되는지 (NT-18)
        보는 것: 손실 1% 미만, RLC 최대 재전송·RRC 재수립 0
## n9 (NT-04 ②) 통상 SI 변경
  훅: ntn_sib2chg.patch (./ntn_hooks.sh apply sib2chg 뒤 gNB 다시 빌드). 실행 파일에 훅이 없으면 회차를 생략
  gNB : gnb_ntn.conf + 훅 (첫 other-SI 스케줄 뒤 무선 N9_CHANGE_AFTER s에 SIB2 q-Hyst를 바꿔 다시 인코딩), gNB MAC pcap gnb_n9_opt.pcap
  UE  : 1회 접속 → N9_HOLD s 관찰 → 해제
  보는 것: SIB2 내용 판 수, 변경 전후 SIB1 valueTag, 변경 뒤 P-RNTI, UE가 바뀐 SIB2를 다시 받는지 (obs/si_change.json)
## 끝
HELP_PHASE
    ;;
  env) cat <<'HELP_ENV'
환경·동작 설정 (환경변수, -c <파일>, 또는 스크립트 옆 ntn.env)
  경로      OAI_DIR, BUILD_DIR, CONF_DIR(기본: 스크립트 위치), OUT_ROOT, GNB_CONF, UE_CONF, UECAP, BL_GNB_CONF, BL_UE_CONF
  시나리오  NTN_ALT_KM(600), NTN_MIN_ELEV(10), NTN_KOFFSET_MARGIN(1) — EN-03·DC-04/06, check·summary의 기대값 계산
  init      NTN_REF_CONF(참조 conf: 키 이름만 가져오고 값은 우리 결정), NTN_KOFFSET(20 = rfsim 시험값, 설계값 14는 산식), NTN_TA_COMMON(0), NTN_TA_DRIFT(0), NTN_POSVEL, NTN_CHAN_TYPE(SAT_LEO_REGEN), NTN_NOISE_DB(-100), FORCE
  UE        UE_OPTS(BL과 같음), UE_NTN_OPTS(--rfsimulator.options chanmod --time-sync-I … --cont-fo-comp 3), UE_PCAP(1), ATTACH_TIMEOUT(90 s)
  n1        N1_PRE(20 s), N1_HOLD(60 s), N1_POST(20 s), GNB_OPT_PCAP(1)
  n7        KOFFSET_SWEEP("10 11 … 20 40", 10~20은 1씩 + 큰 offset 40), N7_TIME(10 s), N7_ATTACH_TIMEOUT(90 s), UE_SIB1_WAIT(10 s), UE_STUCK_RETRY(3)
  n3·n8     LOAD_VALIDITY(30 s): 부하 회차만 ntn-UlSyncValidityDuration을 바꾼 사본 (빈 값이면 gnb_ntn.conf 그대로)
  n8        N8_DROP(50:1000), N8_UDP_BW(10M), N8_TIME(20 s), N8F(1: 피드백 끈 사본으로 n8f) — 훅: ./ntn_hooks.sh apply pdcp 뒤 OAI 다시 빌드
  n9        N9_CHANGE_AFTER(60 무선 s), N9_HOLD(60 s) — 훅 ntn_sib2chg.patch
  n2        N2_CYCLES(10), N2_DEBUG_CYCLES(2), N2_DATA_CYCLES("1"), MAC_DEBUG_OPTS, PING_COUNT(20), IPERF_UDP_BW(2M), IPERF_TIME(10 s)
  n3        N3_TIME(20 s), N3_UDP_DL_BW·N3_UDP_UL_BW(40M), N3_TCP(1), N3B_MACRLC("num_dlharq = 32; num_ulharq = 32;", 빈 값이면 n3b 생략), N3C_GNB("disable_harq = 1;", 빈 값이면 n3c 생략),
            N3D_TIME(10 s, 0이면 n3d 생략), N3D_FB_MASK("FF000000", 훅 있을 때), N3D_DEBUG(0), RSS_SAMPLE(1)
  n4        N4_WALL(900 s 최대), N4_END_T(380 s 궤도 시각), N4_PING_INT(1 s), N4_KOFFSETS("20", 예: "20 14"), N4E_POS_ERR_M(-500 m, 음수 = 늦은 도착 쪽, 빈 값이면 n4e 생략)
  n5        FEEDER_DELAYS("0 20 50 100 200 400" ms), FEEDER_DESIGN_RTT(30 ms), FEEDER_OUTAGES("10 60" s), FEEDER_RECOVER(30 s), FEEDER_CONTAINERS,
            긴 단절: FEEDER_LONG(1), FEEDER_LONG_MAX(비우면 SCTP 끊김 예상 + 180 s), FEEDER_LONG_HOLD(30 s), FEEDER_LONG_RECOVER(90 s)
  n6        N6_UE_DROP("30:15"), N6_MODES("default resume ra"), N6_OBSERVE(40), gNB 훅: N6_CUT_AFTER(30), N6_CUT_COUNTS("40 75") — 훅: ./ntn_hooks.sh apply t430 뒤 UE 다시 빌드
  결과      AUTO_BUNDLE(1), UPLOAD_BUNDLE(0: 1이면 업로드 묶음도), CLEAN_RAW(0), PHASES_DEFAULT("n1 n2 n3 n4 n5")
  코어망    CN5G_FILE, CN5G_AUTO(1이면 run 시작 때 올림), CN5G_WAIT(180 s), DN_IP, DN_CONTAINER, CN_IF, MYSQL_CONTAINER, MYSQL_PASS
예) sudo N2_CYCLES=5 FEEDER_DELAYS="0 50 200" ./ntn_test.sh run n2 n5
HELP_ENV
    ;;
  *) cat <<'HELP_MAIN'
ntn_test.sh — NT 그룹(NR-NTN 단독, 재생형 LEO 600 km) 시험. OAI rfsim(SAT_LEO_REGEN), gNB 1개 + nrUE

사용법
       ./ntn_test.sh init [참조 conf]          BL gnb.conf·ue.conf → gnb_ntn.conf·ue_ntn.conf (처음 한 번, FORCE=1이면 덮어씀)
  sudo ./ntn_test.sh cn5g up|down|status      코어망 컨테이너
  sudo ./ntn_test.sh check                    도구·환경·NTN 설정·BL 대비 차이 점검
  sudo ./ntn_test.sh run [n1 .. n9]           회차 실행 (생략 시 전부, n6·n8·n9는 훅이 있는 빌드에서만). 끝나면 결과표 출력
       ./ntn_test.sh scan [디렉터리]           OAI 소스 정적 점검 (코드 리뷰 TC 근거, root 불필요)
       ./ntn_test.sh summary <결과 디렉터리>    NT 결과표 + nt_dash.json (풀어 둔 업로드 묶음도 가능)
  sudo ./ntn_test.sh post|observe|bundle <결과 디렉터리>
       ./ntn_test.sh pack [out.tar.gz]        재현 패키지
       ./ntn_test.sh help [n1..n9|env]

회차 (자세히: help n1 … help n9)
  n1  NT-00~05, 08, 09  SIB19 방송·생애주기: 주기·디코딩 오류·필드·궤도 정합·양자화, valueTag·P-RNTI, kmac 미송출, 연결 전후 SIB19 고정
  n2  NT-10, 13, 23~29      반복 접속 10회: RA 슬롯·RAR grant의 Koffset·RRC·등록·PDU 세션, BL 대조
  n3  NT-14~22          HARQ·L2 부하: HARQ 프로세스 16 vs. 32, RLC·PDCP 타이머 vs. RTT, 피드백 끈 번호 즉시 해제(n3d)·메모리
  n4  NT-11, 14, 10     패스(pass, 위성 1회 통과) 전체를 연결 하나로 유지: 앙각별 지연·ping과 고정 Koffset, UE 위치 오차 패스(n4e)의 TA 추종
  n5  NT-30, 31         feeder link 추가 지연 단계·단절 복구 (tc netem)
  n6  NT-06             T430 만료·회복, t430 훅이 없으면 생략
  n7  NT-07, 25         Koffset 10~20·40 스윕 (앙각 0° 접속 경계), grant 전수 대조
  n8  NT-21, 18         PDCP 순서 맞춤(RLC PDU 버림 주입), 피드백 끈 사본의 RLC 복구(n8f), pdcp 훅이 없으면 생략
  n9  NT-04 ②          통상 SI 변경(SIB2) → valueTag·변경 통지·UE 재획득, SIB2 변경 훅이 없으면 생략

회차 태그 (로그·pcap·cycles.csv 이름): <회차><세부><값>
  n1                 SIB19 방송·생애주기 1회
  n2c01 … n2c10      반복 접속 (c = 반복 순번)
  n3a / n3b / n3c    HARQ·L2 부하: 기본 HARQ 16 / HARQ 32 사본 / HARQ 피드백 끈 사본
  n3d                피드백 끈 사본 + MAC debug (HARQ 번호 즉시 해제)
  n4 / n4k014 / n4e  패스 전체 유지: gnb_ntn.conf / Koffset 14 사본 (k = Koffset) / UE 위치 오차 사본 + MAC debug
  n8r / n8f          PDU 버림: 피드백 켬 / 피드백 끔
  n9                 SIB2 변경 (gNB 훅)
  n5a000 … n5a400    feeder 추가 RTT (값 = ms)
  n5b010 / n5b010new feeder 단절 (값 = 단절 s): 기존 UE 통신 복구 / 복구 뒤 새 UE 접속
  n6s040             SIB19 송출 차단 (gNB 훅, 값 = 차단 개수)
  n6def·n6res·n6ra   UE SIB19 무시 + 회복 방식 (UE 훅)
  n7k020 …           Koffset 스윕 (값 = Koffset)
  코드 리뷰 항목(NT-12, 17, 32~37)은 scan 결과로 근거를 모으고 결과표에 '확인 필요'·'Fail(ADD)'로 남김

시험용 훅 (n6·n8, 커밋·push하지 않음): ./ntn_hooks.sh apply t430 pdcp | revert | status | list
  훅 내용은 ntn_t430.patch·ntn_pdcp.patch. 넣거나 뺀 뒤 OAI 다시 빌드. 회차는 실행 파일에 훅이 있을 때만 시행 (check가 상태 표시)
  gNB 훅: ntn_harqmask.patch(n3d 부분 비활성), ntn_sib2chg.patch(n9 SIB2 변경) — ./ntn_hooks.sh apply harqmask sib2chg

대시보드: test_dashboard.html (브라우저에서 열고 [묶음 열기]로 업로드 묶음 또는 nt_dash.json 선택)
HELP_MAIN
    ;;
  esac
}

case "${1:-}" in
  init)    cmd_init "${2:-}" ;;
  info)    cmd_info ;;
  check)   cmd_check ;;
  run)     shift; cmd_run "$@" ;;
  scan)    cmd_scan "${2:-$PWD}" ;;
  post)    cmd_post "${2:-}" ;;
  observe) cmd_observe "${2:-}" ;;
  summary) cmd_summary "${2:-}" ;;
  bundle)  cmd_bundle "${2:-}" ;;
  pack)    cmd_pack "${2:-}" ;;
  cn5g)    [[ ${2:-status} == init ]] || need_root; cmd_cn5g "${2:-status}" ;;
  help|-h|--help) cmd_help "${2:-}" ;;
  *) cmd_help; exit 1 ;;
esac
