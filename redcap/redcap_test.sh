#!/bin/bash
# =============================================================================
# redcap_test.sh — RC 그룹(RedCap 단독, NTN 미적용) 시험 (OAI rfsim + T-tracer)
#        ./redcap_test.sh init                BL gnb.conf·ue.conf·uecap.xml → gnb_rc.conf·ue_rc.conf·ue_rc2.conf·uecap_rc.xml (처음 한 번)
#        ./redcap_test.sh scan [out_dir]      OAI 소스 정적 점검 → rc_code_scan.md·json (코드 근거, root 불필요)
#   sudo ./redcap_test.sh check               도구·환경·입력 파일·BL 대조·시험용 훅 점검
#   sudo ./redcap_test.sh run [p1 .. p5]      회차 실행 (생략 시 전부). 끝나면 post·observe·scan·summary·bundle 자동
#   sudo ./redcap_test.sh post <run_dir>      T 기록(.raw) → Wireshark용 pcap·텍스트
#   sudo ./redcap_test.sh observe <run_dir>   관측 정리 (rc_observations.md, obs/)
#        ./redcap_test.sh summary <run_dir>   RC 항목별 결과표 (rc_summary.txt) + 대시보드 데이터 (rc_dash.json). 풀어 둔 업로드 묶음도 가능
#   sudo ./redcap_test.sh bundle <run_dir>    업로드 묶음 (<run_dir>/<이름>_upload.tar.gz)
#        ./redcap_test.sh pack [out.tar.gz]   재현 패키지 (스크립트·conf·xml·훅·대시보드·README, OAI 코드 제외)
#        ./redcap_test.sh help [p1..p5|env]   사용법, 회차별 상세, 설정 변수
#   sudo ./redcap_test.sh cn5g up|down|status 코어망 컨테이너 (docker compose)
#
# RedCap UE는 capability 파일(uecap_rc.xml)과 nrUE --redcap 옵션(Msg3 RedCap LCID)으로 모사한다.
# OAI 소스 상태는 판단하지 않고 기록만 한다 (커밋, 수정 파일 수, 수정이 있으면 oai.diff).
# 판정은 summary가 실행 데이터·정적 검색·OAI 수정 기록으로 자동으로 하고, 근거를 표(표지·항목·실측·설정·기대 동작)로 남긴다
# (ntn_test.sh의 nt_dash.json과 같은 형식). 대시보드: test_dashboard.html → [묶음 열기]로 업로드 묶음 또는 rc_dash.json
#
# 회차
#   p1  RC-01, 01_1, 02~04   gNB 단독. gNB 기록의 SIB1 RedCap IE (P1_UE=1이면 일반 UE를 붙여 UE 수신 SIB1도 기록)
#   p2  RC-05~07     p2a notBarred / p2b barred(사본 생성), 각각 일반 UE → RedCap UE 순차 접속
#                    Msg3 LCID, gNB MAC의 RedCap 인식 로그, 접속 여부
#   p3  RC-08, 10~12, 15   p3a RedCap UE(긴 SN 미보고) / p3b RedCap UE(긴 SN 보고, 사본) / p3c 일반 UE(대조)
#                    p3d RedCap UE(256QAM 미보고, 사본) → RC-15 변조 차수 구성 확인
#                    UECapabilityInformation, RRCReconfiguration의 PDCP·RLC SN, MIMO 층, BWP
#   p4  RC-13, 14, 16   RedCap UE + 상대 UE 동시 접속, 동시 트래픽, P4_CYCLES회 반복
#                    상대 UE: P4_PAIR=redcap(기본, RedCap UE 2: ue_rc2.conf·IMSI 038·P4_UECAP_R2=2rx) | normal(일반 UE)
#                    RedCap UE capability는 P4_UECAP_R=base|longsn|64qam|2rx (기본 base)
#                    앞 P4_DEBUG_CYCLES회는 MAC debug 로그 → MAC 스케줄링 로그 추출 (PDSCH nrOfLayers는 RC-13 근거)
#                    매 회차 RedCap UE 해제 직후 남은 UE 단독 트래픽 (RC-13 해제 영향, p4_after.csv)
#   p5  RC-09        gNB 2 layer 설정(사본) + a 1Rx RedCap / b 2Rx RedCap / c 일반 UE
#                    → maxMIMO-Layers가 이 셀에 해당하는 capability 보고(밴드 조합 → featureSetCombination → per-CC)를
#                      반영하는지, gNB assert 없음. p5b는 P5B_UE_EXTRA(기본 --ue-nb-ant-rx 2)로 실제 수신 안테나도 2개
#
# 시험용 훅 (OAI 소스에 넣는 진단 코드, 커밋·push하지 않음): 스크립트 옆의 rc_hooks.sh(공용 도구 ../common/oai_hooks.sh -g rc 바로가기)와 rc_<이름>.patch로
#   넣고 뺀다 (./rc_hooks.sh list | apply <이름> | revert | status [-q]). check가 상태를 보여 주고, run은 run.env(<이름>_hooks, bin_hooks)에 남긴다.
#   지금 RC 회차는 훅이 없어도 모두 돈다 (훅은 앞으로 고장 주입·진단 로그가 필요할 때 더함)
#
# 파일 (CONF_DIR, 기본: 스크립트 위치)
#   gnb_rc.conf                gNB (BL gnb.conf + [RedCap] 블록). 모든 회차 공통. init으로 만들거나 직접 준비
#   gnb.conf                   BL 원본 (init 입력, check·run의 BL 대조)
#   ue.conf, uecap.xml         일반 UE (BL과 같은 파일, IMSI 036)
#   ue_rc.conf, uecap_rc.xml   RedCap UE (IMSI 037), ue_rc2.conf 두 번째 RedCap UE (IMSI 038, p4)
#
# UE 배치: UE마다 네트워크 네임스페이스(rc_n=일반, rc_r=RedCap). tools/scripts/multi-ue.sh와 같은 방식이되
#          이름·대역을 겹치지 않게 하고(10.231/10.232.1.0/24) iptables는 건드리지 않으며, 종료 시 삭제한다.
# 설정은 아래 기본값을 쓰고, 같은 이름의 환경변수나 -c <env 파일>(없으면 스크립트 옆 redcap.env)로 덮어쓴다.
#   sudo P4_CYCLES=5 ./redcap_test.sh run p4
# =============================================================================
set -u

REAL_USER=${SUDO_USER:-${USER:-$(id -un)}}
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)

ORIG_PWD=$PWD                                 # 실행한 위치 (run은 결과 디렉터리로 cd 하므로 안내 경로의 기준으로 보관)
SCRIPT_DIR=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
# 사이트 설정: -c <파일>이 있으면 그것을, 없으면 스크립트 옆의 redcap.env를 읽음 (환경변수가 우선)
ENV_SNAP=$(export -p)   # 명령행·환경변수로 준 값이 env 파일보다 우선하도록, 읽은 뒤 되돌림 (예: sudo CYCLES=5 ./스크립트 run)
if [[ "${1:-}" == "-c" ]]; then
  [[ -f "${2:-}" ]] || { echo "설정 파일 없음: ${2:-}" >&2; exit 1; }
  # shellcheck disable=SC1090
  source "$2"; SITE_ENV=$2; shift 2
elif [[ -f $SCRIPT_DIR/redcap.env ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/redcap.env"; SITE_ENV=$SCRIPT_DIR/redcap.env
fi
eval "$ENV_SNAP" 2>/dev/null; unset ENV_SNAP
SITE_ENV=${SITE_ENV:-}

# ------------------------------- 설정 ----------------------------------------
OAI_DIR=${OAI_DIR:-$REAL_HOME/openairinterface5g}
BUILD_DIR=${BUILD_DIR:-$OAI_DIR/cmake_targets/ran_build/build}
CONF_DIR=${CONF_DIR:-$SCRIPT_DIR}            # 기본: 스크립트가 있는 디렉터리 (conf·xml을 같은 곳에 둠)
GNB_CONF=${GNB_CONF:-$CONF_DIR/gnb_rc.conf}
UE_CONF_N=${UE_CONF_N:-$CONF_DIR/ue.conf}
UECAP_N=${UECAP_N:-$CONF_DIR/uecap.xml}
UE_CONF_R=${UE_CONF_R:-$CONF_DIR/ue_rc.conf}
UECAP_R=${UECAP_R:-$CONF_DIR/uecap_rc.xml}
BL_GNB_CONF=${BL_GNB_CONF:-$CONF_DIR/gnb.conf}   # init 입력, check·run의 BL 대조 (ue.conf·uecap.xml은 일반 UE 파일이 곧 BL)
RC_IMSI=${RC_IMSI:-208950000000037}            # init: ue_rc.conf IMSI
RC2_IMSI=${RC2_IMSI:-208950000000038}          # init: ue_rc2.conf IMSI
OUT_ROOT=${OUT_ROOT:-$CONF_DIR/runs}

# BL과 같은 UE 옵션
UE_OPTS=${UE_OPTS:-"-C 2184200000 --CO -190000000 -r 52 --numerology 0 --band 256 --ue-scan-carrier"}
LOG_OPTS=${LOG_OPTS:-"--log_config.global_log_options level,nocolor,time"}
GNB_EXTRA=${GNB_EXTRA:-""}
UE_EXTRA=${UE_EXTRA:-""}
# RedCap UE에만 붙는 옵션. --redcap: Msg3/MsgA CCCH에 RedCap LCID(35) 사용 (nrUE 패치 필요)
# 빈 값으로 주면 RedCap capability + 일반 LCID 조합으로 시험: sudo UE_EXTRA_R= ./redcap_test.sh run p2
UE_EXTRA_R=${UE_EXTRA_R---redcap}
# p4 MAC 스케줄링 로그 추출용 MAC debug. 이름이 틀리면 추출 0건 → observe가 경고 (check 결과로 확인)
MAC_DEBUG_OPTS=${MAC_DEBUG_OPTS:-"--log_config.nr_mac_log_level debug"}

# T-tracer (BL과 동일)
USE_T=${USE_T:-1}
T_DB=${T_DB:-$OAI_DIR/common/utils/T/T_messages.txt}
TRACER_DIR=${TRACER_DIR:-$OAI_DIR/common/utils/T/tracer}
GNB_T_PORT=${GNB_T_PORT:-2021}
UE_T_PORT=${UE_T_PORT:-2023}               # 네임스페이스마다 lo가 따로라 두 UE가 같은 포트를 써도 됨
RECORD_EXTRA=${RECORD_EXTRA-"-ON -off HEAVY -off LEGACY -off VCD -off GRAPHIC -on WIRESHARK -on MAC"}
TEXTLOG_ARGS=${TEXTLOG_ARGS-"-ON -full"}
REPLAY_PORT=${REPLAY_PORT:-2031}
WS_UDP_PORT=${WS_UDP_PORT:-9999}
WS_HEUR=${WS_HEUR:-mac_nr_udp}
AUTO_BUNDLE=${AUTO_BUNDLE:-1}
UPLOAD_BUNDLE=${UPLOAD_BUNDLE:-0}            # 1이면 run 끝에 업로드 묶음(<run>_upload.tar.gz)도 만듦. 대시보드는 *_dash.json만 있으면 됨 → 필요할 때 bundle <결과 디렉터리>
CLEAN_RAW=${CLEAN_RAW:-0}

# 시간
GNB_READY_TIMEOUT=${GNB_READY_TIMEOUT:-90}
ATTACH_TIMEOUT=${ATTACH_TIMEOUT:-60}
RELEASE_TIMEOUT=${RELEASE_TIMEOUT:-20}
HOLD_SEC=${HOLD_SEC:-3}
IDLE_GAP=${IDLE_GAP:-3}
P1_HOLD=${P1_HOLD:-5}                      # p1 gNB 유지 (SIB1 수집, wall 초)
P1_UE=${P1_UE:-0}                          # 1이면 p1에 일반 UE도 붙임 (UE 측 SIB1 대조용)
BARRED_ATTACH_TIMEOUT=${BARRED_ATTACH_TIMEOUT:-40}   # p2b: 접속하지 않는 것이 기대값이므로 짧게

# 회차 구성
PHASES_DEFAULT="p1 p2 p3 p4 p5"
P4_CYCLES=${P4_CYCLES:-5}    # 앞 P4_DEBUG_CYCLES회가 판정 근거(할당 전수), 나머지는 반복 확인. 2026.w49까지의 비교 실행은 20
P4_DEBUG_CYCLES=${P4_DEBUG_CYCLES:-3}       # 앞 N회 MAC debug (0이면 안 함)
P4_UECAP_R=${P4_UECAP_R:-base}             # p4 RedCap UE capability: base(uecap_rc.xml) | longsn | 64qam | 2rx
P4_PAIR=${P4_PAIR:-redcap}                 # p4 상대 UE: redcap(두 번째 RedCap UE, RC-13 재정의) | normal(일반 UE)
UE_CONF_R2=${UE_CONF_R2:-$CONF_DIR/ue_rc2.conf}
CN5G_DIR=${CN5G_DIR:-$REAL_HOME/oai-cn5g-fed/docker-compose}   # pack: 코어망 docker compose 디렉터리
CN5G_COMPOSE=${CN5G_COMPOSE:-docker-compose-basic-nrf.yaml}     # pack: 그 안의 compose 파일 (고정 IP)   # 두 번째 RedCap UE (IMSI 038)
P4_UECAP_R2=${P4_UECAP_R2:-2rx}            # 두 번째 RedCap UE capability (기본 2rx: 2 layer·긴 SN 보고)
P5B_UE_EXTRA=${P5B_UE_EXTRA---ue-nb-ant-rx 2}   # p5b(2Rx RedCap) nrUE 추가 옵션: 수신 안테나 2개. 빈 값이면 capability만 2Rx (RC-09 판정은 구성 값만 봄)

# 데이터
DN_IP=${DN_IP:-192.168.70.135}
DN_CONTAINER=${DN_CONTAINER:-oai-ext-dn}
UE_TUN=${UE_TUN:-oaitun_ue1}
PING_COUNT=${PING_COUNT:-20}
IPERF_TIME=${IPERF_TIME:-10}
IPERF_UDP_BW=${IPERF_UDP_BW:-2M}
IPERF_CONNECT_MS=${IPERF_CONNECT_MS:-5000}   # iperf 제어 연결을 이 시간(ms) 안에 못 맺으면 바로 실패 (데이터가 안 통하는 UE에서 IPERF_TIME+30 s를 기다리지 않게)
IPERF_CT_OPT=$(iperf3 --help 2>&1 | grep -q -- --connect-timeout && echo "--connect-timeout $IPERF_CONNECT_MS")   # 이 옵션이 없는 iperf3면 예전처럼
IPERF_PORT_N=${IPERF_PORT_N:-5211}          # 기존 iperf3 서버(5201)와 겹치지 않는 포트, 종료 시 이 두 개만 정리
IPERF_PORT_R=${IPERF_PORT_R:-5212}

# 캡처
CAPTURE_PCAP=${CAPTURE_PCAP:-1}
CN_IF=${CN_IF:-demo-oai}
MYSQL_CONTAINER=${MYSQL_CONTAINER:-mysql}   # check에서 가입자 조회(읽기 전용)
MYSQL_PASS=${MYSQL_PASS:-linux}

# 네임스페이스 (role n=일반, r=RedCap)
declare -A NS=([n]=rc_n [r]=rc_r) NET=([n]=231 [r]=232)
declare -A ROLE=([n]=일반 [r]=RedCap) IMSI_OF
nr_max_dl_layers() {  # gNB 상한 NR_MAX_SUPPORTED_DL_LAYERS의 값 (nr_radio_config.c set_dl_maxmimolayers: conf maxMIMO_layers가 -1일 때 사용)
  # 정의 위치가 버전마다 달라 소스 전체(.h/.c/cmake)에서 찾음. 값이 다른 매크로 이름이면 한 번 더 풀어 씀. 못 찾으면 빈 값 → summary가 4로 가정
  local inc=(--include='*.h' --include='*.c' --include='CMakeLists.txt' --include='*.cmake')
  local exd=(--exclude-dir=.git --exclude-dir=ran_build --exclude-dir=build)
  local v f=$OAI_DIR/openair2/LAYER2/NR_MAC_gNB/nr_radio_config.c   # w35·w37: 이 파일 34행에 #define (먼저 보고, 없으면 소스 전체)
  v=$(grep -hoE "#define[[:space:]]+NR_MAX_SUPPORTED_DL_LAYERS[[:space:]]+\(?[[:space:]]*[0-9]+" "$f" 2>/dev/null | head -1 | grep -oE "[0-9]+$")
  [[ -n $v ]] && { echo "$v"; return; }
  v=$( { grep -rhoE "${inc[@]}" "${exd[@]}" "#define[[:space:]]+NR_MAX_SUPPORTED_DL_LAYERS[[:space:]]+\(?[[:space:]]*[A-Za-z0-9_]+" "$OAI_DIR" 2>/dev/null \
           | sed -E 's/.*NR_MAX_SUPPORTED_DL_LAYERS[[:space:]]+\(?[[:space:]]*//'
         grep -rhoE "${inc[@]}" "${exd[@]}" "NR_MAX_SUPPORTED_DL_LAYERS=[0-9]+" "$OAI_DIR" 2>/dev/null | sed 's/.*=//'
       } | head -1)
  if [[ -n $v && ! $v =~ ^[0-9]+$ ]]; then   # 예: #define NR_MAX_SUPPORTED_DL_LAYERS NR_MAX_NB_LAYERS
    v=$(grep -rhoE --include='*.h' "${exd[@]}" "#define[[:space:]]+$v[[:space:]]+\(?[[:space:]]*[0-9]+" "$OAI_DIR" 2>/dev/null | head -1 | grep -oE "[0-9]+$")
  fi
  [[ $v =~ ^[0-9]+$ ]] && echo "$v"
}
conf_imsi() { grep -vE '^[[:space:]]*#' "$1" 2>/dev/null | grep -oE 'imsi[[:space:]]*=[[:space:]]*"[0-9]+"' | head -1 | grep -oE '[0-9]+'; }
IMSI_OF[n]=$(conf_imsi "$UE_CONF_N"); IMSI_OF[r]=$(conf_imsi "$UE_CONF_R")
# -----------------------------------------------------------------------------

RECORD=$TRACER_DIR/record
TEXTLOG=$TRACER_DIR/textlog
MACPDU=$TRACER_DIR/macpdu2wireshark
REPLAY=$TRACER_DIR/replay

pkt_count() {  # pcap 패킷 수 (capinfos → tshark → tcpdump 순)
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
  log "$1 회차 중간 분석 끝 ($((SECONDS - t0)) s) → rc_dash.json 갱신"
}

now()  { date +%s.%N; }
sub()  { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.3f", b-a}'; }
need_root() { [[ $EUID -eq 0 ]] || die "sudo로 실행하세요 (ip netns, docker, tcpdump 필요)"; }
t_opts() { (( USE_T )) && printf -- '--T_stdout 2 --T_port %s' "$1"; }
cnt() { local c; c=$(grep -c -- "$2" "$1" 2>/dev/null); echo "${c:-0}"; }
cnt_from() { local c; c=$(tail -n +"$(( $2 + 1 ))" "$1" 2>/dev/null | grep -c -- "$3"); echo "${c:-0}"; }  # cnt_from <file> <line0> <pat>
lines() { wc -l <"$1" 2>/dev/null || echo 0; }
src_has() {  # src_has <고정 문자열> — OAI 소스(C)에 문자열이 있으면 0
  grep -rqsF --include=*.c --include=*.h -- "$1" "$OAI_DIR/openair2" "$OAI_DIR/openair1" "$OAI_DIR/executables" "$OAI_DIR/common" 2>/dev/null
}
conf_key_known() {  # conf_key_known <키> — gNB conf 파라미터 정의 문자열("키")이 소스에 있으면 0 (ntn_test.sh와 같음)
  grep -rqsF --include=*.h --include=*.c -- "\"$1\"" "$OAI_DIR/openair2/GNB_APP" "$OAI_DIR/openair2/LAYER2" "$OAI_DIR/common" 2>/dev/null
}
ue_help() {  # nr-uesoftmodem --help 출력 (한 번만 실행해 재사용 — 실행 파일 기동이 느려 옵션마다 부르면 check가 늦어짐)
  [[ -n ${UE_HELP_TXT+x} ]] || UE_HELP_TXT=$(timeout -k 2 20 "$BUILD_DIR/nr-uesoftmodem" --help </dev/null 2>&1)   # 입력은 /dev/null (터미널·파이프와 분리)
}   # 쓰는 쪽: ue_help; grep … <<<"$UE_HELP_TXT" (파이프 왼쪽에 두면 하위 셸이라 값이 남지 않음)
bin_has() {  # bin_has <실행 파일 이름> <고정 문자열> — 빌드된 실행 파일에 문자열이 있으면 0 (getenv 이름·로그 문자열)
  grep -aqF -- "$2" "$BUILD_DIR/$1" 2>/dev/null
}

# ------------------------------ 시험용 훅 -------------------------------------
HOOK_TOOL=${HOOK_TOOL:-$SCRIPT_DIR/rc_hooks.sh}   # 공용 훅 도구(../common/oai_hooks.sh)를 -g rc로 부르는 바로가기 (rc_*.patch를 다룸)
hook_tool() {  # hook_tool <인자...> — rc_hooks.sh 실행 (sudo 아래면 원래 사용자로 다시 실행). 없으면 9
  [[ -x $HOOK_TOOL ]] || return 9
  OAI_DIR=$OAI_DIR BUILD_DIR=$BUILD_DIR "$HOOK_TOOL" "$@"
}
hook_envs() {  # 훅 패치들이 쓰는 OAI_TEST_* 이름 (run.env의 src_hooks·bin_hooks)
  local p; for p in "$(dirname "$HOOK_TOOL")"/rc_*.patch; do [[ -f $p ]] && grep -oE 'OAI_TEST_[A-Z0-9_]+' "$p"; done | sort -u
}

bl_compare() {  # bl_compare <RC gNB conf> <BL gNB conf> — 주석 뺀 줄 비교: RedCap 블록 밖의 차이는 [주의]
  python3 - "$1" "$2" <<'PY_BL'
# BL 대조: gnb_rc.conf와 BL gnb.conf의 주석을 뺀 줄을 비교. RedCap 블록 안의 차이는 의도한 것, 밖의 차이는 [주의]
# 사용: python3 - <RC gNB conf> <BL gNB conf>
import difflib, os, re, sys
rc, bl = sys.argv[1:3]
if not os.path.exists(bl):
    print(f"NA  BL 대조: BL gNB conf 없음 ({bl}) → 생략 (BL_GNB_CONF 지정)"); sys.exit(0)


def norm(p):
    out, depth, inrc = [], 0, False
    for l in open(p, errors='replace'):
        t = re.sub(r'\s+', ' ', l.split('#', 1)[0].split('//', 1)[0]).strip()
        if not t:
            continue
        if re.match(r'RedCap\s*=\s*\{', t):
            inrc, depth = True, 0
        if inrc:
            depth += t.count('{') - t.count('}')
        out.append((t, inrc))
        if inrc and depth <= 0 and '}' in t:
            inrc = False
    return out


a, b = norm(rc), norm(bl)
sm = difflib.SequenceMatcher(a=[x[0] for x in b], b=[x[0] for x in a], autojunk=False)
add_rc, add_out, rem = [], [], []
for op, i1, i2, j1, j2 in sm.get_opcodes():
    if op in ('replace', 'delete'):
        rem += [x[0] for x in b[i1:i2]]
    if op in ('replace', 'insert'):
        for t, inrc in a[j1:j2]:
            (add_rc if inrc else add_out).append(t)
ok = not add_out and not rem
print(("OK  " if ok else "확인 필요  ") + f"BL 대조 ({os.path.basename(rc)} vs {os.path.basename(bl)}): RedCap 블록 {len(add_rc)}줄 추가"
      + (", 그 밖은 BL과 같음 (대조군 조건 유지)" if ok else f", 블록 밖 차이 추가 {len(add_out)}줄·BL에만 있음 {len(rem)}줄 ← BL 셀과 다름"))
for t in add_out[:12]:
    print(f"  + {t}")
for t in rem[:12]:
    print(f"  - {t}")
PY_BL
}

rc_conf_check() {  # check의 "-- 구성": gNB·UE 블록 + 판정 줄 (ntn_test.sh conf_check의 check 모드와 같은 배치)
  local opt=""
  if [[ -n $UE_EXTRA_R && -x $BUILD_DIR/nr-uesoftmodem ]]; then
    opt=1; for o in $UE_EXTRA_R; do [[ $o == --* ]] || continue; { ue_help; grep -q -- "${o#--}" <<<"$UE_HELP_TXT"; } || opt=0; done
  fi
  python3 - "$GNB_CONF" "$UE_CONF_R" "$UECAP_R" "$UE_CONF_N" "$UECAP_N" "$( [[ $P4_PAIR == redcap ]] && echo "$UE_CONF_R2")" "$UE_EXTRA_R" "$opt" "$P4_UECAP_R2" "$(nr_max_dl_layers)" <<'PY_CC'
# check의 "-- 구성": gNB·UE 블록 + 판정 줄 (ntn_test.sh conf_check의 check 모드와 같은 배치)
# 사용: python3 - <gNB conf> <RedCap UE conf> <RedCap uecap> <일반 UE conf> <일반 uecap> <RedCap UE 2 conf|""> <UE_EXTRA_R> <redcap 옵션 있음 0|1|""> <UE 2 capability base|longsn|64qam|2rx>
import hashlib, os, re, sys, unicodedata
g, ur, cr, un, cn, ur2, extra, has_opt, cap2, nrmax = (sys.argv[1:11] + [''] * 10)[:10]
nrmax = int(nrmax) if nrmax.isdigit() else None
cap2 = cap2 or '2rx'
W1, W2 = 12, 10
dw = lambda s: sum(2 if unicodedata.east_asian_width(ch) in "WF" else 1 for ch in s)
pad = lambda s, w: s + " " * max(1, w - dw(s))
out, warn = [], []


def sec(label, first, subs=()):   # ntn_test.sh conf_check와 같음
    out.append(pad(label, W1) + first)
    for sub, lines in subs:
        for i, l in enumerate(lines):
            out.append(" " * W1 + pad(sub if i == 0 else "", W2) + l)


def txt(p):
    return open(p, errors="replace").read() if p and os.path.exists(p) else None


def strip(t):
    return "\n".join(l.split("#", 1)[0].rstrip() for l in t.splitlines())


sha = lambda p: hashlib.sha256(open(p, "rb").read()).hexdigest()[:12]
imsi = lambda t: (re.findall(r'imsi\s*=\s*"(\d+)"', strip(t)) or ["?"])[0]
L1, L2, L2b, L3 = (pad(x, 22) for x in ("gNB RedCap 파라미터", "UE 1 capability", "UE 2 capability", "UE RedCap 옵션"))
PRB2MHZ = {15: {25: 5, 52: 10, 79: 15, 106: 20, 133: 25, 160: 30, 216: 40, 270: 50}, 30: {11: 5, 24: 10, 38: 15, 51: 20, 78: 30, 106: 40, 133: 50, 273: 100}}

gt = txt(g)
if gt is None:
    print(f"gNB         conf 없음 ({g})"); sys.exit(0)
gs = strip(gt)
rcb = re.search(r"(?ms)^[ \t]*RedCap[ \t]*=[ \t]*\{(.*?)\}", gs)
kv = re.findall(r"(\w+)\s*=\s*(-?\d+)\s*;", rcb.group(1)) if rcb else []
num = lambda k: int(m.group(1)) if (m := re.search(r"(?m)^[ \t]*" + k + r"[ \t]*=[ \t]*(-?\d+)", gs)) else None
mu, prb, band = num("dl_subcarrierSpacing"), num("dl_carrierBandwidth"), num("dl_frequencyBand")
scs = 15 * 2 ** mu if mu is not None else None
mhz = PRB2MHZ.get(scs, {}).get(prb)
ports = (num("pdsch_AntennaPorts_XP") or 1) * (num("pdsch_AntennaPorts_N1") or 1) * (num("pdsch_AntennaPorts_N2") or 1)
DEF = ("cellBarredRedCap1Rx_r17", "cellBarredRedCap2Rx_r17", "intraFreqReselectionRedCap_r17")
d = dict(kv)
sec("gNB", f"{os.path.basename(g)} (sha256 {sha(g)})", [
    ("RedCap", [", ".join(f"{k}={v}" for k, v in kv if k in DEF) or "RedCap 블록 없음"]
     + ([", ".join(f"{k}={v}" for k, v in kv if k not in DEF) + "  (OAI 정의 없음: 무시되는지 확인용)"] if any(k not in DEF for k, _ in kv) else [])),
    ("셀", [f"band {band}, {scs} kHz, {prb} PRB" + (f" ({mhz} MHz)" if mhz else "") + f", PDSCH 포트 {ports}"])])
if re.search(r"(?m)^[ \t]*(cellSpecificKoffset|ta-Common|ntn-UlSyncValidity)", gs):
    warn.append("gNB conf에 NTN 파라미터 있음 → RC 그룹은 NTN 미적용 시험 (RN 그룹이 아니면 지울 것)")


def variant(t, kind):
    """run의 make_variants와 같은 변환: uecap_rc.xml → longsn·2rx·64qam 사본 내용"""
    if kind in ('longsn', '2rx'):
        t = t.replace('<!-- RC_LONGSN_BEGIN', '').replace('RC_LONGSN_END -->', '')
    if kind == '2rx':
        t = re.sub(r'<!-- (<maxNumberMIMO-LayersPDSCH><twoLayers/></maxNumberMIMO-LayersPDSCH>) -->', r'\1', t)
    if kind == '64qam':
        t = re.sub(r'(?m)^(\s*)(<pdsch-256QAM-FR1><supported/></pdsch-256QAM-FR1>)\s*$', r'\1<!-- \2 -->', t)
        t = t.replace('<supportedModulationOrderDL><qam256/></supportedModulationOrderDL>', '<supportedModulationOrderDL><qam64/></supportedModulationOrderDL>')
    return t


def cap_info(p, kind='base'):
    t = txt(p)
    if t is None:
        return None
    t = variant(t, kind)
    asr = re.search(r"<accessStratumRelease><(\w+)/>", t)
    live = re.sub(r"<!--.*?-->", "", t, flags=re.S)
    lay = re.findall(r"<maxNumberMIMO-LayersPDSCH><(\w+)/>", live)
    return dict(asr=asr.group(1) if asr else "?", redcap="supportOfRedCap-r17" in live, longsn="am-WithLongSN-RedCap-r17" in live,
                lay=lay, longsn_marked="RC_LONGSN_BEGIN" in t, q256="pdsch-256QAM-FR1" in live)


def cap_line(ci):
    return (f"{ci['asr']}, supportOfRedCap {'있음' if ci['redcap'] else '없음'}, "
            f"PDSCH layer {'/'.join(sorted(set(ci['lay']))) if ci['lay'] else '미보고(1Rx)'}, 긴 SN {'보고' if ci['longsn'] else '미보고'}"
            + (", 256QAM 보고" if ci['q256'] else ", 256QAM 미보고"))


VNAME = {'base': None, 'longsn': 'uecap_rc_longsn.xml', '2rx': 'uecap_rc_2rx.xml', '64qam': 'uecap_rc_64qam.xml'}
for lab, uc, cp, kind, opt, note in (("UE 0", un, cn, 'base', "없음", "일반 UE"),
                                     ("UE 1", ur, cr, 'base', extra or "없음 (UE_EXTRA_R 비움)", "RedCap UE"),
                                     ("UE 2", ur2, cr, cap2, extra or "없음 (UE_EXTRA_R 비움)", "RedCap UE 2 (p4)")):
    if not uc:
        continue
    t = txt(uc)
    if t is None:
        sec(lab, f"conf 없음 ({uc})"); continue
    ci = cap_info(cp, kind) if cp else None
    if ci is None:
        capl = f"{cp or '-'} 없음"
    elif VNAME.get(kind):
        capl = f"{VNAME[kind]} (run이 {os.path.basename(cp)}에서 만드는 사본, P4_UECAP_R2={kind}): {cap_line(ci)}"
    else:
        capl = f"{os.path.basename(cp)}: {cap_line(ci)}"
    sec(lab, f"{os.path.basename(uc)} (sha256 {sha(uc)}), IMSI {imsi(t)} · {note}", [("uecap", [capl]), ("옵션", [opt])])
ims = [imsi(t) for p in (un, ur, ur2) if p and (t := txt(p))]
if len(ims) != len(set(ims)):
    warn.append("UE IMSI 중복: " + ", ".join(ims) + " → 한 가입자로 두 UE가 붙음")

# 판정 줄 (ntn_test.sh의 "OK  gNB NTN 파라미터 …"와 같은 형식)
if not rcb:
    out.append(f"MISSING  {L1}RedCap 블록 없음 → RC-01·05 시험 불가 (init으로 다시 만들기)")
elif not all(k in d for k in DEF[:2]):
    out.append(f"MISSING  {L1}cellBarredRedCap1Rx_r17·2Rx_r17 둘 다 있어야 함 (하나라도 없으면 블록 전체 무시)")
else:
    nb = lambda v: {"0": "barred", "1": "notBarred"}.get(v, f"?({v})")
    sib = f"SIB1 기대 cellBarredRedCap {nb(d[DEF[0]])}·{nb(d[DEF[1]])}, intraFreqReselectionRedCap {'notAllowed' if d.get(DEF[2]) == '1' else 'allowed'}"
    na = ("RC-02·03·04·10·14 N-A (셀 ≤ RedCap 20 MHz)" if mhz and mhz <= 20 else
          ("RC-02·03·04·10·14 확인 필요 (셀 > RedCap 20 MHz)" if mhz else "대역폭 미확인"))
    if d[DEF[0]] == "1" and d[DEF[1]] == "1":
        pass   # 정상이면 줄을 내지 않음 (위 블록으로 충분). 문제가 있을 때만 MISSING·확인 필요
    else:
        out.append(f"확인 필요  {L1}{sib} → p2a·p3~p5 RedCap UE가 접속하지 않아야 하고 p2b barred 사본도 못 만듦 | {na}")
LAYN = {'oneLayer': 1, 'twoLayers': 2, 'fourLayers': 4, 'eightLayers': 8}
cap_max = num("maxMIMO_layers") if (num("maxMIMO_layers") or 0) > 0 else (nrmax or 4)   # gNB 상한: conf maxMIMO_layers, 없으면(-1) NR_MAX_SUPPORTED_DL_LAYERS


def expect(ci):
    """capability → gNB가 구성해야 할 값 (summary의 RC-09·11·12·15 기대값과 같은 규칙)"""
    rep = max((LAYN.get(x, 0) for x in ci["lay"]), default=0) or None
    lay = min(rep or 1, cap_max)
    sn = "18비트" if ci["longsn"] else "12비트"
    return f"maxMIMO-Layers {lay}, RLC AM·PDCP SN {sn}, DL MCS 표 {'qam256' if ci['q256'] else '64QAM'}"


ci = cap_info(cr)
if ci is None:
    out.append(f"MISSING  {L2}{cr} 없음")
elif not ci["redcap"]:
    out.append(f"MISSING  {L2}supportOfRedCap-r17 없음 → RedCap UE로 인식되지 않음 (init으로 다시 만들기)")
elif ci["lay"] or ci["longsn"] or not ci["longsn_marked"]:
    out.append(f"확인 필요  {L2}기본 RedCap UE는 1Rx·긴 SN 미보고여야 함"
               + ("" if ci["longsn_marked"] else " (RC_LONGSN 표지 없음 → 긴 SN·2Rx 사본 생성 실패)") + f" | 기대 구성 {expect(ci)}")
else:
    out.append(f"OK  {L2}기대 구성 {expect(ci)}")
if ur2 and (c2 := cap_info(cr, cap2)):
    out.append(f"OK  {L2b}기대 구성 {expect(c2)}" if c2["redcap"] else f"MISSING  {L2b}supportOfRedCap-r17 없음")
if not extra:
    out.append(f"NA  {L3}RedCap UE가 일반 LCID 52(0x34)로 Msg3 → RC-07 Fail 예상")
elif has_opt == "1":
    pass   # 정상이면 줄을 내지 않음 (옵션은 위 블록에 있음). 없거나 확인 못 할 때만
elif has_opt == "0":
    out.append(f"MISSING  {L3}nr-uesoftmodem에 없음 → nrUE 패치·빌드 확인 (또는 UE_EXTRA_R= 로 비움)")
else:
    out.append(f"확인 필요  {L3}nr-uesoftmodem이 없어 옵션 유무를 확인 못 함")
if warn:
    sec("경고", warn[0], [("", warn[1:])] if warn[1:] else [])
print("\n".join(out))
PY_CC
}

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
ns_up() {  # ns_up <role>
  local r=$1 ns=${NS[$1]} b=${NET[$1]}
  ip netns list 2>/dev/null | grep -qw "$ns" && ns_down "$r"
  ip netns add "$ns" || die "netns 생성 실패: $ns"
  ip link add "rcv-$r" type veth peer name "rcu-$r"
  ip link set "rcu-$r" netns "$ns"
  ip addr add "10.$b.1.100/24" dev "rcv-$r"; ip link set "rcv-$r" up
  ip netns exec "$ns" ip link set lo up
  ip netns exec "$ns" ip addr add "10.$b.1.1/24" dev "rcu-$r"
  ip netns exec "$ns" ip link set "rcu-$r" up
}
ns_down() {  # ns_down <role>
  local r=$1
  ip link delete "rcv-$r" 2>/dev/null
  ip netns delete "${NS[$r]}" 2>/dev/null
  return 0
}

iperf_servers() {  # iperf_servers start|stop  — 이 스크립트가 띄운 포트만 다룬다
  local p
  if [[ $1 == start ]]; then
    iperf_servers stop
    for p in "$IPERF_PORT_N" "$IPERF_PORT_R"; do
      docker exec -d "$DN_CONTAINER" iperf3 -s -J -p "$p" >/dev/null 2>&1 || log "[경고] $DN_CONTAINER iperf3 -p $p 기동 실패"
    done
    sleep 1
  else
    docker exec "$DN_CONTAINER" sh -c "for q in \$(pidof iperf3); do
        tr '\\0' ' ' </proc/\$q/cmdline | grep -qE -- '-p ($IPERF_PORT_N|$IPERF_PORT_R)( |\$)' && kill \$q; done" >/dev/null 2>&1
  fi
  return 0
}

cleanup() {
  local p
  for p in "${PIDS[@]+"${PIDS[@]}"}"; do stop_pid "$p" INT 5 >/dev/null; done
  PIDS=()
  ns_down n; ns_down r
  iperf_servers stop
  [[ -n "${RUN_DIR:-}" && -d "$RUN_DIR" ]] && chown -R "$REAL_USER": "$RUN_DIR" 2>/dev/null
}

# -------------------------------- gNB ----------------------------------------
GPID=""; GREC=""; GNB_LOG=""; GNB_NAME=""
start_gnb() {  # start_gnb <이름> <conf> <추가 옵션>
  local name=$1 conf=$2 extra=$3
  GNB_NAME=$name; GNB_LOG=$RUN_DIR/$name.log
  log "gNB 기동 ($name, $(basename "$conf")${extra:+, $extra})"
  # shellcheck disable=SC2046,SC2086
  "$BUILD_DIR/nr-softmodem" -O "$conf" --rfsim $(t_opts "$GNB_T_PORT") $LOG_OPTS $GNB_EXTRA $extra >"$GNB_LOG" 2>&1 &
  GPID=$!; PIDS+=("$GPID"); GREC=""
  if (( USE_T )); then
    GREC=$(start_record "$GNB_T_PORT" "$RUN_DIR/$name.raw") || die "gNB T record 연결 실패"
    PIDS+=("$GREC")
  fi
  wait_log "$GNB_LOG" "Received NGSetupResponse" "$GNB_READY_TIMEOUT" || die "NGSetup 실패 (5GC 상태 확인, $GNB_LOG)"
  # RedCap 설정 적용 확인 (gnb_config.c:1183/1193)
  local rc; rc=$(grep -m1 -oE "cellBarredRedCap1Rx_r17 -?[0-9]+ cellBarredRedCap2Rx_r17 -?[0-9]+ intraFreqReselectionRedCap_r17 [0-9]+" "$GNB_LOG")
  if [[ -n $rc ]]; then log "  gNB가 읽은 RedCap 설정 (gnb_config.c:1193 로그): $rc"
  elif grep -q "No RedCap configuration found" "$GNB_LOG"; then log_once rc_noconf "  [경고] No RedCap configuration found → conf의 RedCap 블록 확인"
  else log_once rc_nolog "  [경고] RedCap 설정 로그 없음"; fi
  echo "$name,$(basename "$conf"),${rc:-NONE}" >>"$RUN_DIR/gnb_runs.csv"
  log "gNB 준비 완료 (NGSetup)"
  sleep 2
}
stop_gnb() {
  log "gNB 정지 ($GNB_NAME)"
  stop_pid "$GPID" INT 20 >/dev/null
  [[ -n $GREC ]] && stop_pid "$GREC" INT 5 >/dev/null
  sleep 3
  local f; for f in "$RUN_DIR"/nr*_stats.log; do [[ -f $f ]] && mv "$f" "$RUN_DIR/${GNB_NAME}_$(basename "$f")"; done
}

# -------------------------------- UE -----------------------------------------
# 상태: UE별 PID·record PID·로그·시작 시 gNB 로그 줄수·IP·RNTI
declare -A UPID URPID ULOG UL0 UIP URNTI UT0 UTIP UCAP UTAG
start_ue() {  # start_ue <role n|r> <tag> <uecap 파일> [UE 추가 옵션]
  local r=$1 tag=$2 cap=$3 extra=${4:-} conf ns=${NS[$1]}
  [[ $r == n ]] && conf=$UE_CONF_N || conf=$UE_CONF_R
  [[ $r == r && -n $UE_EXTRA_R ]] && extra="$extra $UE_EXTRA_R"
  UTAG[$r]=$tag; UCAP[$r]=$cap; ULOG[$r]=$RUN_DIR/ue_${tag}.log; UL0[$r]=$(lines "$GNB_LOG")
  UIP[$r]=""; URNTI[$r]=""; UTIP[$r]=""
  log "[$tag] UE 기동 (${ROLE[$r]}, IMSI ${IMSI_OF[$r]}, $(basename "$cap")${extra:+, 추가 옵션:$extra})"
  UT0[$r]=$(now)
  # shellcheck disable=SC2086
  ip netns exec "$ns" "$BUILD_DIR/nr-uesoftmodem" -O "$conf" --rfsim --rfsimulator.serveraddr "10.${NET[$r]}.1.100" \
    $UE_OPTS --uecap_file "$cap" $(t_opts "$UE_T_PORT") $LOG_OPTS $UE_EXTRA $extra >"${ULOG[$r]}" 2>&1 &
  UPID[$r]=$!; PIDS+=("${UPID[$r]}")
  URPID[$r]=""
  if (( USE_T )); then
    URPID[$r]=$(start_record "$UE_T_PORT" "$RUN_DIR/ue_${tag}.raw" "$ns") || log_once ue_trec "  [경고] UE T record 연결 실패"
    [[ -n ${URPID[$r]} ]] && PIDS+=("${URPID[$r]}")
  fi
}

wait_attach() {  # wait_attach <role> <timeout> → 0 성공
  local r=$1 to=$2 ns=${NS[$1]} end ip
  end=$(( $(date +%s) + to ))
  while (( $(date +%s) < end )); do
    kill -0 "${UPID[$r]}" 2>/dev/null || { log "  UE 프로세스 종료됨 (${ULOG[$r]})"; return 1; }
    if grep -q -E "bringing TUN $UE_TUN up|TUN Interface $UE_TUN successfully configured" "${ULOG[$r]}" 2>/dev/null; then
      ip=$(ip netns exec "$ns" ip -4 -o addr show "$UE_TUN" 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
      if [[ -n $ip ]]; then
        UIP[$r]=$ip; UTIP[$r]=$(now)
        # 네임스페이스 안에는 DN으로 가는 경로가 없으므로 TUN으로 지정 (네임스페이스와 함께 삭제됨)
        ip netns exec "$ns" ip route replace "$DN_IP/32" dev "$UE_TUN" 2>/dev/null
        # 이 UE의 RNTI: 기동 이후 gNB에 생긴 UE context 중 마지막
        URNTI[$r]=$(tail -n +"$(( UL0[$r] + 1 ))" "$GNB_LOG" | grep -oE "Adding new UE context with RNTI 0x[0-9a-f]+" | tail -1 | grep -oE "[0-9a-f]+$")
        log "  접속 성공 ip=$ip rnti=${URNTI[$r]:-?} ($(sub "${UT0[$r]}" "${UTIP[$r]}") s)"
        return 0
      fi
    fi
    sleep 0.2
  done
  log "  접속 안 됨 (timeout ${to}s)"
  return 1
}

ue_ping() {  # ue_ping <role> → 손실률 출력
  local r=$1 f=$RUN_DIR/data_${UTAG[$1]}_ping.txt
  ip netns exec "${NS[$r]}" ping -I "$UE_TUN" -c "$PING_COUNT" -i 0.2 "$DN_IP" >"$f" 2>&1
  grep -oE '[0-9.]+% packet loss' "$f" | cut -d% -f1
}

stop_ue() {  # stop_ue <role> <phase> <attach_ok>  → ue_runs.csv 한 줄
  local r=$1 ph=$2 ok=$3 rel=0 rm0 t_rel t_rm=""
  rm0=$(cnt "$GNB_LOG" "Remove UE context")
  t_rel=$(now)
  stop_pid "${UPID[$r]}" INT 15 || log_once ue_kill "  [경고] UE가 SIGINT로 끝나지 않아 KILL"
  if (( ok )) && wait_log "$GNB_LOG" "Remove UE context" "$RELEASE_TIMEOUT" $((rm0 + 1)); then rel=1; t_rm=$(now); fi
  [[ -n ${URPID[$r]} ]] && stop_pid "${URPID[$r]}" INT 5 >/dev/null
  # gNB 로그에서 이 UE 구간의 RedCap 관련 표지
  local l0=${UL0[$r]} rnti=${URNTI[$r]} mac_rc pdcp12 pdcp12drb lcid_rc ctx
  mac_rc=$( [[ -n $rnti ]] && cnt_from "$GNB_LOG" "$l0" "UE with RNTI $rnti is RedCap" || echo 0)   # gNB_scheduler_ulsch.c:493
  lcid_rc=$(cnt_from "$GNB_LOG" "$l0" "UE with RNTI [0-9a-f]* is RedCap")                          # RNTI 무관 (Msg3 단계 포함)
  pdcp12=$(cnt_from "$GNB_LOG" "$l0" "UE is RedCap without long PDCP SN support")                    # rrc_gNB_radio_bearers.c:353 (E1 값)
  pdcp12drb=$(cnt_from "$GNB_LOG" "$l0" "RedCap without long PDCP SN, DRB [0-9]* PDCP SN size set to 12")   # RC-12 패치: DRB 원본 (UE에게도 12)
  ctx=$(cnt_from "$GNB_LOG" "$l0" "Adding new UE context with RNTI")
  local att=NA; (( ok )) && att=$(sub "${UT0[$r]}" "${UTIP[$r]}")
  # UE가 스스로 죽은 경우 사유 기록 (Assertion 문구와 위치). 정상 종료는 "-"
  local ex="-" a w
  # OAI AssertFatal: "Assertion (조건) failed!" + "In 함수() 파일:행"
  # 표준 assert:     "프로그램: 파일:행: 함수: Assertion `조건' failed."
  a=$(grep -m1 -oE "Assertion (\(.*\)|\`.*') failed" "${ULOG[$r]}" 2>/dev/null)
  w=$(grep -m1 -oE "In [a-zA-Z_0-9]+\(\) [^ ]+:[0-9]+" "${ULOG[$r]}" 2>/dev/null | sed -E 's#.*/##')
  [[ -z $w ]] && w=$(grep -m1 -oE "[^ :]+\.c:[0-9]+: [a-zA-Z_0-9]+: Assertion" "${ULOG[$r]}" 2>/dev/null | sed -E 's#.*/##; s/: Assertion$//')
  [[ -n $a ]] && ex="ABORT ${a} @ ${w}"
  ex=${ex//,/;}
  echo "$ph,${UTAG[$r]},$r,${IMSI_OF[$r]},$(basename "${UCAP[$r]}"),${rnti:-NA},$ok,$att,${UIP[$r]:-NA},$mac_rc,$lcid_rc,$pdcp12,$ctx,$rel,$GNB_NAME,$ex,$pdcp12drb" \
    >>"$RUN_DIR/ue_runs.csv"
  if [[ $ex != "-" ]]; then log "  UE 중단: $ex → 이 접속의 gNB 표지는 관측값 아님(무효)"
  else log "  해제 $( ((rel)) && echo 확인 || echo 미확인) | gNB 표지: MAC RedCap 인식 ${lcid_rc}, PDCP 12비트 강제 ${pdcp12}, DRB 원본 12비트 ${pdcp12drb}"
    # 데이터가 전혀 안 가고, gNB PDCP만 12비트(E1)·UE에 보낸 DRB는 원래 길이 → SN 크기 불일치. 판정은 RC-11·12 (다른 회차 TC와 무관)
    if [[ ${LAST_LOSS:-NA} == 100* ]] && (( ${pdcp12:-0} > 0 && ${pdcp12drb:-0} == 0 )); then
      log_once pdcp_sn "  [참고] ping 100% 손실: gNB PDCP는 12비트(E1), UE에 보낸 DRB는 원래 SN 길이 → PDCP SN 크기 불일치 (RC-12 직접 수정 없음). RC-11·12에서 판정, $ph 회차의 다른 TC 판정에는 쓰지 않음" "[참고] ping 100% 손실: PDCP SN 크기 불일치"
    fi
  fi
}

# 단일 UE 한 번: 기동 → 접속 → ping → 유지 → 해제
one_ue() {  # one_ue <phase> <role> <tag> <uecap> [<timeout>] [<UE 추가 옵션>]
  local ph=$1 r=$2 tag=$3 cap=$4 to=${5:-$ATTACH_TIMEOUT} extra=${6:-} ok=0 loss=NA
  start_ue "$r" "$tag" "$cap" "$extra"
  wait_attach "$r" "$to" && ok=1
  if (( ok )); then loss=$(ue_ping "$r"); log "  ping 손실 ${loss:-NA}%"; sleep "$HOLD_SEC"; fi
  LAST_LOSS=$loss stop_ue "$r" "$ph" "$ok"
  sleep "$IDLE_GAP"
}

# ------------------------------- 회차 ----------------------------------------
make_variants() {  # make_variants <회차 목록> — 해당 회차가 있을 때만 실행 디렉터리에 파생 사본 생성 (원본은 하나로 유지)
  local ph=" $* "
  if [[ $ph == *" p2 "* ]]; then   # p2b: cellBarredRedCap1Rx·2Rx = barred
    BARRED_CONF=$RUN_DIR/gnb_rc_barred.conf
    sed -E '/cellBarredRedCap(1|2)Rx_r17/{s/^([[:space:]]*cellBarredRedCap(1|2)Rx_r17[[:space:]]*=[[:space:]]*)1;/\10;/; s/# notBarred/# barred (redcap_test.sh 파생 사본)/}' "$(conf_for p2)" >"$BARRED_CONF"
    (( $(grep -cE '^[[:space:]]*cellBarredRedCap(1|2)Rx_r17[[:space:]]*=[[:space:]]*0;' "$BARRED_CONF") == 2 )) \
      || die "barred 사본 생성 실패 (gnb_rc.conf의 cellBarredRedCap 값이 1인지 확인)"
  fi
  if [[ $ph == *" p3 "* || $ph == *" p4 "* ]]; then   # p3d·p4: 256QAM 미보고 (DL 최대 변조 64QAM)
    UECAP_64QAM=$RUN_DIR/uecap_rc_64qam.xml
    sed -E 's#^([[:space:]]*)(<pdsch-256QAM-FR1><supported/></pdsch-256QAM-FR1>)[[:space:]]*$#\1<!-- \2 -->#; s#<supportedModulationOrderDL><qam256/></supportedModulationOrderDL>#<supportedModulationOrderDL><qam64/></supportedModulationOrderDL>#' "$UECAP_R" >"$UECAP_64QAM"
    ! grep -qE "^[[:space:]]*<pdsch-256QAM-FR1>|<supportedModulationOrderDL><qam256/>" "$UECAP_64QAM" \
      || die "64QAM 사본 생성 실패 (uecap_rc.xml의 pdsch-256QAM-FR1·supportedModulationOrderDL 확인)"
  fi
  if [[ $ph == *" p4 "* || $ph == *" p5 "* ]]; then   # p4·p5: 2Rx RedCap (긴 SN 보고 + DL 2 layer)
    UECAP_2RX=$RUN_DIR/uecap_rc_2rx.xml
    sed -E 's/<!-- RC_LONGSN_BEGIN//; s/RC_LONGSN_END -->//; s#<!-- (<maxNumberMIMO-LayersPDSCH><twoLayers/></maxNumberMIMO-LayersPDSCH>) -->#\1#' "$UECAP_R" >"$UECAP_2RX"
    grep -q "^[[:space:]]*<maxNumberMIMO-LayersPDSCH><twoLayers/>" "$UECAP_2RX" && grep -q "am-WithLongSN-RedCap-r17" "$UECAP_2RX" \
      || die "2rx 사본 생성 실패 (uecap_rc.xml의 RC_LONGSN 표지·주석 처리된 twoLayers 줄 확인)"
  fi
  if [[ $ph == *" p5 "* ]]; then   # p5: gNB 2 layer 시도 (RC-09)
    GNB_2LAYER=$RUN_DIR/gnb_rc_2layer.conf
    python3 - "$(conf_for p5)" "$GNB_2LAYER" <<'PY' || die "2layer 사본 생성 실패"
import re, sys
s = open(sys.argv[1]).read()
s, n1 = re.subn(r"(\n[ \t]*tracking_area_code[^\n]*\n)", r"\1\n    # [redcap_test.sh 파생 사본] RC-09: gNB를 2 layer로 설정\n    pdsch_AntennaPorts_XP = 2;\n    maxMIMO_layers        = 2;\n", s, count=1)
s, n2 = re.subn(r"(\bnb_tx\s*=\s*)1;", r"\g<1>2;", s, count=1)
if n1 != 1 or n2 != 1: sys.exit(f"삽입 실패: tracking_area_code {n1}, nb_tx {n2}")
open(sys.argv[2], "w").write(s)
PY
  fi
  if [[ $ph == *" p3 "* || $ph == *" p4 "* ]]; then   # p3b·p4: 긴 SN 보고
    UECAP_LONGSN=$RUN_DIR/uecap_rc_longsn.xml
    sed -E 's/<!-- RC_LONGSN_BEGIN//; s/RC_LONGSN_END -->//' "$UECAP_R" >"$UECAP_LONGSN"
    grep -q "am-WithLongSN-RedCap-r17" "$UECAP_LONGSN" && ! grep -qE "RC_LONGSN_(BEGIN|END)" "$UECAP_LONGSN" \
      || die "긴 SN 사본 생성 실패 (uecap_rc.xml의 RC_LONGSN 표지 확인)"
  fi
  return 0
}

conf_for() {  # conf_for <회차> — 회차별 gNB conf (현재는 모든 회차 gnb_rc.conf)
  echo "$GNB_CONF"
}
fname() {  # fname <파일> — 이름, 파생 사본이면 원본과 바뀐 것
  local f=$1 b; b=$(basename "$f")
  if [[ $f == "${BARRED_CONF:-}" ]]; then echo "$b ($(basename "$GNB_CONF") 파생 사본: cellBarredRedCap1Rx·2Rx 1 → 0)"
  elif [[ $f == "${UECAP_LONGSN:-}" ]]; then echo "$b ($(basename "$UECAP_R") 파생 사본: 긴 SN 지시 주석 해제)"
  elif [[ $f == "${UECAP_2RX:-}" ]]; then echo "$b ($(basename "$UECAP_R") 파생 사본: 긴 SN 보고 + DL twoLayers = 2Rx RedCap)"
  elif [[ $f == "${GNB_2LAYER:-}" ]]; then echo "$b ($(basename "$(conf_for p5)") 파생 사본: pdsch_AntennaPorts_XP 2, maxMIMO_layers 2, nb_tx 2)"
  elif [[ $f == "${UECAP_64QAM:-}" ]]; then echo "$b ($(basename "$UECAP_R") 파생 사본: pdsch-256QAM-FR1 주석, DL 변조 qam256 → qam64)"
  else echo "$b"; fi
}
uses() {  # uses "<대상>|<파일...>" ... — 회차 시작 시 사용 파일 표시
  local x who files f out
  log "  사용 파일:"
  for x in "$@"; do
    who=${x%%|*}; files=${x#*|}; out=""
    for f in $files; do out+="${out:+ + }$(fname "$f")"; done
    log "    $who: $out"
  done
}

phase_p1() {  # RC-01 — gNB 단독 (rfsim은 UE 없이도 void samples로 슬롯 진행, 2026.10.22 확인)
  log "=== p1 (RC-01): gNB 단독, SIB1 수집 ${P1_HOLD}s$( (( P1_UE )) && echo " + 일반 UE")"
  local gc; gc=$(conf_for p1)
  if (( P1_UE )); then uses "gNB|$gc" "일반 UE|$UE_CONF_N $UECAP_N"; else uses "gNB|$gc"; fi
  start_gnb gnb_p1 "$gc" ""
  if (( P1_UE )); then
    start_ue n p1_n "$UECAP_N"
    wait_log "${ULOG[n]}" "SIB1 decoded" "$ATTACH_TIMEOUT" && log "  UE SIB1 수신 확인"
    sleep "$P1_HOLD"; stop_ue n p1 0
  else
    sleep "$P1_HOLD"
  fi
  stop_gnb; sleep "$IDLE_GAP"
}

phase_p2() {  # RC-05~07
  log "=== p2a (RC-05~07): notBarred"
  uses "gNB|$(conf_for p2)" "일반 UE|$UE_CONF_N $UECAP_N" "RedCap UE|$UE_CONF_R $UECAP_R"
  start_gnb gnb_p2a "$(conf_for p2)" ""
  one_ue p2a n p2a_n "$UECAP_N"
  one_ue p2a r p2a_r "$UECAP_R"
  stop_gnb; sleep "$IDLE_GAP"
  log "=== p2b (RC-05): barred (cellBarredRedCap1Rx·2Rx = barred)"
  uses "gNB|$BARRED_CONF" "일반 UE|$UE_CONF_N $UECAP_N" "RedCap UE|$UE_CONF_R $UECAP_R"
  start_gnb gnb_p2b "$BARRED_CONF" ""
  one_ue p2b n p2b_n "$UECAP_N" "$BARRED_ATTACH_TIMEOUT"
  one_ue p2b r p2b_r "$UECAP_R" "$BARRED_ATTACH_TIMEOUT"
  stop_gnb; sleep "$IDLE_GAP"
}

phase_p3() {  # RC-08~12
  log "=== p3 (RC-08~12, RC-15 구성): a 긴 SN 미보고 / b 긴 SN 보고 / c 일반 UE 대조 / d 256QAM 미보고"
  uses "gNB|$(conf_for p3)" "p3a RedCap UE|$UE_CONF_R $UECAP_R" "p3b RedCap UE|$UE_CONF_R $UECAP_LONGSN" "p3c 일반 UE|$UE_CONF_N $UECAP_N" "p3d RedCap UE|$UE_CONF_R $UECAP_64QAM"
  start_gnb gnb_p3 "$(conf_for p3)" ""
  one_ue p3a r p3a_r "$UECAP_R"
  one_ue p3b r p3b_r "$UECAP_LONGSN"
  one_ue p3c n p3c_n "$UECAP_N"
  one_ue p3d r p3d_r "$UECAP_64QAM"
  stop_gnb; sleep "$IDLE_GAP"
}

p4_sfx() { [[ $1 == n ]] && echo "$P4_SFX_N" || echo "$1"; }   # 슬롯(n|r) → 태그 접미사 (n 슬롯은 RedCap 두 대면 r2)
p4_label() { case $1 in r) echo RedCap ;; r2) echo "RedCap 2" ;; *) echo 일반 ;; esac; }

p4_traffic() {  # p4_traffic <cycle tag> — 두 UE 동시 UDP DL, 이어서 동시 UL
  local c=$1 r dir pids=() f
  for dir in dl ul; do
    log "  동시 UDP ${dir^^} ${IPERF_UDP_BW} × 2, ${IPERF_TIME}s"
    echo "${dir}_start $(cut -d' ' -f1 /proc/uptime)" >>"$RUN_DIR/data_${c}_marks.txt"
    pids=()
    for r in n r; do
      local port; [[ $r == n ]] && port=$IPERF_PORT_N || port=$IPERF_PORT_R
      f=$RUN_DIR/data_${c}_$(p4_sfx "$r")_${dir}.json
      # shellcheck disable=SC2046
      ip netns exec "${NS[$r]}" timeout $(( IPERF_TIME + 30 )) iperf3 $IPERF_CT_OPT -c "$DN_IP" -B "${UIP[$r]}" -p "$port" \
        -t "$IPERF_TIME" -u -b "$IPERF_UDP_BW" -J $( [[ $dir == dl ]] && echo -R ) >"$f" 2>&1 &
      pids+=($!)
    done
    wait "${pids[@]}"
    echo "${dir}_end $(cut -d' ' -f1 /proc/uptime)" >>"$RUN_DIR/data_${c}_marks.txt"
    sleep 2
  done
  python3 - "$RUN_DIR" "$c" "$P4_SFX_N" <<'PY' >>"$RUN_DIR/p4_data.csv"
import json, sys
d, c, sn = sys.argv[1:4]
for r in (sn, "r"):
    row = [c, r]
    for dr in ("dl", "ul"):
        try:
            s = json.load(open(f"{d}/data_{c}_{r}_{dr}.json"))["end"]["sum"]
            row += ["%.3f" % (s["bits_per_second"] / 1e6), "%.3f" % s["lost_percent"]]
        except Exception:
            row += ["NA", "NA"]
    print(",".join(row))
PY
  tail -2 "$RUN_DIR/p4_data.csv" | while IFS=, read -r _ r dm dl um ul; do
    log "   $(p4_label "$r") ($r): DL ${dm} Mbps 손실 ${dl}% | UL ${um} Mbps 손실 ${ul}% (wall)"; done
}

p4_after() {  # p4_after <cycle tag> — RedCap UE(r) 해제 직후 남은 UE(n 슬롯) 단독 UDP DL·UL (RC-13: 한쪽 해제가 다른 쪽에 영향 없음)
  local c=$1 dir f
  for dir in dl ul; do
    log "  RedCap UE(r) 해제 후 $(p4_label "$P4_SFX_N")($P4_SFX_N) 단독 UDP ${dir^^} ${IPERF_UDP_BW}, ${IPERF_TIME}s"
    f=$RUN_DIR/data_${c}_${P4_SFX_N}_after_${dir}.json
    # shellcheck disable=SC2046
    ip netns exec "${NS[n]}" timeout $(( IPERF_TIME + 30 )) iperf3 $IPERF_CT_OPT -c "$DN_IP" -B "${UIP[n]}" -p "$IPERF_PORT_N" \
      -t "$IPERF_TIME" -u -b "$IPERF_UDP_BW" -J $( [[ $dir == dl ]] && echo -R ) >"$f" 2>&1
    sleep 2
  done
  python3 - "$RUN_DIR" "$c" "$P4_SFX_N" <<'PY' >>"$RUN_DIR/p4_after.csv"
import json, sys
d, c, sn = sys.argv[1:4]
row = [c]
for dr in ("dl", "ul"):
    try:
        s = json.load(open(f"{d}/data_{c}_{sn}_after_{dr}.json"))["end"]["sum"]
        row += ["%.3f" % (s["bits_per_second"] / 1e6), "%.3f" % s["lost_percent"]]
    except Exception:
        row += ["NA", "NA"]
print(",".join(row))
PY
  tail -1 "$RUN_DIR/p4_after.csv" | while IFS=, read -r _ dm dl um ul; do
    log "   $(p4_label "$P4_SFX_N")($P4_SFX_N, 해제 후 단독): DL ${dm} Mbps 손실 ${dl}% | UL ${um} Mbps 손실 ${ul}% (wall)"; done
}

p4_cycle() {  # p4_cycle <n>
  local n=$1 c okn=0 okr=0 l0 l1
  c=$(printf 'p4c%02d' "$n"); l0=$(lines "$GNB_LOG")
  log "[$c] 동시 접속"
  start_ue n "${c}_${P4_SFX_N}" "$P4_CAP_N" "$P4_EXTRA_N"; wait_attach n "$ATTACH_TIMEOUT" && okn=1
  start_ue r "${c}_r" "$P4_CAP_R"; wait_attach r "$ATTACH_TIMEOUT" && okr=1
  if (( okn && okr )); then p4_traffic "$c"; sleep "$HOLD_SEC"
  else log "  [경고] 두 UE가 모두 접속하지 않아 트래픽 생략"; fi
  l1=$(lines "$GNB_LOG")
  echo "$c,$GNB_NAME,$l0,$l1,${URNTI[n]:-NA},${URNTI[r]:-NA},$okn,$okr" >>"$RUN_DIR/p4_cycles.csv"
  stop_ue r p4 "$okr"
  (( okn )) && kill -0 "${UPID[n]}" 2>/dev/null && p4_after "$c"
  stop_ue n p4 "$okn"
  sleep "$IDLE_GAP"
}

phase_p4() {  # RC-13~16
  pick_cap() { case $1 in base) echo "$UECAP_R" ;; longsn) echo "$UECAP_LONGSN" ;; 64qam) echo "$UECAP_64QAM" ;; 2rx) echo "$UECAP_2RX" ;;
               *) die "capability 선택은 base|longsn|64qam|2rx: $1" ;; esac; }
  P4_CAP_R=$(pick_cap "$P4_UECAP_R")
  local save_conf_n=$UE_CONF_N save_role_n=${ROLE[n]}
  if [[ $P4_PAIR == redcap ]]; then   # RC-13: capability가 다른 RedCap UE 두 대
    [[ -f $UE_CONF_R2 ]] || die "두 번째 RedCap UE 설정 없음: $UE_CONF_R2"
    UE_CONF_N=$UE_CONF_R2; ROLE[n]="RedCap 2"; IMSI_OF[n]=$(conf_imsi "$UE_CONF_R2")
    P4_CAP_N=$(pick_cap "$P4_UECAP_R2"); P4_EXTRA_N=$UE_EXTRA_R; P4_SFX_N=r2
  else
    P4_CAP_N=$UECAP_N; P4_EXTRA_N=""; P4_SFX_N=n
  fi
  log "=== p4 (RC-13~16): 동시 접속·트래픽 ${P4_CYCLES}회 (MAC debug 앞 ${P4_DEBUG_CYCLES}회)"
  uses "gNB|$(conf_for p4)" "${ROLE[n]} UE|$UE_CONF_N $P4_CAP_N" "RedCap UE|$UE_CONF_R $P4_CAP_R"
  iperf_servers start
  local n first=1
  if (( P4_DEBUG_CYCLES > 0 )); then
    start_gnb gnb_p4dbg "$(conf_for p4)" "$MAC_DEBUG_OPTS"
    for n in $(seq 1 "$(( P4_DEBUG_CYCLES < P4_CYCLES ? P4_DEBUG_CYCLES : P4_CYCLES ))"); do
      kill -0 "$GPID" 2>/dev/null || die "gNB가 종료됨 ($GNB_LOG)"
      p4_cycle "$n"
    done
    local nd; nd=$(grep -c "\[DLSCH/PDSCH/PUCCH\]" "$GNB_LOG"); log "  MAC 할당 로그: DL ${nd}줄"
    (( nd == 0 )) && log_once mac_dl0 "  [경고] DL 할당 로그 0줄 → MAC_DEBUG_OPTS 확인 (현재: $MAC_DEBUG_OPTS)"
    stop_gnb; sleep "$IDLE_GAP"; first=$(( P4_DEBUG_CYCLES + 1 ))
  fi
  if (( first <= P4_CYCLES )); then
    start_gnb gnb_p4 "$(conf_for p4)" ""
    for n in $(seq "$first" "$P4_CYCLES"); do
      kill -0 "$GPID" 2>/dev/null || die "gNB가 종료됨 ($GNB_LOG)"
      p4_cycle "$n"
    done
    stop_gnb
  fi
  iperf_servers stop
  UE_CONF_N=$save_conf_n; ROLE[n]=$save_role_n; IMSI_OF[n]=$(conf_imsi "$UE_CONF_N")
}

phase_p5() {  # RC-09: gNB 2 layer 설정에서 UE capability별 maxMIMO-Layers (보고 반영·클램프)
  log "=== p5 (RC-09): gNB 2 layer 설정, a 1Rx RedCap / b 2Rx RedCap${P5B_UE_EXTRA:+ ($P5B_UE_EXTRA)} / c 일반 UE"
  uses "gNB|$GNB_2LAYER" "p5a RedCap UE (1Rx)|$UE_CONF_R $UECAP_R" "p5b RedCap UE (2Rx${P5B_UE_EXTRA:+, $P5B_UE_EXTRA})|$UE_CONF_R $UECAP_2RX" "p5c 일반 UE|$UE_CONF_N $UECAP_N"
  start_gnb gnb_p5 "$GNB_2LAYER" ""
  one_ue p5a r p5a_r "$UECAP_R"
  kill -0 "$GPID" 2>/dev/null || die "gNB가 종료됨 ($GNB_LOG): 2 layer 설정에서 assert 가능성"
  one_ue p5b r p5b_r "$UECAP_2RX" "" "$P5B_UE_EXTRA"
  kill -0 "$GPID" 2>/dev/null || die "gNB가 종료됨 ($GNB_LOG)"
  one_ue p5c n p5c_n "$UECAP_N"
  stop_gnb; sleep "$IDLE_GAP"
}

run_hint() {  # run_hint <결과 디렉터리> — 실행 후 단계를 따로 할 때의 명령 안내
  local d=$1 rel me
  # 실행한 위치(ORIG_PWD) 기준 경로로 안내. run 도중 결과 디렉터리로 cd 했으므로 $PWD 기준이면 "."이 됨
  rel=$(realpath --relative-to="$ORIG_PWD" "$d" 2>/dev/null || echo "$d")
  me=$(realpath --relative-to="$ORIG_PWD" "$SCRIPT_DIR/$(basename "$0")" 2>/dev/null || echo "$SCRIPT_DIR/$(basename "$0")")
  [[ $me == */* ]] || me=./$me
  echo
  if (( AUTO_BUNDLE )); then
    echo "결과: $d"
    echo "  결과표 rc_summary.txt · 관측 정리 rc_observations.md · 대시보드 데이터 rc_dash.json · 업로드 묶음 $(basename "$d")_upload.tar.gz"
    echo "  대시보드: 'test_dashboard.html'을 열고 [묶음 열기]로 업로드 묶음 또는 rc_dash.json 선택"
    echo "후속 단계를 따로 다시 할 때 (보통은 필요 없음, 위에서 모두 끝남). $ORIG_PWD 에서:"
  else
    echo "결과: $d  (AUTO_BUNDLE=0: 변환·관측 정리·결과표·묶음을 하지 않았음)"
    echo "이어서 할 때 (아래 순서. bundle 하나만 해도 앞 단계를 알아서 함). $ORIG_PWD 에서:"
  fi
  echo "  sudo $me post $rel       T 기록(.raw) → Wireshark용 pcap, T 텍스트"
  echo "  sudo $me observe $rel    SIB1·UE별 RRC 디코딩, p4 MAC 스케줄링 로그 추출 → rc_observations.md, obs/"
  echo "       $me scan $rel       OAI 소스 정적 점검 → rc_code_scan.md·json"
  echo "       $me summary $rel    RC 항목별 결과표 → rc_summary.txt (화면 출력) + rc_dash.json"
  echo "  sudo $me bundle $rel     업로드 묶음 → $(basename "$d")_upload.tar.gz"
  echo "도움말: $me help"
}

cn5g_copy() {  # cn5g_copy <대상 디렉터리> — CN5G_DIR의 compose와 그것이 ./로 참조하는 파일을 상대 경로 그대로 복사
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
cn5g_compose_file() {  # 쓸 compose 파일: 스크립트 옆 cn5g/ → 스크립트 상위의 공용 cn5g/ (예: ~/etrisat2/cn5g) → CN5G_DIR/CN5G_COMPOSE
  if [[ -n ${CN5G_FILE:-} ]]; then echo "$CN5G_FILE"
  elif [[ -f $SCRIPT_DIR/cn5g/docker-compose.yaml ]]; then echo "$SCRIPT_DIR/cn5g/docker-compose.yaml"
  elif [[ -f ${SCRIPT_DIR%/*}/cn5g/docker-compose.yaml ]]; then echo "${SCRIPT_DIR%/*}/cn5g/docker-compose.yaml"   # 그룹 공용 (예: ~/etrisat2/cn5g)
  else echo "$CN5G_DIR/$CN5G_COMPOSE"; fi
}
dc() {  # docker compose (v2) 또는 docker-compose (v1)
  if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi
}
cn5g_ready() {  # AMF 실행 중, mysql·oai-ext-dn healthy → 0
  local st
  [[ $(docker inspect -f '{{.State.Running}}' "${AMF_CONTAINER:-oai-amf}" 2>/dev/null) == true ]] || return 1
  for c in "$MYSQL_CONTAINER" "$DN_CONTAINER"; do
    st=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$c" 2>/dev/null)
    [[ $st == healthy || $st == running ]] || return 1
  done
}
cmd_cn5g() {  # cn5g up|down|status|restart|init — 코어망 컨테이너 (docker compose, 고정 IP)
  local act=${1:-status} f t
  if [[ $act == init ]]; then   # 스크립트 상위의 공용 cn5g/ 로 가져오기 (예: ~/etrisat2/cn5g, 모든 그룹이 같이 씀)
    [[ -e ${SCRIPT_DIR%/*}/cn5g ]] && die "이미 있음: ${SCRIPT_DIR%/*}/cn5g (다시 가져오려면 지우고 실행)"
    cn5g_copy "${SCRIPT_DIR%/*}/cn5g" || die "코어망 compose 없음: $CN5G_DIR/$CN5G_COMPOSE (CN5G_DIR·CN5G_COMPOSE 확인)"
    chown -R "$REAL_USER": "${SCRIPT_DIR%/*}/cn5g" 2>/dev/null
    log "가져옴: $CN5G_DIR/$CN5G_COMPOSE → ${SCRIPT_DIR%/*}/cn5g/"; find "${SCRIPT_DIR%/*}/cn5g" -type f | sed "s#^${SCRIPT_DIR%/*}/#  #"
    return 0
  fi
  f=$(cn5g_compose_file)
  [[ -f $f ]] || die "코어망 compose 파일 없음: $f (패키지의 cn5g/ 또는 CN5G_DIR·CN5G_COMPOSE 확인)"
  command -v docker >/dev/null || die "docker 없음"
  case $act in
    up)
      log "코어망 올림: $f"
      dc -f "$f" up -d || die "docker compose up 실패"
      log "코어망 준비 대기 (mysql·$DN_CONTAINER healthy, AMF 실행, 최대 ${CN5G_WAIT:-180}s)"
      for (( t = 0; t < ${CN5G_WAIT:-180}; t += 5 )); do
        cn5g_ready && { log "코어망 준비 완료 (${t}s)"; dc -f "$f" ps; return 0; }
        sleep 5
      done
      dc -f "$f" ps; die "코어망 준비 시간 초과: 위 상태와 'docker logs <컨테이너>' 확인" ;;
    down)
      log "코어망 내림: $f"; dc -f "$f" down ;;
    restart)
      cmd_cn5g down; sleep 2; cmd_cn5g up ;;
    status)
      echo "compose: $f"; dc -f "$f" ps
      cn5g_ready && echo "상태: 준비됨" || echo "상태: 준비 안 됨 (sudo $0 cn5g up)" ;;
    *) die "cn5g 다음은 up | down | restart | status | init: $act" ;;
  esac
}

cmd_run() {
  need_root
  local phases=${*:-$PHASES_DEFAULT} p
  for p in $phases; do [[ $p =~ ^p[1-5]$ ]] || die "회차 이름은 p1~p5: $p"; done
  [[ -x $BUILD_DIR/nr-softmodem && -x $BUILD_DIR/nr-uesoftmodem ]] || die "softmodem 바이너리 없음: $BUILD_DIR"
  (( USE_T )) && { [[ -x $RECORD ]] || die "record 없음: $RECORD (cd $TRACER_DIR && make)"; }
  for f in "$GNB_CONF" "$UE_CONF_N" "$UECAP_N" "$UE_CONF_R" "$UECAP_R"; do [[ -f $f ]] || die "파일 없음: $f"; done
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
  RUN_DIR=$OUT_ROOT/rc_$(date +%Y%m%d_%H%M%S); mkdir -p "$RUN_DIR"
  cd "$RUN_DIR" || die "cd 실패: $RUN_DIR"
  set -m
  trap 'cleanup; [[ ${RUN_FINISHED:-0} == 1 ]] || progress stopped "" "중지됨"' EXIT
  trap 'exit 130' INT TERM

  { echo "date=$(date -Is)"; echo "oai=$(git -C "$OAI_DIR" log -1 --oneline 2>/dev/null)"
    echo "oai_tag=$(git -C "$OAI_DIR" describe --tags --always 2>/dev/null)"   # 태그 이름 (태그 뒤 커밋이 있으면 태그-N-g해시)
    echo "oai_dirty=$(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)"
    echo "oai_diff_sha=$(git -C "$OAI_DIR" diff HEAD 2>/dev/null | sha1sum | cut -c1-12)"
    echo "phases=$phases"
    echo "tshark=$(tshark -v 2>/dev/null | head -1)"
    echo "nr_max_dl_layers=$(nr_max_dl_layers)"   # RC-09 기대값 계산 (gNB conf에 maxMIMO_layers가 없을 때의 상한)
    for v in GNB_CONF UE_CONF_N UECAP_N UE_CONF_R UECAP_R UE_OPTS LOG_OPTS GNB_EXTRA UE_EXTRA UE_EXTRA_R MAC_DEBUG_OPTS USE_T \
             RECORD_EXTRA ATTACH_TIMEOUT BARRED_ATTACH_TIMEOUT RELEASE_TIMEOUT HOLD_SEC IDLE_GAP P1_HOLD \
             P1_UE P4_CYCLES P4_DEBUG_CYCLES P4_UECAP_R P4_PAIR P4_UECAP_R2 P5B_UE_EXTRA DN_IP PING_COUNT IPERF_TIME IPERF_UDP_BW IPERF_CONNECT_MS CN_IF BL_GNB_CONF; do
      printf '%s=%q\n' "$v" "${!v}"; done
    echo "gnb_conf_sha256=$(sha256sum "$GNB_CONF" | cut -d' ' -f1)"
    if [[ -x $HOOK_TOOL ]]; then   # 훅마다 <이름>_hooks=src=소스 bin=실행 파일 build=ok|needed
      hook_tool status -q 2>/dev/null | while read -r k st; do echo "${k}_hooks=$st"; done
    else echo "hooks=rc_hooks.sh_missing"; fi
    echo "src_hooks=$(for h in $(hook_envs); do src_has "$h" && printf '%s ' "$h"; done)"
    echo "bin_hooks=$(for h in $(hook_envs); do { bin_has nr-softmodem "$h" || bin_has nr-uesoftmodem "$h"; } && printf '%s ' "$h"; done)"   # 실제 실행한 빌드
  } >"$RUN_DIR/run.env"
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" suite "$SCRIPT_DIR/$(basename "$0")" >>"$RUN_DIR/run.env"   # 시험 묶음의 판 (compare_runs.py가 비교)
  bash "${SCRIPT_DIR%/*}/common/cn_rev.sh" "${AMF_CONTAINER:-oai-amf}" >>"$RUN_DIR/run.env" 2>/dev/null || true   # 코어망 이미지 (docker pull로 바뀌면 compare_runs.py가 경고)
  cp "$GNB_CONF" "$UE_CONF_N" "$UECAP_N" "$UE_CONF_R" "$UECAP_R" "$RUN_DIR/"
  [[ -f $UE_CONF_R2 ]] && cp "$UE_CONF_R2" "$RUN_DIR/"
  [[ -f $BL_GNB_CONF ]] && cp "$BL_GNB_CONF" "$RUN_DIR/gnb.conf"
  bl_compare "$GNB_CONF" "$BL_GNB_CONF" >"$RUN_DIR/conf_summary.txt"
  echo "gnb,conf,redcap_cfg" >"$RUN_DIR/gnb_runs.csv"
  echo "phase,tag,role,imsi,uecap,rnti,attach_ok,attach_s,ue_ip,mac_redcap_rnti,mac_redcap_any,pdcp12_forced,gnb_ctx_added,release_ok,gnb,ue_exit,pdcp12_drb" >"$RUN_DIR/ue_runs.csv"
  echo "cycle,gnb,log_line0,log_line1,rnti_n,rnti_r,ok_n,ok_r" >"$RUN_DIR/p4_cycles.csv"
  echo "cycle,role,dl_mbps,dl_loss_pct,ul_mbps,ul_loss_pct" >"$RUN_DIR/p4_data.csv"
  echo "cycle,dl_mbps,dl_loss_pct,ul_mbps,ul_loss_pct" >"$RUN_DIR/p4_after.csv"
  local ndirty oai_desc; ndirty=$(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)
  oai_desc="OAI $(git -C "$OAI_DIR" log -1 --format=%h 2>/dev/null) 수정 파일 ${ndirty}개"
  if (( ndirty )); then
    git -C "$OAI_DIR" diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ HEAD >"$RUN_DIR/oai.diff" 2>/dev/null   # 기록만 (판단하지 않음)
    python3 "${SCRIPT_DIR%/*}/common/hook_meta.py" "${SCRIPT_DIR%/*}" "$RUN_DIR/hook_meta.json" 2>/dev/null || true   # 훅 패치 제목 (대시보드 코드 수정 표 내용 칸)
  fi
  echo "oai_desc=$oai_desc" >>"$RUN_DIR/run.env"
  log "결과 디렉터리: $RUN_DIR (회차: $phases)"
  log "OAI 상태: $oai_desc"
  while IFS= read -r l; do log "$l"; done <"$RUN_DIR/conf_summary.txt"
  make_variants $phases
  ns_up n; ns_up r

  if (( CAPTURE_PCAP )); then
    tcpdump -i "$CN_IF" -U -w "$RUN_DIR/ngap_gtpu.pcap" 'sctp or udp port 2152' >"$RUN_DIR/tcpdump.log" 2>&1 &
    PIDS+=("$!"); sleep 1
  fi
  PROGRESS_PHASES=$phases
  for p in $phases; do
    progress running "$p"; cn_guard "$p"; "phase_$p"; PROGRESS_DONE+=" $p"
    [[ $p == "${phases##* }" ]] || phase_analysis "$p"   # 마지막 회차 뒤는 아래 후처리가 같은 일을 함
  done
  log "회차 종료"
  log_once_summary
  cleanup
  progress post "" "후처리"
  if (( AUTO_BUNDLE )); then
    cmd_post "$RUN_DIR"; cmd_observe "$RUN_DIR"
    cmd_scan "$RUN_DIR" >/dev/null           # 실행한 OAI 소스의 정적 점검 (코드 근거)
    cmd_summary "$RUN_DIR" >/dev/null       # 결과표·대시보드 데이터(rc_dash.json)
    if (( UPLOAD_BUNDLE )); then cmd_bundle "$RUN_DIR"; else log "업로드 묶음: 만들지 않음 (필요하면 sudo $0 bundle $RUN_DIR)"; fi
    echo; cat "$RUN_DIR/rc_summary.txt"     # 맨 끝에 화면 출력
  fi
  RUN_FINISHED=1; progress done
  run_hint "$RUN_DIR"
}

# ============================== check ========================================
cmd_check() {
  need_root
  local out=$OUT_ROOT/check_$(date +%Y%m%d_%H%M%S).txt k o; mkdir -p "$OUT_ROOT"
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
    echo "환경 설정 파일: ${SITE_ENV:-없음 (기본값 사용)}  |  CONF_DIR: $CONF_DIR"
    echo; echo "== 입력 파일"
    local f2=""; [[ $P4_PAIR == redcap ]] && f2=$UE_CONF_R2
    for f in "$GNB_CONF" "$UE_CONF_N" "$UECAP_N" "$UE_CONF_R" "$UECAP_R" $f2 "$BL_GNB_CONF" "$T_DB"; do [[ -f $f ]] && echo "OK  $f" || echo "MISSING  $f"; done
    [[ -f $GNB_CONF && -f $UE_CONF_R && -f $UECAP_R ]] || echo "  → RC conf·xml이 없으면: ./redcap_test.sh init (BL gnb.conf·ue.conf·uecap.xml에서 만듦)"
    echo; echo "== 시험용 훅 ($(basename "$HOOK_TOOL"))"
    local ln
    ln=$(hook_tool status 2>&1)
    if [[ $? == 9 ]]; then echo "NA  rc_hooks.sh 또는 공용 훅 도구(~/etrisat2/common/oai_hooks.sh) 없음 → 훅 상태 모름"
    elif grep -q "훅 패치 없음" <<<"$ln"; then echo "NA  RC 훅 패치 없음 (rc_*.patch) → 지금 RC 회차는 모두 훅 없이 돎"
    else   # 훅마다 첫 줄, 그 아래에 빌드 필요·touch·패치와 다른 줄·경고만 (순서 유지)
      while IFS= read -r l; do
        case $l in
          "보호 훅 pre-commit"*) ;;
          " "*) [[ $l =~ 빌드\ +필요|touch|패치와\ 다른|\[경고\] ]] && echo "        ${l#"${l%%[! ]*}"}" ;;
          *) echo "STATUS  $l" ;;
        esac
      done <<<"$ln"
    fi
    echo; echo "== RedCap 설정 ($(basename "$GNB_CONF")·$(basename "$UE_CONF_R"))"
    echo "-- 구성"
    rc_conf_check
    echo "-- conf 키가 OAI 소스에 정의되어 있는지 (정의 없는 키는 오류 없이 무시됨)"
    if grep -qE '^[[:space:]]*RedCap[[:space:]]*=' "$GNB_CONF" 2>/dev/null; then   # 블록 이름 (gNBs.[0].RedCap)
      conf_key_known RedCap && echo "OK  블록 RedCap (gNBs.[0].RedCap)" \
        || echo "확인 필요  블록 이름 RedCap 정의 문자열을 찾지 못함 → run의 gNB 로그에 'No RedCap configuration found'가 없는지 확인"
    fi
    for k in $(grep -vE '^[[:space:]]*#' "$GNB_CONF" 2>/dev/null | grep -oE '^[[:space:]]*[A-Za-z0-9_]*RedCap[A-Za-z0-9_]*[[:space:]]*=' | tr -d ' =\t' | grep -vx RedCap | sort -u); do
      if conf_key_known "$k"; then echo "OK  $k"
      else
        case $k in
          halfDuplexRedCapAllowed_r17|initial*BWP_RedCap_r17) echo "NA  $k (정의 없음: 무시되는지 확인용으로 기입, RC-01·02·03이 SIB1에서 확인)" ;;
          *) echo "UNKNOWN  $k (OAI 소스에 정의 문자열 없음)" ;;
        esac
      fi
    done
    echo "-- 회차별 선택 기능"
    for k in pdsch_AntennaPorts_XP maxMIMO_layers; do
      conf_key_known "$k" && echo "OK  p5 gNBs 키 $k (2 layer 사본)" || echo "MISSING  p5 gNBs 키 $k → p5 사본 이름 확인 필요"
    done
    for o in $P5B_UE_EXTRA; do
      [[ $o == --* ]] || continue
      { ue_help; grep -q -- "${o#--}" <<<"$UE_HELP_TXT"; } && echo "OK  p5b nr-uesoftmodem 옵션 $o (2Rx RedCap UE 수신 안테나 2)" \
        || echo "MISSING  p5b nr-uesoftmodem 옵션 $o (P5B_UE_EXTRA= 로 비우면 capability만 2Rx)"
    done
    local nmax; nmax=$(nr_max_dl_layers)
    [[ -n $nmax ]] && echo "OK  NR_MAX_SUPPORTED_DL_LAYERS $nmax (RC-09 기대값의 gNB 상한, conf에 maxMIMO_layers가 없을 때)" \
      || echo "NA  NR_MAX_SUPPORTED_DL_LAYERS 정의를 찾지 못함 → 4로 가정 (판정 영향 없음: p5 사본은 maxMIMO_layers 2, UE 쪽 기대값은 2 이하)"
    echo "OK  p4 상대 UE $P4_PAIR$( [[ $P4_PAIR == redcap ]] && echo " ($(basename "$UE_CONF_R2"), capability $P4_UECAP_R2)"), RedCap UE capability $P4_UECAP_R, ${P4_CYCLES}회 (MAC debug 앞 ${P4_DEBUG_CYCLES}회)"
    echo; echo "== CN5G"
    echo "compose: $(cn5g_compose_file)"
    cn5g_ready && echo "OK  코어망 준비됨 (AMF 실행, mysql·$DN_CONTAINER healthy)" || echo "MISSING  코어망 준비 안 됨 → sudo $0 cn5g up"
    local q i got imsi_r2=""; [[ -n $f2 && -f $f2 ]] && imsi_r2=$(conf_imsi "$f2")
    q=$(docker exec "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_PASS" oai_db -N -e \
      "SELECT a.ueid, (s.ueid IS NOT NULL) FROM AuthenticationSubscription a LEFT JOIN SessionManagementSubscriptionData s ON a.ueid=s.ueid WHERE a.ueid IN ('${IMSI_OF[n]}','${IMSI_OF[r]}','${imsi_r2:-none}');" 2>/dev/null)
    if [[ $? != 0 ]]; then echo "확인 필요  가입자 조회 실패 (MYSQL_CONTAINER·MYSQL_PASS 확인)"
    else
      for i in "${IMSI_OF[n]}" "${IMSI_OF[r]}" $imsi_r2; do
        [[ -n $i ]] || continue
        got=$(awk -v i="$i" '$1 == i {print $2}' <<<"$q")
        case $got in
          1) echo "OK  가입자 $i (세션데이터 있음)" ;;
          0) echo "MISSING  가입자 $i 세션데이터 없음 → PDU 세션 실패 (SessionManagementSubscriptionData)" ;;
          *) echo "MISSING  가입자 $i 없음 → 등록 실패 (AuthenticationSubscription)" ;;
        esac
      done
    fi
    echo; echo "== 도구"
    for t in record replay textlog macpdu2wireshark; do [[ -x $TRACER_DIR/$t ]] && echo "OK  T-tracer $t" || echo "MISSING  $t (cd $TRACER_DIR && make)"; done
    for t in tshark tcpdump iperf3 python3; do command -v $t >/dev/null && echo "OK  $t" || echo "MISSING  $t"; done
    docker exec "$DN_CONTAINER" sh -c 'command -v iperf3' >/dev/null 2>&1 && echo "OK  iperf3 in $DN_CONTAINER" || echo "MISSING  iperf3 in $DN_CONTAINER"
    ip link show "$CN_IF" >/dev/null 2>&1 && echo "OK  interface $CN_IF" || echo "MISSING  interface $CN_IF"
    if ip netns add rc_chk 2>/dev/null; then ip netns delete rc_chk; echo "OK  ip netns"; else echo "FAIL  ip netns"; fi
    ip netns list 2>/dev/null | grep -qE "^rc_(n|r)\b" && echo "  [경고] 이전 실행의 네임스페이스(rc_n·rc_r)가 남아 있음 (run이 지우고 다시 만듦)"
    # observe 파서가 의존하는 MAC 로그 문구와 로그 컴포넌트 (p4 MAC 할당 추출)
    grep -q "\[DLSCH/PDSCH/PUCCH\] RNTI" "$OAI_DIR/openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_dlsch.c" 2>/dev/null \
      && echo "OK  gNB DL 할당 기록 문구 (p4 MAC 할당 추출)" || echo "MISSING  gNB DL 할당 기록 문구 (gNB_scheduler_dlsch.c) → observe 파서 수정 필요"
    grep -q "ULSCH/PUSCH: %" "$OAI_DIR/openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c" 2>/dev/null \
      && echo "OK  gNB UL 할당 기록 문구 (p4 MAC 할당 추출)" || echo "MISSING  gNB UL 할당 기록 문구 (gNB_scheduler_ulsch.c) → observe 파서 수정 필요"
    grep -q "COMP_DEF(NR_MAC," "$OAI_DIR/common/utils/LOG/log.h" 2>/dev/null \
      && echo "OK  로그 컴포넌트 NR_MAC ($MAC_DEBUG_OPTS)" || echo "MISSING  로그 컴포넌트 NR_MAC → MAC_DEBUG_OPTS 확인"
  } | tee "$out" | check_paint
  chown "$REAL_USER": "$out" 2>/dev/null
  check_summary "$out"
  echo; echo "저장: $out (색 없음)"
}

# check 출력의 색: 터미널로 볼 때만 (파일·파이프로 넘기면 색 없음). NO_COLOR=1이면 끔 (ntn_test.sh와 같음)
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
need_run_dir() {  # need_run_dir <명령> <디렉터리> — 실행 결과 디렉터리인지 확인 (아니면 안내 후 종료)
  local cmd=$1 dir=${2:-} recent
  recent=$(ls -1dt "$OUT_ROOT"/rc_* 2>/dev/null | head -3 | sed 's/^/    /')
  if [[ -z $dir ]]; then
    die "결과 디렉터리를 지정하세요: ./redcap_test.sh $cmd <결과 디렉터리>${recent:+$'\n'  최근 실행:$'\n'$recent}"
  fi
  [[ -d $dir ]] || die "디렉터리 없음: $dir${recent:+$'\n'  최근 실행:$'\n'$recent}"
  [[ -f $dir/run.env || -f $dir/ue_runs.csv || -f $dir/gnb_runs.csv ]] \
    || die "실행 결과 디렉터리가 아님: $dir (run.env, ue_runs.csv가 없음. run으로 만든 runs/rc_<시각> 또는 풀어 둔 업로드 묶음을 지정)"
}

cmd_post() {  # baseline_test.sh와 같은 변환
  need_run_dir post "${1:-}"
  local dir=$1 raw base
  shopt -s nullglob
  local raws=("$dir"/*.raw)
  if (( ! ${#raws[@]} )); then
    if compgen -G "$dir/*.mac_udp.pcap" >/dev/null; then log "변환할 T 기록(.raw) 없음: 이미 변환된 pcap이 있음 (업로드 묶음이면 원본 기록은 들어 있지 않음)"
    else log "변환할 T 기록(.raw) 없음: $dir"; fi
    return 0
  fi
  for raw in "$dir"/*.raw; do
    base=${raw%.raw}
    [[ -s $base.mac_udp.pcap ]] && continue   # 회차 사이 중간 분석에서 이미 변환함
    if [[ -x $MACPDU ]]; then
      "$MACPDU" -d "$T_DB" -i "$raw" -to-file "$base.mac.pcap" >"$base.mac.log" 2>&1 || log_once macpdu "[경고] macpdu2wireshark 실패 → $base.mac.log" "[경고] macpdu2wireshark 실패: $(basename "$base")"
      if command -v tcpdump >/dev/null; then
        # tcpdump가 커널 버퍼를 다 비우기 전에 멈추면 "0 packets captured"가 된다 (2026.10.22 gnb_p1).
        # 파일 변환본(.mac.pcap)의 패킷 수를 기준으로, 모자라면 대기를 늘려 다시 받는다.
        local want got try tp
        want=$(pkt_count "$base.mac.pcap"); want=${want:-0}
        if (( want == 0 )); then
          log "Wireshark(UDP): $(basename "$base") 원본 기록에 MAC PDU 없음 (변환할 것 없음)"
          continue
        fi
        for try in 1 2 3; do
          tcpdump -i lo -U -B 65536 -w "$base.mac_udp.pcap" "udp port $WS_UDP_PORT" >"$base.mac_udp.log" 2>&1 &
          tp=$!; sleep 1
          "$MACPDU" -d "$T_DB" -i "$raw" -ip 127.0.0.1 -p "$WS_UDP_PORT" >>"$base.mac_udp.log" 2>&1
          sleep $(( try * 2 )); stop_pid "$tp" INT 10 >/dev/null
          got=$(pkt_count "$base.mac_udp.pcap"); got=${got:-0}
          (( got > 0 && got * 100 >= want * 99 )) && break   # 1% 이내 차이는 허용 (두 변환의 머리 패킷 차이)
          log "  [재시도 $try] $(basename "$base").mac_udp.pcap $got/$want 패킷"
        done
        if (( got == 0 || got * 100 < want * 99 )); then log "[경고] $(basename "$base").mac_udp.pcap $got/$want 패킷 (변환 누락)"
        else log "Wireshark(UDP): $(basename "$base").mac_udp.pcap ($got/$want 패킷)"; fi
      fi
    fi
    if [[ -x $TEXTLOG && -x $REPLAY ]]; then
      log "  T 텍스트 변환: $(basename "$base").T.txt ($(du -h "$raw" | cut -f1))"
      "$REPLAY" -i "$raw" -p "$REPLAY_PORT" >"$base.replay.log" 2>&1 &
      local rp=$!; sleep 1
      # shellcheck disable=SC2086
      timeout 600 "$TEXTLOG" -d "$T_DB" $TEXTLOG_ARGS -ip 127.0.0.1 -p "$REPLAY_PORT" >"$base.T.txt" 2>"$base.T.err"
      stop_pid "$rp" INT 5 >/dev/null
    fi
  done
  chown -R "$REAL_USER": "$dir" 2>/dev/null
}

# ============================== observe ======================================
# 관측 정리: 판정은 하지 않고, 코드 분석 예측과 관측값을 나란히 적는다.
cmd_observe() {
  need_run_dir observe "${1:-}"
  local dir=${1%/}
  [[ -f $dir/ue_runs.csv ]] || die "$dir/ue_runs.csv 없음 (UE 접속 기록이 없는 실행)"
  shopt -s nullglob
  local raws=("$dir"/*.raw) pcaps=("$dir"/*.mac_udp.pcap)
  if (( ! ${#raws[@]} && ! ${#pcaps[@]} )); then
    # 업로드 묶음에는 원본 기록·pcap이 없음. 다시 관측하면 obs/가 빈 결과로 덮어써지므로 멈춤
    [[ -f $dir/rc_observations.md ]] && die "T 기록(.raw)·pcap 없음: 이미 관측 정리가 되어 있는 디렉터리(업로드 묶음 등). 결과표는 summary로 보세요"
    die "T 기록(.raw)·pcap 없음: $dir"
  fi
  (( ${#raws[@]} && ! ${#pcaps[@]} )) && cmd_post "$dir"
  command -v tshark >/dev/null || log "[경고] tshark 없음 → RRC 관측 생략"
  mkdir -p "$dir/obs"
  log "관측 정리 시작 (tshark로 SIB1·UE별 RRC 디코딩, p4 MAC 스케줄링 로그 추출)"
  python3 - "$dir" "$WS_HEUR" <<'PY'
import csv, os, re, shutil, subprocess, sys, collections, gzip, time
D, HEUR = sys.argv[1:3]
def P(msg):  # 진행 표시 (runner와 같은 형식)
    sys.stderr.write(time.strftime("%H:%M:%S") + "   " + msg + "\n"); sys.stderr.flush()
OBS = f"{D}/obs"
H = ["--enable-heuristic", HEUR]
TS = shutil.which("tshark")

def tsh(pcap, *args):
    if not TS or not pcap or not os.path.exists(pcap): return ""
    try:
        return subprocess.run([TS, "-r", pcap, *H, *args], capture_output=True, text=True, timeout=900).stdout
    except Exception:
        return ""

def pc(gnb): return f"{D}/{gnb}.mac_udp.pcap"
def rd(name):
    p = f"{D}/{name}"
    return list(csv.DictReader(open(p))) if os.path.exists(p) else []

def grab(text, keys):
    """-V 출력에서 키가 들어간 줄의 값 → {key: Counter}"""
    out = {k: collections.Counter() for k in keys}
    for l in text.splitlines():
        s = l.strip()
        for k in keys:
            if s.startswith(k + ":") or s == k or s.startswith(k + " "):
                out[k][s] += 1
    return out

def fmt(c):
    if not c: return "없음"
    return "; ".join(f"{v}" + (f" ×{n}" if n > 1 else "") for v, n in c.most_common(4))

gnbs = rd("gnb_runs.csv"); ues = rd("ue_runs.csv"); cyc = rd("p4_cycles.csv"); p4d = rd("p4_data.csv")
gnb_names = [g["gnb"] for g in gnbs]
md = []
W = md.append
env = {}
if os.path.exists(f"{D}/run.env"):
    for l in open(f"{D}/run.env"):
        if "=" in l: k, v = l.rstrip("\n").split("=", 1); env[k] = v
W(f"# RC 그룹 관측 정리 — {os.path.basename(D)}\n")
W(f"- 일시 {env.get('date','?')}, OAI `{env.get('oai','?')}`")
W(f"- OAI 상태: {env.get('oai_desc', '수정 파일 ' + env.get('oai_dirty','?') + '개')}")
W(f"- 회차: {env.get('phases','?')}, tshark: {env.get('tshark','?')}")
W("- 이 문서는 관측값만 정리한다. 판정(Pass/Fail)은 예측과 대조하여 사람이 기입\n")

W("## gNB 기동별 RedCap 설정 (gnb_config.c:1193 로그)\n")
W("| gNB | conf | 설정 로그 |\n|---|---|---|")
for g in gnbs: W(f"| {g['gnb']} | {g['conf']} | `{g['redcap_cfg']}` |")
W("")

# ---------- SIB1 (RC-01, RC-05, RC-06) ----------
SIB_KEYS = ["cellBarredRedCap1Rx-r17", "cellBarredRedCap2Rx-r17", "intraFreqReselectionRedCap-r17",
            "halfDuplexRedCapAllowed-r17", "initialDownlinkBWP-RedCap-r17", "initialUplinkBWP-RedCap-r17",
            "cellBarredNTN-r17", "ntn-Config-r17"]
sib_by_gnb = {}
W("## SIB1 RedCap IE (RC-01, RC-05, RC-06)\n")
W("규격상 기대 (OAI 코드 상태와 무관): RedCap UE를 받는 셀은 cellBarredRedCap1Rx·2Rx와 intraFreqReselectionRedCap을 방송 "
  "(없으면 RedCap UE는 셀을 barred로 간주, TS 38.304 5.3.1). p2b는 1Rx·2Rx = barred. NTN 설정이 없으면 cellBarredNTN-r17 없음\n")
W("| gNB | SIB1 프레임 | " + " | ".join(SIB_KEYS) + " | RACH 'redCap' 언급 |")
W("|---|---|" + "---|" * (len(SIB_KEYS) + 1))
def head_pcap(p, n=30000):
    """SIB1은 기동 직후부터 주기적으로 나가므로 앞부분만 잘라 씀 (수백만 패킷인 p4 pcap에서 시간 절약)"""
    if not TS or not os.path.exists(p): return p
    out = f"{OBS}/.head_{os.path.basename(p)}"
    try:
        subprocess.run([TS, "-r", p, "-c", str(n), "-w", out], capture_output=True, timeout=300)
        return out if os.path.exists(out) and os.path.getsize(out) > 0 else p
    except Exception:
        return p
for g in gnb_names:
    P(f"SIB1 디코딩: {g}")
    hp = head_pcap(pc(g))
    lst = tsh(hp, "-Y", "nr-rrc", "-T", "fields", "-e", "frame.number", "-e", "_ws.col.Info")
    fr = next((l.split("\t")[0] for l in lst.splitlines() if l.split("\t")[-1].strip() == "SIB1"), None)
    if not fr and hp != pc(g):   # 앞부분에 없으면 전체에서 다시
        hp = pc(g); lst = tsh(hp, "-Y", "nr-rrc", "-T", "fields", "-e", "frame.number", "-e", "_ws.col.Info")
        fr = next((l.split("\t")[0] for l in lst.splitlines() if l.split("\t")[-1].strip() == "SIB1"), None)
    if not fr:
        W(f"| {g} | 없음 | " + " | ".join(["-"] * (len(SIB_KEYS) + 1)) + " |"); continue
    v = tsh(hp, "-Y", f"frame.number == {fr}", "-V")
    open(f"{OBS}/{g}_sib1.txt", "w").write(v)
    gb = grab(v, SIB_KEYS)
    sib_by_gnb[g] = gb
    rach = sum(1 for l in v.splitlines() if re.search(r"redcap", l, re.I) and re.search(r"rach|preamble|msg1|featureComb", l, re.I))
    W(f"| {g} | {fr} | " + " | ".join(fmt(gb[k]) for k in SIB_KEYS) + f" | {rach}줄 |")
for f in os.listdir(OBS):
    if f.startswith(".head_"): os.remove(f"{OBS}/{f}")
W("")

# ---------- RC-01 대조표: conf 설정 → gNB 적용(로그) → SIB1 인코딩 ----------
ENUM = {"cellBarredRedCap1Rx_r17": ("barred", "notBarred"), "cellBarredRedCap2Rx_r17": ("barred", "notBarred"),
        "intraFreqReselectionRedCap_r17": ("allowed", "notAllowed")}
def conf_vals(path):
    out = {}
    if not os.path.exists(path): return out
    for l in open(path, errors="replace"):
        l = l.split("#", 1)[0]
        m = re.match(r"\s*(cellBarredRedCap1Rx_r17|cellBarredRedCap2Rx_r17|intraFreqReselectionRedCap_r17|halfDuplexRedCapAllowed_r17|initialDownlinkBWP_RedCap_r17|initialUplinkBWP_RedCap_r17)\s*=\s*(-?\d+)\s*;", l)
        if m: out[m.group(1)] = int(m.group(2))
    return out
def sib_val(gb, ie):
    c = gb.get(ie) if gb else None
    if not c: return None
    vals = {re.sub(r"^[^:]+:\s*", "", k).split(" (")[0] for k in c}
    return "/".join(sorted(vals))
W("## RC-01 대조표 (conf 설정 → gNB 적용 → SIB1 인코딩)\n")
W("- gNB 적용: gnb_config.c:1193 로그. SIB1: gNB 측 T 기록을 tshark로 디코딩한 값")
W("- conf 반영 확인: cellBarredRedCap*은 기본값 -1, intraFreqReselectionRedCap_r17은 기본값 0 → 기본값과 다른 값이 로그·SIB1에 나와야 conf를 읽은 것\n")
for g in gnbs:
    if g["gnb"] not in sib_by_gnb: continue
    cv = conf_vals(f"{D}/{g['conf']}")
    lv = dict(re.findall(r"(\w+_r17) (-?\d+)", g["redcap_cfg"]))
    gb = sib_by_gnb[g["gnb"]]
    W(f"**{g['gnb']}** ({g['conf']})\n")
    W("| conf 파라미터 | conf 설정 | gNB 적용 (로그) | SIB1 IE | SIB1 디코딩 | 인코딩 |")
    W("|---|---|---|---|---|---|")
    for k, (e0, e1) in ENUM.items():
        ie = k.replace("_r17", "-r17")
        c = cv.get(k); lg = lv.get(k); sv = sib_val(gb, ie)
        exp = (e0, e1)[c] if c in (0, 1) else None
        ok = "일치" if exp and sv == exp and lg is not None and int(lg) == c else ("불일치" if exp else "-")
        W(f"| {k} | {c if c is not None else '없음'}" + (f" ({exp})" if exp else "") +
          f" | {lg if lg is not None else '-'} | {ie} | {sv or '없음'} | {ok} |")
    # OAI에 conf 파라미터 정의가 없는 항목: conf에 적었는데 로그·SIB1에 없으면 "설정 무시됨"
    for k, show, want in (("halfDuplexRedCapAllowed_r17", {0: "true"}, "true"),
                          ("initialDownlinkBWP_RedCap_r17", {}, None), ("initialUplinkBWP_RedCap_r17", {}, None)):
        ie = k.replace("_RedCap_r17", "-RedCap-r17").replace("_r17", "-r17")
        c = cv.get(k); sv = sib_val(gb, ie)
        present = bool(gb.get(ie)) if gb else False
        res = ("인코딩됨" if present else "미인코딩 (설정 무시됨)") if c is not None else "-"
        W(f"| {k} | {c if c is not None else '없음'}" + (f" ({show[c]})" if c in show else "") +
          f" | 파라미터 정의 없음 | {ie} | {(sv if want else '있음') if present else '없음'} | {res} |")
    sv = sib_val(gb, "cellBarredNTN-r17")
    W(f"| - | conf 항목 없음 (NTN 미설정) | - | cellBarredNTN-r17 | {sv or '없음'} | {'의도하지 않은 IE' if sv else '-'} |")
    W("")

# ---------- UE별 RRC (RC-07~12) ----------
UE_KEYS = ["accessStratumRelease", "supportOfRedCap-r17", "longSN-RedCap-r17", "am-WithLongSN-RedCap-r17",
           "maxNumberMIMO-LayersPDSCH", "pdcp-SN-SizeUL", "pdcp-SN-SizeDL", "sn-FieldLength",
           "maxMIMO-Layers", "firstActiveDownlinkBWP-Id", "bwp-Id", "mcs-Table", "pdsch-256QAM-FR1", "supportedModulationOrderDL"]
W("## UE 접속별 관측 (RC-05~12)\n")
W("규격상 기대 (OAI 코드 상태와 무관):")
W("- RC-05 p2b: RedCap UE는 barred SIB1을 받으면 접속하지 않아야 함 (TS 38.304 5.3.1)")
W("- RC-07: RedCap UE의 Msg3 CCCH LCID는 35(0x23), 일반 UE는 52(0x34). gNB MAC은 35를 보면 RedCap으로 식별")
W("- RC-08: UECapabilityInformation에 supportOfRedCap-r17")
W("- RC-09: maxMIMO-Layers는 이 셀에 해당하는 per-CC 보고(밴드 조합 → featureSetCombination → FeatureSetDownlink → per-CC)를 반영. "
  "PDSCH layer를 보고하지 않은 1Rx RedCap UE는 1 (TS 38.306 4.2.21.1), 2Rx RedCap UE는 보고값(gNB 설정 이내). "
  "아래 maxNumberMIMO-LayersPDSCH 집계는 모든 per-CC 항목의 합이라 셀 해당 값은 결과표(rc_summary.txt) 참고")
W("- RC-11·12: 긴 SN 미보고 RedCap UE(p3a·p3d)는 RLC AM size12, PDCP len12bits(gNB와 UE 같은 값). 긴 SN 보고 UE(p3b)와 일반 UE는 18비트 허용")
W("- RC-15 구성: 256QAM 미보고 RedCap UE(p3d)에 PDSCH mcs-Table qam256 없음\n")
W("| 회차 | UE | uecap | RNTI | 접속 | MAC RedCap 인식 | PDCP12 강제 로그 | Msg3 LCID | 해제 | UE 종료 사유 |")
W("|---|---|---|---|---|---|---|---|---|---|")
per_ue = []
ue_obs = []   # summary가 읽는 UE별 관측 (Msg3 LCID)
for u in ues:
    if u["phase"] == "p4": continue
    P(f"UE별 RRC 디코딩: {u['tag']}")
    lcid = "-"
    txt = ""
    if u["rnti"] not in ("", "NA"):
        p = pc(u["gnb"])
        m3 = tsh(p, "-Y", f"mac-nr.rnti == 0x{u['rnti']} && mac-nr.direction == 0", "-T", "fields", "-e", "mac-nr.ulsch.lcid")
        lcid = next((l.strip() for l in m3.splitlines() if l.strip()), "NA")
        txt = tsh(p, "-Y", f"nr-rrc && mac-nr.rnti == 0x{u['rnti']}", "-V")
        with gzip.open(f"{OBS}/{u['tag']}_rrc_full.txt.gz", "wt") as f: f.write(txt)
        msgs = tsh(p, "-Y", f"nr-rrc && mac-nr.rnti == 0x{u['rnti']}", "-T", "fields", "-e", "_ws.col.Info")
        open(f"{OBS}/{u['tag']}_rrc_list.txt", "w").write(msgs)
    per_ue.append((u, grab(txt, UE_KEYS) if txt else None))
    ue_obs.append([u["tag"], (lcid or "NA").split(",")[0], ";".join(sorted(set(re.findall(r"bwp-Id: (\d+)", txt))))])
    ok = "O" if u["attach_ok"] == "1" else "X"
    ex = (u.get("ue_exit") or "-").replace("|", "\\|")
    inv = ex != "-" and u["attach_ok"] != "1"
    mk = (lambda v: "무효" if inv else v)
    W(f"| {u['phase']} | {u['role']} ({u['imsi'][-3:]}) | {u['uecap']} | {u['rnti']} | {ok} {u['attach_s']}s | "
      f"{mk(u['mac_redcap_any'])} | {mk(u['pdcp12_forced'])} | {mk(lcid.split(',')[0] if lcid else 'NA')} | {mk(u['release_ok'])} | {ex} |")
with open(f"{OBS}/ue_obs.csv", "w") as f:
    cw = csv.writer(f); cw.writerow(["tag", "msg3_lcid", "bwp_ids"]); cw.writerows(ue_obs)
W("\n### RRC 필드 (UE별, gNB MAC 기록 디코딩)\n")
W("주의: sn-FieldLength는 SRB2(AM, 항상 size12)와 DRB가 함께 집계됨. pdcp-SN-Size는 DRB에만 나타남\n")
for u, gb in per_ue:
    W(f"**{u['tag']}** ({u['uecap']}, RNTI {u['rnti']})")
    if gb is None: W("- RRC 디코딩 없음 (RNTI 미확인 또는 tshark 없음)\n"); continue
    for k in UE_KEYS: W(f"- {k}: {fmt(gb[k])}")
    W("")

# ---------- p4 (RC-13~16) ----------
if cyc:
    W("## p4 동시 접속·트래픽 (RC-13)\n")
    ok_both = sum(1 for c in cyc if c["ok_n"] == "1" and c["ok_r"] == "1")
    W(f"- {len(cyc)}회 반복, 두 UE 동시 접속 성공 {ok_both}")
    sn = next((x["role"] for x in p4d if x["role"] != "r"), "n")       # n 슬롯 태그 (RedCap 두 대면 r2)
    LBL = {"n": "일반", "r": "RedCap", "r2": "RedCap 2"}
    W(f"| 회차 | {LBL.get(sn, sn)} DL Mbps/손실% | {LBL.get(sn, sn)} UL | RedCap DL | RedCap UL |\n|---|---|---|---|---|")
    by = collections.defaultdict(dict)
    for r in p4d: by[r["cycle"]][r["role"]] = r
    for c in cyc:
        n = by[c["cycle"]].get(sn, {}); r = by[c["cycle"]].get("r", {})
        f = lambda x, d: f"{x.get(d+'_mbps','NA')}/{x.get(d+'_loss_pct','NA')}"
        W(f"| {c['cycle']} | {f(n,'dl')} | {f(n,'ul')} | {f(r,'dl')} | {f(r,'ul')} |")
    W("")

    # MAC 스케줄링 로그 추출: debug 로그가 있는 gNB 기동 구간만
    RDL = re.compile(r"(\d+)\.\s*(\d+) \[DLSCH/PDSCH/PUCCH\] RNTI ([0-9a-f]{4}) DCI L \d+ start\s+(\d+) RBs\s+(\d+) startSymbol\s+(\d+) nb_symbol\s+(\d+)"
                     r".*?MCS\s+(\d+) nrOfLayers (\d+) TBS\s+(\d+) HARQ PID\s+(\d+) round (\d+).*?dl_data_to_ULACK (\d+) \(\s*(\d+)\.\s*(\d+)\)")
    RUL = re.compile(r"ULSCH/PUSCH:\s+(\d+)\.\s*(\d+) RNTI ([0-9a-f]{4}) UL sched\s+(\d+)\.\s*(\d+) DCI L \d+ start\s+(\d+) RBS\s+(\d+) TDA\s+(\d+)"
                     r"(?:.*?MCS\s+(\d+))?(?:.*?TBS\s+(\d+))?")
    rows = []
    for c in cyc:
        log = f"{D}/{c['gnb']}.log"
        if not os.path.exists(log): continue
        if int(c["log_line1"]) > int(c["log_line0"]): P(f"p4 MAC 스케줄링 로그 추출: {c['cycle']} ({c['gnb']}.log)")
        role = {c["rnti_n"]: sn, c["rnti_r"]: "r"}
        l0, l1 = int(c["log_line0"]), int(c["log_line1"])
        wrap = 0; prev = None
        with open(log, errors="replace") as fh:
            for i, l in enumerate(fh):
                if i < l0: continue
                if i >= l1: break
                m = RDL.search(l); kind = "DL"
                if not m:
                    m = RUL.search(l); kind = "UL"
                if not m: continue
                f, s, rnti = int(m.group(1)), int(m.group(2)), m.group(3)
                if prev is not None and f < prev - 512: wrap += 1
                prev = f
                fa = f + 1024 * wrap
                if kind == "DL":
                    tf, ts = int(m.group(14)), int(m.group(15))
                    rows.append([c["cycle"], role.get(rnti, "?"), rnti, "DL", fa, s, int(m.group(4)), int(m.group(5)),
                                 int(m.group(10)), int(m.group(8)), int(m.group(9)), int(m.group(12)), fa + (tf - f) % 1024, ts,
                                 int(m.group(6)), int(m.group(7)), ""])
                else:
                    tf, ts = int(m.group(4)), int(m.group(5))
                    rows.append([c["cycle"], role.get(rnti, "?"), rnti, "UL", fa, s, int(m.group(6)), int(m.group(7)),
                                 m.group(10) or "", m.group(9) or "", "", "", fa + (tf - f) % 1024, ts, "", "", int(m.group(8))])
    hdr = ["cycle", "role", "rnti", "dir", "frame_abs", "slot", "prb_start", "prb_num", "tbs", "mcs", "layers", "round",
           "tgt_frame_abs", "tgt_slot", "start_symbol", "nb_symbol", "tda"]
    with gzip.open(f"{OBS}/sched_alloc.csv.gz", "wt") as f:
        w = csv.writer(f); w.writerow(hdr); w.writerows(rows)
    W("## p4 MAC 스케줄링 로그 추출 (RC-14~16)\n")
    W(f"- 추출 {len(rows)}건 (MAC debug 구간만). 0건이면 MAC_DEBUG_OPTS 확인, 이 절은 무효")
    W("- DL 슬롯 = 로그의 frame.slot (k0=0 가정), DL의 대상 슬롯 = HARQ-ACK PUCCH, UL 대상 슬롯 = PUSCH\n")
    W("규격상 기대 (OAI 코드 상태와 무관): RedCap UE의 할당은 자기 capability 이내(셀 52 PRB, 1Rx면 1 layer, 256QAM 미보고면 64QAM). "
      "half-duplex RedCap UE라면 같은 슬롯 DL·UL 배정 없음 (full duplex로 모사한 UE에는 해당 없음)\n")
    W("| UE | DL 건수 | UL 건수 | PRB 범위 | 최대 RB | 최대 TBS DL | 최대 TBS UL | MCS 최대 | 층 | 같은 슬롯 DL 수신·UL 송신 (슬롯 수) |")
    W("|---|---|---|---|---|---|---|---|---|---|")
    for r in (sn, "r"):
        R = [x for x in rows if x[1] == r]
        if not R: W(f"| {r} | 0 | 0 | - | - | - | - | - | - | - |"); continue
        dl = [x for x in R if x[3] == "DL"]; ul = [x for x in R if x[3] == "UL"]
        lo = min(x[6] for x in R); hi = max(x[6] + x[7] - 1 for x in R)
        tdl = max((x[8] for x in dl), default="-")
        tul = max((int(x[8]) for x in ul if x[8] != ""), default="-")
        mcs = max((int(x[9]) for x in R if x[9] != ""), default="-")
        lay = sorted({x[10] for x in dl})
        D_ = {(x[0], x[4] * 10 + x[5]) for x in dl}
        U_ = {(x[0], x[12] * 10 + x[13]) for x in ul} | {(x[0], x[12] * 10 + x[13]) for x in dl}
        W(f"| {r} ({LBL.get(r, r)}) | {len(dl)} | {len(ul)} | {lo}~{hi} | {max(x[7] for x in R)} | {tdl} | {tul} | {mcs} | {lay} | {len(D_ & U_)} / DL {len(D_)} |")
    W("\n일반 UE 행은 대조용. FDD 전이중 UE는 같은 슬롯 DL·UL이 정상이므로 RC-16의 판단 대상은 RedCap 행. "
      "층은 실제 PDSCH nrOfLayers로, 셀 PDSCH 포트 수를 넘지 않아야 함(RC-13 근거, maxMIMO-Layers 구성 값과는 별개)")

open(f"{D}/rc_observations.md", "w").write("\n".join(md) + "\n")
print(f"{D}/rc_observations.md")
PY
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  log "관측 정리: $dir/rc_observations.md"
}

# =============================== bundle ======================================
cmd_bundle() {
  need_run_dir bundle "${1:-}"
  local dir=${1%/}
  [[ -f $dir/ue_runs.csv ]] || die "$dir/ue_runs.csv 없음 (UE 접속 기록이 없는 실행)"
  [[ -f $dir/rc_observations.md ]] || cmd_observe "$dir"
  [[ -f $dir/rc_code_scan.json ]] || cmd_scan "$dir" >/dev/null
  [[ -f $dir/rc_summary.txt && -f $dir/rc_dash.json ]] || cmd_summary "$dir" >/dev/null
  local up=$dir/upload name f; name=$(basename "$dir")
  rm -rf "$up"; mkdir -p "$up"
  shopt -s nullglob
  for f in rc_dash.json rc_summary.txt rc_observations.md rc_code_scan.md rc_code_scan.json conf_summary.txt run.env summary.env runner.log oai.diff hook_meta.json \
           gnb_runs.csv ue_runs.csv p4_cycles.csv p4_data.csv p4_after.csv gnb.conf \
           gnb_rc.conf gnb_rc_barred.conf gnb_rc_2layer.conf ue.conf ue_rc2.conf ue_rc.conf uecap.xml uecap_rc.xml uecap_rc_longsn.xml uecap_rc_64qam.xml uecap_rc_2rx.xml; do
    [[ -f $dir/$f ]] && cp "$dir/$f" "$up/"
  done
  cp "$dir"/data_* "$up/" 2>/dev/null
  [[ -d $dir/obs ]] && cp -r "$dir/obs" "$up/"
  log "업로드 묶음 만드는 중: 로그 압축"
  for f in "$dir"/gnb_*.log "$dir"/ue_*.log "$dir"/*nr*_stats.log; do
    [[ $f == *.raw.log || $f == *.mac*.log || $f == *.replay.log ]] && continue
    if [[ $(basename "$f") == gnb_*dbg.log ]]; then
      # MAC debug 로그는 수백 MB가 됨. 할당 줄은 obs/sched_alloc.csv.gz로 이미 추출했으므로
      # debug(D) 줄을 뺀 사본만 묶음에 넣는다 (원본은 실행 디렉터리에 그대로 둠)
      log "  MAC debug 로그 정리: $(basename "$f") ($(du -h "$f" | cut -f1))"
      grep -v -E '\[[A-Z_]+\][[:space:]]+D ' "$f" | gzip >"$up/$(basename "$f" .log).nodebug.log.gz"
      continue
    fi
    gzip -c "$f" >"$up/$(basename "$f").gz"
  done
  if [[ -f $dir/ngap_gtpu.pcap ]] && command -v tcpdump >/dev/null; then
    tcpdump -r "$dir/ngap_gtpu.pcap" -w "$up/ngap_only.pcap" sctp >/dev/null 2>&1
  fi
  # gNB 기동별 RRC 메시지 목록 (전체 흐름 확인용). p4는 pcap이 수백만 패킷이라 오래 걸려 생략 (RRC_LIST_P4=1이면 포함)
  if command -v tshark >/dev/null; then
    for f in "$dir"/gnb_*.mac_udp.pcap; do
      [[ $(basename "$f") == gnb_p4* && ${RRC_LIST_P4:-0} != 1 ]] && continue
      log "  RRC 메시지 목록: $(basename "$f" .mac_udp.pcap)"
      tshark -r "$f" --enable-heuristic "$WS_HEUR" -Y nr-rrc -T fields -E header=y \
        -e frame.number -e mac-nr.sfn -e mac-nr.slot -e mac-nr.rnti -e mac-nr.direction -e _ws.col.Info \
        2>/dev/null | gzip >"$up/$(basename "$f" .mac_udp.pcap)_rrc_fields.tsv.gz"
    done
  fi
  local tgz=$dir/${name}_upload.tar.gz
  tar czf "$tgz" -C "$up" .
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  log "업로드 묶음: $tgz ($(du -h "$tgz" | cut -f1), 파일 $(find "$up" -type f | wc -l)개)"
  if (( CLEAN_RAW )); then
    rm -f "$dir"/*.raw "$dir"/*.mac.pcap "$dir"/*.mac_udp.pcap "$dir"/*.T.txt
    log "CLEAN_RAW: 원본 삭제"
  fi
}

cmd_summary() {  # summary <결과 디렉터리 또는 풀어 둔 업로드 묶음> — RC 항목별 결과표(rc_summary.txt) + 대시보드 데이터(rc_dash.json)
  need_run_dir summary "${1:-}"
  local dir=${1%/}
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" summ "$SCRIPT_DIR/$(basename "$0")" >"$dir/summary.env" 2>/dev/null || true   # 판정표를 만든 스크립트의 판
  [[ -f $dir/rc_code_scan.json ]] || cmd_scan "$dir" >/dev/null
  HOOK_ROOT="${SCRIPT_DIR%/*}" python3 - "$dir" <<'PY_SUMMARY'
# RC 항목별 자동 판정 → rc_summary.txt (표), rc_dash.json (대시보드 test_dashboard.html이 읽는 데이터)
# 사용: python3 - <결과 디렉터리 또는 풀어 둔 업로드 묶음>
# 근거 표 한 행 = 표지 | 항목 | 실측 | 설정 | 기대 동작 (ntn_test.sh의 nt_dash.json과 같은 형식)
import csv, gzip, json, os, re, sys, unicodedata
import xml.etree.ElementTree as ET

D = sys.argv[1]
RUN = os.path.basename(os.path.normpath(D))


def rd(p, gz=False):
    p = os.path.join(D, p)
    if not os.path.exists(p):
        return None
    return (gzip.open(p, 'rt', errors='replace') if gz else open(p, errors='replace')).read()


def rows(p):
    t = rd(p)
    return list(csv.DictReader(t.splitlines())) if t else []


def js(p, dflt=None):
    t = rd(p)
    try:
        return json.loads(t) if t else dflt
    except Exception:
        return dflt


env = {}
for l in (rd('run.env') or '').splitlines():
    if '=' in l:
        k, v = l.split('=', 1)
        v = v[2:-1] if v.startswith("$'") else v
        env[k] = v.replace('\\ ', ' ').strip("'\"")
phases = set((os.environ.get('SUMMARY_PHASES') or env.get('phases') or '').split())   # 진행 중 중간 판정이면 끝난 회차만
ue = {r['tag']: r for r in rows('ue_runs.csv')}
gnb = {r['gnb']: r for r in rows('gnb_runs.csv')}
cyc = rows('p4_cycles.csv')
p4d = rows('p4_data.csv')
aft = rows('p4_after.csv')
scan = {}
for r in (js('rc_code_scan.json', {}) or {}).get('rows', []):
    scan.setdefault(r['tc'], []).append(r)


# ---------------------------------------------------------------- 관측값 읽기
def lcid_hex(x):
    try:
        return f"0x{int(str(x).split(',')[0].strip(), 0):02x}"
    except (TypeError, ValueError):
        return None


UEOBS = {r['tag']: r for r in rows('obs/ue_obs.csv')}   # observe가 남긴 UE별 Msg3 LCID (예전 묶음에는 없음 → 관측 정리 표에서)
if not UEOBS:
    by_rnti = {u['rnti']: t for t, u in ue.items() if u.get('rnti') not in ('', 'NA', None)}
    for l in (rd('rc_observations.md') or '').splitlines():
        c = [x.strip() for x in l.strip().strip('|').split('|')]
        if len(c) >= 10 and re.fullmatch(r'p\d\w*', c[0]) and c[3] in by_rnti:
            UEOBS[by_rnti[c[3]]] = dict(tag=by_rnti[c[3]], msg3_lcid=c[7])


def lcid(tag):
    return lcid_hex((UEOBS.get(tag) or {}).get('msg3_lcid'))


def rrc(tag):
    """UE 접속 하나의 RRC 디코딩: (전체, UE에게 보낸 마지막 RRCReconfiguration, 그 안의 PDSCH 구성)"""
    t = rd(f'obs/{tag}_rrc_full.txt.gz', gz=True) or ''
    ms = list(re.finditer(r"c1: rrcReconfiguration \(0\)", t))
    tr = t[ms[-1].start():] if ms else ''
    a, b = tr.find('pdsch-Config: setup'), tr.find('pusch-Config: setup')
    return t, tr, (tr[a:b] if a >= 0 and b > a else '')


def drb(tag):
    t, tr, pd = rrc(tag)
    pdcp = re.search(r"drb-Identity: 1\n(?:.*\n){0,8}?\s*pdcp-SN-SizeUL: (\w+)", t)
    rlc = re.search(r"servedRadioBearer: drb-Identity \(1\)\n(?:.*\n){0,8}?\s*sn-FieldLength: (\w+)", t)
    mm = re.search(r"pdsch-ServingCellConfig[^\n]*\n(?:[^\n]*\n){0,6}?\s*maxMIMO-Layers: (\d+)", tr)
    mcs = re.findall(r"mcs-Table: (\w+)", pd)
    return dict(pdcp=pdcp.group(1) if pdcp else '?', rlc=rlc.group(1) if rlc else '?',
                mimo=int(mm.group(1)) if mm else None, mcs=mcs[0] if mcs else 'qam64',
                redcap='supportOfRedCap-r17: supported' in t, longsn='am-WithLongSN-RedCap-r17: supported' in t,
                bwp=sorted(set(re.findall(r"bwp-Id: (\d+)", tr))), has=bool(t))


def ping(tag):
    m = re.search(r"([\d.]+)% packet loss", rd(f'data_{tag}_ping.txt') or '')
    return float(m.group(1)) if m else None


def sib(g):
    out = {}
    for l in (rd(f'obs/{g}_sib1.txt') or '').splitlines():
        m = re.match(r"([A-Za-z0-9-]+-r17)(?::\s*(\S+))?", l.strip())
        if m and m.group(1) not in out:
            out[m.group(1)] = m.group(2) or '있음'
    return out


def conf_kv(name):
    """gNB conf의 '키 = 정수;' (주석 제외, 키마다 처음 값)"""
    out = {}
    for l in (rd(name) or '').splitlines():
        m = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(-?\d+)\s*;", l.split('#', 1)[0].split('//', 1)[0])
        if m and m.group(1) not in out:
            out[m.group(1)] = int(m.group(2))
    return out


PRB2MHZ = {15: {25: 5, 52: 10, 79: 15, 106: 20, 133: 25, 160: 30, 188: 35, 216: 40, 242: 45, 270: 50},   # TS 38.101-1 표 5.3.2-1
           30: {11: 5, 24: 10, 38: 15, 51: 20, 65: 25, 78: 30, 92: 35, 106: 40, 119: 45, 133: 50,
                162: 60, 189: 70, 217: 80, 245: 90, 273: 100}}


def cell(conf):
    """gNB conf → 밴드, SCS(kHz), PRB, 대역폭(MHz), PDSCH 포트 수, maxMIMO_layers(미설정이면 None)"""
    k = conf_kv(conf)
    mu = k.get('dl_subcarrierSpacing', k.get('subcarrierSpacing'))
    scs = 15 * 2 ** mu if mu is not None else None
    ml = k.get('maxMIMO_layers', -1)
    prb = k.get('dl_carrierBandwidth')
    return dict(band=k.get('dl_frequencyBand'), scs=scs, prb=prb, mhz=PRB2MHZ.get(scs, {}).get(prb),
                ports=k.get('pdsch_AntennaPorts_XP', 1) * k.get('pdsch_AntennaPorts_N1', 1) * k.get('pdsch_AntennaPorts_N2', 1),
                max_layers=ml if ml > 0 else None)


LAY = {'oneLayer': 1, 'twoLayers': 2, 'fourLayers': 4, 'eightLayers': 8}


def child(e):
    return e[0].tag if e is not None and len(e) else None


def cap_layers(xml, c):
    """이 셀(c)에 해당하는 PDSCH layer 보고 (TS 38.306): 단일 밴드 조합 → featureSetCombination → FeatureSetsPerBand의
    downlinkSetNR → FeatureSetDownlink → FeatureSetDownlinkPerCC 중 SCS가 같고 supportedBandwidthDL(상한) 이내인 항목.
    반환 (값, 설명). 값: 정수, 항목은 있으나 layer 미보고면 None, 경로를 못 찾으면 False"""
    t = rd(xml)
    if not t:
        return False, f'{xml} 없음'
    if not (c['band'] and c['scs'] and c['mhz']):
        return False, '셀 설정(밴드·SCS·대역폭) 미확인'
    try:
        root = ET.fromstring(t)
    except ET.ParseError:
        return False, f'{xml} 파싱 실패'
    percc = root.findall('.//featureSetsDownlinkPerCC/FeatureSetDownlinkPerCC')
    dlset = root.findall('.//featureSetsDownlink/FeatureSetDownlink')
    fsc = root.findall('.//featureSetCombinations/FeatureSetCombination')
    hit = []
    for bc in root.findall('.//supportedBandCombinationList/BandCombination'):
        if [int(b.text) for b in bc.findall('./bandList/*/bandNR')] != [c['band']]:
            continue
        i = int(bc.findtext('featureSetCombination', '-1'))
        per_band = fsc[i].findall('FeatureSetsPerBand') if 0 <= i < len(fsc) else []
        for d in (per_band[0].findall('./*/downlinkSetNR') if per_band else []):
            j = int(d.text)
            if not 1 <= j <= len(dlset):
                continue
            for k in dlset[j - 1].findall('./featureSetListPerDownlinkCC/FeatureSetDownlinkPerCC-Id'):
                n = int(k.text)
                if not 1 <= n <= len(percc):
                    continue
                p = percc[n - 1]
                scs = re.match(r'kHz(\d+)', child(p.find('supportedSubcarrierSpacingDL')) or '')
                bwe = p.find('supportedBandwidthDL')
                bw = re.match(r'mhz(\d+)', child(bwe[0] if bwe is not None and len(bwe) else None) or '')
                if not (scs and bw) or int(scs.group(1)) != c['scs'] or c['mhz'] > int(bw.group(1)):
                    continue
                if c['mhz'] == 90 and p.find('channelBW-90mhz') is None:
                    continue
                hit.append((n, LAY.get(child(p.find('maxNumberMIMO-LayersPDSCH')))))
    if not hit:
        return False, f"밴드 {c['band']} {c['scs']} kHz {c['mhz']} MHz에 해당하는 per-CC 없음"
    vals = [v for _, v in hit if v]
    return (max(vals) if vals else None), 'per-CC ' + '·'.join(str(n) for n, _ in hit)


def is_redcap(xml):
    try:
        return ET.fromstring(rd(xml) or '<x/>').find('.//supportOfRedCap-r17') is not None
    except ET.ParseError:
        return False


NRMAX = int(env.get('nr_max_dl_layers') or 4)


def exp_layers(rep, redcap, c):
    """기대 maxMIMO-Layers: min(셀 해당 보고, gNB 상한). 보고 없음: RedCap 1 (TS 38.306 4.2.21.1), 일반 UE는 OAI 최소값 2"""
    base = (rep or 1) if redcap else max(rep or 0, 2)
    return min(base, c['max_layers'] or NRMAX)


def sc(tc, item_pre=''):
    """정적 검색(rc_code_scan.json): (건수, 첫 예시) — 검색을 안 했으면 (None, '')"""
    r = [x for x in scan.get(tc, []) if x['item'].startswith(item_pre)]
    if not r:
        return None, ''
    return sum(x['hits'] for x in r), (r[0]['samples'][0] if r[0]['samples'] else '')


# ---------------------------------------------------------------- 판정 행
V = {}
ITEM = {
    'RC-01': 'SIB1 RedCap IE 생성', 'RC-01_1': 'NTN 미설정 셀의 SIB1 정합성 (cellBarredNTN)',
    'RC-02': 'RedCap 전용 initial DL BWP', 'RC-03': 'RedCap 전용 initial UL BWP', 'RC-04': 'NCD-SSB 구성 및 송출',
    'RC-05': 'RedCap cell barring', 'RC-06': 'Msg1 early indication (RedCap 전용 RACH)', 'RC-07': 'Msg3 early indication (LCID 35)',
    'RC-08': 'RedCap UE capability 파싱', 'RC-09': 'Reduced Rx / MIMO layer 제약', 'RC-10': 'RedCap dedicated RRCReconfiguration',
    'RC-11': 'Small RLC SN 구성', 'RC-12': 'Small PDCP SN 구성', 'RC-13': 'RedCap UE 간 scheduler context 분리',
    'RC-14': 'DL/UL grant RedCap BW 제한', 'RC-15': 'TBS / MCS 상한 (변조 차수)', 'RC-16': 'half-duplex FDD 스케줄링',
}
PH = {'RC-01': 'p1', 'RC-01_1': 'p1', 'RC-02': 'p1', 'RC-03': 'p1', 'RC-04': 'p1', 'RC-05': 'p2b', 'RC-06': 'p2a', 'RC-07': 'p2a',
      'RC-08': 'p3', 'RC-09': 'p5', 'RC-10': 'p3', 'RC-11': 'p3', 'RC-12': 'p3', 'RC-13': 'p4', 'RC-14': 'p4', 'RC-15': 'p3', 'RC-16': 'p4'}
TOPICS = [('SI·접속', 1, 7), ('Capability', 8, 12), ('스케줄링', 13, 16)]   # 엑셀 TC_List의 Group (RedCap SI/Access, Capability, Scheduling)


def crow(mark, item, meas='', cfg='', exp='', ph='', brief=None, sub=None):
    """근거 표 한 행: 표지 | 항목 | 실측 | 설정 | 설정에 따른 기대 동작. 칸 안 줄바꿈은 "\\n".
    sub = [(실측, 설정, 기대), ...]이면 한 항목 안을 점선으로 나눈 여러 칸. ph = 이 근거가 나온 회차"""
    r = dict(mark=mark, item=item, meas=meas, cfg=cfg, exp=exp, ph=ph, brief=brief or item)
    if sub:
        r['sub'] = [dict(meas=a, cfg=b, exp=c) for a, b, c in sub]
        r.update(r['sub'][0])
    return r


def crow_txt(r):
    one = lambda x: (x['meas'].replace('\n', ' / ') + (f" · 설정: {x['cfg']}" if x['cfg'] else '')
                     + (f" · 기대: {x['exp']}" if x['exp'] else '')).replace('\n', ' / ')
    return f"{r['mark']} {r['item']}: " + ' ‖ '.join(one(x) for x in (r.get('sub') or [r]))


def put(tc, res, act, checks, ev, todo='', legend=None):
    tbl = [c for c in checks if isinstance(c, dict)]
    V[tc] = dict(tc=tc, item=ITEM[tc], phase=PH[tc], result=res, action=act,
                 checks=[crow_txt(c) if isinstance(c, dict) else c for c in checks], evidence=ev, todo=todo)
    if tbl:
        V[tc].update(table=tbl, notes=[c for c in checks if not isinstance(c, dict)])
    if legend:
        V[tc]['legend'] = legend


def notrun(tc, why):
    put(tc, '미시험', '', ['– ' + why], '', '')


def scan_row(tc, item_pre, label, none_bad, exp, mark_hit='–', mark_none=None, ph='scan'):
    """정적 검색 한 행. none_bad: 0건이 결함이면 True(✗), 아니면 참고(–)"""
    n, ex = sc(tc, item_pre)
    if n is None:
        return crow('–', f'{label} (정적 검색)', '검색 안 함 (OAI 소스 없음, scan 미실행)', '', exp, ph=ph, brief=f'{label} 검색 안 함')
    mk = mark_hit if n else (mark_none or ('✗' if none_bad else '–'))
    return crow(mk, f'{label} (정적 검색)', f"{n}건" + (f"\n예: {ex}" if ex else ''), '', exp, ph=ph,
                brief=f"{label} {'코드 ' + str(n) + '건' if n else '코드 없음'}")


mk = lambda ok: '✓' if ok else '✗'
pct = lambda v: '?' if v is None else f'{v:g}%'
gconf = lambda g: (gnb.get(g) or {}).get('conf', '')
C0 = cell(gconf('gnb_p1') or gconf('gnb_p2a') or gconf('gnb_p3') or os.path.basename(env.get('GNB_CONF', 'gnb_rc.conf')) or 'gnb_rc.conf')
if not C0['prb']:
    C0 = cell('gnb_rc.conf')
narrow = C0['prb'] is not None and C0['prb'] <= (106 if C0['scs'] == 15 else 51)   # RedCap FR1 최대 20 MHz
bw_txt = (f"{C0['prb']} PRB = {C0['mhz']} MHz ({C0['scs']} kHz)" if C0['mhz'] else f"{C0['prb']} PRB") if C0['prb'] else '셀 대역폭 미확인'
BW_EXP = '셀이 RedCap 상한(FR1 20 MHz) 이내면 RedCap 전용 BWP·NCD-SSB·BW 제한이 필요 없음 (TS 38.300 §16.13.5)'
bw_row = lambda ph='p1': crow('–', '셀 대역폭', bw_txt, 'dl_carrierBandwidth', BW_EXP, ph=ph,
                             brief=f"셀 {C0['mhz'] or '?'} MHz ≤ 20 MHz → 해당 없음" if narrow else '셀 대역폭 20 MHz 초과 → 확인 필요')

# conf 값 ↔ gNB 로그 ↔ SIB1
ENUM = {'cellBarredRedCap1Rx_r17': ('barred', 'notBarred'), 'cellBarredRedCap2Rx_r17': ('barred', 'notBarred'),
        'intraFreqReselectionRedCap_r17': ('allowed', 'notAllowed')}
NODEF = ('halfDuplexRedCapAllowed_r17', 'initialDownlinkBWP_RedCap_r17', 'initialUplinkBWP_RedCap_r17')   # OAI에 conf 파라미터 정의 없음


def ie_of(k):
    return k.replace('_RedCap_r17', '-RedCap-r17').replace('_r17', '-r17')


def sib_rows(g):
    """gNB 기동 하나의 RC-01 대조: [(conf 키, conf 값, 기대 SIB1 값, gNB 로그, SIB1 값, 결과)]"""
    cv, s = conf_kv(gconf(g)), sib(g)
    lv = dict(re.findall(r"(\w+_r17) (-?\d+)", (gnb.get(g) or {}).get('redcap_cfg', '')))
    out = []
    for k, (e0, e1) in ENUM.items():
        c, lg, sv = cv.get(k), lv.get(k), s.get(ie_of(k))
        e = (e0, e1)[c] if c in (0, 1) else None
        res = ('일치' if e and sv == e and lg is not None and int(lg) == c else '불일치') if e else '-'
        out.append((k, c, e, lg, sv, res))
    for k in NODEF:
        c, sv = cv.get(k), s.get(ie_of(k))
        out.append((k, c, 'true' if k.startswith('halfDuplex') and c == 0 else None, '파라미터 정의 없음', sv,
                    ('인코딩됨' if sv else '설정 무시됨') if c is not None else '-'))
    sv = s.get('cellBarredNTN-r17')
    out.append(('(NTN 미설정)', None, None, '-', sv, '의도하지 않은 IE' if sv else '없음 (정상)'))
    return out


SIB_GNBS = [g for g in gnb if rd(f'obs/{g}_sib1.txt')]
SIB_TABLE = dict(table=dict(head=['gNB', 'conf 파라미터', 'conf', 'gNB 적용 (로그)', 'SIB1', '결과'],
                            rows=[[g, k, '' if c is None else f"{c}" + (f" ({e})" if e else ''), str(lg if lg is not None else '-'), sv or '없음', res]
                                  for g in SIB_GNBS for k, c, e, lg, sv, res in sib_rows(g)]))

# ---- RC-01 ----
if 'gnb_p1' in SIB_GNBS:
    R1 = sib_rows('gnb_p1')
    rr = []
    for k, c, e, lg, sv, res in R1[:3]:
        rr.append(crow(mk(res == '일치'), ie_of(k), f"gNB 로그 {lg if lg is not None else '-'} → SIB1 {sv or '없음'}",
                       f"{k} = {c if c is not None else '없음'}" + (f" ({e})" if e else ''), 'conf 값대로 SIB1에 인코딩', ph='p1',
                       brief=f"{ie_of(k)} {'conf대로' if res == '일치' else '불일치'}"))
    hdc, hdv = R1[3][1], R1[3][4]
    rr.append(crow(mk(bool(hdv)), 'halfDuplexRedCapAllowed-r17', f"SIB1 {hdv or '없음'}" + ('' if hdv else ' (conf에 있어도 미포함: 파라미터 정의·인코딩 코드 없음)'),
                   f"halfDuplexRedCapAllowed_r17 = {hdc}" if hdc is not None else '(conf에 없음)',
                   '방송해야 HD 전용 RedCap UE가 셀을 barred로 보지 않음 (TS 38.304 §5.3.1)', ph='p1',
                   brief='halfDuplexRedCapAllowed 있음' if hdv else 'halfDuplexRedCapAllowed 생성 수단 없음'))
    for k, c, e, lg, sv, res in R1[4:6]:
        rr.append(crow('–', ie_of(k), f"SIB1 {'있음' if sv else '없음'} ({res})", f"{k} = {c}" if c is not None else '(conf에 없음)',
                       f"셀 {C0['mhz']} MHz라 RedCap 전용 초기 BWP는 선택 구성, 해당 없음 (TS 38.300 §16.13.5)" if narrow else '셀이 20 MHz를 넘으면 필요', ph='p1',
                       brief=f"{ie_of(k)} 해당 없음" if narrow else f"{ie_of(k)} 확인 필요"))
    base_ok = all(x[5] == '일치' for x in R1[:3])
    res = 'Pass' if base_ok and hdv else ('Partial' if base_ok else 'Fail')
    put('RC-01', res, '' if res == 'Pass' else ('ADD' if base_ok else 'MODIFY'), rr + ['– SIB1 대조 전체는 아래 표 (gNB 기동별)'],
        f"{RUN}: obs/gnb_*_sib1.txt, gnb_runs.csv", '' if hdv else 'halfDuplexRedCapAllowed conf 파라미터와 SIB1 인코딩 추가',
        [dict(title='SIB1 대조 (conf → gNB 로그 → SIB1 디코딩)', lines=[SIB_TABLE])])
else:
    notrun('RC-01', 'p1 회차를 돌리지 않음 (gnb_p1 SIB1 디코딩 없음)')

# ---- RC-01_1 ----
if SIB_GNBS:
    g = 'gnb_p1' if 'gnb_p1' in SIB_GNBS else SIB_GNBS[0]
    ntn = sib(g).get('cellBarredNTN-r17')
    ntncf = conf_kv(gconf(g)).get('cellSpecificKoffset_r17')
    rr = [crow(mk(not ntn), 'cellBarredNTN-r17 미포함', f"{g} SIB1 cellBarredNTN-r17 {ntn or '없음'}",
               'ntn-Config 있음' if ntncf is not None else 'ntn-Config 없음 (NTN 대역 n256)',
               'NTN 설정이 없는 셀은 cellBarredNTN을 싣지 않음 (실으면 nrUE가 SIB1 직후 중단, rrc_UE.c verify_NTN_access)', ph=PH['RC-01_1'],
               brief='cellBarredNTN 없음' if not ntn else 'NTN 설정 없이 cellBarredNTN 실림')]
    t0 = 'p1_n' if 'p1_n' in ue else ('p2a_n' if 'p2a_n' in ue else None)
    if t0:
        u0, l0 = ue[t0], ping(t0)
        ok0 = u0.get('attach_ok') == '1' and (l0 == 0 or l0 is None and t0 == 'p1_n')
        rr.append(crow(mk(ok0), '일반 UE SIB1 이후 접속', f"{t0}: 접속 {'성공' if u0.get('attach_ok') == '1' else '실패'}, ping 손실 {pct(l0)}"
                       + (f", UE 중단 {u0.get('ue_exit')}" if u0.get('ue_exit', '-') != '-' else ''),
                       'uecap.xml', '일반 UE가 SIB1을 받은 뒤 정상 접속', ph=u0['phase'], brief='일반 UE 접속 정상' if ok0 else '일반 UE 접속 실패'))
    put('RC-01_1', 'Pass' if all(r['mark'] == '✓' for r in rr) else 'Fail', '' if all(r['mark'] == '✓' for r in rr) else 'MODIFY',
        rr, f"{RUN}: obs/{g}_sib1.txt" + (f", ue_runs.csv ({t0})" if t0 else ''),
        '' if not ntn else 'nr_radio_config.c get_SIB1_NR: cellBarredNTN을 ntn-Config가 있을 때만')
else:
    notrun('RC-01_1', 'SIB1 디코딩 없음')

# ---- RC-02·03·04 ----
for tc, ie, extra in (('RC-02', 'initialDownlinkBWP-RedCap-r17', ('RC-02', '', 'RedCap 초기 BWP')),
                      ('RC-03', 'initialUplinkBWP-RedCap-r17', ('RC-02', '', 'RedCap 초기 BWP')),
                      ('RC-04', None, ('RC-04', '', 'NCD-SSB'))):
    rr = [bw_row()]
    if ie and 'gnb_p1' in SIB_GNBS:
        k = [x for x in sib_rows('gnb_p1') if ie_of(x[0]) == ie][0]
        rr.append(crow('–', f'참고: {ie}', f"SIB1 {'있음' if k[4] else '없음'} ({k[5]})", f"{k[0]} = {k[1]}" if k[1] is not None else '(conf에 없음)',
                       '해당 없음이라 판정에 쓰지 않음 (conf 키는 OAI에 정의가 없어 무시됨)', ph='p1', brief=f'{ie} 설정 무시됨 (참고)'))
    rr.append(scan_row(extra[0], extra[1], extra[2], False, '0건이면 OAI gNB에 해당 기능 코드 없음 (셀이 20 MHz를 넘을 때 필요)'))
    put(tc, 'N-A' if narrow else '확인 필요', 'KEEP' if narrow else '', rr, f"{RUN}: gnb_rc.conf" + (', obs/gnb_p1_sib1.txt' if ie else '') + ', rc_code_scan.json')

# ---- RC-05 ----
UE_BAR = dict(tone='ue', title='UE 쪽 결함 (gNB 판정과 별도)', lines=[
    'barred 적용은 TS 38.304 §5.3.1상 UE 규칙: gNB는 SIB1에 barred를 맞게 실으면 할 일을 다 한 것',
    'nrUE에 cellBarredRedCap 해석 코드가 없으면 barred 셀에서도 RA를 시작해 접속한다 (정적 검색 RC-05 nrUE 참고)',
    '코드 액션 UE = nrUE 수정 대상. 수정 뒤 p2b 재시험'])
if 'p2b_r' in ue and 'gnb_p2b' in gnb:
    R = {x[0]: x for x in sib_rows('gnb_p2b')}
    b1, b2 = R['cellBarredRedCap1Rx_r17'], R['cellBarredRedCap2Rx_r17']
    barred = b1[4] == 'barred' and b2[4] == 'barred'
    rr = [crow(mk(barred), 'barred 시 SIB1 인코딩 (gNB)', f"gNB 로그 {b1[3]}·{b2[3]} → SIB1 {b1[4] or '없음'}·{b2[4] or '없음'}",
               'cellBarredRedCap1Rx·2Rx_r17 = 0 (gnb_rc_barred.conf 사본)', 'conf 값대로 barred 인코딩', ph='p2b',
               brief='barred SIB1 인코딩' if barred else 'barred가 SIB1에 안 실림')]
    if 'p2b_n' in ue:
        n_ok = ue['p2b_n'].get('attach_ok') == '1'
        rr.append(crow(mk(n_ok), '일반 UE는 영향 없음 (대조)', f"p2b_n 접속 {'성공' if n_ok else '실패'}", '', 'cellBarredRedCap은 RedCap UE만 봄 → 일반 UE는 접속', ph='p2b',
                       brief='일반 UE 접속 정상' if n_ok else '일반 UE 접속 실패'))
    r = ue['p2b_r']; att = r.get('attach_ok') == '1'
    rr.append(crow('◆' if att else '✓', 'barred 셀에서 RedCap UE 접속 미시도 [UE 동작 포함]',
                   f"RedCap UE {'RA 시작·접속 성공' if att else '접속 안 함'}, gNB UE context 생성 {r.get('gnb_ctx_added', '?')}",
                   'uecap_rc.xml', 'barred SIB1을 받은 RedCap UE는 RA를 시작하지 않음 (TS 38.304 §5.3.1)', ph='p2b',
                   brief='barred인데 RedCap UE 접속' if att else 'barred 셀에 RedCap UE 접속 안 함'))
    if 'p2a_r' in ue:
        a_ok = ue['p2a_r'].get('attach_ok') == '1' and (ue.get('p2a_n') or {}).get('attach_ok') == '1'
        rr.append(crow(mk(a_ok), 'notBarred 시 정상 접속', f"p2a 일반·RedCap UE {'모두 접속' if a_ok else '접속 실패 있음'}", 'cellBarredRedCap1Rx·2Rx_r17 = 1', '두 UE 모두 접속', ph='p2a',
                       brief='notBarred 셀 접속 정상' if a_ok else 'notBarred 셀 접속 실패'))
    rr.append(scan_row('RC-05', 'cellBarredRedCap 해석 (nrUE)', 'nrUE cellBarredRedCap 해석', False, '0건이면 nrUE는 barred를 해석하지 못함 (UE 쪽)'))
    gnb_ok = barred and all(x['mark'] == '✓' for x in rr if x['item'].startswith(('일반', 'notBarred')))
    res = 'Pass' if gnb_ok and not att else 'Fail'
    put('RC-05', res, '' if res == 'Pass' else ('UE' if gnb_ok else 'MODIFY'), rr, f"{RUN}: obs/gnb_p2b_sib1.txt, ue_runs.csv (p2a·p2b)",
        'nrUE cellBarredRedCap 해석 구현 후 p2b 재시험' if gnb_ok and att else '', [UE_BAR] if att else None)
else:
    notrun('RC-05', 'p2 회차를 돌리지 않음')

# ---- RC-06 ----
if 'p2a_r' in ue:
    s = rd('obs/gnb_p2a_sib1.txt') or ''
    rach = bool(re.search(r'featureCombinationPreambles', s))
    rr = [crow('✓' if rach else '✗', 'SIB1 RedCap 전용 RACH 구성', 'featureCombinationPreambles ' + ('있음' if rach else '없음'), 'RedCap conf 파라미터 (RACH 분리 키 없음)',
               'RedCap 전용 RO·preamble을 SIB1에 구성하면 gNB가 Msg1에서 RedCap 식별', ph='p2a', brief='RedCap 전용 RACH 있음' if rach else 'RedCap 전용 RACH 구성 수단 없음'),
          scan_row('RC-06', 'RedCap 전용 RACH 구성 (gNB)', 'gNB RedCap RACH 구성·preamble 구분', True, '0건이면 gNB가 Msg1에서 RedCap을 구분할 코드 없음'),
          scan_row('RC-06', 'RedCap preamble 선택 (nrUE)', 'nrUE RedCap preamble 선택', False, '0건이면 nrUE도 RedCap preamble을 고르지 않음 (시험 도구 쪽)'),
          '– Msg1 식별은 네트워크 쪽 선택 기능 (TS 38.300 §16.13.3). UE 쪽은 supportOfRedCap-r17에 포함된 필수 기능 (TS 38.306 §4.2.21.2)']
    put('RC-06', '확인 필요' if rach else 'Fail', '' if rach else 'ADD', rr, f"{RUN}: obs/gnb_p2a_sib1.txt, rc_code_scan.json",
        '' if rach else 'gNB RedCap 전용 RACH 구성(conf·SIB1)과 preamble 기반 RedCap 식별, nrUE preamble 선택 추가')
else:
    notrun('RC-06', 'p2 회차를 돌리지 않음')

# ---- RC-07 ----
if 'p2a_r' in ue:
    rtags = [t for t, u in ue.items() if is_redcap(u['uecap']) and u['phase'] != 'p4' and u.get('attach_ok') == '1']
    ntags = [t for t, u in ue.items() if not is_redcap(u['uecap']) and u['phase'] != 'p4' and u.get('attach_ok') == '1']
    rl = {t: lcid(t) for t in rtags}; nl = {t: lcid(t) for t in ntags}
    rmac = sum(1 for t in rtags if int(ue[t].get('mac_redcap_rnti') or 0) > 0)
    nmac = sum(1 for t in ntags if int(ue[t].get('mac_redcap_rnti') or 0) > 0)
    p4r = [r for r in rows('ue_runs.csv') if r['phase'] == 'p4' and is_redcap(r['uecap']) and r.get('attach_ok') == '1']
    p4mac = sum(1 for r in p4r if int(r.get('mac_redcap_rnti') or 0) > 0)
    ext = env.get('UE_EXTRA_R', '')
    l_ok = rl and all(v == '0x23' for v in rl.values() if v)
    known = [v for v in rl.values() if v]
    rr = [crow(mk(l_ok and bool(known)) if known else '△', 'Msg3 CCCH LCID (RedCap UE)',
               ', '.join(f"{t} {v or '?'}" for t, v in rl.items()) or '없음', f"UE_EXTRA_R = {ext or '(없음)'}",
               'RedCap UE는 LCID 35(0x23), 일반 UE는 52(0x34) (TS 38.321 표 6.2.1-2)', ph='p2a',
               brief='RedCap LCID 0x23' if l_ok else ('Msg3 LCID 미확인' if not known else 'RedCap UE가 일반 LCID 사용')),
          crow(mk(rmac == len(rtags) and nmac == 0 and rtags), 'gNB MAC RedCap 식별 (is_redcap)',
               f"RedCap UE {rmac}/{len(rtags)}" + (f", p4 {p4mac}/{len(p4r)}" if p4r else '') + f", 일반 UE 오식별 {nmac}/{len(ntags)}"
               + (f"\n일반 UE LCID: {', '.join(sorted({v for v in nl.values() if v})) or '?'}" if ntags else ''),
               '', 'LCID 35를 받으면 "UE with RNTI … is RedCap" (gNB_scheduler_ulsch.c), 일반 UE는 식별 안 함', ph='p2a',
               brief=f'gNB MAC RedCap 식별 {rmac}/{len(rtags)}'),
          crow('–', 'Msg4·RRCSetup RedCap BW 이내', bw_txt, '', '셀 BW가 RedCap BW 이내라 Msg4 전용 처리 불필요', ph='p2a', brief='Msg4 BW 해당 없음'),
          '– 근거: Msg3 LCID 식별은 RedCap UE가 항상 쓰는 필수 수단 (TS 38.300 §16.13.3)']
    ok7 = rr[1]['mark'] == '✓' and rr[0]['mark'] != '✗'
    put('RC-07', 'Pass' if ok7 else 'Fail', '' if ok7 else 'MODIFY', rr, f"{RUN}: ue_runs.csv, obs/ue_obs.csv (Msg3 LCID)",
        '' if ok7 else ('nrUE --redcap 옵션 확인 (check)' if not ext else 'gNB Msg3 LCID 35 처리 확인'))
else:
    notrun('RC-07', 'p2 회차를 돌리지 않음')

# ---- RC-08 ----
if 'p3a_r' in ue:
    a = drb('p3a_r'); b = drb('p3b_r') if 'p3b_r' in ue else None; c = drb('p3c_n') if 'p3c_n' in ue else None
    ra = ue['p3a_r']
    mac_a = int(ra.get('mac_redcap_rnti') or 0) > 0
    mac_c = int((ue.get('p3c_n') or {}).get('mac_redcap_rnti') or 0) > 0
    pd_a, pd_b = int(ra.get('pdcp12_forced') or 0), int((ue.get('p3b_r') or {}).get('pdcp12_forced') or 0)
    rr = [crow(mk(a['redcap']), 'redCapParameters 수신 (RRC)', f"p3a UECapabilityInformation supportOfRedCap-r17 {'있음' if a['redcap'] else '없음'}", 'uecap_rc.xml',
               'UECapabilityInformation의 RedCap 지시 수신', ph='p3', brief='RedCap capability 수신'),
          crow(mk(pd_a > 0 and (b is None or pd_b == 0)), '긴 SN 지시 구분 (RRC)',
               f"p3a(미보고) 12비트 강제 로그 {pd_a}" + (f", p3b(보고) {pd_b}" if b else ''), 'uecap_rc.xml / uecap_rc_longsn.xml',
               '긴 SN 미보고 UE만 짧은 SN으로 결정', ph='p3', brief='긴 SN 지시 구분'),
          crow(mk(mac_a and not mac_c), 'UE context RedCap 플래그 (MAC)', f"p3a is_redcap {'설정' if mac_a else '안 됨'}" + (f", 일반 UE(p3c) {'설정 (오식별)' if mac_c else '안 됨'}" if c else ''),
               '', 'RedCap UE만 MAC UE context에 RedCap 표시 (Msg3 LCID 기반)', ph='p3', brief='MAC RedCap 플래그'),
          crow('–', '최대 BW', bw_txt, '', '셀 BW가 RedCap 상한 이내라 해당 없음', ph='p3', brief='최대 BW 해당 없음')]
    ok8 = all(x['mark'] == '✓' for x in rr[:3])
    UE_TABLE = dict(table=dict(head=['UE', 'uecap', '접속', 'ping', 'Msg3 LCID', 'MAC RedCap', 'RedCap 보고', '긴 SN', 'PDCP (UE)', 'RLC AM', 'maxMIMO', 'DL MCS 표'],
                               rows=[[t, u['uecap'], '성공' if u.get('attach_ok') == '1' else '실패', pct(ping(t)), lcid(t) or '?', u.get('mac_redcap_rnti', '?')]
                                     + (lambda d: ['있음' if d['redcap'] else '없음', '있음' if d['longsn'] else '없음', d['pdcp'], d['rlc'], str(d['mimo'] or '?'), d['mcs']])(drb(t))
                                     for t, u in ue.items() if u['phase'] != 'p4']))
    put('RC-08', 'Pass' if ok8 else 'Partial', '' if ok8 else 'MODIFY', rr, f"{RUN}: obs/p3*_rrc_full.txt.gz, ue_runs.csv", '',
        [dict(title='UE 접속별 관측 (p2·p3·p5)', lines=[UE_TABLE])])
else:
    notrun('RC-08', 'p3 회차를 돌리지 않음')

# ---- RC-09 ----
rr, bad, unk = [], [], []
for tag in ('p3a_r', 'p5a_r', 'p5b_r', 'p5c_n'):
    u = ue.get(tag)
    if not u or u.get('attach_ok') != '1':
        continue
    c = cell(gconf(u.get('gnb', '')))
    rep, how = cap_layers(u['uecap'], c)
    got = drb(tag)['mimo']
    rc_ = is_redcap(u['uecap'])
    who = f"{tag} {'RedCap' if rc_ else '일반'} UE ({u['uecap']})"
    cfg = f"{gconf(u['gnb'])}: maxMIMO_layers {c['max_layers'] or '미설정'}, PDSCH 포트 {c['ports']}"
    if rep is False or got is None:
        unk.append(tag)
        rr.append(crow('△', who, f"셀 해당 보고 {how if rep is False else rep}, 구성 {got if got is not None else '없음'}", cfg, '경로를 못 찾아 기대값 계산 불가', ph=tag[:2], brief=f'{tag} layer 기대값 미확인'))
        continue
    exp = exp_layers(rep, rc_, c)
    if got != exp:
        bad.append(tag)
    rr.append(crow(mk(got == exp), who, f"셀 해당 보고 {rep or '없음'} ({how}) → 구성 maxMIMO-Layers {got}", cfg,
                   f"min(보고{'(없으면 1)' if rc_ else '(최소 2)'}, gNB 상한) = {exp}", ph=tag[:2],
                   brief=f"{tag} layer {got}" + ('' if got == exp else f" (기대 {exp})")))
if rr:
    p5 = [t for t in ('p5a_r', 'p5b_r', 'p5c_n') if t in ue]
    if p5:
        alive = all(ue[t].get('attach_ok') == '1' and ue[t].get('ue_exit', '-') == '-' for t in p5)
        rr.append(crow(mk(alive), 'gNB 2 layer 설정에서 정상 동작', ', '.join(f"{t} {'접속' if ue[t].get('attach_ok') == '1' else '실패'} ping {pct(ping(t))}" for t in p5),
                       'gnb_rc_2layer.conf', 'assert 없이 세 UE 모두 접속·데이터', ph='p5', brief='2 layer 설정 gNB 정상' if alive else '2 layer 설정에서 접속 실패'))
    rr.append('– 근거: FR1 RedCap UE는 1 Rx면 DL 1 layer (TS 38.306 §4.2.21.1), capability 밖 구성을 막는 것은 네트워크 책임 (TS 38.300 §16.13.2)')
    tbl = [x for x in rr if isinstance(x, dict)]
    res = 'Fail' if any(x['mark'] == '✗' for x in tbl) else ('Partial' if unk or not p5 else 'Pass')
    put('RC-09', res, 'MODIFY' if res == 'Fail' else '', rr, f"{RUN}: obs/p3a_r·p5*_rrc_full.txt.gz, uecap xml, gnb conf",
        ('maxMIMO-Layers를 셀 해당 capability 보고대로: ' + ', '.join(bad)) if bad else ('' if p5 else 'p5 회차 실행'))
else:
    notrun('RC-09', 'p3·p5 회차를 돌리지 않음')

# ---- RC-10 ----
if 'p3a_r' in ue:
    a, c = drb('p3a_r'), (drb('p3c_n') if 'p3c_n' in ue else None)
    rr = [bw_row('p3'),
          crow('–', 'RedCap UE의 BWP 구성 (참고)', f"p3a bwp-Id {', '.join(a['bwp']) or '없음'}" + (f", 일반 UE(p3c) {', '.join(c['bwp']) or '없음'}" if c else ''), '',
               'BWP가 셀 전체라 RedCap 상한을 넘을 수 없음', ph='p3', brief='BWP 0만 구성 (참고)'),
          crow('–', 'PDCCH·PUCCH 자원이 BWP 내부', '해당 없음', '', '같은 이유로 해당 없음', ph='p3', brief='제어 자원 해당 없음')]
    put('RC-10', 'N-A' if narrow else '확인 필요', 'KEEP' if narrow else '', rr, f"{RUN}: obs/p3*_rrc_full.txt.gz")
else:
    notrun('RC-10', 'p3 회차를 돌리지 않음')


# ---- RC-11·12 ----
def p3_desc(t):
    return {'p3a_r': 'RedCap · 긴 SN 미보고', 'p3b_r': 'RedCap · 긴 SN 보고', 'p3c_n': '일반 UE', 'p3d_r': 'RedCap · 긴 SN 미보고 · 64QAM'}.get(t, t)


if 'p3a_r' in ue:
    r11, r12 = [], []
    for t in ('p3a_r', 'p3b_r', 'p3c_n', 'p3d_r'):
        if t not in ue:
            continue
        u, d = ue[t], drb(t)
        short = is_redcap(u['uecap']) and not d['longsn']
        e_rlc, e_pdcp = ('size12', 'len12bits') if short else ('size18', 'len18bits')
        r11.append(crow(mk(d['rlc'] == e_rlc), f"{t} {p3_desc(t)}", f"DRB 1 RLC AM {d['rlc']}", f"{u['uecap']}", f"RLC AM {e_rlc}", ph='p3',
                        brief=f"{t} RLC {d['rlc']}" + ('' if d['rlc'] == e_rlc else f" (기대 {e_rlc})")))
        g12 = int(u.get('pdcp12_forced') or 0) > 0 or int(u.get('pdcp12_drb') or 0) > 0
        gp = 'len12bits' if g12 else d['pdcp']
        lo = ping(t)
        ok = d['pdcp'] == e_pdcp and gp == d['pdcp'] and lo == 0
        r12.append(crow(mk(ok), f"{t} {p3_desc(t)}", f"UE에게 PDCP {d['pdcp']}, gNB PDCP {gp}" + (' (12비트 로그)' if g12 else '') + f"\nping 손실 {pct(lo)}",
                        f"{u['uecap']}", f"양쪽 {e_pdcp}, 데이터 정상", ph='p3',
                        brief=f"{t} PDCP {d['pdcp']}" + ('' if ok else (' (gNB와 불일치)' if gp != d['pdcp'] else f" (기대 {e_pdcp})" if d['pdcp'] != e_pdcp else ' (ping 손실)'))))
    r11.append('– 근거: RedCap UE의 RLC AM SN은 12비트 필수, 18비트는 선택(am-WithLongSN-RedCap-r17) (TS 38.306 §4.2.21.1, §4.2.21.4)')
    r12.append('– 근거: RedCap UE의 PDCP SN은 12비트 필수, 18비트는 선택(longSN-RedCap-r17) (TS 38.306 §4.2.21.1, §4.2.21.3)')
    for tc, rr in (('RC-11', r11), ('RC-12', r12)):
        ok = all(x['mark'] == '✓' for x in rr if isinstance(x, dict))
        put(tc, 'Pass' if ok else 'Fail', '' if ok else 'MODIFY', rr, f"{RUN}: obs/p3*_rrc_full.txt.gz, ue_runs.csv, data_p3*_ping.txt")
else:
    notrun('RC-11', 'p3 회차를 돌리지 않음'); notrun('RC-12', 'p3 회차를 돌리지 않음')

# ---- p4: 할당 추출 ----
SCH = list(csv.DictReader((rd('obs/sched_alloc.csv.gz', gz=True) or '').splitlines()))
LBL = {'r': 'RedCap UE', 'r2': 'RedCap UE 2', 'n': 'RedCap UE 2' if env.get('P4_PAIR', 'redcap') == 'redcap' else '일반 UE'}


def sch_by(role):
    R = [x for x in SCH if x.get('role') == role]
    dl = [x for x in R if x['dir'] == 'DL']; ul = [x for x in R if x['dir'] == 'UL']
    iv = lambda x, k: int(x[k]) if (x.get(k) or '').lstrip('-').isdigit() else None
    if not R:
        return None
    Dd = {(x['cycle'], iv(x, 'frame_abs') * 10 + iv(x, 'slot')) for x in dl}
    U = {(x['cycle'], iv(x, 'tgt_frame_abs') * 10 + iv(x, 'tgt_slot')) for x in ul + dl}
    return dict(n_dl=len(dl), n_ul=len(ul), lo=min(iv(x, 'prb_start') for x in R), hi=max(iv(x, 'prb_start') + iv(x, 'prb_num') - 1 for x in R),
                tbs_dl=max((iv(x, 'tbs') for x in dl if iv(x, 'tbs') is not None), default=None),
                tbs_ul=max((iv(x, 'tbs') for x in ul if iv(x, 'tbs') is not None), default=None),
                mcs=max((iv(x, 'mcs') for x in R if iv(x, 'mcs') is not None), default=None),
                layers=max((iv(x, 'layers') for x in dl if iv(x, 'layers') is not None), default=None),
                same=len(Dd & U), dl_slots=len(Dd))


P4_ROLES = sorted({r['role'] for r in p4d})
SCHR = {ro: sch_by(ro) for ro in P4_ROLES}
g4 = next((r['gnb'] for r in cyc if r.get('gnb')), '')
c4 = cell(gconf(g4) or 'gnb_rc.conf')

# ---- RC-13 ----
def sn_mismatch(ro):   # 이 역할의 p4 접속이 모두 'gNB PDCP만 12비트(E1), UE에 보낸 DRB는 원래 길이' → 데이터가 RC-12 결함으로 막힘
    R = [u for u in ue.values() if u.get('phase') == 'p4' and u.get('role') == {'r2': 'n'}.get(ro, ro) and u.get('attach_ok') == '1']
    I_ = lambda v: int(v) if str(v or '').isdigit() else 0
    return bool(R) and all(I_(u.get('pdcp12_forced')) > 0 and I_(u.get('pdcp12_drb')) == 0 for u in R)
SNBLK = {ro for ro in P4_ROLES if sn_mismatch(ro)}
BLK_NOTE = 'RC-12 결함(PDCP SN 크기 불일치: gNB 12비트, UE에 보낸 DRB는 원래 길이)으로 이 UE 데이터가 막힘 → scheduler context 분리는 이 줄로 판정 불가'
if p4d:
    rr = []
    for ro in P4_ROLES:
        R = [r for r in p4d if r['role'] == ro]
        okn = sum(1 for r in R if r['dl_mbps'] != 'NA' and r['ul_mbps'] != 'NA' and float(r['dl_loss_pct']) == 0 and float(r['ul_loss_pct']) == 0)
        dl = [float(r['dl_mbps']) for r in R if r['dl_mbps'] != 'NA']
        blk = ro in SNBLK and okn < len(R)
        rr.append(crow('△' if blk else mk(okn == len(R)), f"동시 트래픽 · {LBL.get(ro, ro)}", f"정상 {okn}/{len(R)}회" + (f", DL 평균 {sum(dl) / len(dl):.3f} Mbps" if dl else ''),
                       f"UDP DL·UL {env.get('IPERF_UDP_BW', '?')} × {env.get('IPERF_TIME', '?')} s", BLK_NOTE if blk else '모든 회차 손실 0%', ph='p4',
                       brief=f"{LBL.get(ro, ro)} 동시 트래픽 {okn}/{len(R)}" + (' (RC-12로 막힘)' if blk else '')))
    if aft:
        aok = sum(1 for r in aft if r['dl_loss_pct'] not in ('NA', '') and float(r['dl_loss_pct']) == 0 and float(r['ul_loss_pct']) == 0)
        ablk = (env.get('P4_SFX_N') or ('r2' if env.get('P4_PAIR', 'redcap') == 'redcap' else 'n')) in SNBLK and aok < len(aft)
        rr.append(crow('△' if ablk else mk(aok == len(aft)), '한쪽 RedCap UE 해제 후 남은 UE 단독', f"정상 {aok}/{len(aft)}회", '',
                       BLK_NOTE if ablk else '해제가 다른 UE 트래픽에 영향 없음', ph='p4', brief=f'해제 후 단독 {aok}/{len(aft)}'))
    for ro in P4_ROLES:
        s = SCHR.get(ro)
        if not s:
            continue
        rr.append(crow(mk(s['layers'] is not None and s['layers'] <= c4['ports']), f"PDSCH 층 · {LBL.get(ro, ro)}",
                       f"MAC debug 할당 DL {s['n_dl']}건, nrOfLayers 최대 {s['layers']}", f"셀 PDSCH 포트 {c4['ports']}",
                       '실제 전송 층이 셀 포트 수 이내', ph='p4', brief=f"{LBL.get(ro, ro)} 층 {s['layers']}"))
    if not any(SCHR.values()):
        rr.append('– MAC debug 할당 0건: PDSCH 층 미확인 (MAC_DEBUG_OPTS 확인)')
    tbl = [x for x in rr if isinstance(x, dict)]
    res = 'Fail' if any(x['mark'] == '✗' and x['item'].startswith('PDSCH') for x in tbl) else (
        'Pass' if all(x['mark'] == '✓' for x in tbl) else ('Partial' if any(x['mark'] == '✓' for x in tbl) else 'Fail'))
    if SNBLK and not any(x['mark'] == '✗' for x in tbl):   # 막힌 것이 RC-12 결함뿐이면 RC-13 자체는 판정 보류
        res = '확인 필요'
        rr.append('– RC-12를 고친 뒤 p4를 다시 돌리거나, 두 RedCap UE가 모두 긴 SN을 보고하게(P4_UECAP_R=longsn) 하면 RC-13만 따로 볼 수 있음')
    P4_TABLE = dict(table=dict(head=['UE', 'DL 할당', 'UL 할당', 'PRB', '최대 TBS DL', '최대 TBS UL', '최대 MCS', '층', '같은 슬롯 DL·UL / DL 슬롯'],
                               rows=[[LBL.get(ro, ro), str(s['n_dl']), str(s['n_ul']), f"{s['lo']}~{s['hi']}", str(s['tbs_dl']), str(s['tbs_ul']), str(s['mcs']), str(s['layers']),
                                      f"{s['same']} / {s['dl_slots']}"] for ro, s in SCHR.items() if s]))
    put('RC-13', res, '' if res in ('Pass', '확인 필요') else 'MODIFY', rr, f"{RUN}: p4_data.csv, p4_after.csv, obs/sched_alloc.csv.gz", '',
        [dict(title='p4 MAC 할당 (MAC debug 회차 전수)', lines=[P4_TABLE])] if any(SCHR.values()) else None)
else:
    notrun('RC-13', 'p4 회차를 돌리지 않음')

# ---- RC-14 ----
if p4d:
    rr = [bw_row('p4')]
    for ro, s in SCHR.items():
        if s:
            inb = C0['prb'] is None or (s['lo'] >= 0 and s['hi'] <= C0['prb'] - 1)
            rr.append(crow('–' if narrow else mk(inb), f"grant PRB 범위 · {LBL.get(ro, ro)}" + (' (참고)' if narrow else ''), f"PRB {s['lo']}~{s['hi']} (DL {s['n_dl']}·UL {s['n_ul']}건)",
                           f"셀 {C0['prb']} PRB", 'BWP 밖 할당 0건', ph='p4', brief=f"{LBL.get(ro, ro)} PRB {s['lo']}~{s['hi']}"))
    put('RC-14', 'N-A' if narrow else ('Pass' if all(x['mark'] == '✓' for x in rr[1:]) and len(rr) > 1 else '확인 필요'), 'KEEP' if narrow else '', rr,
        f"{RUN}: obs/sched_alloc.csv.gz")
else:
    put('RC-14', 'N-A' if narrow else '미시험', 'KEEP' if narrow else '', [bw_row('p4')], f"{RUN}: gnb_rc.conf")

# ---- RC-15 ----
if 'p3d_r' in ue:
    d, a = drb('p3d_r'), drb('p3a_r') if 'p3a_r' in ue else None
    rr = [crow(mk(d['mcs'] != 'qam256'), '256QAM 미보고 RedCap UE (p3d)', f"PDSCH mcs-Table {d['mcs'] if d['mcs'] != 'qam64' else '미구성 (= 64QAM 표)'}", 'uecap_rc_64qam.xml',
               '256QAM 표 구성 안 함 (pdsch-256QAM-FR1은 RedCap에 선택, TS 38.306)', ph='p3', brief='64QAM UE에 256QAM 표 없음' if d['mcs'] != 'qam256' else '64QAM UE에 256QAM 표')]
    if a:
        rr.append(crow(mk(a['mcs'] == 'qam256'), '256QAM 보고 RedCap UE (p3a, 대조)', f"PDSCH mcs-Table {a['mcs']}", 'uecap_rc.xml', '256QAM 표 구성', ph='p3',
                       brief='256QAM UE에 qam256'))
    s = SCHR.get('r')
    if s:
        rr.append(crow('–', '관측 TBS 최대값 (참고)', f"RedCap UE DL {s['tbs_dl']} · UL {s['tbs_ul']} byte, MCS 최대 {s['mcs']}", bw_txt,
                       '셀 BW·1 layer라 RedCap TBS 상한을 넘을 수 없음 (판정 밖)', ph='p4', brief='TBS 상한 해당 없음 (참고)'))
    ok = all(x['mark'] == '✓' for x in rr if x['mark'] != '–')
    put('RC-15', 'Pass' if ok else 'Fail', '' if ok else 'MODIFY', rr, f"{RUN}: obs/p3d_r·p3a_r_rrc_full.txt.gz" + (', obs/sched_alloc.csv.gz' if s else ''))
else:
    notrun('RC-15', 'p3d를 돌리지 않음')

# ---- RC-16 ----
if 'gnb_p1' in SIB_GNBS or p4d:
    hd = sib('gnb_p1').get('halfDuplexRedCapAllowed-r17') if 'gnb_p1' in SIB_GNBS else None
    rr = []
    if 'gnb_p1' in SIB_GNBS:
        rr.append(crow(mk(bool(hd)), 'SIB1 halfDuplexRedCapAllowed-r17', f"SIB1 {hd or '없음'}", 'halfDuplexRedCapAllowed_r17 (conf, 정의 없음)',
                       '방송해야 HD-FDD RedCap UE가 접속 가능 (TS 38.304 §5.3.1)', ph='p1', brief='HD 허용 IE 없음 → HD UE 접속 불가' if not hd else 'HD 허용 IE 있음'))
    rr.append(scan_row('RC-16', 'half-duplex', 'NR half-duplex 처리', True, '0건이면 HD UE 식별·HD 스케줄링 제약(같은 슬롯 DL·UL 금지, 전환 간격) 없음'))
    s = SCHR.get('r')
    if s:
        rr.append(crow('–', 'RedCap UE 같은 슬롯 DL·UL 배정 [rfsim 한계]', f"{s['same']} 슬롯 / DL {s['dl_slots']} 슬롯 (MAC debug 회차)", '전이중 nrUE로 모사',
                       'HD UE라면 0건이어야 함. 전이중 UE에는 정상이라 판정에 쓰지 않음', ph='p4', brief=f"같은 슬롯 DL·UL {s['same']} (참고)"))
    nscan = sc('RC-16', 'half-duplex')[0]
    res = '확인 필요' if hd else 'Fail'
    put('RC-16', res, '' if hd else 'ADD', rr, f"{RUN}: obs/gnb_p1_sib1.txt, rc_code_scan.json" + (', obs/sched_alloc.csv.gz' if s else ''),
        '' if hd else 'HD-FDD 지원 추가: SIB1 halfDuplexRedCapAllowed(RC-01), UE capability halfDuplexFDD-TypeA-RedCap-r17, 스케줄러 HD 제약',
        [dict(tone='rf', title='rfsim 한계', lines=['RedCap UE를 전이중 nrUE로 모사하므로 같은 슬롯 DL·UL 배정은 HD 위반 관측이 아니라 HD 제약이 없다는 참고 자료',
                                                    'HD 동작 시험에는 nrUE의 HD 동작도 필요'])] if s else None)
else:
    notrun('RC-16', 'p1·p4 회차를 돌리지 않음')

# ---------------------------------------------------------------- OAI 수정 (oai.diff)
PURPOSE = [   # (파일 이름, 추가 줄에 있는 표지, RC, 내용)
    ('nr_radio_config.c', 'ntn_Config_r17', 'RC-01_1', 'cellBarredNTN: NTN 설정이 있는 셀만'),
    ('nr_radio_config.c', 'ue_dl_layers_from_fsc', 'RC-09', 'RedCap MIMO layer'),
    ('nr_radio_config.c', 'bool redcap', 'RC-09', 'RedCap MIMO layer'),
    ('nr_radio_config.h', 'bool redcap', 'RC-09', 'RedCap MIMO layer'),
    ('mac_rrc_dl_handler.c', 'rlc_long_sn', 'RC-11', 'RedCap small RLC SN (12비트)'),
    ('mac_rrc_dl_handler.c', 'UE->is_redcap, cell', 'RC-09', 'RedCap MIMO layer'),
    ('rrc_gNB_radio_bearers.c', 'pdcp_drb_long_sn_redcap_r17', 'RC-12', 'RedCap small PDCP SN (12비트)'),
    ('nr_ra_procedures.c', 'LCID_CCCH_48_BITS_REDCAP', 'RC-07', 'RedCap Msg3 LCID 35 (UE --redcap)'),
    ('nr-uesoftmodem.h', 'redcap', 'RC-07', 'RedCap Msg3 LCID 35 (UE --redcap)'),
    ('nr-ue.c', 'redcap', 'RC-07', 'RedCap Msg3 LCID 35 (UE --redcap)'),
    ('mac_defs.h', 'bool redcap', 'RC-07', 'RedCap Msg3 LCID 35 (UE --redcap)'),
]
try:   # 다른 대시보드와 같은 목록을 씀 (common/hook_meta.py KNOWN_FIX). 없으면 위 목록
    sys.path.insert(0, os.path.join(os.environ.get('HOOK_ROOT') or '', 'common')); import hook_meta
    PURPOSE = hook_meta.KNOWN_FIX
except Exception:
    pass
UE_PATH = re.compile(r'NR_MAC_UE|RRC/NR_UE|NR_UE_|nr-ue\.c|nr-uesoftmodem|SCHED_NR_UE')
diff_txt = rd('oai.diff') or ''
def _hook_meta():   # 훅 패치 제목: run이 남긴 hook_meta.json, 없으면(예전 결과) 지금 패키지의 훅 패치 머리말 (NT·RN·BL과 같음)
    p_ = os.path.join(D, 'hook_meta.json')
    if os.path.exists(p_):
        try: return json.load(open(p_))
        except Exception: pass
    root = os.environ.get('HOOK_ROOT') or ''
    try:
        sys.path.insert(0, os.path.join(root, 'common')); import hook_meta
        return hook_meta.scan(root)
    except Exception:
        return []
HOOKS_META = _hook_meta()
def _hooks_in(path, plus):
    ps = {l.strip() for l in plus if l.strip()}
    return [h for h in HOOKS_META if path in h.get('files', {}) and any(x in ps for x in h['files'][path])]
code_files = []
for blk in re.split(r'(?=^diff --git )', diff_txt, flags=re.M):
    m = re.search(r'^diff --git a/(\S+)', blk)
    if not m:
        continue
    path, f = m.group(1), os.path.basename(m.group(1))
    body = blk[blk.find('\n@@') + 1:] if '\n@@' in blk else ''
    plus = [l[1:] for l in body.splitlines() if l.startswith('+') and not l.startswith('+++')]
    minus = [l for l in body.splitlines() if l.startswith('-') and not l.startswith('---')]
    MKR = re.compile(r'\b[A-Z][A-Z0-9]*-DIAG\b')   # 훅·수정 패치 표지 전부 (NTN-DIAG, REDCAP-DIAG, RCFIX-DIAG …)
    dplus = [l for l in plus if not MKR.search(l)]   # 표지 없는 줄 = 직접 수정 (훅·수정 패치 줄은 아래 제목으로)
    hit = [(rc_, txt) for fn, sig, rc_, txt in PURPOSE if fn == f and any(sig in l for l in dplus)]
    hook = plus and all(MKR.search(l) for l in plus if l.strip())
    side = 'nrUE' if UE_PATH.search(path) else 'gNB'
    marks = sorted({m_.group(0) for l in plus for m_ in MKR.finditer(l)})   # 다른 대시보드와 같은 구분 (칩: 훅 표지 / 직접 수정)
    hm = ', '.join(marks); direct = [l for l in dplus if l.strip()]
    kind = f'시험용 훅 ({hm})' if marks and not direct else (f'직접 수정 + 훅 ({hm}, {side})' if marks else f'직접 수정 ({side})')
    rc_fix = bool(hit)   # RC를 위한 직접 수정 (표지 없는 줄이 PURPOSE와 맞음) → MODIFIED 판단
    rcs_mod = list(dict.fromkeys(r for r, _ in hit))   # RC를 위한 직접 수정 (MODIFIED 판단은 이것만, 훅은 빼고 넣는 시험 도구라 제외)
    hk = _hooks_in(path, plus)   # 훅은 내용 칸에 이름 칩 + 제목 (hooks), 직접 수정은 같은 주제 한 줄씩 (purpose)
    rcs = list(dict.fromkeys([r for r, _ in hit if r] + [t for h in hk for t in (h.get('tcs') or [])]))
    code_files.append(dict(file=f, path=path, kind=kind, added=len(plus), removed=len(minus), purpose='; '.join(dict.fromkeys(t for _, t in hit if t)),
                           hooks=[dict(name=h['short'], marker=h.get('marker', ''), title=h.get('title', '')) for h in hk],
                           rcs=', '.join(rcs), rcs_mod=', '.join(rcs_mod), rc_fix=rc_fix, diff=body.rstrip('\n'),
                           base=(env.get('oai', '') or '').split(' ')[0]))
for l in (rd('gnb_rc.conf') or '').splitlines():   # 코드 대신 conf로 피한 경로 (DRB SN 길이 지정)
    m = re.match(r'\s*(sn_field_length|sn_size|drb_sn_size|pdcp_sn_size)\s*=\s*([^;]+);', l.split('#', 1)[0])
    if m:
        code_files.append(dict(file='gnb_rc.conf', path='gnb_rc.conf', kind='설정 우회 (gNB conf)', added=1, removed=0,
                               purpose=f"{m.group(1)} = {m.group(2).strip()}: DRB SN 길이를 conf로 지정 (코드 수정 대신)", rcs='RC-11, RC-12', diff=l.strip(), base=''))
MODIFIED = {r for c in code_files if c.get('rc_fix') for r in c.get('rcs_mod', c['rcs']).split(', ') if r}

# Pass 항목의 액션: 이 실행의 OAI 수정에 그 RC를 위한 수정이 있으면 MODIFIED, 아니면 KEEP
for tc, r in V.items():
    if r['result'] == 'Pass':
        r['action'] = 'MODIFIED' if tc in MODIFIED else 'KEEP'
        if tc in MODIFIED:
            r['notes'] = (r.get('notes') or []) + ['– 수정 파일: ' + ', '.join(c['file'] for c in code_files if tc in c.get('rcs_mod', c['rcs']).split(', '))]
            r['checks'].append(r['notes'][-1])




SEV = {'✗': 0, '△': 1, '◆': 1.5}


def headline(r):
    """접힌 줄·결과표 근거 칸: ✗ → △ → ◆ → 나머지 순으로 첫 항목, 같은 등급(✗·△)이 더 있으면 "외 n건\""""
    def short(c):
        t = c.strip()[1:].strip(); t = re.split(r" \(|: | → | — ", t)[0]
        return t if len(t) <= 48 else t[:47] + '…'
    if r.get('table'):
        items = [(t['mark'], t.get('brief') or t['item']) for t in r['table']]
    else:
        items = [(c.strip()[:1], short(c) if c.strip()[:1] in '✓✗△◆–-' else c) for c in r.get('checks') or []]
    if not items:
        return ''
    rk = lambda m: SEV.get(m, 3 if m in '–-' else 2)
    best = min(rk(m) for m, _ in items)
    same = [(m, t) for m, t in items if rk(m) == best]
    more = f" 외 {len(same) - 1}건" if best < 2 and len(same) > 1 else ''
    return f"{'UE 결함:' if same[0][0] == '◆' else same[0][0]} {same[0][1]}{more}"


num = lambda tc: (int(re.search(r'RC-(\d+)', tc).group(1)), tc)
R = [V[k] for k in sorted(V, key=num)]
for r in R:
    r['headline'] = headline(r)
RSECT = re.compile(r"\b((?:TS )?3[678]\.\d{3}) (?!표|§|Table)(\d+(?:\.\d+)*[A-Za-z]?(?:\.\d+)*(?:-\d+)?)")


def sect_walk(o):   # 표준 조항 표기 통일 "38.322 7.2" → "38.322 §7.2" (경로·예시는 그대로)
    if isinstance(o, dict):
        for k_, v_ in o.items():
            if k_ in ('evidence', 'samples', 'pattern', 'diff'):
                continue
            if isinstance(v_, str):
                o[k_] = RSECT.sub(r"\1 §\2", v_)
            else:
                sect_walk(v_)
    elif isinstance(o, list):
        for i_, v_ in enumerate(o):
            if isinstance(v_, str):
                o[i_] = RSECT.sub(r"\1 §\2", v_)
            else:
                sect_walk(v_)


sect_walk(R)
try:   # 수정 패치(# kind: fix): 이 run에 들어 있었는지 판정에 표시 → 새 OAI 버전에서 아직 필요한지 가림 (common/hook_meta.py annotate)
    sys.path.insert(0, os.path.join(os.environ.get("HOOK_ROOT") or "", "common")); import hook_meta as _hm
    _hm.annotate(R, HOOKS_META, rd("oai.diff") or "")
except Exception as e_:
    sys.stderr.write(f"[경고] 수정 패치 표시 실패: {e_}\n")
dash = dict(schema=1, group='RC',
            run=dict(name=RUN, partial=os.environ.get('SUMMARY_PARTIAL', ''), date=env.get('date', ''), oai=env.get('oai', ''), oai_desc=env.get('oai_desc', ''), phases=sorted(phases),
                     conf=(rd('conf_summary.txt') or '').splitlines()[:16], hooks=env.get('bin_hooks', '')),
            verdict=R, topics=[dict(name=n_, first=f"RC-{a_:02d}", last=f"RC-{b_:02d}") for n_, a_, b_ in TOPICS],
            scenario=dict(cell_prb=C0['prb'], cell_mhz=C0['mhz'], scs=C0['scs'], narrow=narrow),
            code_files=code_files, code_scan=(js('rc_code_scan.json', {}) or {}).get('rows', []),
            ue_runs=list(ue.values()), gnb_runs=list(gnb.values()), p4_data=p4d, p4_after=aft)
json.dump(dash, open(f"{D}/rc_dash.json", 'w'), ensure_ascii=False, default=str)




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
ITEM_EN = {
    'RC-01': 'SIB1 RedCap IEs', 'RC-01_1': 'SIB1 without cellBarredNTN (non-NTN cell)', 'RC-02': 'RedCap initial DL BWP',
    'RC-03': 'RedCap initial UL BWP', 'RC-04': 'NCD-SSB config & transmission', 'RC-05': 'RedCap cell barring',
    'RC-06': 'Msg1 early indication (RedCap RACH)', 'RC-07': 'Msg3 early indication (LCID 35)', 'RC-08': 'RedCap UE capability parsing',
    'RC-09': 'Reduced Rx / MIMO layer limit', 'RC-10': 'RedCap dedicated RRCReconfiguration', 'RC-11': 'Small RLC SN (12 bit)',
    'RC-12': 'Small PDCP SN (12 bit)', 'RC-13': 'Per-UE scheduler context', 'RC-14': 'DL/UL grant within RedCap BW',
    'RC-15': 'TBS / MCS limit (modulation order)', 'RC-16': 'Half-duplex FDD scheduling'}
extra = []
scan_oai = ((js('rc_code_scan.json', {}) or {}).get('oai') or '').split(' ')[0]
run_oai = (env.get('oai') or '').split(' ')[0]
if scan_oai and run_oai and scan_oai != run_oai:
    extra.append(f"[note] static scan (rc_code_scan.json) is from OAI {scan_oai}, this run is {run_oai} -> scan rows are reference only")
if code_files:
    extra.append('OAI changes: ' + ', '.join(f"{c['file']}({c['rcs'] or c['kind']})" for c in code_files))
txt = table_en('RC', R, env.get('phases', '?'), extra)
open(f"{D}/rc_summary.txt", 'w').write(txt + '\n')
print(txt)
PY_SUMMARY
}

cmd_scan() {  # scan [출력 디렉터리 (기본: 현재 위치, run 중에는 결과 디렉터리)] — 판정 없이 검색 결과만
  local out=${1:-$PWD}
  [[ -d $OAI_DIR/openair2 ]] || { log "[경고] OAI 소스 없음: $OAI_DIR → scan 생략"; return 0; }
  mkdir -p "$out"
  python3 - "$OAI_DIR" "$out" <<'PY_SCAN'
import os, re, subprocess, sys, json
OAI, OUT = sys.argv[1:3]
EXCL = ["--exclude-dir=LTE", "--exclude-dir=tests", "--exclude-dir=MAC", "--exclude-dir=openair3", "--exclude-dir=build",
        "--exclude-dir=ran_build", "--exclude-dir=NR_UE_TRANSPORT_LTE", "--exclude-dir=asn1c", "--exclude-dir=ASN1"]
R = [  # (TC, 항목, 정규식, 범위, 판단 힌트) — summary가 항목 이름 앞부분으로 찾으므로 이름을 바꾸면 summary.py도 함께
 ("RC-01", "halfDuplexRedCapAllowed conf·SIB1 인코딩 (gNB)", r"halfDuplexRedCapAllowed", ["openair2/GNB_APP", "openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR"],
  "0건이면 SIB1에 실을 수단 없음 → HD 전용 RedCap UE는 셀을 barred로 봄 (RC-01·16)"),
 ("RC-02", "RedCap 초기 BWP (gNB)", r"initialDownlinkBWP_RedCap_r17|initialUplinkBWP_RedCap_r17|initialDownlinkBWP_RedCap|initialUplinkBWP_RedCap",
  ["openair2/GNB_APP", "openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR"], "conf 키 정의만 있고 인코딩이 없으면 설정해도 무시됨"),
 ("RC-04", "NCD-SSB (gNB)", r"nonCellDefiningSSB|NonCellDefiningSSB|NCD_SSB|ncd_ssb", ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR", "openair2/GNB_APP"],
  "셀이 20 MHz를 넘어 RedCap BWP가 CD-SSB를 포함하지 않을 때만 필요"),
 ("RC-05", "cellBarredRedCap 해석 (nrUE)", r"cellBarredRedCap", ["openair2/RRC/NR_UE", "openair2/LAYER2/NR_MAC_UE"],
  "0건이면 nrUE는 barred SIB1을 받아도 접속 (UE 쪽 결함, gNB 판정과 별도)"),
 ("RC-06", "RedCap 전용 RACH 구성 (gNB)", r"featureCombinationPreambles|FeatureCombinationPreambles|featureCombination_r17|redCap_r17\b",
  ["openair2/LAYER2/NR_MAC_gNB", "openair2/RRC/NR", "openair2/GNB_APP"], "0건이면 gNB가 Msg1(preamble)로 RedCap을 구분할 수 없음"),
 ("RC-06", "RedCap preamble 선택 (nrUE)", r"featureCombinationPreambles|FeatureCombinationPreambles|redCap_r17\b", ["openair2/LAYER2/NR_MAC_UE", "openair2/RRC/NR_UE"],
  "0건이면 nrUE도 RedCap 전용 preamble을 고르지 않음 (시험 도구 쪽)"),
 ("RC-07", "Msg3 RedCap LCID (gNB)", r"LCID_CCCH_48_BITS_REDCAP|is_redcap", ["openair2/LAYER2/NR_MAC_gNB"], "LCID 35를 받아 is_redcap을 세우는 코드"),
 ("RC-07", "Msg3 RedCap LCID (nrUE)", r"LCID_CCCH_48_BITS_REDCAP", ["openair2/LAYER2/NR_MAC_UE"], "0건이면 nrUE가 RedCap LCID를 보내지 못함 (--redcap 패치 필요)"),
 ("RC-08", "redCapParameters 파싱 (gNB RRC)", r"redCapParameters_r17|supportOfRedCap_r17|redcap_cap", ["openair2/RRC/NR"], ""),
 ("RC-09", "RedCap layer 상한 (gNB)", r"set_dl_maxmimolayers|ue_supported_dl_layers", ["openair2/LAYER2/NR_MAC_gNB"], "RedCap 여부를 받는지 (redcap 인자)"),
 ("RC-11", "RLC 긴 SN RedCap 지시", r"am_WithLongSN_RedCap_r17", ["openair2/LAYER2", "openair2/RRC/NR"], ""),
 ("RC-12", "PDCP 긴 SN RedCap 지시", r"longSN_RedCap_r17|pdcp_drb_long_sn_redcap", ["openair2/RRC/NR", "openair2/LAYER2/nr_pdcp"], ""),
 ("RC-16", "half-duplex 처리 (NR)", r"[Hh]alf[_-]?[Dd]uplex|halfDuplexFDD", ["openair1", "openair2", "common"],
  "LTE·ASN.1·tests 제외. 0건이면 HD UE 식별·HD 스케줄링 제약(같은 슬롯 DL·UL 금지, 전환 간격) 없음"),
]
CODE_ONLY = {"half-duplex 처리 (NR)"}   # 주석 줄은 세지 않는 항목 (LTE 주석 등)
USE_ONLY = {}   # 항목 이름 → 이 식에 맞는 줄은 세지 않음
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
    for l in hits[:8]:
        f, ln, txt = (l.split(":", 2) + ["", ""])[:3]
        ex.append(f"{os.path.relpath(f, OAI)}:{ln}  {' '.join(txt.split())[:120]}")
    files = sorted({os.path.relpath(l.split(':', 1)[0], OAI) for l in hits})
    rows.append(dict(tc=tc, item=item, pattern=pat, hits=len(hits), files=len(files), samples=ex, hint=hint))
head = subprocess.run(["git", "-C", OAI, "log", "-1", "--oneline"], capture_output=True, text=True).stdout.strip()
json.dump(dict(oai=head, rows=rows), open(f"{OUT}/rc_code_scan.json", "w"), ensure_ascii=False, indent=1)
with open(f"{OUT}/rc_code_scan.md", "w") as f:
    f.write(f"# RC 코드 점검 (정적 검색) — OAI {head}\n\n판정 없이 검색 결과만. 0건은 해당 기능 코드가 없을 가능성이 높음(이름이 다를 수 있으므로 확인 필요)\n\n")
    for r in rows:
        f.write(f"## {r['tc']} {r['item']} — {r['hits']}건 ({r['files']}개 파일)\n\n- 검색식 `{r['pattern']}`\n- 판단 힌트: {r['hint'] or '-'}\n")
        f.write("".join(f"- `{x}`\n" for x in r["samples"]) + "\n")
print(f"{OUT}/rc_code_scan.md")
for r in rows: print(f"{r['tc']:6} {r['hits']:5}건  {r['item']}")
PY_SCAN
}

cmd_info() {  # info --json — 웹 화면(test_web.py)이 쓰는 설정·파일·회차 구조 (root 불필요)
  local v args=()
  for v in SCRIPT_DIR SITE_ENV OAI_DIR BUILD_DIR CONF_DIR OUT_ROOT TRACER_DIR HOOK_TOOL GNB_CONF BL_GNB_CONF UE_CONF_N UECAP_N UE_CONF_R UECAP_R UE_CONF_R2 \
           UE_EXTRA_R P1_UE P1_HOLD BARRED_ATTACH_TIMEOUT P4_CYCLES P4_DEBUG_CYCLES P4_PAIR P4_UECAP_R P4_UECAP_R2 P5B_UE_EXTRA IPERF_UDP_BW IPERF_TIME PHASES_DEFAULT; do
    args+=("$v=${!v}")
  done
  args+=("SCRIPT=$SCRIPT_DIR/$(basename "$0")")
  python3 - "${args[@]}" <<'PY_INFO'
# info --json: 웹 화면(test_web.py)이 쓰는 설정·파일·회차 구조. 회차 설명은 help p1~p5와 같은 내용
import json, os, sys
A = dict(a.split('=', 1) for a in sys.argv[1:])
g = lambda k, d='': A.get(k, d)
ex = lambda p: bool(p) and os.path.exists(p)
B = lambda p: os.path.basename(p) if p else ''

UE0 = dict(label='UE 0', role='일반 UE', conf=B(g('UE_CONF_N')), uecap=B(g('UECAP_N')), note='대조', opts='없음')
UE1 = lambda cap, note, copy=False, extra='': dict(label='UE 1', role='RedCap UE', conf=B(g('UE_CONF_R')), uecap=cap, note=note, copy=copy,
                                                   opts=(g('UE_EXTRA_R') or '없음') + (f" {extra}" if extra else ''))
CAPN = {'base': (B(g('UECAP_R')), '1Rx·긴 SN 미보고', False), 'longsn': ('uecap_rc_longsn.xml', '긴 SN 보고', True),
        '64qam': ('uecap_rc_64qam.xml', '256QAM 미보고', True), '2rx': ('uecap_rc_2rx.xml', '2Rx·긴 SN 보고', True)}
c1, c2 = CAPN.get(g('P4_UECAP_R', 'base'), CAPN['base']), CAPN.get(g('P4_UECAP_R2', '2rx'), CAPN['2rx'])
pair = (dict(label='UE 2', role='RedCap UE 2', conf=B(g('UE_CONF_R2')), uecap=c2[0], note=c2[1], copy=c2[2], opts=g('UE_EXTRA_R') or '없음')
        if g('P4_PAIR', 'redcap') == 'redcap' else UE0)
gnb = B(g('GNB_CONF'))
cyc, dbg = g('P4_CYCLES', '5'), g('P4_DEBUG_CYCLES', '3')
bw, it = g('IPERF_UDP_BW', '2M'), g('IPERF_TIME', '10')
P = [
    dict(id='p1', title='gNB 단독 · SIB1', tcs=['RC-01', 'RC-01_1', 'RC-02', 'RC-03', 'RC-04'], variants=[dict(
        id='p1', title='SIB1 방송', mode='broadcast',
        gnb=dict(conf=gnb, note='RedCap 블록: cellBarredRedCap 1Rx·2Rx notBarred, intraFreq notAllowed, halfDuplex·initial BWP(정의 없는 키) 기입'),
        ues=[UE0] if g('P1_UE', '0') == '1' else [],
        steps=['gNB 기동 → NG Setup', f"SIB1 수집 {g('P1_HOLD', '5')} s" + (' (UE 0 접속해 UE 측 SIB1도 기록)' if g('P1_UE', '0') == '1' else ' (UE 없이 rfsim이 슬롯 진행)'), 'gNB 정지'])],
         looks=['conf의 RedCap 값이 gNB 로그와 SIB1에 그대로 나오는가', 'OAI에 정의가 없는 키(half-duplex, RedCap 초기 BWP)는 적어도 무시되는가',
                'NTN 설정이 없는 셀에 cellBarredNTN이 실리지 않는가 (RC-01_1)']),
    dict(id='p2', title='notBarred / barred 셀 · 순차 접속', tcs=['RC-05', 'RC-06', 'RC-07'], variants=[
        dict(id='p2a', title='notBarred', mode='sequential', gnb=dict(conf=gnb, note='cellBarredRedCap 1Rx·2Rx = notBarred'),
             ues=[UE0, UE1(*CAPN['base'][:2])], steps=['gNB 기동', 'UE 0 접속·ping·해제', 'UE 1 접속·ping·해제', 'gNB 정지']),
        dict(id='p2b', title='barred', mode='sequential', gnb=dict(conf='gnb_rc_barred.conf', note='cellBarredRedCap 1Rx·2Rx 1 → 0 (run이 만드는 사본)', copy=True),
             ues=[UE0, UE1(*CAPN['base'][:2])], steps=['gNB 기동', 'UE 0 접속 (RedCap 차단 값은 일반 UE와 무관)',
                                                     f"UE 1 접속 시도 {g('BARRED_ATTACH_TIMEOUT', '40')} s — 규격상 RA를 시작하지 않아야 함", 'gNB 정지'])],
         looks=['barred가 SIB1에 실리는가, RedCap UE가 접속하지 않는가 (RC-05)', 'SIB1에 RedCap 전용 RACH 구성이 있는가 (RC-06)',
                'Msg3 LCID 35를 gNB MAC이 RedCap으로 식별하는가 (RC-07)']),
    dict(id='p3', title='capability별 · 순차 접속', tcs=['RC-08', 'RC-10', 'RC-11', 'RC-12', 'RC-15'], variants=[dict(
        id='p3', title='capability만 다른 UE 4개', mode='sequential', gnb=dict(conf=gnb, note='RedCap 블록 포함'),
        ues=[dict(UE1(*CAPN['base']), label='a · UE 1'), dict(UE1(*CAPN['longsn']), label='b · UE 1'), dict(UE0, label='c · UE 0'),
             dict(UE1(*CAPN['64qam']), label='d · UE 1')],
        steps=['gNB 기동', 'a → b → c → d 하나씩 접속·ping·해제', 'gNB 정지'])],
         looks=['gNB가 RedCap capability와 긴 SN 지시를 구분해 읽는가 (RC-08)', '긴 SN 미보고 RedCap UE에 RLC AM·PDCP SN 12비트 (RC-11·12)',
                'gNB PDCP와 UE에게 보낸 SN이 같은가 (다르면 데이터 불통)', '256QAM 미보고 UE에 qam256 표를 쓰지 않는가 (RC-15)']),
    dict(id='p4', title='동시 접속 · 트래픽 반복', tcs=['RC-13', 'RC-14', 'RC-16'], variants=[dict(
        id='p4', title=f'{cyc}회 반복', mode='simultaneous', gnb=dict(conf=gnb, note=f'앞 {dbg}회는 MAC debug 로그 (할당 전수 추출)'),
        ues=[pair, UE1(*c1)],
        steps=['두 UE 동시 접속', f'동시 UDP DL → UL ({bw} × {it} s)', 'UE 1 해제 → 남은 UE 단독 UDP DL·UL', f'해제, {cyc}회 반복'])],
         looks=['두 UE의 스케줄링이 각자 capability 제약을 지키는가, 한쪽 해제가 다른 쪽에 영향 없는가 (RC-13)',
                '할당 PRB 범위 (RC-14)', '같은 슬롯 DL·UL 배정 (RC-16, 전이중 UE 모사라 참고)']),
    dict(id='p5', title='gNB 2 layer 설정 · 순차 접속', tcs=['RC-09'], variants=[dict(
        id='p5', title='layer 능력이 다른 UE 3개', mode='sequential',
        gnb=dict(conf='gnb_rc_2layer.conf', note='pdsch_AntennaPorts_XP 2, maxMIMO_layers 2, nb_tx 2 (run이 만드는 사본)', copy=True),
        ues=[dict(UE1(*CAPN['base']), label='a · UE 1'), dict(UE1(*CAPN['2rx'], extra=g('P5B_UE_EXTRA')), label='b · UE 1'), dict(UE0, label='c · UE 0')],
        steps=['gNB 기동', 'a → b → c 하나씩 접속·ping·해제 (접속마다 gNB 생존 확인)', 'gNB 정지'])],
         looks=['1Rx RedCap UE는 1 layer, 2Rx RedCap UE·일반 UE는 2 layer로 구성되는가', 'gNB가 assert 없이 동작하는가']),
]
for p in P:
    p['available'], p['skip'] = True, ''
files = [dict(role=r, path=p, exists=ex(p)) for r, p in (
    ('gNB conf', g('GNB_CONF')), ('BL gNB conf', g('BL_GNB_CONF')), ('UE 0 conf', g('UE_CONF_N')), ('UE 0 uecap', g('UECAP_N')),
    ('UE 1 conf', g('UE_CONF_R')), ('UE 1 uecap', g('UECAP_R')), ('UE 2 conf', g('UE_CONF_R2')))]
# 시험 항목 (웹 화면 '시험 항목' 탭): 주제별 그림 + TC별 보는 것. 그림 종류: seq(메시지 순서) bars(크기 비교) matrix(구성 대조) slots(슬롯 배정)
TC = lambda tc, item, ph, what: dict(tc=tc, item=item, ph=ph, what=what)
T = dict(intro='RedCap(Rel-17 저성능 UE)을 OAI gNB가 알아보고, 능력에 맞게 구성·스케줄링하는지 rfsim으로 확인', topics=[
    dict(name='SI·접속', sub='셀이 RedCap을 받는지 알리고, 접속 첫 단계에서 RedCap UE를 알아보는지', tcs=[
        TC('RC-01', 'SIB1 RedCap IE 생성', 'p1', 'SIB1에 cellBarredRedCap·intraFreqReselectionRedCap·halfDuplexRedCapAllowed 실림 여부'),
        TC('RC-01_1', 'NTN 미설정 셀의 SIB1 정합성 (cellBarredNTN)', 'p1', 'NTN 설정이 없는 셀의 SIB1에 cellBarredNTN 부재'),
        TC('RC-02', 'RedCap 전용 initial DL BWP', 'p1', 'RedCap 전용 초기 DL BWP 구성 (셀이 20 MHz를 넘을 때 필요)'),
        TC('RC-03', 'RedCap 전용 initial UL BWP', 'p1', 'RedCap 전용 초기 UL BWP 구성'),
        TC('RC-04', 'NCD-SSB 구성 및 송출', 'p1', '셀 정의 SSB 밖 RedCap BWP용 NCD-SSB 구성·송출'),
        TC('RC-05', 'RedCap cell barring', 'p2b', 'cellBarredRedCap = barred일 때 RedCap UE 접속 차단'),
        TC('RC-06', 'Msg1 early indication (RedCap 전용 RACH)', 'p2a', 'SIB1의 RedCap 전용 RACH 자원과 Msg1 단계 식별'),
        TC('RC-07', 'Msg3 early indication (LCID 35)', 'p2a', 'Msg3 CCCH LCID 35로 gNB MAC의 RedCap 조기 식별')],
         figs=[
        dict(type='seq', title='SIB1과 랜덤 액세스', lanes=['RedCap UE', 'gNB'], msgs=[
            dict(f=1, t=0, l='SIB1', sub='cellBarredRedCap1Rx·2Rx, intraFreqReselectionRedCap, halfDuplexRedCapAllowed', tc=['RC-01', 'RC-01_1']),
            dict(f=0, t=0, l='barred면 RA 시작 안 함', k='x', tc=['RC-05']),
            dict(f=0, t=1, l='Msg1 PRACH', sub='RedCap 전용 RACH 자원 → Msg1 단계 식별', tc=['RC-06']),
            dict(f=1, t=0, l='Msg2 RAR'),
            dict(f=0, t=1, l='Msg3 RRCSetupRequest', sub='CCCH LCID 35 → gNB MAC이 RedCap으로 식별', tc=['RC-07']),
            dict(f=1, t=0, l='Msg4 RRCSetup')]),
        dict(type='bars', title='대역폭: 시험 셀은 RedCap 상한 이내', unit='MHz', rows=[
            dict(l='일반 UE 최대 (FR1)', v=100), dict(l='RedCap UE 상한 (FR1)', v=20, k='ue'),
            dict(l='시험 셀 (52 PRB · 15 kHz)', v=10, k='hl')],
             note='셀 전체가 20 MHz 이하 → 전용 초기 BWP·NCD-SSB 불필요 (RC-02~04 N-A)', tc=['RC-02', 'RC-03', 'RC-04'])]),
    dict(name='Capability', sub='UE가 알린 능력을 gNB가 읽고, 그에 맞는 무선 구성을 내려주는지', tcs=[
        TC('RC-08', 'RedCap UE capability 파싱', 'p3', 'UECapabilityInformation의 RedCap 지시·Rx 수·긴 SN 지원 해석'),
        TC('RC-09', 'Reduced Rx / MIMO layer 제약', 'p5', 'gNB 2 layer 설정에서 1Rx RedCap UE에 1 layer, 2Rx·일반 UE에 2 layer'),
        TC('RC-10', 'RedCap dedicated RRCReconfiguration', 'p3', 'RedCap UE용 CellGroupConfig·무선 베어러 구성'),
        TC('RC-11', 'Small RLC SN 구성', 'p3', '긴 SN 미보고 RedCap UE에 RLC AM SN 12비트'),
        TC('RC-12', 'Small PDCP SN 구성', 'p3', '긴 SN 미보고 RedCap UE에 PDCP SN 12비트, gNB와 UE의 SN 길이 일치')],
         figs=[
        dict(type='seq', title='능력 보고와 구성', lanes=['RedCap UE', 'gNB'], msgs=[
            dict(f=1, t=0, l='UECapabilityEnquiry'),
            dict(f=0, t=1, l='UECapabilityInformation', sub='RedCap 지시, Rx 수, 긴 SN(18비트) 지원, 256QAM', tc=['RC-08']),
            dict(f=1, t=0, l='RRCReconfiguration', sub='RLC·PDCP SN 길이, maxMIMO-Layers, DL MCS 표', tc=['RC-10', 'RC-11', 'RC-12', 'RC-09', 'RC-15']),
            dict(f=0, t=1, l='RRCReconfigurationComplete')]),
        dict(type='matrix', title='능력에 따라 달라져야 하는 구성', cols=['UE 1 · 1Rx, 긴 SN 미보고', 'UE 2 · 2Rx, 긴 SN 보고', 'UE 0 · 일반 UE'], rows=[
            dict(l='PDCP SN', tc=['RC-12'], cells=['!12비트', '18비트', '18비트']),
            dict(l='RLC AM SN', tc=['RC-11'], cells=['!12비트', '18비트', '18비트']),
            dict(l='PDSCH layer (gNB 2 layer)', tc=['RC-09'], cells=['!1', '2', '2']),
            dict(l='DL MCS 표', tc=['RC-15'], cells=['qam256 (미보고 시 qam64)', 'qam256', 'qam256'])])]),
    dict(name='스케줄링', sub='RedCap UE 여럿이 함께 있을 때 스케줄러가 UE별 제약을 지키는지', tcs=[
        TC('RC-13', 'RedCap UE 간 scheduler context 분리', 'p4', '두 RedCap UE 동시 접속 시 UE별 상태 분리, 한쪽 해제의 무영향'),
        TC('RC-14', 'DL/UL grant RedCap BW 제한', 'p4', 'DL·UL grant PRB가 RedCap 최대 대역폭 이내'),
        TC('RC-15', 'TBS / MCS 상한 (변조 차수)', 'p3', '256QAM 미보고 UE에 qam256 표 미사용'),
        TC('RC-16', 'half-duplex FDD 스케줄링', 'p4', '반이중 UE에 같은 슬롯 DL·UL 동시 배정 금지')],
         figs=[
        dict(type='slots', title='슬롯별 배정 (예시)', n=10, rows=[
            dict(l='UE 1 DL', cells=[dict(s=0, l='DL'), dict(s=2, l='DL'), dict(s=5, l='DL'), dict(s=7, k='x', l='DL')]),
            dict(l='UE 1 UL', cells=[dict(s=1, l='UL', k='ul'), dict(s=4, l='UL', k='ul'), dict(s=7, k='x', l='UL')]),
            dict(l='UE 2 DL', cells=[dict(s=0, l='DL'), dict(s=1, l='DL'), dict(s=3, l='DL'), dict(s=6, l='DL')]),
            dict(l='UE 2 UL', cells=[dict(s=2, l='UL', k='ul'), dict(s=4, l='UL', k='ul'), dict(s=8, l='UL', k='ul')])],
             notes=[dict(s=7, l='같은 슬롯 DL·UL = 반이중 위반', tc=['RC-16'])],
             note='UE 1 해제 뒤에도 UE 2 배정이 이어지는지 (RC-13), PRB 폭은 RedCap 상한 이내인지 (RC-14)', tc=['RC-13', 'RC-14'])])])
print(json.dumps(dict(
    group='RC', title='RedCap 시험', script=g('SCRIPT'), script_dir=g('SCRIPT_DIR'), env_file=os.path.join(g('SCRIPT_DIR'), 'redcap.env'),
    site_env=g('SITE_ENV'), run_prefix='rc_', hook_tool=g('HOOK_TOOL'),
    paths=dict(OAI_DIR=g('OAI_DIR'), BUILD_DIR=g('BUILD_DIR'), CONF_DIR=g('CONF_DIR'), OUT_ROOT=g('OUT_ROOT')),
    bins={b: ex(os.path.join(g('BUILD_DIR'), b)) for b in ('nr-softmodem', 'nr-uesoftmodem')},
    tracer=ex(os.path.join(g('TRACER_DIR'), 'record')), files=files,
    default_phases=g('PHASES_DEFAULT').split(), phases=P, tests=T), ensure_ascii=False))
PY_INFO
}

cmd_init() {  # init — BL gnb.conf·ue.conf·uecap.xml → gnb_rc.conf·ue_rc.conf·ue_rc2.conf·uecap_rc.xml (있는 파일은 그대로, FORCE=1이면 덮어씀)
  [[ -f $BL_GNB_CONF ]] || die "BL gNB conf 없음: $BL_GNB_CONF (BL_GNB_CONF 지정)"
  [[ -f $UE_CONF_N ]] || die "BL UE conf 없음: $UE_CONF_N (UE_CONF_N 지정)"
  [[ -f $UECAP_N ]] || die "BL uecap 없음: $UECAP_N (UECAP_N 지정)"
  python3 - "$BL_GNB_CONF" "$UE_CONF_N" "$UECAP_N" "$GNB_CONF" "$UE_CONF_R" "$UE_CONF_R2" "$UECAP_R" "$RC_IMSI" "$RC2_IMSI" "${FORCE:-0}" <<'PY_INIT' || die "init 실패"
# init: BL gnb.conf·ue.conf·uecap.xml → gnb_rc.conf·ue_rc.conf·ue_rc2.conf·uecap_rc.xml (RedCap 블록만 더함, 바꾼 곳은 [RedCap] 표지)
# 사용: python3 - <BL gnb> <BL ue> <BL uecap> <out gnb> <out ue_rc> <out ue_rc2> <out uecap_rc> <IMSI rc> <IMSI rc2> <force 0|1>
import os, re, sys
import xml.etree.ElementTree as ET
blg, blu, blc, og, ou, ou2, oc, imsi_r, imsi_r2, force = sys.argv[1:11]
force = force == '1'
done = []


def write(path, text):
    if os.path.exists(path) and not force:
        print(f"  그대로 둠 (이미 있음): {path}  (덮어쓰려면 FORCE=1)"); return
    open(path, 'w').write(text); done.append(path); print(f"  만듦: {path}")


def head(text, lines):   # SPDX 줄 바로 뒤에 머리말
    m = re.match(r'((?:#|<!--)[^\n]*SPDX[^\n]*\n)', text)
    return (m.group(1) + lines + text[m.end():]) if m else lines + text


# ---------------- gNB ----------------
REDCAP = '''
    ////////// [RedCap] Rel-17 RedCap 블록 — RC-01 / RC-05 (redcap_test.sh init이 BL gnb.conf에 더함)
    # 경로 gNBs.[0].RedCap (gnb_config.c get_redcap_config). cellBarredRedCap1Rx_r17·2Rx_r17 중 하나라도 없으면(기본 -1)
    #   "No RedCap configuration found"로 블록 전체가 무시됨
    # SIB1 인코딩(nr_radio_config.c get_SIB1_NR): 값을 ASN.1 열거값으로 그대로 대입
    #   cellBarredRedCap1Rx/2Rx_r17    → redCap-ConfigCommon-r17.cellBarredRedCap-r17   0=barred, 1=notBarred
    #   intraFreqReselectionRedCap_r17 → SIB1-v1700-IEs                             0=allowed, 1=notAllowed
    #   halfDuplexRedCapAllowed_r17, initialDownlinkBWP_RedCap_r17, initialUplinkBWP_RedCap_r17:
    #     OAI에 파라미터 정의·인코딩 코드가 없음. 설정해도 무시되는지 확인용으로 기입 (IE 이름의 하이픈을 밑줄로)
    # RC-05 barred 구성: redcap_test.sh run이 cellBarredRedCap*만 0으로 바꾼 사본을 실행 디렉터리에 만듦
    RedCap = {
      cellBarredRedCap1Rx_r17        = 1;   # [RedCap] notBarred
      cellBarredRedCap2Rx_r17        = 1;   # [RedCap] notBarred
      intraFreqReselectionRedCap_r17 = 1;   # [RedCap] notAllowed (기본값 0과 달라야 conf 반영 확인 가능, 단일 셀이라 동작 영향 없음)
      halfDuplexRedCapAllowed_r17    = 0;   # [RedCap] true (ENUMERATED {true}). 정의 없음 → 무시되는지 확인용
      initialDownlinkBWP_RedCap_r17  = 14025; # [RedCap] locationAndBandwidth (기존 초기 BWP와 같음). 정의 없음 → 무시되는지 확인용
      initialUplinkBWP_RedCap_r17    = 14025; # [RedCap] locationAndBandwidth (기존 초기 BWP와 같음). 정의 없음 → 무시되는지 확인용
    };
'''
g = open(blg).read()
if re.search(r'^\s*RedCap\s*=', g, re.M):
    sys.exit(f"{blg}에 이미 RedCap 블록이 있음 (BL gnb.conf를 지정하세요)")
i = g.find('servingCellConfigCommon')
m = re.compile(r'^[ \t]*\);[ \t]*\n', re.M).search(g, i) if i >= 0 else None
if not m:
    sys.exit(f"{blg}: servingCellConfigCommon 블록 끝(');')을 찾지 못함")
g = g[:m.end()] + REDCAP + g[m.end():]
g = head(g, '# gnb_rc.conf — RC 그룹(RedCap 단독, NTN 미적용) 시험용. redcap_test.sh init이 BL gnb.conf에서 만듦\n'
            '# 기준: BL gnb.conf. [RedCap] 블록 외에는 BL과 같게 유지 (대조군 조건 보존, check·run이 BL 대조를 보여 줌)\n')
write(og, g)

# ---------------- UE ----------------
u = open(blu).read()
if not re.search(r'imsi\s*=\s*"\d+"', re.sub(r'^\s*#.*$', '', u, flags=re.M)):
    sys.exit(f"{blu}: imsi 줄을 찾지 못함")
for out, imsi, who in ((ou, imsi_r, 'RedCap UE (p2·p3·p4·p5)'), (ou2, imsi_r2, '두 번째 RedCap UE (p4, RC-13: capability가 다른 RedCap UE 간 분리)')):
    t = re.sub(r'^(\s*imsi\s*=\s*")\d+(";)', lambda mm: f'{mm.group(1)}{imsi}{mm.group(2)}  # [RedCap] BL과 다른 가입자', u, count=1, flags=re.M)
    t = head(t, f'# {os.path.basename(out)} — RC 그룹 {who}. redcap_test.sh init이 BL ue.conf에서 만듦 (IMSI만 바꿈)\n'
                '# RedCap 여부·능력은 이 파일이 아니라 --uecap_file(uecap_rc*.xml)과 --redcap 옵션으로 정함\n'
                '# CN5G: 가입자(IMSI)와 SessionManagementSubscriptionData가 DB에 있어야 함 (check가 조회)\n')
    write(out, t)

# ---------------- UE capability ----------------
c = open(blc).read()
if 'redCapParameters' in c:
    sys.exit(f"{blc}에 이미 redCapParameters가 있음 (BL uecap.xml을 지정하세요)")
def sub1(pat, rep, txt, what):
    t, n = re.subn(pat, rep, txt, count=1, flags=re.M)
    if n != 1:
        sys.exit(f"{blc}: {what} 위치를 찾지 못함")
    return t
c = sub1(r'<accessStratumRelease><rel15/></accessStratumRelease>', '<accessStratumRelease><rel17/></accessStratumRelease>  <!-- [RedCap] rel15 → rel17 -->', c, 'accessStratumRelease')
c = sub1(r'^([ \t]*)(<shortSN><supported/></shortSN>)[ \t]*\n',
         lambda mm: f"{mm.group(1)}{mm.group(2)}\n{mm.group(1)}<!-- RC_LONGSN_BEGIN\n{mm.group(1)}<ext2>\n{mm.group(1)}    <longSN-RedCap-r17><supported/></longSN-RedCap-r17>\n"
                    f"{mm.group(1)}</ext2>\n{mm.group(1)}RC_LONGSN_END -->\n", c, 'pdcp shortSN')
c = sub1(r'^([ \t]*)(<um-WithLongSN><supported/></um-WithLongSN>)[ \t]*\n',
         lambda mm: f"{mm.group(1)}{mm.group(2)}\n{mm.group(1)}<!-- RC_LONGSN_BEGIN\n{mm.group(1)}<ext2>\n{mm.group(1)}    <am-WithLongSN-RedCap-r17><supported/></am-WithLongSN-RedCap-r17>\n"
                    f"{mm.group(1)}</ext2>\n{mm.group(1)}RC_LONGSN_END -->\n", c, 'rlc um-WithLongSN')
c, n = re.subn(r'^([ \t]*)(<maxNumberMIMO-LayersPDSCH><\w+/></maxNumberMIMO-LayersPDSCH>)[ \t]*$', r'\1<!-- \2 -->', c, flags=re.M)
if not n:
    sys.exit(f"{blc}: maxNumberMIMO-LayersPDSCH 줄이 없음")
CHAIN = ['v1540', 'v1550', 'v1560', 'v1570', 'v1610', 'v1640', 'v1650', 'v1690', 'v1700']
def chain(ind):
    o = [f"{ind}<!-- [RedCap] v1530 → v1700 확장 체인(nonCriticalExtension 9단), redCapParameters-r17 (gNB rrc_gNB.c get_redcapparam_r17 경로) -->"]
    for k, v in enumerate(CHAIN):
        o.append(f"{ind}{'    ' * k}<nonCriticalExtension>  <!-- {v} -->")
    x = ind + '    ' * len(CHAIN)
    o += [f"{x}<measAndMobParameters-v1700></measAndMobParameters-v1700>", f"{x}<redCapParameters-r17>",
          f"{x}    <supportOfRedCap-r17><supported/></supportOfRedCap-r17>", f"{x}</redCapParameters-r17>", f"{x}<mbs-Parameters-r17></mbs-Parameters-r17>"]
    for k in reversed(range(len(CHAIN))):
        o.append(f"{ind}{'    ' * k}</nonCriticalExtension>")
    return '\n'.join(o) + '\n'
c = sub1(r'^([ \t]*)(<inactiveState><supported/></inactiveState>)[ \t]*\n', lambda mm: f"{mm.group(1)}{mm.group(2)}\n" + chain(mm.group(1)), c, 'inactiveState')
c = head(c, '<!-- uecap_rc.xml — RC 그룹 RedCap UE(1Rx) capability. redcap_test.sh init이 BL uecap.xml에서 만듦. 바뀐 곳은 [RedCap] 표지와 주석 처리한 줄\n'
            '     maxNumberMIMO-LayersPDSCH를 모두 주석 처리 = PDSCH layer 미보고 (1Rx RedCap UE는 1 layer, TS 38.306 4.2.21.1)\n'
            '     RC_LONGSN 블록: 기본은 주석(긴 SN 미보고, RC-11·12). redcap_test.sh run이 주석을 풀어 긴 SN 보고·2Rx 사본을 만듦 -->\n')
try:
    root = ET.fromstring(c)
except ET.ParseError as e:
    sys.exit(f"만든 uecap_rc.xml이 XML로 읽히지 않음: {e}")
if root.find('.//redCapParameters-r17/supportOfRedCap-r17') is None or c.count('RC_LONGSN_BEGIN') != 2:
    sys.exit("만든 uecap_rc.xml 확인 실패 (redCapParameters 또는 RC_LONGSN 표지)")
write(oc, c)
print(f"init: {len(done)}개 만듦")
PY_INIT
  chown "$REAL_USER": "$GNB_CONF" "$UE_CONF_R" "$UE_CONF_R2" "$UECAP_R" 2>/dev/null
  bl_compare "$GNB_CONF" "$BL_GNB_CONF"
  echo "다음: sudo $0 check (가입자 $RC_IMSI·$RC2_IMSI가 CN5G DB에 있는지 포함)"
}

cmd_pack() {  # pack [출력 tar.gz] — 다른 환경에서 재현할 수 있도록 스크립트·conf·xml·안내를 묶음 (OAI 코드·패치는 제외)
  local out=${1:-$PWD/redcap_test_pkg_$(date +%Y%m%d).tar.gz} tmp name=redcap_test_pkg f
  [[ $out == /* ]] || out=$PWD/$out
  tmp=$(mktemp -d); mkdir -p "$tmp/$name"
  for f in "$0" "$GNB_CONF" "$UE_CONF_N" "$UECAP_N" "$UE_CONF_R" "$UECAP_R" "$UE_CONF_R2"; do
    [[ -f $f ]] || die "파일 없음: $f"; cp "$f" "$tmp/$name/"
  done
  chmod +x "$tmp/$name/$(basename "$0")"
  for f in "$BL_GNB_CONF" "$HOOK_TOOL" "$SCRIPT_DIR"/rc_*.patch "$SCRIPT_DIR/test_dashboard.html"; do   # 있으면 함께 (BL 대조·init, 훅, 대시보드)
    [[ -f $f ]] && cp "$f" "$tmp/$name/"
  done
  # 코어망: compose 파일과 그것이 ./ 로 참조하는 파일(DB 초기화 SQL, healthcheck, NF 설정)을 상대 경로 그대로
  if [[ -f $SCRIPT_DIR/cn5g/docker-compose.yaml ]]; then cp -a "$SCRIPT_DIR/cn5g" "$tmp/$name/"
  else cn5g_copy "$tmp/$name/cn5g" || log "[경고] 코어망 compose 없음: $CN5G_DIR/$CN5G_COMPOSE. cn5g/ 없이 묶음"; fi
  {
    echo "# redcap.env — 이 파일을 redcap.env로 복사해 환경에 맞게 고치면 redcap_test.sh가 자동으로 읽음"
    echo "# (경로에 공백이 없게. 주석 처리된 값은 스크립트 기본값)"
    echo "OAI_DIR=/home/USER/openairinterface5g                 # 시험할 OAI 소스 (git 저장소)"
    echo "#BUILD_DIR=\$OAI_DIR/cmake_targets/ran_build/build    # nr-softmodem, nr-uesoftmodem 위치"
    echo "#CONF_DIR=                                             # 기본: redcap_test.sh가 있는 디렉터리"
    echo "#OUT_ROOT=\$CONF_DIR/runs                              # 결과 디렉터리"
    echo "#DN_IP=192.168.70.135                                  # CN5G 데이터 네트워크(oai-ext-dn) IP"
    echo "#DN_CONTAINER=oai-ext-dn                               # iperf3가 있는 DN 컨테이너"
    echo "#CN_IF=demo-oai                                        # CN5G docker 브리지 (NGAP 캡처)"
    echo "#MYSQL_CONTAINER=mysql                                 # 가입자 조회용 (check, 읽기 전용)"
    echo "#MYSQL_PASS=linux"
    echo "#CN5G_DIR=\$HOME/oai-cn5g-fed/docker-compose          # pack 때만: 코어망 compose 디렉터리"
    echo "#CN5G_COMPOSE=docker-compose-basic-nrf.yaml           # pack 때만: 고정 IP compose 파일"
  } >"$tmp/$name/redcap.env.example"
  cat >"$tmp/$name/README.md" <<README
# RedCap 시험(RC 그룹) 재현 패키지

OAI 5G NR, NTN 대역 n256(상·하향 10 MHz, 52 PRB), rfsim, gNB 1개 + nrUE로 RC-01~RC-16을 시험한다.

## 들어 있는 것
| 파일 | 내용 |
|---|---|
| redcap_test.sh | 시험 스크립트 (init, scan, check, run, post, observe, summary, bundle, pack) |
| gnb_rc.conf | gNB conf (BL gnb.conf + [RedCap] 블록) |
| gnb.conf | BL gNB conf (init 입력, check·run의 BL 대조) |
| test_dashboard.html | 대시보드 (브라우저로 열고 [묶음 열기] → 업로드 묶음 또는 rc_dash.json) |
| rc_hooks.sh | 시험용 훅 넣기·빼기 (공용 common/oai_hooks.sh의 바로가기, rc_*.patch를 다룸) |
| ue.conf, uecap.xml | 일반 UE (IMSI 208950000000036) |
| ue_rc.conf, uecap_rc.xml | RedCap UE (IMSI 208950000000037, 1Rx, 긴 SN 미보고) |
| ue_rc2.conf | 두 번째 RedCap UE (IMSI 208950000000038, p4) |
| redcap.env.example | 환경마다 다른 경로·이름 |
| cn5g/ | 코어망 docker compose (고정 IP) 와 DB 초기화 SQL, NF 설정 |

p2b barred, p3 긴 SN·64QAM, p4 2Rx, p5 2 layer용 사본(conf, xml)은 실행할 때 스크립트가 만든다.
OAI 코드와 패치는 들어 있지 않다. 시험할 OAI 저장소를 그대로 쓴다.

## 준비
1. OAI: 시험할 코드를 빌드 (gNB, nrUE, T-tracer의 record·replay·textlog·macpdu2wireshark)
   - RedCap UE가 Msg3 RedCap LCID를 보내려면 nrUE에 \`--redcap\` 옵션이 있어야 한다 (check가 확인)
   - 어떤 수정이 들어 있는지는 그 저장소의 \`git status\` / \`git diff\`로 확인한다. 스크립트도 실행할 때마다 \`git diff HEAD\`를 결과에 기록한다 (oai.diff)
2. CN5G: cn5g/ 디렉터리를 그대로 쓴다 (docker compose 파일 + DB 초기화 SQL + NF 설정)
   \`\`\`bash
   sudo ./redcap_test.sh cn5g up        # 코어망 올리고 준비될 때까지 대기 (내릴 때: cn5g down, 상태: cn5g status)
   # 직접 할 때: docker compose -f cn5g/docker-compose.yaml up -d
   \`\`\`
   - 컨테이너 IP가 고정되어 있다 (AMF 192.168.70.132, DN 192.168.70.135, 브리지 demo-oai, 서브넷 192.168.70.128/26).
     gnb_rc.conf의 amf_ip_address·GNB_IPV4_ADDRESS와 스크립트 기본값이 이 주소에 맞춰져 있으므로 바꾸지 않는다
   - DB(oai_db2.sql)에 가입자 036, 037, 038과 세션 데이터가 들어 있다. DN 컨테이너(oai-ext-dn)에 iperf3가 있다
   - 이미지 태그가 develop·latest라 받는 시점에 따라 버전이 다를 수 있다
   - 같은 서브넷·브리지 이름을 쓰는 다른 compose가 떠 있으면 충돌하므로 먼저 내린다
3. 도구: tshark(Wireshark), tcpdump, iproute2(ip netns), python3, docker
4. 패키지를 원하는 곳에 풀고 설정
   \`\`\`bash
   cp redcap.env.example redcap.env    # OAI_DIR 등 고치기
   sudo ./redcap_test.sh check          # MISSING이 없을 때까지. OAI 수정 파일 목록도 여기서 보임
   \`\`\`

## 실행
\`\`\`bash
sudo ./redcap_test.sh run            # p1~p5 전체
sudo ./redcap_test.sh run p3 p5      # 일부 회차만
\`\`\`
결과는 runs/rc_<시각>/ 에, 업로드 묶음은 runs/rc_<시각>/rc_<시각>_upload.tar.gz 이다.
실행이 끝나면 RC 항목별 결과표가 화면에 출력되고 runs/rc_<시각>/rc_summary.txt 에도 저장된다.
대시보드 데이터는 rc_dash.json (업로드 묶음에도 들어감). test_dashboard.html을 브라우저로 열고 [묶음 열기]로 고른다.
이미 끝난 실행이나 풀어 둔 업로드 묶음은 \`./redcap_test.sh summary <디렉터리>\`로 다시 만든다.
README
  cat >>"$tmp/$name/README.md" <<'README2'

## 결과표의 자동 판정 기준
| TC | 결과 판정 (실행 데이터만 사용) |
|---|---|
| RC-01 | p1 SIB1에 cellBarredRedCap1Rx·2Rx, intraFreqReselectionRedCap, halfDuplexRedCapAllowed가 모두 있으면 Pass, 일부면 Partial |
| RC-01_1 | p1 SIB1에 cellBarredNTN-r17이 없으면 Pass (NTN 미설정 셀) |
| RC-02·03·04·10·14 | 셀이 106 PRB(15 kHz 20 MHz) 이하면 N-A (RedCap 상한 이내라 해당 없음) |
| RC-05 | p2b SIB1이 barred이고 RedCap UE가 접속하지 않으면 Pass. 접속하면 Fail(UE) |
| RC-06 | p2a SIB1에 RedCap 전용 RACH 구성(featureCombinationPreambles)이 없으면 Fail(ADD) |
| RC-07 | p2a RedCap UE를 gNB MAC이 RedCap으로 식별(Msg3 LCID 35)하면 Pass |
| RC-08 | p3a capability에 supportOfRedCap이 있고 MAC 식별도 되면 Pass |
| RC-09 | p3a·p5a·p5b·p5c의 PDSCH maxMIMO-Layers가 기대값과 같고 p5(gNB 2 layer)에서 gNB가 정상이면 Pass. 기대값 = min(셀 해당 보고, gNB 상한). 셀 해당 보고는 uecap xml의 밴드 조합 → featureSetCombination → FeatureSetDownlink → per-CC 중 SCS가 같고 supportedBandwidthDL 이내인 항목의 maxNumberMIMO-LayersPDSCH(미보고면 RedCap 1, 일반 UE는 OAI 최소값 2). gNB 상한은 conf의 maxMIMO_layers, 없으면 NR_MAX_SUPPORTED_DL_LAYERS(OAI set_dl_maxmimolayers와 같은 규칙, 안테나 포트 수는 넣지 않음). 적게 구성해도 Fail. 경로를 못 찾으면 Partial |
| RC-11 | 긴 SN 미보고 RedCap UE(p3a) RLC AM size12, 보고 UE(p3b)·일반 UE(p3c) size18이면 Pass |
| RC-12 | p3a PDCP len12bits이고 ping 손실 0%, p3b len18bits면 Pass |
| RC-13 | p4 두 UE 트래픽이 모든 회차 정상이고 해제 후 단독 트래픽도 손실 0%이며, MAC debug 회차의 PDSCH nrOfLayers가 셀 PDSCH 포트 수 이내면 Pass. 층이 포트 수를 넘으면 Fail |
| RC-15 | 256QAM 미보고 UE(p3d)에 PDSCH qam256 표가 없고 보고 UE(p3a)에 있으면 Pass |
| RC-16 | p1 SIB1에 halfDuplexRedCapAllowed가 없으면 Fail(ADD, HD UE 접속 불가) |

액션: ADD 기능 추가 필요, MODIFY 코드 수정 필요, MODIFIED 수정 적용됨, KEEP 수정 없이 충족·해당 없음, UE 단말 쪽 원인.
MODIFIED는 실행할 때 기록한 OAI 수정(oai.diff)에 그 RC를 위한 수정 표지가 있을 때 붙는다
(RC-01_1 nr_radio_config.c의 ntn_Config_r17, RC-09 nr_radio_config.c의 redcap 인자·supported_bw_max_mhz, RC-11 mac_rrc_dl_handler.c의 긴 SN 조건,
RC-12 rrc_gNB_radio_bearers.c의 pdcp_drb_long_sn_redcap_r17). 다른 방식으로 고친 코드면 KEEP으로 나올 수 있다.
README2
  tar -C "$tmp" -czf "$out" "$name" || die "묶기 실패"
  rm -rf "$tmp"
  log "재현 패키지: $out"
  tar -tzf "$out" | sed 's/^/  /'
}

cmd_help() {  # help [회차|env] — 사용법
  case "${1:-}" in
  p1|p2|p3|p4|p5) sed -n "/^## $1 /,/^## /p" <<'HELP_PHASE' | sed '$d'
## p1 (RC-01, RC-01_1, RC-02~04) gNB 단독, SIB1
  gNB : gnb_rc.conf
  UE  : 없음 (P1_UE=1이면 일반 UE 하나를 붙여 UE 측 SIB1도 기록)
  순서: gNB 기동 → SIB1 수집 → gNB 정지
  보는 것: SIB1의 RedCap IE(cellBarredRedCap1Rx·2Rx, intraFreqReselectionRedCap, halfDuplexRedCapAllowed),
           NTN 설정이 없는데 cellBarredNTN이 실리지 않는지, initial BWP RedCap 설정이 반영되는지
## p2 (RC-05, RC-06, RC-07) notBarred / barred 셀에 순차 접속
  p2a gNB: gnb_rc.conf (cellBarredRedCap = notBarred)
  p2b gNB: gnb_rc_barred.conf (실행 때 만드는 사본, cellBarredRedCap1Rx·2Rx = barred)
  UE  : 일반 UE (ue.conf + uecap.xml, IMSI …036) → RedCap UE (ue_rc.conf + uecap_rc.xml, IMSI …037, --redcap)
  순서: 회차마다 gNB 기동 → 일반 UE 접속·ping·해제 → RedCap UE 접속·ping·해제 → gNB 정지
  보는 것: barred 셀에서 RedCap UE가 접속하지 않는지(RC-05), SIB1의 RedCap 전용 RACH(RC-06),
           Msg3 RedCap LCID 35를 gNB MAC이 RedCap으로 식별하는지(RC-07)
## p3 (RC-08~12, RC-15) capability만 다른 UE를 순차 접속
  gNB : gnb_rc.conf
  UE  : a RedCap UE (uecap_rc.xml: 1Rx, 긴 SN 미보고)
        b RedCap UE (uecap_rc_longsn.xml 사본: 긴 SN 보고)
        c 일반 UE   (uecap.xml)
        d RedCap UE (uecap_rc_64qam.xml 사본: 256QAM 미보고)
  순서: gNB 기동 → a → b → c → d 각각 접속·ping·해제 → gNB 정지
  보는 것: capability 인식(RC-08), maxMIMO-Layers(RC-09), RLC·PDCP SN 길이와 ping(RC-11·12), PDSCH MCS 표(RC-15)
## p4 (RC-13, RC-14, RC-16) 두 UE 동시 접속·트래픽 반복
  gNB : gnb_rc.conf, 앞 P4_DEBUG_CYCLES회(기본 3)는 MAC debug 로그로 MAC 스케줄링 로그 추출
  UE  : RedCap UE 2 (ue_rc2.conf + uecap_rc_2rx.xml 사본: 2Rx, 긴 SN 보고, IMSI …038, 태그 _r2)
        RedCap UE   (ue_rc.conf + uecap_rc.xml: 1Rx, 긴 SN 미보고, IMSI …037, 태그 _r)
        P4_PAIR=normal이면 RedCap UE 2 대신 일반 UE(태그 _n)
  순서: 회차마다 두 UE 접속 → 동시 UDP DL → 동시 UDP UL (IPERF_UDP_BW × IPERF_TIME)
        → RedCap UE 해제 → 남은 UE 단독 UDP DL·UL → 해제. P4_CYCLES회(기본 20) 반복
  보는 것: 서로 다른 capability의 UE context가 섞이지 않는지(RC-13), 할당 범위(RC-14), 같은 슬롯 DL·UL(RC-16 참고),
           실제 PDSCH nrOfLayers가 셀 포트 수 이내인지(RC-13 근거. 2Rx UE의 maxMIMO-Layers가 2여도 1포트 셀이면 1)
## p5 (RC-09) gNB 2 layer 설정에서 capability별 layer 구성
  gNB : gnb_rc_2layer.conf (사본: pdsch_AntennaPorts_XP 2, maxMIMO_layers 2, nb_tx 2)
  UE  : a RedCap UE (uecap_rc.xml: 1Rx) → b RedCap UE (uecap_rc_2rx.xml 사본: 2Rx, P5B_UE_EXTRA 기본 --ue-nb-ant-rx 2) → c 일반 UE
  순서: gNB 기동 → a, b, c 각각 접속·ping·해제 (접속마다 gNB 생존 확인) → gNB 정지
  보는 것: maxMIMO-Layers가 이 셀에 해당하는 per-CC 보고를 반영하는지 (1Rx → 1, 2Rx → 2, 일반 UE → 2),
           적게 구성해도 Fail. gNB가 죽지 않는지
## 끝
HELP_PHASE
    ;;
  env) cat <<'HELP_ENV'
환경·동작 설정 (환경변수, -c <파일>, 또는 스크립트 옆 redcap.env)
  경로      OAI_DIR, BUILD_DIR, CONF_DIR(기본: 스크립트 위치), OUT_ROOT(기본: CONF_DIR/runs),
            BL_GNB_CONF(기본 CONF_DIR/gnb.conf), HOOK_TOOL(기본 스크립트 옆 rc_hooks.sh)
  init      RC_IMSI(기본 …037), RC2_IMSI(기본 …038), FORCE=1이면 있는 파일도 덮어씀
  CN5G      DN_IP, DN_CONTAINER, CN_IF, MYSQL_CONTAINER, MYSQL_PASS, AMF_CONTAINER(기본 oai-amf)
  UE        UE_EXTRA_R(RedCap UE 추가 옵션, 기본 --redcap), ATTACH_TIMEOUT(기본 60 s), PING_COUNT(기본 20)
  p1        P1_UE(1이면 일반 UE 추가)
  p4        P4_CYCLES(기본 20), P4_DEBUG_CYCLES(기본 3), P4_PAIR(redcap|normal), P4_UECAP_R(base|longsn|64qam|2rx),
            P4_UECAP_R2(기본 2rx), IPERF_UDP_BW(기본 2M), IPERF_TIME(기본 10 s)
  p5        P5B_UE_EXTRA(p5b nrUE 추가 옵션, 기본 --ue-nb-ant-rx 2. 빈 값이면 capability만 2Rx)
  결과      AUTO_BUNDLE(기본 1: 실행 후 post·observe·scan·summary), UPLOAD_BUNDLE(기본 0: 1이면 업로드 묶음도), CLEAN_RAW(1이면 묶은 뒤 원본 기록 삭제)
  코어망    CN5G_FILE(쓸 compose 파일. 기본: 스크립트 옆 cn5g/docker-compose.yaml, 없으면 CN5G_DIR/CN5G_COMPOSE),
            CN5G_AUTO(1이면 run 시작 때 코어망이 없으면 올림), CN5G_WAIT(준비 대기, 기본 180 s)
예) sudo P4_CYCLES=5 IPERF_UDP_BW=10M ./redcap_test.sh run p4
HELP_ENV
    ;;
  *) cat <<'HELP_MAIN'
redcap_test.sh — RC 그룹(RedCap 단독, NTN 미적용) 시험. OAI rfsim, gNB 1개 + nrUE

사용법
  sudo ./redcap_test.sh cn5g up|down|status   코어망 컨테이너 올리기·내리기·상태 (스크립트 옆 cn5g/의 고정 IP compose)
       ./redcap_test.sh cn5g init             CN5G_DIR의 compose와 참조 파일을 스크립트 옆 cn5g/로 가져오기 (처음 한 번)
       ./redcap_test.sh init                  BL gnb.conf·ue.conf·uecap.xml에서 RC conf·xml 만들기 (처음 한 번, 있으면 그대로)
       ./redcap_test.sh scan [디렉터리]       OAI 소스 정적 점검 → rc_code_scan.md·json
  sudo ./redcap_test.sh check                 도구·환경·입력 파일·BL 대조·시험용 훅 점검 (먼저 MISSING이 없게)
  sudo ./redcap_test.sh run [p1 .. p5]        회차 실행 (생략 시 전부). 끝나면 결과표 출력
       ./redcap_test.sh summary <결과 디렉터리>  RC 결과표 + rc_dash.json (풀어 둔 업로드 묶음도 가능)
  sudo ./redcap_test.sh post|observe|bundle <결과 디렉터리>   단계별 재실행 (보통은 run이 자동으로 함)
       ./redcap_test.sh pack [out.tar.gz]     다른 환경용 패키지 (스크립트·conf·xml·README)
       ./redcap_test.sh help [p1..p5|env]     이 도움말, 회차 상세, 설정 변수

회차 (자세히: help p1 … help p5)
  p1  RC-01, 01_1, 02~04   gNB 단독. SIB1의 RedCap IE와 cellBarredNTN 확인
  p2  RC-05, 06, 07        p2a notBarred / p2b barred 셀에 일반 UE → RedCap UE 순차 접속, ping
  p3  RC-08~12, 15         capability만 다른 UE 4개(a 1Rx·긴 SN 미보고 / b 긴 SN 보고 / c 일반 / d 256QAM 미보고) 순차 접속
  p4  RC-13, 14, 16        RedCap UE 2대(2Rx·긴 SN 보고 / 1Rx·긴 SN 미보고) 동시 접속·트래픽 20회, 한쪽 해제 후 단독 트래픽
  p5  RC-09                gNB 2 layer 설정에서 1Rx·2Rx RedCap UE와 일반 UE의 layer 구성 (셀 해당 보고와 일치 여부)

입력 파일 (CONF_DIR)
  gnb_rc.conf, ue.conf + uecap.xml(일반 UE …036), ue_rc.conf + uecap_rc.xml(RedCap UE …037), ue_rc2.conf(RedCap UE 2 …038)
  barred·긴 SN·64QAM·2Rx·2 layer 사본은 실행할 때 결과 디렉터리에 만든다

결과 (OUT_ROOT/rc_<시각>/)
  runner.log 진행 기록 · rc_summary.txt 결과표 · rc_dash.json 대시보드 데이터 · rc_observations.md 관측 정리
  rc_code_scan.md 정적 점검 · conf_summary.txt BL 대조 · rc_<시각>_upload.tar.gz 업로드 묶음
대시보드: test_dashboard.html (브라우저에서 열고 [묶음 열기]로 업로드 묶음 또는 rc_dash.json 선택)
시험용 훅: ./rc_hooks.sh list | apply <이름> | revert | status (공용 ../common/oai_hooks.sh -g rc의 바로가기, rc_*.patch)
HELP_MAIN
    ;;
  esac
}

case "${1:-}" in
  init)    cmd_init ;;
  info)    cmd_info ;;
  scan)    cmd_scan "${2:-}" ;;
  check)   cmd_check ;;
  run)     shift; cmd_run "$@" ;;
  post)    cmd_post "${2:-}" ;;
  observe) cmd_observe "${2:-}" ;;
  bundle)  cmd_bundle "${2:-}" ;;
  pack)    cmd_pack "${2:-}" ;;
  summary) cmd_summary "${2:-}" ;;
  cn5g)    [[ ${2:-status} == init ]] || need_root; cmd_cn5g "${2:-status}" ;;
  help|-h|--help) cmd_help "${2:-}" ;;
  *) cmd_help; exit 1 ;;
esac
