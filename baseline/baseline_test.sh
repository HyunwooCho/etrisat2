#!/usr/bin/env bash
# =============================================================================
# baseline_test.sh — BL 그룹 베이스라인 반복 시험 (OAI rfsim + T-tracer, RedCap·NTN 미적용)
#   sudo ./baseline_test.sh check             도구·환경·입력 파일·BL 설정·CN5G 점검
#   sudo ./baseline_test.sh run               gNB 기동 → UE 접속·데이터·해제를 CYCLES회 반복 (b1 debug 1회차 → b2 나머지)
#                                             → b3 암호화(NEA2) 회차 SEC_CYCLES회 (SEC_CYCLES=0이면 생략)
#                                             끝나면 summary·post·bundle 자동 (AUTO_BUNDLE=0이면 summary만)
#   sudo ./baseline_test.sh post <run_dir>    T 기록(.raw) → Wireshark용 pcap·텍스트
#        ./baseline_test.sh summary <run_dir> 회차 통계(summary.txt) + BL 항목별 결과표(bl_summary.txt) + 대시보드 데이터(bl_dash.json)
#   sudo ./baseline_test.sh analyze <run_dir> 판정용 분석 다시 (tshark RRC 디코딩·타이밍·b3 암호화 → 판정). run 끝에 자동
#   sudo ./baseline_test.sh bundle <run_dir>  업로드 묶음 (<run_dir>/<이름>_upload.tar.gz, 베이스라인 대시보드 스킬 입력)
#        ./baseline_test.sh timing <dir>      타이밍 기준값 표 (<dir>/baseline.md, baseline_timing.json). <dir>은 결과 디렉터리 또는 풀어 둔 묶음
#        ./baseline_test.sh info --json       웹 화면(test_web.py)이 쓰는 설정·파일·회차·시험 항목
#        ./baseline_test.sh help [b1|b2|env]  사용법, 회차별 상세, 설정 변수
#   sudo ./baseline_test.sh cn5g up|down|status  코어망 컨테이너 (docker compose)
#
# 회차 (gNB 기동 단위)
#   b1  1회차, gNB·UE debug 로그 (DEBUG_OPTS) → BL-07 RLC·PDCP 개체 초기화값 추출 (DEBUG_FIRST=0이면 생략)
#   b2  나머지 회차, info 로그. DATA_CYCLES 회차에 ping·iperf3 (BL-09)
#   b3  암호화 회차 (BL-05): gNB를 SEC_CIPHER(기본 nea2)·SEC_INTEGRITY(nia2) 구성(gnb_sec.conf, 실행 때 gnb.conf에서 만듦)으로
#       재기동 → SEC_CYCLES회(기본 2) 접속·ping·iperf3 UDP·해제. b1·b2는 RRC 디코딩을 위해 NEA0 그대로.
#       확인: gNB가 고른 알고리즘, 암호화 상태 데이터 손실, 그리고 실제로 암호화됐는지 —
#       ping 기본 내용(0x10 0x11 … 연속 바이트)이 NEA0 회차 MAC 기록에는 보이고 NEA2 회차에는 안 보이는지,
#       SMC 뒤 SRB1 RRC(UECapabilityEnquiry·RRCReconfiguration)가 디코딩되지 않는지 (암호문이라)
#   b1이 끝나면 (gNB·UE 정지 뒤) b1 기록만 미리 변환·판정 (PHASE_ANALYSIS=1) → 웹·대시보드에서 중간 결과
#
# 대상 항목
#   BL-01 SSB·셀 탐색        BL-02 SIB1·SI 스케줄링      BL-03 RA 성공률·단계별 지연     BL-04 RRC Setup
#   BL-05 보안 활성화         BL-06 capability 조회·반영   BL-07 DRB·RLC·PDCP 초기화        BL-08 Registration·PDU Session
#   BL-09 상·하향 데이터 (ping, iperf3 UDP·TCP)            BL-10 해제·재접속·context 누수
#   판정은 summary가 이 실행의 파일만으로 자동으로 함 (bl_dash.json, ntn_test.sh·redcap_test.sh와 같은 형식).
#   RRC 디코딩이 필요한 항목(BL-01·02·04·06)은 analyze(run 끝에 자동)의 tshark 결과로 판정됨
#
# 재접속 방식: UE 프로세스에 SIGINT → (UE 주도 Deregistration) → gNB context 해제 확인
#              → UE 재기동. 즉 "UE 재기동 기반 재접속"이다. RRC Release 후 같은 UE
#              프로세스가 다시 접속하는 경로는 이 스크립트가 다루지 않는다.
#
# 파일 (CONF_DIR, 기본: 스크립트 위치): gnb.conf, ue.conf, uecap.xml (RC·NT init의 입력이기도 함)
# 설정은 아래 기본값을 쓰고, 같은 이름의 환경변수나 -c <env 파일>(없으면 스크립트 옆 baseline.env)로 덮어쓴다.
#   sudo CYCLES=5 ./baseline_test.sh run
# =============================================================================
set -u

# sudo로 실행해도 사용자 홈을 기준으로 경로를 잡는다
REAL_USER=${SUDO_USER:-${USER:-$(id -un)}}
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
ORIG_PWD=$PWD
SCRIPT_DIR=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
# 사이트 설정: -c <파일>이 있으면 그것을, 없으면 스크립트 옆의 baseline.env를 읽음 (환경변수가 우선)
ENV_SNAP=$(export -p)   # 명령행·환경변수로 준 값이 env 파일보다 우선하도록, 읽은 뒤 되돌림 (예: sudo CYCLES=5 ./스크립트 run)
if [[ "${1:-}" == "-c" ]]; then
  [[ -f "${2:-}" ]] || { echo "설정 파일 없음: ${2:-}" >&2; exit 1; }
  # shellcheck disable=SC1090
  source "$2"; SITE_ENV=$2; shift 2
elif [[ -f $SCRIPT_DIR/baseline.env ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/baseline.env"; SITE_ENV=$SCRIPT_DIR/baseline.env
fi
eval "$ENV_SNAP" 2>/dev/null; unset ENV_SNAP
SITE_ENV=${SITE_ENV:-}

# ------------------------------- 설정 ----------------------------------------
OAI_DIR=${OAI_DIR:-$REAL_HOME/openairinterface5g}
BUILD_DIR=${BUILD_DIR:-$OAI_DIR/cmake_targets/ran_build/build}
CONF_DIR=${CONF_DIR:-$SCRIPT_DIR}            # 기본: 스크립트가 있는 디렉터리 (conf·xml을 같은 곳에 둠)
GNB_CONF=${GNB_CONF:-$CONF_DIR/gnb.conf}
UE_CONF=${UE_CONF:-$CONF_DIR/ue.conf}
OUT_ROOT=${OUT_ROOT:-$CONF_DIR/runs}

# 1단계 PASS 구성 (최소 옵션 세트)
UE_OPTS=${UE_OPTS:-"-C 2184200000 --CO -190000000 -r 52 --numerology 0 --band 256 --ue-scan-carrier"}
LOG_OPTS=${LOG_OPTS:-"--log_config.global_log_options level,nocolor,time"}
# UE capability 파일 (절대경로). 파일이 있으면 --uecap_file로 지정, 없으면 OAI 내부 기본값(band 1) 사용
UECAP_FILE=${UECAP_FILE-$CONF_DIR/uecap.xml}
# 로그 레벨 상향. 컴포넌트 이름은 브랜치마다 다를 수 있으니 check 결과로 확인할 것
GNB_EXTRA=${GNB_EXTRA:-""}
UE_EXTRA=${UE_EXTRA:-""}
# 1회차만 debug 로그 (BL-07: RLC·PDCP 개체 초기화값 확인). gNB는 1회차 뒤 info로 재기동
DEBUG_FIRST=${DEBUG_FIRST:-1}
DEBUG_OPTS=${DEBUG_OPTS:-"--log_config.pdcp_log_level debug --log_config.rlc_log_level debug"}

# T-tracer
USE_T=${USE_T:-1}
T_DB=${T_DB:-$OAI_DIR/common/utils/T/T_messages.txt}
TRACER_DIR=${TRACER_DIR:-$OAI_DIR/common/utils/T/tracer}
GNB_T_PORT=${GNB_T_PORT:-2021}
UE_T_PORT=${UE_T_PORT:-2023}
# record는 기본이 전부 OFF. 전부 켜면(-ON) IQ·VCD·텍스트 로그까지 기록되어 초당 수백 MB가 되고
# rfsim 배속 구간에서 gNB가 abort된다. 대용량 그룹을 끄고 MAC PDU(WIRESHARK)·MAC은 다시 켠다.
RECORD_EXTRA=${RECORD_EXTRA-"-ON -off HEAVY -off LEGACY -off VCD -off GRAPHIC -on WIRESHARK -on MAC"}
# post 단계: textlog는 파일 입력이 없어 replay로 다시 송출해 받는다
TEXTLOG_ARGS=${TEXTLOG_ARGS-"-ON -full"}
REPLAY_PORT=${REPLAY_PORT:-2031}
WS_UDP_PORT=${WS_UDP_PORT:-9999}
AUTO_BUNDLE=${AUTO_BUNDLE:-1}
UPLOAD_BUNDLE=${UPLOAD_BUNDLE:-0}            # 1이면 run 끝에 업로드 묶음(<run>_upload.tar.gz)도 만듦. 대시보드는 *_dash.json만 있으면 됨 → 필요할 때 bundle <결과 디렉터리>
CLEAN_RAW=${CLEAN_RAW:-0}                 # 1이면 묶음 생성 후 대용량 원본(.raw, *.mac*.pcap, *.T.txt) 삭제
WS_HEUR=${WS_HEUR:-mac_nr_udp}            # tshark 휴리스틱 이름 (tshark -G heuristic-decodes)
PHASE_ANALYSIS=${PHASE_ANALYSIS:-1}       # 1이면 b1이 끝난 뒤(gNB·UE 정지 상태) b1 기록을 미리 변환·판정 → 중간 결과

# 반복 시험
CYCLES=${CYCLES:-20}
ATTACH_TIMEOUT=${ATTACH_TIMEOUT:-60}      # UE 기동 → TUN 활성까지 (초, wall)
RELEASE_TIMEOUT=${RELEASE_TIMEOUT:-20}    # SIGINT → gNB context 삭제까지
HOLD_SEC=${HOLD_SEC:-3}                   # 접속 후 유지 시간
IDLE_GAP=${IDLE_GAP:-3}                   # 회차 사이 간격
GNB_READY_TIMEOUT=${GNB_READY_TIMEOUT:-90}

# 데이터 (BL-09)
DATA_CYCLES=${DATA_CYCLES-"1"}            # "all", 공백 구분 회차 목록, 빈 값이면 데이터 시험 안 함
DN_IP=${DN_IP:-192.168.70.135}            # OAI CN5G의 oai-ext-dn
DN_CONTAINER=${DN_CONTAINER:-oai-ext-dn}
UE_TUN=${UE_TUN:-oaitun_ue1}
PING_COUNT=${PING_COUNT:-50}
IPERF_TIME=${IPERF_TIME:-10}
IPERF_UDP_BW=${IPERF_UDP_BW:-2M}
IPERF_PROTO=${IPERF_PROTO:-udp}           # udp | tcp | both  (tcp: 처리율·재전송·RTT·cwnd → BDP 대 윈도우)

# NGAP·GTP-U 캡처 (BL-08·BL-10 바이트 집계)
CAPTURE_PCAP=${CAPTURE_PCAP:-1}
CN_IF=${CN_IF:-demo-oai}

# 코어망 (ntn_test.sh·redcap_test.sh와 같음)
MYSQL_CONTAINER=${MYSQL_CONTAINER:-mysql}   # check에서 가입자 조회(읽기 전용)
MYSQL_PASS=${MYSQL_PASS:-linux}
CN5G_DIR=${CN5G_DIR:-$REAL_HOME/oai-cn5g-fed/docker-compose}
CN5G_COMPOSE=${CN5G_COMPOSE:-docker-compose-basic-nrf.yaml}
# 암호화 회차 b3 (BL-05)
SEC_CYCLES=${SEC_CYCLES:-2}               # 0이면 b3 생략
SEC_CIPHER=${SEC_CIPHER:-nea2}            # b3 gNB ciphering_algorithms 첫 순위 (nea1·nea2·nea3). 뒤에 nea0을 붙여 UE가 못 하면 nea0으로 떨어진 게 보이게 함
SEC_INTEGRITY=${SEC_INTEGRITY:-nia2}      # b3 integrity_algorithms 첫 순위
PHASES_DEFAULT="b1 b2 b3"
# -----------------------------------------------------------------------------

RECORD=$TRACER_DIR/record
TEXTLOG=$TRACER_DIR/textlog
MACPDU=$TRACER_DIR/macpdu2wireshark
REPLAY=$TRACER_DIR/replay

PIDS=()
log()  {
  local m; m="$(date +%H:%M:%S) $*"
  if [[ -n "${RUN_DIR:-}" && -d "$RUN_DIR" ]]; then echo "$m" | tee -a "$RUN_DIR/runner.log" >&2; else echo "$m" >&2; fi
}
die()  { log "ERROR: $*"; progress failed "" "$*"; exit 1; }
LOG_ONCE_SH=${SCRIPT_DIR%/*}/common/log_once.sh   # 같은 알림은 두 번째부터 짧게 (log_once, log_once_summary)
if [[ -f $LOG_ONCE_SH ]]; then source "$LOG_ONCE_SH"; else log_once() { log "$2"; }; log_once_summary() { :; }; fi
now()  { date +%s.%N; }
sub()  { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.3f", b-a}'; }
need_root() { [[ $EUID -eq 0 ]] || die "sudo로 실행하세요 (ip, docker, tcpdump 필요)"; }
conf_imsi() { grep -vE '^[[:space:]]*#' "$1" 2>/dev/null | grep -oE 'imsi[[:space:]]*=[[:space:]]*"[0-9]+"' | head -1 | grep -oE '[0-9]+'; }
ue_help() {  # nr-uesoftmodem --help 출력 (한 번만 실행해 재사용 — 실행 파일 기동이 느려 옵션마다 부르면 check가 늦어짐)
  [[ -n ${UE_HELP_TXT+x} ]] || UE_HELP_TXT=$(timeout -k 2 20 "$BUILD_DIR/nr-uesoftmodem" --help </dev/null 2>&1)   # 입력은 /dev/null (터미널·파이프와 분리)
}   # 쓰는 쪽: ue_help; grep … <<<"$UE_HELP_TXT" (파이프 왼쪽에 두면 하위 셸이라 값이 남지 않음)
bin_has() {  # bin_has <실행 파일 이름> <고정 문자열> — 빌드된 실행 파일에 문자열이 있으면 0
  grep -aqF -- "$2" "$BUILD_DIR/$1" 2>/dev/null
}
need_run_dir() {  # need_run_dir <명령> <디렉터리> — 실행 결과 디렉터리인지 확인 (아니면 안내 후 종료)
  local cmd=$1 dir=${2:-} recent
  recent=$(ls -1dt "$OUT_ROOT"/bl_* 2>/dev/null | head -3 | sed 's/^/    /')
  [[ -n $dir ]] || die "결과 디렉터리를 지정하세요: ./baseline_test.sh $cmd <결과 디렉터리>${recent:+$'\n'  최근 실행:$'\n'$recent}"
  [[ -d $dir ]] || die "디렉터리 없음: $dir${recent:+$'\n'  최근 실행:$'\n'$recent}"
  [[ -f $dir/cycles.csv ]] || die "실행 결과 디렉터리가 아님: $dir (cycles.csv 없음. run으로 만든 runs/bl_<시각> 또는 풀어 둔 업로드 묶음을 지정)"
}

# 진행 상황 (웹 화면이 읽음): <run_dir>/progress.json — state running|analyzing|post|done|failed, 지금 회차, 끝난 회차
PROGRESS_PHASES=""; PROGRESS_DONE=""
progress() {  # progress <state> [회차] [메모]
  [[ -n ${RUN_DIR:-} && -d ${RUN_DIR:-/nonexistent} ]] || return 0
  local note=${3:-}; note=${note//\\/\\\\}; note=${note//\"/\\\"}
  printf '{"state":"%s","phase":"%s","phases":"%s","done":"%s","note":"%s","t":%s}\n' \
    "$1" "${2:-}" "$PROGRESS_PHASES" "${PROGRESS_DONE# }" "${note:0:300}" "$(date +%s)" >"$RUN_DIR/.progress.tmp" && mv -f "$RUN_DIR/.progress.tmp" "$RUN_DIR/progress.json"
  # 단계가 바뀔 때마다 시각을 남김 (웹이 지난 실행들의 단계별 소요 시간으로 예상 종료 시각을 계산)
  if [[ "$1 ${2:-}" != "${_PROG_KEY:-}" ]]; then _PROG_KEY="$1 ${2:-}"; printf '%s\t%s\t%s\n' "$(date +%s)" "$1" "${2:-}" >>"$RUN_DIR/progress.log"; fi
}
phase_analysis() {  # phase_analysis <회차> — 회차 사이(gNB·UE 정지 상태)에 지금까지의 기록만 변환하고 중간 판정. 시험 트래픽과 겹치지 않음
  (( PHASE_ANALYSIS )) || return 0
  local t0=$SECONDS
  progress analyzing "$1"
  log "$1 회차 중간 분석 (기록 변환·판정, 다음 회차는 끝난 뒤 시작)"
  ( cmd_post "$RUN_DIR"; SUMMARY_PHASES="$PROGRESS_DONE" SUMMARY_PARTIAL="${PROGRESS_DONE# } 회차까지" cmd_summary "$RUN_DIR" ) >>"$RUN_DIR/phase_analysis.log" 2>&1 \
    || log "[경고] 중간 분석 실패 → phase_analysis.log (시험은 계속)"
  log "$1 회차 중간 분석 끝 ($((SECONDS - t0)) s) → bl_dash.json 갱신"
}

in_list() {  # in_list <n> <"all" | "1 5 10">
  [[ "$2" == "all" ]] && return 0
  local x; for x in $2; do [[ "$x" == "$1" ]] && return 0; done; return 1
}

t_opts() {  # t_opts <port>
  (( USE_T )) && printf -- '--T_stdout 2 --T_port %s' "$1"
}

start_record() {  # start_record <port> <out.raw>  — 대상이 포트를 열 때까지 재시도
  local port=$1 out=$2 i pid
  for i in $(seq 1 30); do
    # shellcheck disable=SC2086
    "$RECORD" -d "$T_DB" -ip 127.0.0.1 -p "$port" -o "$out" $RECORD_EXTRA >"$out.log" 2>&1 &
    pid=$!
    sleep 1
    if kill -0 "$pid" 2>/dev/null; then echo "$pid"; return 0; fi
  done
  return 1
}

stop_pid() {  # stop_pid <pid> <signal> <timeout>
  local pid=$1 sig=${2:-INT} to=${3:-10} i
  kill -0 "$pid" 2>/dev/null || return 0
  kill -s "$sig" "$pid" 2>/dev/null
  for i in $(seq 1 $((to * 5))); do kill -0 "$pid" 2>/dev/null || return 0; sleep 0.2; done
  kill -9 "$pid" 2>/dev/null; return 1
}

cleanup() {
  local p
  for p in "${PIDS[@]+"${PIDS[@]}"}"; do stop_pid "$p" INT 5 >/dev/null; done
  [[ -n "${RUN_DIR:-}" && -d "$RUN_DIR" ]] && chown -R "$REAL_USER": "$RUN_DIR" 2>/dev/null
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

cnt() { local c; c=$(grep -c -- "$2" "$1" 2>/dev/null); echo "${c:-0}"; }
ts_of() { grep -m1 -- "$2" "$1" 2>/dev/null | awk '{print $1}'; }   # 로그 첫 칼럼 타임스탬프

# 실제 사용한 구성 파일 요약 (rfsim 옵션·채널 모델·잡음) — 묶음만으로 시험 조건을 확인하기 위함
#   conf_summary <gnb.conf> [<원래 경로>]  → 표준출력 여러 줄, 첫 줄이 한 줄 요약
conf_summary() {
  local f=$1 src=${2:-$1} opt chan model typ noise ploss sha bad
  [[ -f $f ]] || { echo "[구성] gNB conf 없음 ($src)"; return 1; }
  sha=$(sha256sum "$f" | cut -c1-12)
  opt=$(grep -m1 -E '^[[:space:]]*options[[:space:]]*=' "$f" | sed -E 's/^[[:space:]]*options[[:space:]]*=[[:space:]]*//; s/;.*//')
  chan="chanmod 없음 (무잡음)"
  if grep -q '"chanmod"' <<<"$opt"; then
    model=$(grep -m1 -E 'model_name[[:space:]]*=' "$f" | sed -E 's/.*=[[:space:]]*"([^"]*)".*/\1/')
    typ=$(grep -m1 -E '^[[:space:]]*type[[:space:]]*=' "$f" | sed -E 's/.*=[[:space:]]*"([^"]*)".*/\1/')
    noise=$(grep -m1 -E 'noise_power_dB[[:space:]]*=' "$f" | sed -E 's/.*=[[:space:]]*([-0-9.]+).*/\1/')
    ploss=$(grep -m1 -E 'ploss_dB[[:space:]]*=' "$f" | sed -E 's/.*=[[:space:]]*([-0-9.]+).*/\1/')
    chan="chanmod ${model:-?} ${typ:-?} noise_power_dB=${noise:-미지정} ploss_dB=${ploss:-미지정}"
    grep -q -E '^[[:space:]]*channelmod[[:space:]]*=' "$f" || chan="$chan [경고: channelmod 블록 없음]"
  fi
  echo "[구성] gNB conf $(basename "$src") sha256:$sha, rfsim options=${opt:-()}, $chan"
  # 대소문자만 다른 키는 libconfig가 오류 없이 무시하므로 따로 경고
  bad=$(grep -n -i -E '^[[:space:]]*(noise_power_db|ploss_db)[[:space:]]*=' "$f" | grep -v -E 'noise_power_dB|ploss_dB')
  [[ -n $bad ]] && echo "[구성 경고] 키 이름 대소문자 불일치(무시됨): $(tr '\n\t' '  ' <<<"$bad" | tr -s ' ')"
  grep -q '^[[:space:]]*@include' "$f" && echo "[구성 경고] @include 사용: 포함 파일 내용은 이 요약에 없음 ($(grep -m1 '^[[:space:]]*@include' "$f" | tr -s ' \t' ' '))"
  return 0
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

cn5g_copy() {  # cn5g_copy <대상 디렉터리> — CN5G_DIR의 compose와 그것이 ./로 참조하는 파일을 상대 경로 그대로 복사
  local dst=$1 cn=$CN5G_DIR/$CN5G_COMPOSE src
  [[ -f $cn ]] || return 1
  mkdir -p "$dst"; cp "$cn" "$dst/docker-compose.yaml"
  while read -r src; do
    [[ -e $CN5G_DIR/$src ]] || { log "[경고] compose가 참조하는 파일 없음: $CN5G_DIR/$src"; continue; }
    mkdir -p "$dst/$(dirname "$src")"; cp -a "$CN5G_DIR/$src" "$dst/$src"
  done < <(grep -oE '^[[:space:]]*-[[:space:]]*\./[^:]+' "$cn" | sed -E 's/^[[:space:]]*-[[:space:]]*\.\///' | sort -u)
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


# ============================== check ========================================
cmd_check() {
  need_root
  local out=$OUT_ROOT/check_$(date +%Y%m%d_%H%M%S).txt f t; mkdir -p "$OUT_ROOT"
  [[ -t 1 ]] && PAINT_TTY=1   # 색 여부는 파이프 전에 (check_paint는 파이프 안에서 돎)
  ue_help   # softmodem --help는 점검 출력 파이프가 열리기 전에 한 번 (파이프 안에서 실행 파일을 띄우지 않음)
  local GNB_HELP_TXT=""; (( USE_T )) && GNB_HELP_TXT=$(timeout -k 2 20 "$BUILD_DIR/nr-softmodem" --help </dev/null 2>&1)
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
    for f in "$GNB_CONF" "$UE_CONF" "$T_DB"; do [[ -f $f ]] && echo "OK  $f" || echo "MISSING  $f"; done
    if [[ -n $UECAP_FILE ]]; then [[ -f $UECAP_FILE ]] && echo "OK  $UECAP_FILE" || echo "확인 필요  $UECAP_FILE 없음 → UE 내부 기본 capability(band 1)로 접속"; fi
    echo; echo "== 시험용 훅"
    # 훅 = 커밋하지 않은 변경에서 더한 표지 줄 (NT NTN-DIAG, RC REDCAP-DIAG) (git diff HEAD). 커밋 자체에 든 줄은 따로 알림 (훅 도구로 빼지 못함)
    local nd nc
    nd=$(git -C "$OAI_DIR" diff --no-color --no-ext-diff HEAD -U0 -- '*.c' '*.h' 2>/dev/null | grep -E '^\+[^+]|^\+$' | grep -cE '\b[A-Z][A-Z0-9]*-DIAG\b')
    nc=$(git -C "$OAI_DIR" grep -cE '\b[A-Z][A-Z0-9]*-DIAG\b' HEAD -- '*.c' '*.h' 2>/dev/null | awk -F: '{s+=$NF} END{print s+0}')
    if (( nd )); then echo "확인 필요  OAI 소스에 시험용 훅(표지 …-DIAG) ${nd}줄 → 베이스라인은 훅 없는 빌드 기준 (훅 모두 빼기 뒤 다시 빌드 권장)"
    else echo "OK  OAI 소스에 시험용 훅 없음 (베이스라인 기준 빌드)"; fi
    (( nc )) && echo "확인 필요  지금 커밋(HEAD) 자체에 표지(…-DIAG) 줄 ${nc}개 → 훅 도구로 빼지 못함 (그 커밋이 시험용 수정을 포함한 것인지 확인)"
    echo; echo "== BL 설정 ($(basename "$GNB_CONF")·$(basename "$UE_CONF"))"
    echo "-- 구성"
    local imsi; imsi=$(conf_imsi "$UE_CONF")
    echo "  gNB      $(basename "$GNB_CONF") (sha256 $(sha256sum "$GNB_CONF" 2>/dev/null | cut -c1-12))"
    echo "  UE       $(basename "$UE_CONF") (IMSI ${imsi:-?}) · uecap $( [[ -n $UECAP_FILE && -f $UECAP_FILE ]] && basename "$UECAP_FILE" || echo '없음 (band 1 기본값)')"
    echo "  UE 옵션  $UE_OPTS"
    echo "  회차     $CYCLES회 (b1 debug $( (( DEBUG_FIRST )) && echo 1회 || echo 없음) → b2 info), 데이터 회차: ${DATA_CYCLES:-없음} ($IPERF_PROTO $IPERF_UDP_BW × ${IPERF_TIME}s, ping $PING_COUNT)"
    conf_summary "$GNB_CONF" | while IFS= read -r l; do
      case $l in
        "[구성 경고]"*) echo "확인 필요  ${l#\[구성 경고\] }" ;;
        *"chanmod 없음 (무잡음)"*) echo "OK  ${l#\[구성\] }" ;;
        *) echo "확인 필요  ${l#\[구성\] } → 베이스라인은 무잡음(chanmod 없음)이 기본" ;;
      esac
    done
    grep -q -E "^[[:space:]]*log_config" "$GNB_CONF" 2>/dev/null && echo "OK  gnb.conf log_config 블록 있음 (GNB_EXTRA로 덮어쓸 수 있음)" || echo "NA  gnb.conf에 log_config 블록 없음 (명령행 LOG_OPTS·DEBUG_OPTS만 씀)"
    echo "-- 로그 컴포넌트 (DEBUG_OPTS: BL-07 RLC·PDCP debug 줄)"
    for t in $(grep -oE 'log_config\.[a-z_]+_log_level' <<<"$DEBUG_OPTS" | sed -E 's/log_config\.//; s/_log_level//' | sort -u); do
      grep -qiE "COMP_DEF\(($t|NR_$t)," "$OAI_DIR/common/utils/LOG/log.h" 2>/dev/null && echo "OK  로그 컴포넌트 $t" || echo "확인 필요  로그 컴포넌트 $t 정의를 찾지 못함 → BL-07 debug 줄 0건일 수 있음"
    done
    ue_help
    for o in $UE_OPTS; do
      [[ $o == --* ]] || continue
      grep -q -- "${o#--}" <<<"$UE_HELP_TXT" && echo "OK  nr-uesoftmodem 옵션 $o" || echo "MISSING  nr-uesoftmodem 옵션 $o (UE_OPTS 확인)"
    done
    if (( USE_T )); then
      grep -q -- "T_stdout" <<<"$UE_HELP_TXT$GNB_HELP_TXT" \
        && echo "OK  softmodem T 옵션 (--T_stdout·--T_port)" || echo "MISSING  softmodem T 옵션 → T_TRACER로 다시 빌드하거나 USE_T=0"
    fi
    echo; echo "== CN5G"
    echo "compose: $(cn5g_compose_file)"
    cn5g_ready && echo "OK  코어망 준비됨 (AMF 실행, mysql·$DN_CONTAINER healthy)" || echo "MISSING  코어망 준비 안 됨 → sudo $0 cn5g up"
    local q
    if [[ -n $imsi ]]; then
      q=$(docker exec "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_PASS" oai_db -N -e \
        "SELECT a.ueid, (s.ueid IS NOT NULL) FROM AuthenticationSubscription a LEFT JOIN SessionManagementSubscriptionData s ON a.ueid=s.ueid WHERE a.ueid='$imsi';" 2>/dev/null)
      if [[ $? != 0 ]]; then echo "확인 필요  가입자 조회 실패 (MYSQL_CONTAINER·MYSQL_PASS 확인)"
      else
        case $(awk '{print $2}' <<<"$q") in
          1) echo "OK  가입자 $imsi (세션데이터 있음)" ;;
          0) echo "MISSING  가입자 $imsi 세션데이터 없음 → PDU 세션 실패 (SessionManagementSubscriptionData)" ;;
          *) echo "MISSING  가입자 $imsi 없음 → 등록 실패 (AuthenticationSubscription)" ;;
        esac
      fi
    fi
    if docker exec "$DN_CONTAINER" sh -c 'command -v iperf3' >/dev/null 2>&1; then echo "OK  iperf3 in $DN_CONTAINER"
    elif [[ -n $DATA_CYCLES ]]; then echo "MISSING  iperf3 in $DN_CONTAINER (데이터 회차 ${DATA_CYCLES})"
    else echo "NA  iperf3 in $DN_CONTAINER (DATA_CYCLES 비어 있음)"; fi
    ip link show "$CN_IF" >/dev/null 2>&1 && echo "OK  interface $CN_IF" || echo "MISSING  interface $CN_IF (CN_IF 확인: ip -br link)"
    echo; echo "== 도구"
    for t in record replay textlog macpdu2wireshark; do [[ -x $TRACER_DIR/$t ]] && echo "OK  T-tracer $t" || echo "MISSING  $t (cd $TRACER_DIR && make)"; done
    for t in tcpdump iperf3 python3; do command -v $t >/dev/null && echo "OK  $t" || echo "MISSING  $t"; done
    if command -v tshark >/dev/null; then
      tshark -G heuristic-decodes 2>/dev/null | grep -q "$WS_HEUR" && echo "OK  tshark ($WS_HEUR 휴리스틱)" || echo "확인 필요  tshark에 $WS_HEUR 휴리스틱 없음 → RRC 디코딩(BL-01·02·04·06) 실패 가능"
    else echo "MISSING  tshark → RRC 디코딩 없음, BL-01·02·04·06 판정 불가 (sudo apt install tshark)"; fi
  } | tee "$out" | check_paint
  chown "$REAL_USER": "$out" 2>/dev/null
  check_summary "$out"
  echo; echo "저장: $out (색 없음)"
}

# =============================== run =========================================
# =============================== run =========================================
run_data() {  # run_data <tag> <ue_ip>  → data.csv 한 줄
  local tag=$1 ip=$2 p
  p=$RUN_DIR/data_${tag}_ping.txt
  log "  ping ${PING_COUNT}회 (약 $(( PING_COUNT / 5 )) s)"
  ping -I "$UE_TUN" -c "$PING_COUNT" -i 0.2 "$DN_IP" >"$p" 2>&1
  local ploss pavg
  ploss=$(grep -oE '[0-9.]+% packet loss' "$p" | cut -d% -f1); ploss=${ploss:-NA}
  pavg=$(grep -oE '= [0-9.]+/[0-9.]+' "$p" | cut -d/ -f2); pavg=${pavg:-NA}
  if ! command -v iperf3 >/dev/null; then
    log "  [경고] 호스트에 iperf3 없음 → ping만 수행 (sudo apt install iperf3)"
    echo "$tag,$ploss,$pavg,NA,NA,NA,NA,NA,NA,NA,NA,NA,NA,NA,NA" >>"$RUN_DIR/$DATA_CSV"; return
  fi
  # iperf3 서버는 한 번에 한 시험만 받으므로, 직전 시험 정리 전에 붙으면 "server is busy"로 실패할 수 있음
  iperf_try() {  # iperf_try <out.json> [iperf3 옵션...]
    local out=$1 i; shift
    for i in 1 2 3; do
      # 서버 무응답 등으로 멈추지 않도록 시험 시간 + 30 s에서 강제 종료
      timeout $(( IPERF_TIME + 30 )) iperf3 -c "$DN_IP" -B "$ip" -t "$IPERF_TIME" -J "$@" >"$out" 2>&1
      [[ $? -eq 124 ]] && echo '{"error": "timeout"}' >>"$out"
      grep -q '"error"' "$out" || { sleep 2; return 0; }
      log "  iperf 재시도 $i ($(grep -o '"error":[^,}]*' "$out" | head -1))"
      sleep 3
    done
  }
  local B=$RUN_DIR/data_${tag}_iperf
  # 시험 구간 표시: OAI 로그 타임스탬프와 같은 시계(/proc/uptime)로 시작·끝 기록 → rfsim 배속 환산용
  mark() { echo "$1 $(cut -d' ' -f1 /proc/uptime)" >>"$RUN_DIR/data_${tag}_marks.txt"; }
  if [[ $IPERF_PROTO == udp || $IPERF_PROTO == both ]]; then
    log "  iperf UDP ${IPERF_UDP_BW} UL·DL 각 ${IPERF_TIME} s"
    mark udp_ul_start; iperf_try "${B}_ul.json" -u -b "$IPERF_UDP_BW"; mark udp_ul_end
    mark udp_dl_start; iperf_try "${B}_dl.json" -u -b "$IPERF_UDP_BW" -R; mark udp_dl_end
  fi
  if [[ $IPERF_PROTO == tcp || $IPERF_PROTO == both ]]; then
    log "  iperf TCP UL·DL 각 ${IPERF_TIME} s"
    mark tcp_ul_start; iperf_try "${B}_tcp_ul.json"; mark tcp_ul_end
    mark tcp_dl_start; iperf_try "${B}_tcp_dl.json" -R --get-server-output; mark tcp_dl_end
  fi
  # 결과 집계 + rfsim 배속 환산 (시험 구간 marks 동안의 gNB Frame.Slot 앵커로 배속 계산)
  local res r disp
  res=$(python3 - "$B" "$RUN_DIR/data_${tag}_marks.txt" "$GNB_LOG" <<'PY'
import json, sys, re, statistics as st
B, MK, GL = sys.argv[1:4]
marks = {}
try:
    for l in open(MK):
        k, v = l.split(); marks[k] = float(v)
except Exception: pass
A = []; off = 0; prev = None
try:
    for l in open(GL, errors='replace'):
        m = re.match(r'(\d+\.\d+) \[NR_MAC\] I Frame\.Slot (\d+)\.(\d+)', l)
        if m:
            fr = int(m.group(2))
            if prev is not None and fr < prev: off += 1024
            prev = fr; A.append((float(m.group(1)), fr + off))
except Exception: pass
def speed(key):
    t0, t1 = marks.get(key + '_start'), marks.get(key + '_end')
    if t0 is None or t1 is None: return None
    seg = [(A[i][1] - A[i-1][1]) * 0.01 / (A[i][0] - A[i-1][0]) for i in range(1, len(A)) if t0 <= A[i][0] <= t1 and A[i][0] > A[i-1][0]]
    return st.median(seg) if seg else None
csv_ = []; disp = []
def add(name, key, mbps, extra, extra_name):
    sp = speed(key)
    csv_.extend([mbps, extra, "%.2f" % sp if sp else "NA"])
    if mbps == "NA": disp.append(f"{name} NA"); return
    air = f" → 무선 {float(mbps)/sp:.2f} Mbps (배속 {sp:.1f}x)" if sp else ""
    ex = f"손실 {extra}%" if extra_name == "손실" else f"{extra_name} {extra}"
    disp.append(f"{name} {float(mbps):.1f} Mbps wall, {ex}{air}")
for name, suf, key in (("UDP UL", "_ul.json", "udp_ul"), ("UDP DL", "_dl.json", "udp_dl")):
    try:
        s = json.load(open(B + suf))["end"]["sum"]; add(name, key, "%.3f" % (s["bits_per_second"] / 1e6), "%.3f" % s["lost_percent"], "손실")
    except Exception: add(name, key, "NA", "NA", "")
for name, suf, key in (("TCP UL", "_tcp_ul.json", "tcp_ul"), ("TCP DL", "_tcp_dl.json", "tcp_dl")):
    try:
        e = json.load(open(B + suf))["end"]; add(name, key, "%.3f" % (e["sum_received"]["bits_per_second"] / 1e6), str(e["sum_sent"].get("retransmits", "NA")), "TCP 재전송")
    except Exception: add(name, key, "NA", "NA", "")
print(",".join(csv_)); print(" | ".join(disp))
PY
)
  r=$(sed -n 1p <<<"$res"); disp=$(sed -n 2p <<<"$res")
  echo "$tag,$ploss,$pavg,$r" >>"$RUN_DIR/$DATA_CSV"
  log "  data: ping loss ${ploss}% avg ${pavg} ms (wall)"
  local x; IFS='|' read -ra x <<<"$disp"; for d in "${x[@]}"; do log "   ${d# }"; done
}

CYC_PFX=c; CYC_CSV=cycles.csv; DATA_CSV=data.csv; FORCE_DATA=0   # b3는 s01…, cycles_sec.csv·data_sec.csv, 매 회차 데이터
cn_guard() {  # cn_guard <위치> — 코어망 컨테이너가 모두 살아 있는지 확인, 죽은 것은 compose up으로 살리고 run.env에 cn_event로 남김 (common/cn_check.sh)
  local out rc
  out=$(bash "${SCRIPT_DIR%/*}/common/cn_check.sh" "${AMF_CONTAINER:-oai-amf}" --fix "$(cn5g_compose_file)" --state "$RUN_DIR/.cn_state" 2>&1); rc=$?
  [[ $rc == 0 && $out == 정상* ]] && return 0
  while IFS= read -r l; do log "[코어망] $1 전: $l"; done <<<"$out"
  echo "cn_event=$1 rc=$rc $(tr '\n' ' ' <<<"$out" | cut -c1-300)" >>"$RUN_DIR/run.env"
  (( rc < 2 )) || die "코어망 이상, 자동 복구 실패 ($1 전): sudo $0 cn5g status 로 확인"
}
run_cycle() {  # run_cycle <n> [UE 추가 옵션]
  local n=$1 tag uelog upid rpid="" t0 t_ip="" ip="" ok=0 rel=0
  tag=$(printf '%s%02d' "$CYC_PFX" "$n"); uelog=$RUN_DIR/ue_$tag.log
  cn_guard "$tag"
  local add0 rm0 gl0
  gl0=$(wc -l <"$GNB_LOG" 2>/dev/null || echo 0)
  add0=$(cnt "$GNB_LOG" "Adding new UE context"); rm0=$(cnt "$GNB_LOG" "Remove UE context")

  log "[$tag] UE 기동"
  t0=$(now)
  # shellcheck disable=SC2046,SC2086
  "$BUILD_DIR/nr-uesoftmodem" -O "$UE_CONF" --rfsim --rfsimulator.serveraddr 127.0.0.1 \
    $UE_OPTS ${UECAP_FILE:+$( [[ -f $UECAP_FILE ]] && printf -- '--uecap_file %s' "$UECAP_FILE")} \
    $(t_opts "$UE_T_PORT") $LOG_OPTS $UE_EXTRA ${2:-} >"$uelog" 2>&1 &
  upid=$!; PIDS+=("$upid")
  if (( USE_T )); then
    rpid=$(start_record "$UE_T_PORT" "$RUN_DIR/ue_$tag.raw") || log_once ue_trec "  [경고] UE T record 연결 실패"
    [[ -n $rpid ]] && PIDS+=("$rpid")
  fi

  # 접속 완료 = UE 로그에 TUN 활성 + 인터페이스에 IPv4
  local end=$(( $(date +%s) + ATTACH_TIMEOUT ))
  while (( $(date +%s) < end )); do
    kill -0 "$upid" 2>/dev/null || { log "  UE 프로세스 종료됨"; break; }
    if grep -q -E "bringing TUN $UE_TUN up|TUN Interface $UE_TUN successfully configured" "$uelog" 2>/dev/null; then
      ip=$(ip -4 -o addr show "$UE_TUN" 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
      [[ -n $ip ]] && { ok=1; t_ip=$(now); break; }
    fi
    sleep 0.2
  done
  if (( ok )); then log "  접속 성공 ip=$ip ($(sub "$t0" "$t_ip") s)"
  elif kill -0 "$upid" 2>/dev/null; then log "  접속 실패 (timeout ${ATTACH_TIMEOUT}s)"
  else log "  접속 실패 (UE 프로세스 종료, $(sub "$t0" "$(now)") s)"; fi

  if (( ok )) && { (( FORCE_DATA )) || in_list "$n" "$DATA_CYCLES"; }; then run_data "$tag" "$ip"; fi
  (( ok )) && sleep "$HOLD_SEC"

  # 해제: SIGINT → UE 주도 Deregistration → gNB context 삭제 확인
  local t_rel t_rm=""
  t_rel=$(now)
  stop_pid "$upid" INT 15 || log_once ue_kill "  [경고] UE가 SIGINT로 끝나지 않아 KILL"
  if (( ok )); then
    if wait_log "$GNB_LOG" "Remove UE context" "$RELEASE_TIMEOUT" $((rm0 + 1)); then
      rel=1; t_rm=$(now)
    fi
  fi
  [[ -n $rpid ]] && stop_pid "$rpid" INT 5 >/dev/null

  # 회차 지표 (UE 로그 기준, 시각은 UE 로그 wall 타임스탬프)
  local s_srch s_sync s_ra s_tun ra_try cr_fail t300 sync_fail
  s_srch=$(ts_of "$uelog" "Starting cell search"); s_sync=$(ts_of "$uelog" "Initial sync successful")
  s_ra=$(ts_of "$uelog" "RA procedure succeeded"); s_tun=$(ts_of "$uelog" "bringing TUN\|TUN Interface .* successfully configured")
  ra_try=$(cnt "$uelog" "Initialization of 4-Step CBRA"); cr_fail=$(cnt "$uelog" "Contention resolution failed")
  t300=$(cnt "$uelog" "T300 expired"); sync_fail=$(cnt "$uelog" "synch Failed")
  d() { [[ -n $1 && -n $2 ]] && sub "$1" "$2" || echo NA; }
  local add1 rm1
  add1=$(cnt "$GNB_LOG" "Adding new UE context"); rm1=$(cnt "$GNB_LOG" "Remove UE context")
  # HARQ: 이번 회차에 생성된 RNTI의 gNB 통계 마지막 값 (dlsch/ulsch_rounds 1차/2차/3차/4차, errors)
  local harq
  harq=$(tail -n +"$((gl0 + 1))" "$GNB_LOG" | python3 -c '
import sys, re
rnti = None; last = {}
for l in sys.stdin:
    m = re.search(r"Adding new UE context with RNTI 0x([0-9a-f]+)", l)
    if m and rnti is None: rnti = m.group(1)
    m = re.search(r"UE ([0-9a-f]+): (dlsch|ulsch)_rounds (\d+)/(\d+)/(\d+)/(\d+), (?:dlsch|ulsch)_errors (\d+)", l)
    if m and m.group(1) == rnti: last[m.group(2)] = [int(x) for x in m.group(3, 4, 5, 6, 7)]
out = []
for k in ("dlsch", "ulsch"):
    v = last.get(k)
    out += [str(v[0]), str(v[1] + v[2] + v[3]), str(v[4])] if v else ["NA", "NA", "NA"]
print(",".join(out))')
  local hv; IFS=, read -ra hv <<<"$harq"
  log "  HARQ: DL 1차 ${hv[0]} / 재전송 ${hv[1]} / 오류 ${hv[2]} | UL 1차 ${hv[3]} / 재전송 ${hv[4]} / 오류 ${hv[5]}  (gNB 통계 마지막 값)"
  echo "$tag,$ok,$rel,$( (( ok )) && sub "$t0" "$t_ip" || echo NA),$( [[ -n $t_rm ]] && sub "$t_rel" "$t_rm" || echo NA),$(d "$s_srch" "$s_sync"),$(d "$s_sync" "$s_ra"),$(d "$s_ra" "$s_tun"),$ra_try,$cr_fail,$t300,$sync_fail,$((add1 - add0)),$((rm1 - rm0)),$ip,$harq" \
    >>"$RUN_DIR/$CYC_CSV"
}

GPID=""; GREC=""; GNB_LOG=""; GNB_NAME=""
start_gnb() {  # start_gnb <이름> <추가 옵션> [conf]  → $RUN_DIR/<이름>.log, .raw
  local name=$1 extra=$2 conf=${3:-$GNB_CONF}
  GNB_NAME=$name; GNB_LOG=$RUN_DIR/$name.log
  log "gNB 기동 ($name, $(basename "$conf")${extra:+, $extra})"
  # shellcheck disable=SC2046,SC2086
  "$BUILD_DIR/nr-softmodem" -O "$conf" --rfsim $(t_opts "$GNB_T_PORT") $LOG_OPTS $extra >"$GNB_LOG" 2>&1 &
  GPID=$!; PIDS+=("$GPID"); GREC=""
  if (( USE_T )); then
    GREC=$(start_record "$GNB_T_PORT" "$RUN_DIR/$name.raw") || die "gNB T record 연결 실패"
    PIDS+=("$GREC")
  fi
  wait_log "$GNB_LOG" "Received NGSetupResponse" "$GNB_READY_TIMEOUT" || die "NGSetup 실패 (5GC 상태 확인, $GNB_LOG)"
  log "gNB 준비 완료 (NGSetup)"
  sleep 2
}
stop_gnb() {
  log "gNB 정지"
  stop_pid "$GPID" INT 20 >/dev/null
  [[ -n $GREC ]] && stop_pid "$GREC" INT 5 >/dev/null
  sleep 3   # SCTP 정리, rfsim 포트 해제 대기
  local f; for f in "$RUN_DIR"/nr*_stats.log; do [[ -f $f ]] && mv "$f" "$RUN_DIR/${GNB_NAME}_$(basename "$f")"; done
}
make_sec_conf() {  # make_sec_conf <원본 gnb.conf> <출력> — security 블록의 알고리즘만 SEC_CIPHER·SEC_INTEGRITY로 (DRB 암호화 켬)
  python3 - "$1" "$2" "$SEC_CIPHER" "$SEC_INTEGRITY" <<'PY_SEC' || return 1
import re, sys
src, out, ci, ii = sys.argv[1:5]
t = open(src).read()
m = re.search(r'(?ms)^security\s*=\s*\{.*?^\};', t)
blk = (f'security = {{\n  ciphering_algorithms = ( "{ci}", "nea0" );\n  integrity_algorithms = ( "{ii}", "nia0" );\n'
       f'  drb_ciphering = "yes";\n  drb_integrity = "no";\n}};')
note = f'# [b3] baseline_test.sh가 {src.rsplit("/", 1)[-1]}에서 만듦: security 알고리즘만 {ci}/{ii}로 (나머지는 원본과 같음)\n'
if m:
    b = m.group(0)
    b = re.sub(r'ciphering_algorithms\s*=\s*\([^)]*\);', f'ciphering_algorithms = ( "{ci}", "nea0" );', b)
    b = re.sub(r'integrity_algorithms\s*=\s*\([^)]*\);', f'integrity_algorithms = ( "{ii}", "nia0" );', b)
    b = re.sub(r'drb_ciphering\s*=\s*"\w+";', 'drb_ciphering = "yes";', b)
    if 'ciphering_algorithms' not in b: b = blk
    t = t[:m.start()] + note + b + t[m.end():]
else:
    t = t.rstrip() + '\n\n' + note + blk + '\n'
open(out, 'w').write(t)
PY_SEC
  grep -qE "ciphering_algorithms *= *\( *\"$SEC_CIPHER\"" "$2"
}
extract_bl07() {  # 1회차 debug 로그에서 RLC·PDCP 개체 생성·설정 줄 추출 → bl07_entity.txt
  local out=$RUN_DIR/bl07_entity.txt f n
  {
    for f in "$GNB_LOG" "$RUN_DIR/ue_c01.log"; do
      n=$(grep -c -E "\[(PDCP|RLC|NR_PDCP|NR_RLC)\] +D " "$f" 2>/dev/null); n=${n:-0}
      echo "== $(basename "$f")  (PDCP/RLC debug 줄 $n)"
      grep -n -i -E "\[(PDCP|RLC|NR_PDCP|NR_RLC|SDAP)\]" "$f" 2>/dev/null \
        | grep -i -E "add|creat|new|config|sn[_ -]?(size|len|field)|window|t[_-]?reorder|t[_-]?reassembly|t[_-]?poll|poll|status|discard|max[_-]?retx|drb|srb" \
        | head -200
      echo
    done
  } >"$out"
  local dn; dn=$(grep -c -E "\[(PDCP|RLC|NR_PDCP|NR_RLC)\] +D " "$GNB_LOG" 2>/dev/null); dn=${dn:-0}
  if (( dn == 0 )); then
    log "[경고] gNB 로그에 PDCP/RLC debug 줄 없음 → DEBUG_OPTS 이름 확인 필요"
  fi
  log "BL-07 추출: $out ($(wc -l <"$out") 줄)"
}

cmd_run() {
  need_root
  [[ -x $BUILD_DIR/nr-softmodem && -x $BUILD_DIR/nr-uesoftmodem ]] || die "softmodem 바이너리 없음: $BUILD_DIR"
  (( USE_T )) && { [[ -x $RECORD ]] || die "record 없음: $RECORD (cd $TRACER_DIR && make)"; }
  for f in "$GNB_CONF" "$UE_CONF"; do [[ -f $f ]] || die "파일 없음: $f"; done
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
  RUN_DIR=$OUT_ROOT/bl_$(date +%Y%m%d_%H%M%S); mkdir -p "$RUN_DIR"
  cd "$RUN_DIR" || die "cd 실패: $RUN_DIR"   # OAI가 쓰는 nr*_stats.log가 결과 디렉터리에 남도록
  # 비대화형 bash는 백그라운드 프로세스의 SIGINT를 무시시키므로, 작업 제어를 켜서
  # softmodem이 SIGINT(정상 종료·Deregistration)를 받을 수 있게 한다
  set -m
  trap 'cleanup; [[ ${RUN_FINISHED:-0} == 1 ]] || progress stopped "" "중지됨"' EXIT
  trap 'exit 130' INT TERM
  local phases="b2"; (( DEBUG_FIRST )) && phases="b1 b2"
  (( CYCLES == 1 && DEBUG_FIRST )) && phases="b1"
  (( SEC_CYCLES > 0 )) && phases+=" b3"
  PROGRESS_PHASES=$phases

  # 재현용 기록
  { echo "date=$(date -Is)"; echo "oai=$(git -C "$OAI_DIR" log -1 --oneline 2>/dev/null)"
    echo "oai_tag=$(git -C "$OAI_DIR" describe --tags --always 2>/dev/null)"   # 태그 이름 (태그 뒤 커밋이 있으면 태그-N-g해시)
    echo "oai_dirty=$(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)"
    echo "oai_desc=OAI $(git -C "$OAI_DIR" log -1 --format=%h 2>/dev/null) 수정 파일 $(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)개"
    echo "phases=$phases"
    for v in GNB_CONF UE_CONF UE_OPTS LOG_OPTS GNB_EXTRA UE_EXTRA USE_T CYCLES ATTACH_TIMEOUT RELEASE_TIMEOUT \
             HOLD_SEC IDLE_GAP DATA_CYCLES DN_IP PING_COUNT IPERF_TIME IPERF_UDP_BW IPERF_PROTO CLEAN_RAW CN_IF DEBUG_FIRST DEBUG_OPTS RECORD_EXTRA UECAP_FILE \
             SEC_CYCLES SEC_CIPHER SEC_INTEGRITY; do
      printf '%s=%q\n' "$v" "${!v}"; done; } >"$RUN_DIR/run.env"
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" suite "$SCRIPT_DIR/$(basename "$0")" >>"$RUN_DIR/run.env"   # 시험 묶음의 판 (compare_runs.py가 비교)
  bash "${SCRIPT_DIR%/*}/common/cn_rev.sh" "${AMF_CONTAINER:-oai-amf}" >>"$RUN_DIR/run.env" 2>/dev/null || true   # 코어망 이미지 (docker pull로 바뀌면 compare_runs.py가 경고)
  git -C "$OAI_DIR" diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ HEAD >"$RUN_DIR/oai.diff" 2>/dev/null   # 기록만 (대시보드 '코드 수정' 표)
  python3 "${SCRIPT_DIR%/*}/common/hook_meta.py" "${SCRIPT_DIR%/*}" "$RUN_DIR/hook_meta.json" 2>/dev/null || true   # 훅 패치 제목 (대시보드 코드 수정 표 내용 칸)
  # 실제 사용한 구성을 고정 이름(gnb.conf, ue.conf)으로 보관, 원래 경로는 run.env의 GNB_CONF/UE_CONF
  cp "$GNB_CONF" "$RUN_DIR/gnb.conf" || die "gNB 구성 복사 실패: $GNB_CONF"
  cp "$UE_CONF" "$RUN_DIR/ue.conf"   || die "UE 구성 복사 실패: $UE_CONF"
  { echo "gnb_conf_sha256=$(sha256sum "$GNB_CONF" | cut -d' ' -f1)"
    echo "ue_conf_sha256=$(sha256sum "$UE_CONF" | cut -d' ' -f1)"; } >>"$RUN_DIR/run.env"
  conf_summary "$RUN_DIR/gnb.conf" "$GNB_CONF" >"$RUN_DIR/conf_summary.txt"
  while IFS= read -r l; do log "$l"; done <"$RUN_DIR/conf_summary.txt"
  if [[ -n $UECAP_FILE ]]; then
    if [[ -f $UECAP_FILE ]]; then cp "$UECAP_FILE" "$RUN_DIR/"; log "UE capability: $UECAP_FILE"
    else log "[경고] UECAP_FILE 없음($UECAP_FILE) → UE 내부 기본 capability(band 1) 사용"; fi
  fi
  echo "cycle,attach_ok,release_ok,attach_s,release_s,search_to_sync_s,sync_to_ra_s,ra_to_tun_s,ra_attempts,cr_failures,t300_expiry,sync_failures,gnb_ctx_added,gnb_ctx_removed,ue_ip,dl_tb,dl_harq_retx,dl_errors,ul_tb,ul_harq_retx,ul_errors" >"$RUN_DIR/cycles.csv"
  echo "cycle,ping_loss_pct,ping_avg_ms,ul_mbps,ul_loss_pct,ul_speed,dl_mbps,dl_loss_pct,dl_speed,tcp_ul_mbps,tcp_ul_retx,tcp_ul_speed,tcp_dl_mbps,tcp_dl_retx,tcp_dl_speed" >"$RUN_DIR/data.csv"
  log "결과 디렉터리: $RUN_DIR (회차: $phases, 반복 $CYCLES회)"
  progress running "" "준비"

  if (( CAPTURE_PCAP )); then
    tcpdump -i "$CN_IF" -U -w "$RUN_DIR/ngap_gtpu.pcap" 'sctp or udp port 2152' >"$RUN_DIR/tcpdump.log" 2>&1 &
    PIDS+=("$!"); sleep 1
  fi
  if [[ -n $DATA_CYCLES ]] || (( SEC_CYCLES > 0 )); then
    # 서버를 JSON 모드로 새로 띄움 (TCP DL의 송신측 RTT·cwnd를 --get-server-output으로 받기 위함)
    # 이미 떠 있는 서버(텍스트 모드) 정리: pkill이 없는 이미지도 있어 pidof/kill로 대체
    docker exec "$DN_CONTAINER" sh -c 'pkill -x iperf3 2>/dev/null || kill $(pidof iperf3) 2>/dev/null' >/dev/null 2>&1; sleep 1
    docker exec -d "$DN_CONTAINER" iperf3 -s -J >/dev/null 2>&1 || log "[경고] $DN_CONTAINER 에서 iperf3 서버 기동 실패"
  fi

  local n first=1
  if (( DEBUG_FIRST )); then
    # b1: debug 로그로 gNB 기동 → 1회차 → BL-07 추출 → gNB 정지
    progress running b1 "1회차 (debug)"
    start_gnb "gnb_dbg" "$GNB_EXTRA $DEBUG_OPTS"
    run_cycle 1 "$DEBUG_OPTS"
    extract_bl07
    stop_gnb
    PROGRESS_DONE+=" b1"
    (( CYCLES > 1 )) && phase_analysis b1
    sleep "$IDLE_GAP"
    first=2
  fi
  if (( first <= CYCLES )); then
    # b2: info 로그로 gNB 재기동 → 나머지 회차
    start_gnb "gnb" "$GNB_EXTRA"
    for n in $(seq "$first" "$CYCLES"); do
      progress running b2 "$n/$CYCLES회차"
      kill -0 "$GPID" 2>/dev/null || die "gNB가 종료됨 ($GNB_LOG 확인)"
      run_cycle "$n"
      sleep "$IDLE_GAP"
    done
    stop_gnb
    PROGRESS_DONE+=" b2"
  fi
  if (( SEC_CYCLES > 0 )); then
    # b3: 암호화 구성으로 gNB 재기동 → SEC_CYCLES회 접속·데이터 (기록은 cycles_sec.csv·data_sec.csv·sec_gnb.*, b1·b2 판정과 섞이지 않음)
    sleep "$IDLE_GAP"
    if make_sec_conf "$GNB_CONF" "$RUN_DIR/gnb_sec.conf"; then
      echo "cycle,attach_ok,release_ok,attach_s,release_s,search_to_sync_s,sync_to_ra_s,ra_to_tun_s,ra_attempts,cr_failures,t300_expiry,sync_failures,gnb_ctx_added,gnb_ctx_removed,ue_ip,dl_tb,dl_harq_retx,dl_errors,ul_tb,ul_harq_retx,ul_errors" >"$RUN_DIR/cycles_sec.csv"
      head -1 "$RUN_DIR/data.csv" >"$RUN_DIR/data_sec.csv"
      log "b3 암호화 회차: $SEC_CIPHER/$SEC_INTEGRITY, DRB 암호화 켬 (gnb_sec.conf) × ${SEC_CYCLES}회"
      start_gnb "sec_gnb" "$GNB_EXTRA" "$RUN_DIR/gnb_sec.conf"
      CYC_PFX=s; CYC_CSV=cycles_sec.csv; DATA_CSV=data_sec.csv; FORCE_DATA=1
      for n in $(seq 1 "$SEC_CYCLES"); do
        progress running b3 "암호화 $n/$SEC_CYCLES회차"
        kill -0 "$GPID" 2>/dev/null || die "gNB가 종료됨 ($GNB_LOG 확인)"
        run_cycle "$n"
        sleep "$IDLE_GAP"
      done
      CYC_PFX=c; CYC_CSV=cycles.csv; DATA_CSV=data.csv; FORCE_DATA=0
      stop_gnb
      PROGRESS_DONE+=" b3"
    else
      log "[경고] gnb_sec.conf를 만들지 못함 (security 블록 확인) → b3 생략"
    fi
  fi
  log "반복 종료"
  log_once_summary
  cleanup; PIDS=()
  progress post "" "변환·판정·묶음"
  cmd_summary "$RUN_DIR" >/dev/null
  if (( AUTO_BUNDLE )); then
    cmd_post "$RUN_DIR"
    cmd_analyze "$RUN_DIR"   # tshark RRC 디코딩·타이밍·b3 암호화 → 판정 (묶음과 무관하게 항상)
    if (( UPLOAD_BUNDLE )); then cmd_bundle "$RUN_DIR"; else log "업로드 묶음: 만들지 않음 (필요하면 sudo $0 bundle $RUN_DIR)"; fi
  fi
  chown -R "$REAL_USER": "$RUN_DIR" 2>/dev/null
  RUN_FINISHED=1; progress done "" ""
  echo; cat "$RUN_DIR/bl_summary.txt"
  run_hint "$RUN_DIR"
}

run_hint() {  # run_hint <run_dir> — 다음에 할 일
  local d=$1 me="./$(basename "$0")" rel
  rel=$(realpath --relative-to="$ORIG_PWD" "$d" 2>/dev/null || echo "$d")
  echo
  echo "결과: $d"
  echo "  대시보드: test_dashboard.html → [묶음 열기]로 $(basename "$d")_upload.tar.gz 또는 bl_dash.json (웹 화면이면 결과 탭)"
  echo "  베이스라인 대시보드(절차 흐름·RRC 디코딩·타이밍 기준값): 업로드 묶음을 대시보드 스킬에 첨부"
  echo "다시 할 때 ($ORIG_PWD 에서): sudo $me post $rel · sudo $me analyze $rel · $me summary $rel · sudo $me bundle $rel"
}

# ============================== summary ======================================
cmd_summary() {  # summary <결과 디렉터리 또는 풀어 둔 업로드 묶음> — summary.txt(회차 통계) + bl_summary.txt·bl_dash.json(BL 판정)
  need_run_dir summary "${1:-}"
  local dir=${1%/}
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" summ "$SCRIPT_DIR/$(basename "$0")" >"$dir/summary.env" 2>/dev/null || true   # 판정표를 만든 스크립트의 판
  python3 - "$dir" >"$dir/summary.txt" <<'PY'   # 회차 통계 (파일만: 업로드 묶음·베이스라인 대시보드 스킬 입력). 화면에는 BL 결과표만
import csv, statistics as st, sys, os
d = sys.argv[1]
rows = list(csv.DictReader(open(os.path.join(d, "cycles.csv"))))
n = len(rows)
def num(r, k):
    try: return float(r[k])
    except (ValueError, KeyError): return None
def stat(k):
    v = [x for x in (num(r, k) for r in rows) if x is not None]
    if not v: return "NA"
    return f"n={len(v)} 중앙값 {st.median(v):.3f} / 최소 {min(v):.3f} / 최대 {max(v):.3f}"
ok = sum(r["attach_ok"] == "1" for r in rows)
rel = sum(r["release_ok"] == "1" for r in rows)
add = sum(int(r["gnb_ctx_added"] or 0) for r in rows)
rm = sum(int(r["gnb_ctx_removed"] or 0) for r in rows)
ra = sum(int(r["ra_attempts"] or 0) for r in rows)
crf = sum(int(r["cr_failures"] or 0) for r in rows)
t300 = sum(int(r["t300_expiry"] or 0) for r in rows)
print(f"결과 디렉터리: {d}")
print(f"반복 {n}회")
cs = os.path.join(d, "conf_summary.txt")
if os.path.exists(cs):
    for line in open(cs, encoding="utf-8"):
        print(line.rstrip())
def tot(k):
    v = [int(r[k]) for r in rows if r.get(k) not in (None, "", "NA")]
    return (sum(v), len(v)) if v else (None, 0)
dt, dn = tot("dl_tb"); dr, _ = tot("dl_harq_retx"); de, _ = tot("dl_errors")
ut, un = tot("ul_tb"); ur, _ = tot("ul_harq_retx"); ue_, _ = tot("ul_errors")
harq_line = (f"[HARQ]     DL 1차 {dt:,} / 재전송 {dr} / 오류 {de} | UL 1차 {ut:,} / 재전송 {ur} / 오류 {ue_}  ({dn}회차 합계, gNB 통계 마지막 값)"
             if dt is not None else None)
print(f"[BL-03/04] 접속 성공 {ok}/{n}  RA 시도 {ra}  경합 해소 실패 {crf}  T300 만료 {t300}")
print(f"[BL-10]    해제 확인 {rel}/{ok}  gNB context 생성 {add} / 삭제 {rm}  → 누수 {add - rm}")
if harq_line: print(harq_line)
print(f"[시간, wall s] UE 기동→TUN   {stat('attach_s')}")
print(f"               탐색→동기     {stat('search_to_sync_s')}")
print(f"               동기→RA 성공  {stat('sync_to_ra_s')}")
print(f"               RA→TUN        {stat('ra_to_tun_s')}")
print(f"               SIGINT→해제   {stat('release_s')}")
p = os.path.join(d, "data.csv")
if os.path.exists(p):
    data = list(csv.DictReader(open(p)))
    def air(m, sp):
        try: return f" (무선 {float(m) / float(sp):.2f}, 배속 {float(sp):.1f}x)"
        except (TypeError, ValueError, ZeroDivisionError): return ""
    for r in data:
        g = r.get
        print(f"[BL-09] {r['cycle']}: ping 손실 {r['ping_loss_pct']}% 평균 {r['ping_avg_ms']} ms (wall)")
        print(f"        UDP UL {g('ul_mbps')} Mbps{air(g('ul_mbps'), g('ul_speed'))} 손실 {g('ul_loss_pct')}% | DL {g('dl_mbps')} Mbps{air(g('dl_mbps'), g('dl_speed'))} 손실 {g('dl_loss_pct')}%")
        if g('tcp_ul_mbps') not in (None, 'NA') or g('tcp_dl_mbps') not in (None, 'NA'):
            print(f"        TCP UL {g('tcp_ul_mbps')} Mbps{air(g('tcp_ul_mbps'), g('tcp_ul_speed'))} TCP 재전송 {g('tcp_ul_retx')} | DL {g('tcp_dl_mbps')} Mbps{air(g('tcp_dl_mbps'), g('tcp_dl_speed'))} TCP 재전송 {g('tcp_dl_retx')}")
    print("        Mbps는 wall 기준, 괄호는 무선 시간 환산 (= wall ÷ rfsim 배속)")
import glob
raws = sorted(glob.glob(os.path.join(d, "*.raw")))
if raws:
    tot = sum(os.path.getsize(f) for f in raws)
    big = max(raws, key=os.path.getsize)
    print(f"[T 기록] {len(raws)}개, 합계 {tot/1e6:.1f} MB, 최대 {os.path.basename(big)} {os.path.getsize(big)/1e6:.1f} MB")
print("주의: 시간은 rfsim 배속이 섞인 wall 값. 무선 구간 슬롯 값은 post 단계의 T 기록으로 볼 것")
PY
  HOOK_ROOT="${SCRIPT_DIR%/*}" python3 - "$dir" <<'PY_BLV'
# BL 항목별 자동 판정 → bl_summary.txt (표), bl_dash.json (test_dashboard.html이 읽는 데이터, nt_dash.json·rc_dash.json과 같은 형식)
# 사용: python3 - <결과 디렉터리 또는 풀어 둔 업로드 묶음>   (SUMMARY_PHASES·SUMMARY_PARTIAL: 진행 중 중간 판정)
# 근거는 이 디렉터리의 파일만. 사람의 판단이 필요한 부분(설정값 해석, 이전 실행 대비 변화)은 대시보드 스킬에서 보완
import csv, gzip, json, os, re, struct, statistics as st, sys, collections

D = sys.argv[1].rstrip('/')
RUN = os.path.basename(D)
if RUN == 'upload':
    RUN = os.path.basename(os.path.dirname(D))
SUBS = [D, os.path.join(D, 'upload')]   # 실행 디렉터리면 bundle이 만든 upload/ 도 봄 (tshark 디코딩 결과)


def path(name):
    for s in SUBS:
        for p in (os.path.join(s, name), os.path.join(s, name + '.gz')):
            if os.path.exists(p):
                return p
    return None


def rd(name):
    p = path(name)
    if not p:
        return ''
    return (gzip.open(p, 'rt', errors='replace') if p.endswith('.gz') else open(p, errors='replace')).read()


def rows(name, delim=','):
    t = rd(name)
    return list(csv.DictReader(t.splitlines(), delimiter=delim)) if t else []


env = {}
for l in rd('run.env').splitlines():
    if '=' in l:
        k, v = l.split('=', 1)
        env[k] = v[2:-1] if v.startswith("$'") else v.replace('\\ ', ' ').strip("'\"")
phases = set((os.environ.get('SUMMARY_PHASES') or env.get('phases') or 'b1 b2').split())
cyc = rows('cycles.csv')
data = rows('data.csv')
n = len(cyc)
ok = [c for c in cyc if c.get('attach_ok') == '1']
num = lambda v: float(v) if v not in (None, '', 'NA') else None
I = lambda v: int(v) if v not in (None, '', 'NA') else 0
gdbg, ginfo = rd('gnb_dbg.log'), rd('gnb.log')
glog = gdbg + '\n' + ginfo
timing = {}
try:
    timing = json.loads(rd('baseline_timing.json') or '{}')
except Exception:
    pass
T = timing.get('rows', {}) if isinstance(timing, dict) else {}


def med(k, unit='slot'):
    s = T.get(k)
    if not s:
        return None
    return f"중앙값 {s['med']:g} {unit} (최소 {s['min']:g}, 최대 {s['max']:g}, n={s['n']})"   # stat()과 같은 꼴


def stat(vals, unit='s'):
    v = [x for x in vals if x is not None]
    if not v:
        return None
    return f"중앙값 {st.median(v):.2f} {unit} (최소 {min(v):.2f}, 최대 {max(v):.2f}, n={len(v)})"


# ---------- RRC 디코딩 (analyze의 tshark 결과, 있으면) ----------
rrc = []
for nm in ('gnb_dbg_rrc_fields.tsv', 'gnb_rrc_fields.tsv'):
    for r in rows(nm, '\t'):
        try:
            rrc.append(dict(src=nm.split('_rrc')[0], sfn=int(r['mac-nr.sfn']), slot=int(r['mac-nr.slot']), size=int(r['udp.length']) - 8 - 17,
                            info=(r.get('_ws.col.Info') or r.get('_ws.col.info') or '').strip()))
        except (KeyError, ValueError, TypeError):
            pass
full = rd('gnb_rrc_core_full.txt') + rd('gnb_dbg_rrc_core_full.txt')
have_rrc = bool(rrc)
# 한 MAC PDU에 RLC 상태 PDU 등이 함께 실리면 Info가 "UEId=1 [UL] [AM] SRB:1 [CONTROL] ACK_SN=3 || , Security Mode Complete …"처럼
# 다른 내용으로 시작함 → '||'로 나눈 조각마다 메시지 이름을 봄 (startswith만 쓰면 그 회차를 놓침)
def msgs(info):
    return [p.strip(' ,') for p in info.split('||')]
def has(info, name, not_=None):
    return any(p.startswith(name) and not (not_ and p.startswith(not_)) for p in msgs(info))


def period(name):
    out = []
    for src in ('gnb_dbg', 'gnb'):
        L = [r for r in rrc if r['src'] == src and r['info'] == name]
        g = collections.Counter(((b['sfn'] - a['sfn']) % 1024) * 10 + (b['slot'] - a['slot']) for a, b in zip(L, L[1:]))
        if g:
            gap, gc = g.most_common(1)[0]
            out.append(dict(src=src, n=len(L), gap=gap, other=sum(g.values()) - gc, size=collections.Counter(x['size'] for x in L).most_common(1)[0][0]))
    return out


# ---------- NGAP (pcap, 회차별 건수·바이트) ----------
def ngap_cycles():
    p = path('ngap_only.pcap') or path('ngap_gtpu.pcap')
    if not p:
        return None
    d = open(p, 'rb').read()
    if len(d) < 24:
        return None
    lt = struct.unpack('<I', d[20:24])[0]; off = 24; ms = []
    while off + 16 <= len(d):
        ts, tu, il, ol = struct.unpack('<IIII', d[off:off + 16]); off += 16; pk = d[off:off + il]; off += il
        ip = pk[14:] if lt == 1 else (pk[16:] if lt == 113 else pk)
        if not ip or ip[0] >> 4 != 4 or ip[9] != 132:
            continue
        ihl = (ip[0] & 15) * 4; sc = ip[ihl + 12:]; k = 0
        while k + 4 <= len(sc):
            ct = sc[k]; cl = struct.unpack('>H', sc[k + 2:k + 4])[0]
            if cl < 4:
                break
            if ct == 0 and cl > 17:
                pl = sc[k + 16:k + cl]; ms.append((pl[1], cl - 16))
            k += (cl + 3) // 4 * 4
    out = []; cur = None
    for pc, b in ms:
        if pc == 15:   # InitialUEMessage = 회차 시작
            cur = [0, 0]; out.append(cur)
        if cur is not None and pc != 21:   # NGSetup 등 제외
            cur[0] += 1; cur[1] += b
    return out


ng = ngap_cycles()
ghost = [(m.group(1), m.group(2)) for m in re.finditer(r'Initiating RA procedure with preamble (\d+), energy ([\d.]+) dB', glog) if float(m.group(2)) < 30]
V = []


def add(tc, item, ph, checks, evidence, todo='', action='KEEP'):
    marks = [c[0] for c in checks]
    if not n and tc != 'BL-02':
        res = '미시험'
    elif '✗' in marks:
        res = 'Fail'
    elif '△' in marks:
        res = 'Partial'
    elif '✓' in marks:
        res = 'Pass'
    else:
        res = '확인 필요'
    V.append(dict(tc=tc, item=item, phase=ph, result=res, action=action, checks=checks, evidence=f"{RUN}: {evidence}", todo=todo))


# BL-01 SSB·셀 탐색·동기
sync_f = sum(I(c.get('sync_failures')) for c in cyc)
C = []
C.append(('✓' if n and len(ok) == n and sync_f == 0 else '✗') + f" 셀 탐색·동기: 접속 {len(ok)}/{n}회, 동기 실패 {sync_f}건")
s = stat([num(c.get('search_to_sync_s')) for c in cyc])
if s:
    C.append(f"– 탐색 → 동기 (wall): {s}")
mib = period('MIB')
if mib:
    for p in mib:
        C.append(('✓' if p['other'] == 0 else '△') + f" MIB 간격 {p['gap']} ms 일정 ({p['src']}, {p['n']:,}건, 어긋남 {p['other']})")
    m = re.search(r'ssb-PeriodicityServingCell: ms(\d+)', full)
    if m:
        C.append(('✓' if all(p['gap'] == int(m.group(1)) for p in mib) else '△') + f" SIB1 ssb-PeriodicityServingCell ms{m.group(1)}과 MIB 간격 대조")
else:
    C.append('△ MIB 주기·디코딩 미측정: RRC 디코딩 없음 (analyze의 tshark 결과 필요: sudo ./baseline_test.sh analyze <결과>)')
add('BL-01', 'SSB 송출 및 셀 탐색·동기', 'b1 b2', C, 'cycles.csv, gnb*_rrc_fields.tsv.gz')

# BL-02 SIB1
C = []
sib = period('SIB1')
if sib:
    for p in sib:
        C.append(('✓' if p['other'] == 0 else '△') + f" SIB1 간격 {p['gap']} ms 일정 ({p['src']}, {p['n']:,}건, 어긋남 {p['other']})")
    C.append(f"✓ SIB1 크기 {sib[0]['size']} B (최대 372 B 대비 여유 {372 - sib[0]['size']} B)")
else:
    C.append('△ SIB1 주기·크기 미측정: RRC 디코딩 없음 (analyze의 tshark 결과 필요: sudo ./baseline_test.sh analyze <결과>)')
C.append('– SI 메시지 윈도우: 베이스라인은 SIB2 이후 SI 미구성, 해당 없음')
add('BL-02', 'SIB1 방송 및 SI 스케줄링', 'b1 b2', C, 'gnb*_rrc_fields.tsv.gz')

# BL-03 RA
C = []
ra1 = sum(1 for c in cyc if c.get('ra_attempts') == '1'); crf = sum(I(c.get('cr_failures')) for c in cyc); t300 = sum(I(c.get('t300_expiry')) for c in cyc)
C.append(('✓' if n and len(ok) == n else '✗') + f" RA 성공률 {len(ok)}/{n} (목표 100%)")
C.append(('✓' if ra1 == n else '△') + f" 회차당 RA 시도 1회: {ra1}/{n}")
C.append(('✓' if crf == 0 and t300 == 0 else '✗') + f" 타이머 만료·경합 해소 실패: T300 {t300}건, 경합 해소 실패 {crf}건")
for k, lab in (('prach_rar', 'PRACH → RAR'), ('rar_msg3', 'RAR → Msg3'), ('msg3_msg4ack', 'Msg3 → Msg4 ACK'), ('ra_total', 'RA 전체')):
    v = med(k)
    if v:
        C.append(f"✓ 단계별 지연 {lab}: {v}")
if not med('ra_total'):
    C.append('△ 단계별 지연(slot) 미측정: 타이밍 기준값 없음 (analyze가 baseline_timing.json 생성)')
if ghost:
    C.append(f"– PRACH 오검출 {len(ghost)}건 (energy 30 dB 미만, preamble {', '.join(g[0] for g in ghost[:5])}): UE가 보내지 않은 프리앰블을 gNB가 검출 → RA 시작 뒤 Msg3 없이 끝나 접속에는 영향 없음, 판정 밖 [L1 관찰]")
add('BL-03', '랜덤 액세스 4단계 절차', 'b1 b2', C, 'cycles.csv, gnb*.log, baseline_timing.json')

# BL-04 RRC Setup
C = []
nset = sum(1 for r in rrc if re.search(r'RRC Setup\b', r['info']) and 'Request' not in r['info'] and 'Complete' not in r['info'])
C.append(('✓' if n and len(ok) == n and t300 == 0 else '✗') + f" RRC Setup 성공 {len(ok)}/{n}, T300 만료 {t300}")
if have_rrc:
    C.append(('✓' if nset >= len(ok) else '△') + f" RRCSetup 디코딩 {nset}건 (접속 {len(ok)}회)")
    vals = [(lab, re.search(p, full)) for lab, p in (('RLC SN', r'sn-FieldLength: size(\d+)'), ('t-PollRetransmit', r't-PollRetransmit: ms(\d+)'),
                                                      ('maxRetxThreshold', r'maxRetxThreshold: t(\d+)'), ('t-Reassembly', r't-Reassembly: ms(\d+)'))]
    got = ', '.join(f"{lab} {m.group(1)}" for lab, m in vals if m)
    C.append((f"✓ SRB1 초기 구성 디코딩: {got}" if got else '– SRB1 초기 구성: 디코딩 본문에서 찾지 못함'))
else:
    C.append('△ 메시지 시퀀스·초기 구성 미측정: RRC 디코딩 없음 (analyze의 tshark 결과 필요: sudo ./baseline_test.sh analyze <결과>)')
for k, lab in (('setupreq_setup', 'RRCSetupRequest → RRCSetup'), ('setupreq_complete', 'RRCSetupRequest → Complete')):
    v = med(k)
    if v:
        C.append(f"✓ {lab}: {v}")
add('BL-04', 'RRC 연결 수립', 'b1 b2', C, 'cycles.csv, gnb*_rrc_core_full.txt.gz')

# BL-05 보안
C = []
sel = re.findall(r'Selected security algorithms[^\n]*', glog)
C.append(('✓' if len(sel) >= len(ok) and ok else '✗') + f" AS 보안 알고리즘 선택 {len(sel)}건 (접속 {len(ok)}회)" + (f": {sel[0].split('algorithms', 1)[1].strip(' :')[:80]}" if sel else ''))
smc = sum(1 for r in rrc if has(r['info'], 'Security Mode Complete'))
if have_rrc:
    C.append(('✓' if smc >= len(ok) else '△') + f" AS Security Mode Complete {smc}건")
v = med('as_smc')
if v:
    C.append(f"✓ AS SMC → Complete: {v}")
C.append('– b1·b2는 RRC 디코딩을 위해 NEA0. 암호화 동작은 b3(' + (env.get('SEC_CIPHER') or 'nea2') + ')에서 확인')
# b3 암호화 회차
sc_cyc, sc_dat, slog = rows('cycles_sec.csv'), rows('data_sec.csv'), rd('sec_gnb.log')
if 'b3' in phases and (sc_cyc or slog):
    want = (env.get('SEC_CIPHER') or 'nea2').lower(); wnum = want[-1]
    sok = [c for c in sc_cyc if c.get('attach_ok') == '1']
    ssel = re.findall(r'Selected security algorithms[^\n]*', slog)
    cis = [m.group(1) for x in ssel for m in [re.search(r'ciphering:? *(?:0x)?(\w+)', x)] if m]
    C.append(('✓' if sok and len(sok) == len(sc_cyc) and cis and all(c.lstrip('0') == wnum for c in cis) else '✗')
             + f" b3 {want.upper()} 선택·접속: 접속 {len(sok)}/{len(sc_cyc)}, gNB 선택 ciphering {sorted(set(cis)) or '로그 없음'} (기대 {wnum})")
    def f_(v):
        try: return float(v)
        except (TypeError, ValueError): return None
    pl = [f_(d.get('ping_loss_pct')) for d in sc_dat]; ul = [f_(d.get('ul_loss_pct')) for d in sc_dat]; dl = [f_(d.get('dl_loss_pct')) for d in sc_dat]
    ub = [f_(d.get('ul_mbps')) for d in sc_dat]; db = [f_(d.get('dl_mbps')) for d in sc_dat]
    C.append(('✓' if sc_dat and all(x is not None and x == 0 for x in pl) and all(x is not None and x <= 1 for x in ul + dl) else '✗' if sc_dat else '△')
             + f" b3 암호화 상태 데이터: ping 손실 {pl}%, UDP UL {ub} Mbps 손실 {ul}% · DL {db} Mbps 손실 {dl}% (wall)")
    cj = {}
    try: cj = json.loads(rd('sec_cipher.json') or '{}').get('files', {})
    except Exception: pass
    if cj:
        sec = cj.get('sec_gnb.mac_udp.pcap', {}); ctl = {k: v for k, v in cj.items() if k != 'sec_gnb.mac_udp.pcap'}
        cp_ = sum(v.get('pattern', 0) for v in ctl.values())
        ok_ = sec and sec.get('pattern', 1) == 0 and sec.get('drb_pdus', 0) > 0 and cp_ > 0
        C.append(('✓' if ok_ else '△' if not cp_ or not sec.get('drb_pdus') else '✗')
                 + f" 사용자 데이터 암호화: ping 내용(0x10…0x27)이 NEA0 기록에 {cp_}번, {want.upper()} 기록에 {sec.get('pattern', '?')}번 "
                 + f"(그 기록의 DRB PDU {sec.get('drb_pdus', '?')}개)" + ('' if cp_ else ' — NEA0 대조 없음 (DATA_CYCLES 회차가 있어야 함)'))
    else:
        C.append('△ 사용자 데이터 암호화: sec_cipher.json 없음 (analyze 단계에서 만듦)')
    srr = [(r.get('_ws.col.Info') or r.get('_ws.col.info') or '').strip() for r in rows('sec_gnb_rrc_fields.tsv', '\t')]
    if srr:
        smc_c = sum(has(x, 'Security Mode Command') for x in srr); smc_k = sum(has(x, 'Security Mode Complete') for x in srr)
        after = sum(any(has(x, n) for n in ('UE Capability Enquiry', 'RRC Reconfiguration', 'UE Capability Information')) and 'Malformed' not in x for x in srr)
        C.append(('✓' if smc_c and after == 0 else '△')   # 암호문이 우연히 다른 메시지로 읽힐 수도 있어 0이 아니면 △ (확인)
                 + f" SRB1 암호화: Security Mode Command {smc_c}건·Complete {smc_k}건은 평문으로 읽히고, 그 뒤 UECapability·RRCReconfiguration 디코딩 {after}건"
                 + " (암호문이면 0. NEA0 회차에서는 모두 디코딩됨)")
elif env.get('SEC_CYCLES') is not None:
    C.append('– b3 암호화 회차 미실행' + (' (SEC_CYCLES=0)' if env.get('SEC_CYCLES') == '0' else ''))
add('BL-05', '보안 활성화 절차', 'b1 b2 b3', C, 'gnb*.log, gnb*_rrc_fields.tsv.gz, sec_gnb.log, cycles_sec.csv, data_sec.csv, sec_cipher.json')

# BL-06 capability
C = []; act6 = 'KEEP'; todo6 = ''
ncap = sum(1 for r in rrc if 'UE Capability Information' in r['info'])
if have_rrc:
    C.append(('✓' if ncap >= len(ok) and ok else '△') + f" UECapabilityInformation 수신 {ncap}건 (접속 {len(ok)}회)")
    # tshark -V 출력을 프레임별로 나눠, 조회(Enquiry)의 필터 band와 UE가 보고(Information)한 band를 따로 셈
    frames = re.split(r'(?m)^Frame \d+:', full)
    enq = [f for f in frames if re.search(r'apabilityEnquiry', f) and not re.search(r'apabilityInformation', f)]
    inf = [f for f in frames if re.search(r'apabilityInformation', f)]
    flt = sorted({b for f in enq for b in re.findall(r'\bbandNR: (\d+)', f)}, key=int)
    band = sorted({b for f in inf for b in re.findall(r'\bbandNR: (\d+)', f)}, key=int)
    m_ = re.search(r'freqBandIndicatorNR: (\d+)', full) or re.search(r'--band (\d+)', env.get('UE_OPTS', ''))   # 셀 band: SIB1 → 없으면 run.env의 UE --band
    cellb = m_.group(1) if m_ else ''
    if flt:
        if cellb and cellb not in flt:
            C.append(f"△ 조회 필터 frequencyBandListFilter bandNR {', '.join(flt)}: 셀 band {cellb}와 다름 (gNB가 78로 고정해 보냄)")
            todo6 = 'gNB 코드: capability 조회 필터를 셀 band로 (asn1_msg.c의 78 고정, rrc_gNB.c에서 셀 band 전달)'
        else:
            C.append(f"✓ 조회 필터 frequencyBandListFilter bandNR {', '.join(flt)}" + (f" (셀 band {cellb})" if cellb else ""))
    elif enq:
        C.append('△ 조회 필터 확인 불가: UECapabilityEnquiry에 bandNR 디코딩 없음')
    if band:
        C.append(f"– UE 보고 bandNR: {', '.join(band[:6])} (uecap 파일 그대로, 필터와 무관하게 OAI UE는 전부 보고)")
    C.append(('✓' if 'mcs-Table: qam256' in full else '△') + ' 후속 RRCReconfiguration에 반영 (mcs-Table qam256' + (')' if 'mcs-Table: qam256' in full else ' 없음)'))
else:
    C.append('△ capability 조회·반영 미측정: RRC 디코딩 없음 (analyze의 tshark 결과 필요: sudo ./baseline_test.sh analyze <결과>)')
add('BL-06', 'UE capability 조회 및 반영', 'b1 b2', C, 'gnb*_rrc_core_full.txt.gz', todo6, act6)

# BL-07 DRB·RLC·PDCP
C = []
ent = rd('bl07_entity.txt')
if 'b1' in phases and (gdbg or ent):
    drb = bool(re.search(r'created new DRB 1|Added DRB 1|DRB 1', gdbg + ent))
    C.append(('✓' if drb else '✗') + ' DRB 1 생성 (1회차 debug 로그)')
    sns = [int(x) for x in re.findall(r'RLC received PDU sn (\d+)', gdbg)]
    if sns:
        C.append(('✓' if max(sns) > 4095 else '–') + f" RLC SN 최대 {max(sns):,}" + (' → 4,095를 넘어 18비트 SN 동작' if max(sns) > 4095 else ' (4,095 이하: 부하가 작아 SN 길이 판별 불가)'))
    pd = re.findall(r'entity \(DRB\) 1 - rx_deliv = (\d+), rcvd_sn = (\d+)', gdbg)
    if pd:
        ino = sum(1 for a, b in pd if int(a) % (1 << 18) == (int(b) + 1) % (1 << 18))
        C.append(('✓' if ino == len(pd) else '△') + f" PDCP DRB 순차 수신 {ino:,} / {len(pd):,}")
    if not sns and not pd:
        C.append('– RLC·PDCP 개체 동작: debug 줄 없음 (DEBUG_OPTS의 로그 컴포넌트 이름 확인)')
    nrc = sum(1 for r in rrc if has(r['info'], 'RRC Reconfiguration', 'RRC Reconfiguration Complete'))
    if have_rrc:
        C.append(('✓' if nrc >= len(ok) else '△') + f" RRCReconfiguration 디코딩 {nrc}건")
else:
    C.append('– 1회차 debug 회차(b1) 없음')
add('BL-07', 'DRB 설정 및 RRCReconfiguration', 'b1', C, 'gnb_dbg.log, bl07_entity.txt')

# BL-08 NAS·PDU
C = []
ip = sum(1 for c in ok if c.get('ue_ip'))
C.append(('✓' if ok and ip == len(ok) else '✗') + f" Registration·PDU Session 수립 (UE IP 할당) {ip}/{len(ok)}")
if ng:
    cnt = collections.Counter((a, b) for a, b in ng)
    (m0, b0), k0 = cnt.most_common(1)[0]
    C.append(('✓' if len(cnt) == 1 else '△') + f" 회차당 NGAP {m0}건 {b0:,} B ({k0}/{len(ng)}회 같음" + ('' if len(cnt) == 1 else f", 다른 값 {len(cnt) - 1}종") + ')')
else:
    C.append('△ NGAP 왕복·바이트 미측정: pcap 없음 (CAPTURE_PCAP=1)')
for k, lab in (('reg_total', 'Registration Request → Complete'), ('pdu_session', 'PDU Session')):
    v = med(k, 'ms')
    if v:
        C.append(f"✓ {lab} (wall): {v}")
add('BL-08', 'NAS Registration 및 PDU Session 수립', 'b1 b2', C, 'cycles.csv, ngap_only.pcap')

# BL-09 데이터·L2
C = []
if data:
    for r in data:
        ls = [num(r.get(k)) for k in ('ping_loss_pct', 'ul_loss_pct', 'dl_loss_pct')]
        bad = [x for x in ls if x not in (None, 0.0)]
        C.append(('✗' if bad else '✓') + f" {r['cycle']}: ping 손실 {r.get('ping_loss_pct')}% · UDP UL {r.get('ul_mbps')} Mbps 손실 {r.get('ul_loss_pct')}% · DL {r.get('dl_mbps')} Mbps 손실 {r.get('dl_loss_pct')}%")
        if r.get('tcp_ul_mbps') not in (None, '', 'NA') or r.get('tcp_dl_mbps') not in (None, '', 'NA'):
            C.append(f"– {r['cycle']}: TCP UL {r.get('tcp_ul_mbps')} Mbps 재전송 {r.get('tcp_ul_retx')} · DL {r.get('tcp_dl_mbps')} Mbps 재전송 {r.get('tcp_dl_retx')} (wall)")
else:
    C.append('– 데이터 시험 없음 (DATA_CYCLES)')
de = sum(I(c.get('dl_errors')) for c in cyc); ue_ = sum(I(c.get('ul_errors')) for c in cyc)
dr = sum(I(c.get('dl_harq_retx')) for c in cyc); ur = sum(I(c.get('ul_harq_retx')) for c in cyc)
dt = sum(I(c.get('dl_tb')) for c in cyc); ut = sum(I(c.get('ul_tb')) for c in cyc)
if dt or ut:
    C.append(('✓' if de == 0 and ue_ == 0 else '△') + f" HARQ: DL 1차 {dt:,} / 재전송 {dr} / 오류 {de} · UL 1차 {ut:,} / 재전송 {ur} / 오류 {ue_}")
hq = timing.get('harq', {}) if isinstance(timing, dict) else {}
for k, v in sorted(hq.items()):
    C.append(f"– HARQ 프로세스 순환 {k}: min {v.get('min')} / med {v.get('med')} slot, 프로세스 {v.get('ids')}개")
C.append('– RLC 윈도우 점유율: 직접 지표 없음 (TCP cwnd/BDP로 보완, baseline.md)')
act9 = 'KEEP'   # PRACH 오검출은 BL-03의 참고 줄(L1 관찰)로만: 데이터 전달·L2 판정과 무관
add('BL-09', '상·하향 데이터 전달 및 L2 동작', 'b2', C, 'data.csv, cycles.csv, data_c*_iperf_*.json', '', act9)

# BL-10 해제·재접속
C = []
rel = sum(1 for c in cyc if c.get('release_ok') == '1')
add_c = sum(I(c.get('gnb_ctx_added')) for c in cyc); rm_c = sum(I(c.get('gnb_ctx_removed')) for c in cyc)
C.append(('✓' if ok and rel == len(ok) else '✗') + f" 해제 확인 {rel}/{len(ok)}, 재접속 {max(len(ok) - 1, 0)}회")
C.append(('✓' if add_c == rm_c else '✗') + f" gNB context 생성 {add_c} / 삭제 {rm_c} → 누수 {add_c - rm_c}")
for k, lab in (('attach_s', 'UE 기동 → TUN'), ('release_s', 'SIGINT → 해제')):
    s = stat([num(c.get(k)) for c in cyc])
    if s:
        C.append(f"✓ 1회 비용 {lab} (wall, 0.2 s 간격으로 확인): {s}")
v = med('release', 'ms')
if v:
    nr_ = (T.get('release') or {}).get('n', 0); nb3 = len(rows('cycles_sec.csv'))
    note = f", NGAP 기록 전체 {nr_}회 (b1·b2 {len(ok)}회 + b3 {nr_ - len(ok)}회)" if nr_ > len(ok) and nb3 and nr_ - len(ok) <= nb3 else ""
    C.append(f"✓ Deregistration → UEContextReleaseComplete (wall): {v}{note}")
add('BL-10', '연결 해제 · 상태 전이 · 재접속', 'b1 b2', C, 'cycles.csv, gnb*.log, ngap_only.pcap')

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
# BL 항목을 위한 OAI 수정: (파일, 추가 줄에 있는 표지, TC, 내용). 표지가 이번 실행의 oai.diff에 있으면 그 TC의 Pass 액션은 MODIFIED
BL_PURPOSE = [
    ('asn1_msg.c', 'bandNR = band', 'BL-06', 'UE capability band filter: 78 고정 → 설정한 셀 밴드'),
    ('asn1_msg.h', 'const long band', 'BL-06', 'UE capability band filter: 78 고정 → 설정한 셀 밴드'),
    ('rrc_gNB.c', 'do_NR_SA_UECapabilityEnquiry(buffer, xid, band)', 'BL-06', 'UE capability band filter: 78 고정 → 설정한 셀 밴드'),
    ('test_asn1_msg.cpp', 'do_NR_SA_UECapabilityEnquiry(buf, 0, 78)', 'BL-06', 'UE capability band filter: 78 고정 → 설정한 셀 밴드'),
]
CODE = code_files_of(rd('oai.diff'), (env.get('oai', '') or '').split(' ')[0], BL_PURPOSE) if path('oai.diff') else None   # oai.diff를 기록하기 전 실행이면 표 없음
try:   # 사소한 개선(common/hook_meta.py MINOR_FIX)은 MODIFIED 판단에서 뺌
    import hook_meta; MINOR = set(hook_meta.MINOR_FIX)
except Exception:
    MINOR = {"gNB_scheduler_uci.c"}
MODIFIED = {t_ for c in (CODE or []) if c['file'] not in MINOR for t_ in c['rcs'].split(', ') if t_}
for r in V:   # 이 실행의 OAI 수정으로 Pass가 된 항목: 액션 MODIFIED + 수정 파일 표시 (대시보드 '수정 코드' 링크는 rcs로 이어짐)
    if r['result'] == 'Pass' and r['tc'] in MODIFIED:
        r['action'] = 'MODIFIED'; r['todo'] = ''
        r['checks'].append('– OAI 수정으로 통과: ' + ', '.join(f"{c['file']} ({c['purpose']})" for c in CODE if c['file'] not in MINOR and r['tc'] in c['rcs'].split(', ')))
part = os.environ.get('SUMMARY_PARTIAL', '')
try:   # 수정 패치(# kind: fix): 이 run에 들어 있었는지 판정에 표시 → 새 OAI 버전에서 아직 필요한지 가림 (common/hook_meta.py annotate)
    sys.path.insert(0, os.path.join(os.environ.get("HOOK_ROOT") or "", "common")); import hook_meta as _hm
    _hm.annotate(V, HOOKS_META, rd("oai.diff") or "")
except Exception as e_:
    sys.stderr.write(f"[경고] 수정 패치 표시 실패: {e_}\n")
dash = dict(schema=1, group='BL',
            run=dict(name=RUN, date=env.get('date', ''), oai=env.get('oai', ''), oai_desc=env.get('oai_desc', ''), phases=sorted(phases),
                     conf=[l for l in rd('conf_summary.txt').splitlines() if l.strip()], hooks='', partial=part),
            verdict=V, topics=[dict(name='SI·접속', first='BL-01', last='BL-03'), dict(name='연결 수립', first='BL-04', last='BL-08'),
                               dict(name='데이터·해제', first='BL-09', last='BL-10')],
            scenario=dict(cell_prb=52, cell_mhz=10, scs=15), cycles=cyc, data=data, code_files=CODE)
json.dump(dash, open(os.path.join(D, 'bl_dash.json'), 'w'), ensure_ascii=False, indent=1)
# 결과표(bl_summary.txt): TC·Result·Action·Item은 영문, 한글 근거는 맨 끝 칸 → 글꼴과 상관없이 열이 맞음
ITEM_EN = {'BL-01': 'SSB / cell search & sync', 'BL-02': 'SIB1 broadcast & SI scheduling', 'BL-03': '4-step random access',
           'BL-04': 'RRC connection setup', 'BL-05': 'Security activation', 'BL-06': 'UE capability enquiry & use',
           'BL-07': 'DRB setup & RRCReconfiguration', 'BL-08': 'NAS registration & PDU session', 'BL-09': 'UL/DL data & L2',
           'BL-10': 'Release, state transition, re-attach'}
RES_EN = {'미시험': 'Not run', '확인 필요': 'Check'}
KEY_KO = lambda r: next((c for c in r['checks'] if c[:1] in '✗△'), r['checks'][0] if r['checks'] else '')   # 가장 나쁜 근거 한 줄
T_ = [(r['tc'], RES_EN.get(r['result'], r['result']), r['action'], ITEM_EN.get(r['tc'], r['tc']), KEY_KO(r)) for r in V]
ws = [max(len(x[i]) for x in T_ + [('TC', 'Result', 'Action', 'Item', '')]) for i in range(4)]
line = '  '.join('-' * x for x in ws) + '  ' + '-' * 40
out = [f"BL summary  ({RUN}, {n} cycles" + (f", in progress: {' '.join(sorted(phases))} done" if part else '') + ')', '',
       '  '.join(h.ljust(ws[i]) for i, h in enumerate(('TC', 'Result', 'Action', 'Item'))) + '  근거', line]
out += ['  '.join(t[i].ljust(ws[i]) for i in range(4)) + '  ' + t[4] for t in T_]
out.append(line)
open(os.path.join(D, 'bl_summary.txt'), 'w').write('\n'.join(out) + '\n')
print('\n'.join(out))
PY_BLV
  chown "$REAL_USER": "$dir"/summary.txt "$dir"/bl_summary.txt "$dir"/bl_dash.json 2>/dev/null
}

# =============================== post ========================================
cmd_post() {
  need_run_dir post "${1:-}"
  local dir=${1%/} raw base args
  shopt -s nullglob
  for raw in "$dir"/*.raw; do
    base=${raw%.raw}
    [[ -s $base.T.txt && -e $base.mac_udp.pcap ]] && continue   # 회차 사이 중간 분석에서 이미 변환함
    # 1) Wireshark용: macpdu2wireshark가 파일을 직접 읽어 MAC framed 형식으로 저장
    if [[ -x $MACPDU ]]; then
      if "$MACPDU" -d "$T_DB" -i "$raw" -to-file "$base.mac.pcap" >"$base.mac.log" 2>&1; then
        log "Wireshark: $base.mac.pcap"
      else
        log_once macpdu "[경고] macpdu2wireshark 실패 → $base.mac.log" "[경고] macpdu2wireshark 실패: $(basename "$base")"
      fi
    fi
    # 1-b) UDP 방식: 구버전 Wireshark에는 MAC-NR-FRAMED가 없으므로 macpdu2wireshark를
    #      UDP로 송출하고 lo에서 캡처한다. 읽을 때: --enable-heuristic mac_nr_udp
    if [[ -x $MACPDU ]] && command -v tcpdump >/dev/null; then
      tcpdump -i lo -U -B 65536 -w "$base.mac_udp.pcap" "udp port $WS_UDP_PORT" >"$base.mac_udp.log" 2>&1 &
      local tp=$!; sleep 1
      "$MACPDU" -d "$T_DB" -i "$raw" -ip 127.0.0.1 -p "$WS_UDP_PORT" >>"$base.mac_udp.log" 2>&1
      sleep 1; stop_pid "$tp" INT 5 >/dev/null
      log "Wireshark(UDP): $base.mac_udp.pcap"
    fi
    # 2) 텍스트: replay로 송출 → textlog로 수신 (frame.slot 포함 이벤트 덤프)
    if [[ -x $TEXTLOG && -x $REPLAY ]]; then
      "$REPLAY" -i "$raw" -p "$REPLAY_PORT" >"$base.replay.log" 2>&1 &
      local rp=$!; sleep 1
      # shellcheck disable=SC2086
      timeout 600 "$TEXTLOG" -d "$T_DB" $TEXTLOG_ARGS -ip 127.0.0.1 -p "$REPLAY_PORT" >"$base.T.txt" 2>"$base.T.err"
      stop_pid "$rp" INT 5 >/dev/null
      if [[ -s $base.T.txt ]]; then log "텍스트: $base.T.txt ($(wc -l <"$base.T.txt") 줄)"
      else log "[경고] textlog 출력 없음 → $base.T.err, $base.replay.log"; fi
    fi
  done
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  cat <<'TXT'

Wireshark 읽기:
  *.mac.pcap      MAC-NR-FRAMED 지원 버전에서 (Analyze → Enabled Protocols에서 활성화)
  *.mac_udp.pcap  구버전 포함: tshark -r X.mac_udp.pcap --enable-heuristic mac_nr_udp -Y nr-rrc
                  (GUI: Analyze → Enabled Protocols → mac_nr_udp 휴리스틱 체크)
  필터 nr-rrc   → SIB1, RRCSetup, RRCReconfiguration 등이 Info 칼럼에 보이고 내용이 디코딩됨
  SIB1 행들의 MAC 헤더 frame/slot 간격이 SIB1 송출 주기 (BL-02)
TXT
}

# =============================== timing ======================================
cmd_timing() {
  local dir=${1:?디렉터리 필요}; dir=${dir%/}
  [[ -d $dir ]] || die "디렉터리 없음: $dir"
  # 프레임당 슬롯 수: UE_OPTS의 --numerology N → 10 x 2^N
  local mu spf
  mu=$(grep -o -- '--numerology [0-9]' <<<"$UE_OPTS" | awk '{print $2}'); mu=${mu:-0}
  spf=$(( 10 * (1 << mu) ))
  local py; py=$(mktemp /tmp/bl_timing.XXXX.py)
  cat >"$py" <<'TIMINGPY'
import sys, os, re, gzip, json, glob, csv, struct, statistics as st, datetime
D = sys.argv[1].rstrip('/'); SPF = int(sys.argv[2]) if len(sys.argv) > 2 else 10   # slots per frame
SLOT_MS = 10.0 / SPF
def opn(name):
    for p in (os.path.join(D, name), os.path.join(D, name + '.gz')):
        if os.path.exists(p):
            return gzip.open(p, 'rt', errors='replace') if p.endswith('.gz') else open(p, errors='replace')
    return None
def fs(s):  # "572.3" -> absolute slot within hyperframe
    f, sl = s.split('.'); return int(f) * SPF + int(sl.strip())
def dslot(a, b):  # b - a with SFN wrap
    return (b - a) % (1024 * SPF)
def stat(v):
    v = [x for x in v if x is not None]
    if not v: return None
    return dict(n=len(v), min=min(v), med=st.median(v), max=max(v))
rows = {}
notes = []
# ---------- RA (gNB MAC log) ----------
ra = []
for name, phase in (('gnb_dbg.log', 'debug'), ('gnb.log', 'info')):
    f = opn(name)
    if not f: continue
    cur = None
    for l in f:
        m = re.search(r'\[RAPROC\] (\d+\.\d+) Initiating RA procedure with preamble (\d+), energy ([\d.]+) dB', l)
        if m:
            if float(m.group(3)) < 30:   # PRACH 오검출 제외
                cur = None; continue
            cur = dict(phase=phase, prach=fs(m.group(1))); ra.append(cur); continue
        if cur is None: continue
        m = re.search(r'(\d+\.\d+) Generating RA-Msg2 DCI', l)
        if m and 'msg2' not in cur: cur['msg2'] = fs(m.group(1))
        m = re.search(r'Msg3 scheduled at (\d+\.\d+)', l)
        if m and 'msg3' not in cur: cur['msg3'] = fs(m.group(1))
        m = re.search(r'Received Ack of Msg4', l)
        if m and 'msg4ack' not in cur:
            m2 = re.search(r'(\d+)\.\s*(\d+) UE', l)
            if m2: cur['msg4ack'] = int(m2.group(1)) * SPF + int(m2.group(2))
ra = [r for r in ra if all(k in r for k in ('msg2', 'msg3', 'msg4ack'))]
rows['prach_rar'] = stat([dslot(r['prach'], r['msg2']) for r in ra])
rows['rar_msg3'] = stat([dslot(r['msg2'], r['msg3']) for r in ra])
rows['msg3_msg4ack'] = stat([dslot(r['msg3'], r['msg4ack']) for r in ra])
rows['ra_total'] = stat([dslot(r['prach'], r['msg4ack']) for r in ra])
# ---------- RA 시도 (cycles.csv) ----------
cyc = list(csv.DictReader(opn('cycles.csv'))) if opn('cycles.csv') else []
rows['ra_attempts'] = stat([int(c['ra_attempts']) for c in cyc])
# ---------- SIB1/RRC 설정값 ----------
cfg = {}
full = opn('gnb_rrc_core_full.txt')
txt = full.read() if full else ''
for k, pat in (('ra_rw', r'ra-ResponseWindow: sl(\d+)'), ('ra_crt', r'ra-ContentionResolutionTimer: sf(\d+)'), ('ptmax', r'preambleTransMax: n(\d+)'),
               ('k2_common', r'\bk2: (\d+)'), ('t300', r't300: ms(\d+)'), ('t319', r't319: ms(\d+)')):
    m = re.search(pat, txt); cfg[k] = int(m.group(1)) if m else None
for k, pat in (('t301', r't301: ms(\d+)'), ('t310', r't310: ms(\d+)'), ('n310', r'n310: n(\d+)'), ('t311', r't311: ms(\d+)'), ('n311', r'n311: n(\d+)'),
               ('pbsr', r'periodicBSR-Timer: sf(\d+)'), ('rbsr', r'retxBSR-Timer: sf(\d+)'), ('srp', r'sr-ProhibitTimer: ms(\d+)'), ('srmax', r'sr-TransMax: n(\d+)')):
    m = re.search(pat, txt); cfg[k] = int(m.group(1)) if m else None
_m = re.search(r'schedulingRequestResourceToAddModList.*?periodicityAndOffset: sl(\d+).*?sl\d+: (\d+)', txt, re.S)
cfg['sr_per'], cfg['sr_off'] = (int(_m.group(1)), int(_m.group(2))) if _m else (None, None)
cfg['k0'] = sorted(set(int(x) for x in re.findall(r'\bk0: (\d+)', txt))) or [0]
cfg['k0_explicit'] = bool(re.search(r'\bk0: \d+', txt))
_tr = [int(x) for x in re.findall(r't-Reassembly: ms(\d+)', txt)]
cfg['t_reasm'] = sorted(set(_tr))
m = re.search(r'dl-DataToUL-ACK: (\d+) items', txt)
cfg['k1_set'] = [int(x) for x in re.findall(r'dl-DataToUL-ACK item: (\d+)', txt[m.end():])[:int(m.group(1))]] if m else []
# ---------- RRC Setup (SFN.slot, rrc_fields) ----------
def rrc_seq(name):
    f = opn(name)
    if not f: return []
    out = []; cur = None
    for r in csv.reader(f, delimiter='\t'):
        if not r or not r[0].isdigit() or not r[1]: continue
        info = r[5]; s = int(r[1]) * SPF + int(r[2])
        parts = [p.strip(' ,') for p in info.split('||')]   # RLC 상태 PDU와 함께 실린 메시지도 잡음
        st_ = lambda name: any(p.startswith(name) for p in parts)
        if 'RRC Setup Request' in info: cur = dict(req=s); out.append(cur)
        elif cur and re.search(r'RRC Setup Complete', info) and 'cmp' not in cur: cur['cmp'] = s
        elif cur and re.search(r'RRC Setup\b', info) and 'setup' not in cur and 'Complete' not in info: cur['setup'] = s
        elif cur and st_('Security Mode Command') and 'smc' not in cur: cur['smc'] = s
        elif cur and st_('Security Mode Complete') and 'smcc' not in cur: cur['smcc'] = s
    return out
rs = rrc_seq('gnb_dbg_rrc_fields.tsv.gz') + rrc_seq('gnb_rrc_fields.tsv.gz')
rows['setupreq_setup'] = stat([dslot(r['req'], r['setup']) for r in rs if 'setup' in r])
rows['setup_complete'] = stat([dslot(r['setup'], r['cmp']) for r in rs if 'setup' in r and 'cmp' in r])
rows['setupreq_complete'] = stat([dslot(r['req'], r['cmp']) for r in rs if 'cmp' in r])
rows['as_smc'] = stat([dslot(r['smc'], r['smcc']) for r in rs if 'smc' in r and 'smcc' in r])
# ---------- NGAP (pcap 타임스탬프, wall) ----------
pc = None
for n in ('ngap_only.pcap', 'ngap_gtpu.pcap'):
    if os.path.exists(os.path.join(D, n)): pc = os.path.join(D, n); break
ng = []
if pc:
    d = open(pc, 'rb').read(); lt = struct.unpack('<I', d[20:24])[0]; off = 24
    while off < len(d):
        ts, tu, il, ol = struct.unpack('<IIII', d[off:off+16]); off += 16; p = d[off:off+il]; off += il
        ip = p[14:] if lt == 1 else (p[16:] if lt == 113 else p)
        if not ip or ip[0] >> 4 != 4 or ip[9] != 132: continue
        ihl = (ip[0] & 15) * 4; sc = ip[ihl+12:]; k = 0
        while k + 4 <= len(sc):
            ct = sc[k]; cl = struct.unpack('>H', sc[k+2:k+4])[0]
            if cl < 4: break
            if ct == 0 and cl > 17: pl = sc[k+16:k+cl]; ng.append((ts + tu / 1e6, pl[1], pl[0] >> 5))
            k += (cl + 3) // 4 * 4
cycles_ng = []; cur = None
for t, pcd, c in ng:
    if pcd == 15: cur = []; cycles_ng.append(cur)
    if cur is not None: cur.append((t, pcd, c))
reg_acc, reg_tot, pdu, rel = [], [], [], []
for cy in cycles_ng:
    t0 = cy[0][0]
    ics = next((t for t, p, c in cy if p == 14 and c == 0), None)
    icsr = next((i for i, (t, p, c) in enumerate(cy) if p == 14 and c == 1), None)
    ul_after = [t for t, p, c in cy[icsr+1:] if p == 46] if icsr is not None else []
    pdur = next((t for t, p, c in cy if p == 29 and c == 1), None)
    pdureq = next((t for t, p, c in cy if p == 29 and c == 0), None)
    if ics: reg_acc.append((ics - t0) * 1000)
    if ul_after: reg_tot.append((ul_after[0] - t0) * 1000)
    if len(ul_after) >= 2 and pdur: pdu.append((pdur - ul_after[1]) * 1000)
    relc = next((t for t, p, c in cy if p == 41 and c == 1), None)
    ulnas = [t for t, p, c in cy if p == 46]
    if relc and pdur:
        dereg = next((t for t in ulnas if t > pdur), None)
        if dereg: rel.append((relc - dereg) * 1000)
rows['reg_req_accept'] = stat(reg_acc); rows['reg_total'] = stat(reg_tot); rows['pdu_session'] = stat(pdu); rows['release'] = stat(rel)
# ---------- ping / iperf ----------
pings = []
for p in sorted(glob.glob(os.path.join(D, 'data_c*_ping.txt'))):
    m = re.search(r'= ([\d.]+)/([\d.]+)/([\d.]+)/([\d.]+) ms', open(p).read())
    lo = re.search(r'([\d.]+)% packet loss', open(p).read())
    if m: pings.append(dict(cycle=re.search(r'data_(c\d+)_', p).group(1), min=float(m.group(1)), avg=float(m.group(2)), max=float(m.group(3)), mdev=float(m.group(4)), loss=float(lo.group(1)) if lo else None))
# ---------- rfsim 배속 (gNB Frame.Slot 앵커 + 시험 구간 marks) ----------
def anchors(fname):
    f = opn(fname); A = []; off = 0; prev = None
    if not f: return A
    for l in f:
        m = re.match(r'(\d+\.\d+) \[NR_MAC\] I Frame\.Slot (\d+)\.(\d+)', l)
        if m:
            fr = int(m.group(2))
            if prev is not None and fr < prev: off += 1024
            prev = fr; A.append((float(m.group(1)), fr + off))
    return A
ANC = {'debug': anchors('gnb_dbg.log'), 'info': anchors('gnb.log')}
def speed(t0, t1):
    for A in ANC.values():
        seg = [(A[i][1] - A[i-1][1]) * 0.01 / (A[i][0] - A[i-1][0]) for i in range(1, len(A)) if t0 <= A[i][0] <= t1 and A[i][0] > A[i-1][0]]
        if seg: return st.median(seg)
    return None
marks = {}
for p in glob.glob(os.path.join(D, 'data_c*_marks.txt')):
    cy = re.search(r'data_(c\d+)_', p).group(1); mk = {}
    for l in open(p):
        k, v = l.split(); mk[k] = float(v)
    marks[cy] = mk
def test_speed(cy, key):
    mk = marks.get(cy, {})
    if key + '_start' in mk and key + '_end' in mk: return speed(mk[key + '_start'], mk[key + '_end'])
    return None
ips = []; tcps = []
for p in sorted(glob.glob(os.path.join(D, 'data_c*_iperf_*.json'))):
    cy = re.search(r'data_(c\d+)_', p).group(1); dirn = 'UL' if p.endswith('_ul.json') else 'DL'
    try:
        j = json.load(open(p))
        if '_tcp_' in os.path.basename(p):
            e = j['end']
            snd = None
            src = j.get('server_output_json', {}).get('end', {}) if dirn == 'DL' else e   # DL(-R)은 서버가 송신측
            try: snd = src['streams'][0]['sender']
            except Exception: snd = None
            mbps = e['sum_received']['bits_per_second'] / 1e6
            rtt = snd.get('mean_rtt') / 1000 if snd and snd.get('mean_rtt') else None          # ms
            cwnd = snd.get('max_snd_cwnd') / 1024 if snd and snd.get('max_snd_cwnd') else None   # KiB
            tcps.append(dict(cycle=cy, dir=dirn, mbps=mbps, spd=test_speed(cy, 'tcp_' + dirn.lower()), retx=e['sum_sent'].get('retransmits'), rtt=rtt,
                             maxrtt=snd.get('max_rtt') / 1000 if snd and snd.get('max_rtt') else None, cwnd=cwnd,
                             bdp=(mbps * 1e6 / 8 * rtt / 1000 / 1024) if rtt else None, dur=j['start']['test_start'].get('duration')))
        else:
            s_ = j['end']['sum']
            ips.append(dict(cycle=cy, dir=dirn, spd=test_speed(cy, 'udp_' + dirn.lower()), mbps=s_['bits_per_second'] / 1e6, loss=s_.get('lost_percent'), jitter=s_.get('jitter_ms'),
                            proto=j['start']['test_start'].get('protocol', '?'), dur=j['start']['test_start'].get('duration')))
    except Exception: pass
# ---------- HARQ (MAC pcap HARQ ID별 재사용 간격) ----------
harq = {}
for f_ in sorted(glob.glob(os.path.join(D, '*_mac_harq.tsv.gz'))):
    src = os.path.basename(f_).replace('_mac_harq.tsv.gz', '')
    last = {}; ivs = {0: [], 1: []}; use = {0: {}, 1: {}}; prev = None; off = 0
    for r in csv.reader(gzip.open(f_, 'rt'), delimiter='\t'):
        if not r or not r[0].isdigit() or not r[4] or not r[3]: continue
        try: d_ = int(r[1]); h = int(r[3]); a_ = int(r[4]) * SPF + int(r[5])
        except ValueError: continue
        if h == 255: continue   # HARQ 없음(Msg3 등)
        if prev is not None and a_ + off < prev - 5000: off += 1024 * SPF   # SFN 랩어라운드
        a_ += off; prev = a_
        k = (d_, r[2], h)
        if k in last:
            g = a_ - last[k]
            if 0 < g <= 64: ivs[d_].append(g)           # 연속 데이터 구간의 재사용 간격만
        last[k] = a_; use[d_][h] = use[d_].get(h, 0) + 1
    for d_ in (0, 1):
        v = sorted(ivs[d_])
        if v:
            harq[(src, d_)] = dict(n=len(v), min=v[0], p10=v[len(v) // 10], med=v[len(v) // 2], ids=len(use[d_]),
                                   share=sorted(((h, c) for h, c in use[d_].items()), key=lambda x: x[0]))
# ---------- RLC (1회차 debug) ----------
rlc = {}
f = opn('gnb_dbg.log')
if f:
    t_st = []; tp = 0; delayed = 0
    for l in f:
        if 'RLC transmit status pdu' in l: t_st.append(float(l.split()[0]))
        elif 't_poll_retransmit expired' in l: tp += 1
        elif 'STATUS triggerered but should be delayed' in l: delayed += 1
    gaps = [(b - a) * 1000 for a, b in zip(t_st, t_st[1:])]
    rlc = dict(status=len(t_st), tpoll=tp, delayed=delayed, gap=stat(gaps))
# ---------- 설정값 관측 (k0, periodic BSR, t-Reassembly) ----------
obs = {}
_rar = []; _bsr = {}
for f_ in sorted(glob.glob(os.path.join(D, 'gnb*_mac_harq.tsv.gz'))):
    if 'dbg' in os.path.basename(f_) and any('dbg' not in os.path.basename(x) for x in glob.glob(os.path.join(D, 'gnb*_mac_harq.tsv.gz'))): pass
    rd = csv.reader(gzip.open(f_, 'rt'), delimiter='\t'); hdr = next(rd, [])
    ix = {h: i for i, h in enumerate(hdr)}
    ik = next((h for h in hdr if h.lower() == '_ws.col.info'), '_ws.col.info')
    if 'mac-nr.rnti-type' not in ix: continue
    prev = None; off = 0
    for r in rd:
        try:
            a_ = int(r[ix['mac-nr.sfn']]) * SPF + int(r[ix['mac-nr.slot']])
        except (ValueError, IndexError, KeyError): continue
        if prev is not None and a_ + off < prev - 5000: off += 1024 * SPF
        a_ += off; prev = a_
        rt = r[ix['mac-nr.rnti-type']]
        if rt == '2': _rar.append((os.path.basename(f_), (a_ % (1024 * SPF))))
        elif r[ix['mac-nr.direction']] == '0' and 'BSR' in (r[ix[ik]] if ik in ix and ix[ik] < len(r) else ''):
            _bsr.setdefault((f_, r[ix['mac-nr.rnti']]), []).append(a_)
if _rar and ra:
    rs_ = [x[1] for x in _rar]; k0s = []
    for r in ra:
        cands = [dslot(r['msg2'], x) for x in rs_ if dslot(r['msg2'], x) <= 8]
        if cands: k0s.append(min(cands))
    if k0s: obs['k0'] = dict(n=len(k0s), min=min(k0s), med=st.median(k0s), max=max(k0s))
if _bsr:
    iv = sorted(g for v in _bsr.values() for g in (b - a for a, b in zip(v, v[1:])) if 0 < g <= 64)
    if iv: obs['bsr'] = dict(n=len(iv), min=iv[0], med=st.median(iv), p90=iv[int(len(iv) * 0.9)])
_f = opn('gnb_dbg.log')
if _f: obs['treasm'] = sum(1 for l in _f if re.search(r't_reassembly.*expir|reassembly timer expired', l, re.I))
# ---------- 출력 ----------
def fmt(s, unit='slot', dec=0):
    if not s: return 'NA', 'NA'
    f = (lambda v: f'{v:.{dec}f}')
    a = f"{f(s['min'])} / {f(s['med'])} / {f(s['max'])}"
    b = f"{s['min']*SLOT_MS:.0f} / {s['med']*SLOT_MS:.0f} / {s['max']*SLOT_MS:.0f} ms" if unit == 'slot' else ''
    return a, b
name = os.path.basename(D)
_sm = opn('summary.txt')
if _sm:
    _m = re.search(r'결과 디렉터리: (\S+)', _sm.read())
    if _m: name = os.path.basename(_m.group(1).rstrip('/'))
L = []
L.append(f'# 베이스라인 타이밍 기준값 — {name}\n')
L.append(f'- 생성: {datetime.datetime.now():%Y-%m-%d %H:%M}, 원본: `{D}`')
L.append(f'- 셀: SCS {15*(SPF//10)} kHz → 1 slot = {SLOT_MS:g} ms, 1 frame = 10 ms = {SPF} slot')
L.append(f'- 표본: RA {len(ra)}회, RRC Setup {len(rs)}회, NGAP {len(cycles_ng)}회 (값은 min / median / max)')
L.append('- 주의: rfsim은 UE 접속 중 약 13배속. 무선 구간은 **slot**이 실제 타이밍, UE 처리가 끼는 구간(RRCSetupComplete 등)과 wall 기준 값은 배속 영향을 받음. 코어 경유 구간(NGAP)은 wall ms가 실제에 근접\n')
L.append('## 1. 기준값\n')
L.append('| 연결 타이머 (설정값) | 측정 항목 | 출처 | slot (min/med/max) | ms 환산 | 비고 |')
L.append('|---|---|---|---|---|---|')
def R(timer, item, src, slot, ms, note):
    L.append(f'| {timer or "—"} | {item} | {src} | {slot or "—"} | {ms or "—"} | {note} |')
def mrow(timer, item, src, key, note, unit='slot', dec=0):
    a, b = fmt(rows.get(key), unit, dec)
    if unit == 'slot': R(timer, item, src, a, b, note)
    else: R(timer, item, src, '', (a + ' ms') if a != 'NA' else 'NA', note)
rw = cfg.get('ra_rw'); crt = cfg.get('ra_crt')
pr = rows.get('prach_rar')
mrow(f'ra-ResponseWindow = {rw} slot' if rw else '', 'PRACH → RAR (Msg2 DCI)', 'gNB MAC log', 'prach_rar',
     f'PRACH 슬롯 기준 차이 {rw - pr["max"]} slot, 윈도우는 PRACH 이후 첫 PDCCH 기회부터 시작하므로 실제 여유는 이보다 약간 큼, NTN 지연 주입 시 우선 관찰' if rw and pr else '')
mrow(f'k2 = {cfg.get("k2_common")} (SIB1 공통 TDA) + Δ = 2 (μ=0)', 'RAR → Msg3', 'gNB MAC log', 'rar_msg3', '설정 k2+Δ와 일치 여부 확인용')
mrow(f'ra-ContentionResolutionTimer = {crt} ms' if crt else '', 'Msg3 → Msg4 ACK', 'gNB MAC log', 'msg3_msg4ack', 'Msg4 HARQ ACK 수신 시점 기준')
mrow('', 'PRACH → Msg4 ACK (RA 전체)', 'gNB MAC log', 'ra_total', '')
ra_a = rows.get('ra_attempts')
R(f'preambleTransMax = {cfg.get("ptmax")}', 'RA 시도 횟수', 'cycles.csv', '', f"{ra_a['min']} / {ra_a['med']:g} / {ra_a['max']} 회" if ra_a else 'NA', '전 회차 1회 성공 여부')
mrow('', 'RRCSetupRequest → RRCSetup', 'RRC 디코딩 SFN.slot', 'setupreq_setup', 'gNB 처리')
mrow('', 'RRCSetup → RRCSetupComplete', 'RRC 디코딩 SFN.slot', 'setup_complete', 'UE 처리 포함, 배속 영향')
mrow(f'T300 = {cfg.get("t300")} ms' if cfg.get('t300') else '', 'RRCSetupRequest → RRCSetupComplete', 'RRC 디코딩 SFN.slot', 'setupreq_complete', '')
mrow('', 'AS SMC → SMC Complete', 'RRC 디코딩 SFN.slot', 'as_smc', 'UE 처리 포함, 배속 영향')
mrow('T3510 = 15 s', 'Registration Request → Accept', 'NGAP pcap (InitialUEMessage → ICS Request)', 'reg_req_accept', 'wall', unit='ms', dec=1)
mrow('', 'Registration Request → Complete', 'NGAP pcap', 'reg_total', 'wall', unit='ms', dec=1)
mrow('T3580 = 16 s', 'PDU Session Est. (Req → ResourceSetupResponse)', 'NGAP pcap', 'pdu_session', 'wall', unit='ms', dec=1)
mrow('', 'Deregistration → UEContextReleaseComplete', 'NGAP pcap', 'release', 'wall, AMF 대기 약 200 ms 포함', unit='ms', dec=1)
k1 = cfg.get('k1_set')
k1t = f"k1 ∈ {{{', '.join(map(str, k1))}}}" if k1 else ''
if harq:
    gsrc = 'gnb' if any(k[0] == 'gnb' for k in harq) else None
    for (src, d_), v in sorted(harq.items()):
        if gsrc and src != gsrc: continue
        R(f"{k1t}, HARQ 프로세스 {v['ids']}개", f"HARQ 프로세스 순환 주기 ({'DL' if d_ else 'UL'})", 'MAC pcap HARQ ID 재사용 간격',
          f"{v['min']} / {v['med']} (p10 {v['p10']})", f"{v['min']*SLOT_MS:g} / {v['med']*SLOT_MS:g} ms",
          f"min / median (n={v['n']:,}), 포화 시 프로세스 수에 묶이므로 실제 HARQ RTT는 이 값 이하, RTT가 이 값을 넘으면 HARQ stall")
else:
    R(k1t, 'HARQ 프로세스 순환 주기', 'MAC pcap', '', 'NA', '관측값 없음 (*_mac_harq.tsv.gz 없음)')
if rlc:
    g = rlc.get('gap'); gtxt = f"{g['min']:.1f} / {g['med']:.1f} / {g['max']:.1f} ms (wall)" if g else 'NA'
    R('t-StatusProhibit (DRB 15 ms), t-PollRetransmit 45 ms', 'RLC status 간격 (c01 debug)', 'gnb_dbg.log', '', gtxt,
      f'status {rlc["status"]:,}건, t-PollRetransmit 만료 {rlc["tpoll"]}건, 지연 트리거 {rlc["delayed"]}건')
# ---- 설정값 항목: 관측 가능하면 관측, 불가능하면 사유 ----
if txt:
    k0v = '/'.join(map(str, cfg['k0'])) + ' slot' + ('' if cfg['k0_explicit'] else ' (필드 생략 → 0)')
    if obs.get('k0'):
        o = obs['k0']; R(f'k0 = {k0v}', 'Msg2 DCI → RAR PDSCH', 'gNB MAC log + MAC pcap (RA-RNTI)', f"{o['min']} / {o['med']:g} / {o['max']}", f"{o['min']*SLOT_MS:g} / {o['med']*SLOT_MS:g} / {o['max']*SLOT_MS:g} ms", f"n={o['n']}, RAR 기준 관측(데이터 PDSCH의 DCI 슬롯은 로그에 없음)")
    else:
        R(f'k0 = {k0v}', 'Msg2 DCI → RAR PDSCH', 'gNB MAC log + MAC pcap (RA-RNTI)', '', 'NA', '이 묶음에는 RAR 슬롯 추출본 없음, 다음 실행부터 관측')
    srp = cfg.get('srp')
    srt = f"SR 자원 주기 {cfg['sr_per']} slot (offset {cfg['sr_off']}), sr-TransMax {cfg.get('srmax')}, " if cfg.get('sr_per') else f"sr-TransMax {cfg.get('srmax')}, "
    srt += f'sr-ProhibitTimer {srp} ms' if srp is not None else 'sr-ProhibitTimer 미설정(→ 0 ms)'
    R(srt, '측정 불가: SR 송신 시점이 로그·MAC pcap에 없음 (PUCCH)', 'RRCSetup schedulingRequestConfig, PUCCH-Config', '', '', 'SR 자체는 설정됨(PUCCH SR 자원), sr-ProhibitTimer 미설정은 SR 기회마다 재전송 허용(SR 사이 대기 없음)을 뜻함, UE는 SR로 UL grant를 요청해 RRCSetupComplete 등 송신')
    if obs.get('bsr'):
        o = obs['bsr']; R(f"periodicBSR-Timer = {cfg.get('pbsr')} ms", 'BSR MAC CE 송신 간격 (UL)', 'MAC pcap UL C-RNTI', f"{o['min']} / {o['med']:g} / {o['p90']}", f"{o['min']*SLOT_MS:g} / {o['med']*SLOT_MS:g} / {o['p90']*SLOT_MS:g} ms", f"min / median / p90 (n={o['n']:,}), 버퍼 변화로 인한 정규 BSR이 섞여 설정값보다 짧은 간격 포함")
    else:
        R(f"periodicBSR-Timer = {cfg.get('pbsr')} ms", 'BSR MAC CE 송신 간격 (UL)', 'MAC pcap UL C-RNTI', '', 'NA', '이 묶음에는 BSR 추출본 없음, 다음 실행부터 관측')
    R(f"retxBSR-Timer = {cfg.get('rbsr')} ms", '측정 불가: 발생 조건 없음', 'RRCSetup bsr-Config', '', '', 'BSR 송신 후 UL grant 미수신 상황이 있어야 동작, 베이스라인에서는 grant가 항상 할당됨')
    if cfg['t_reasm']:
        tr = obs.get('treasm')
        R(' / '.join(f'{v} ms' for v in sorted(cfg['t_reasm'], reverse=True)) + ' (t-Reassembly, SRB / DRB)', 't-Reassembly 만료 횟수 (c01 debug)', 'gnb_dbg.log', '', f'{tr} 건' if tr is not None else 'NA', '지연 변동이 DRB 값을 넘으면 만료 발생, 지연 주입 시 우선 관찰')
    R(f"T301 = {cfg.get('t301')} ms", '측정 불가: 재수립 미발생', 'SIB1 ue-TimersAndConstants', '', '', 'RLF 후 RRCReestablishment 절차가 있어야 동작, 동기 손실 유도 시험 필요, NTN 왕복지연에서 별도 확인')
    R(f"T310 = {cfg.get('t310')} ms (N310 {cfg.get('n310')}, N311 {cfg.get('n311')})", '측정 불가: RLF 미발생', 'SIB1 ue-TimersAndConstants', '', '', 'out-of-sync 연속 감지가 있어야 동작, 고정 지연보다 동기 손실에 반응')
    R(f"T311 = {cfg.get('t311')} ms", '측정 불가: RLF 미발생', 'SIB1 ue-TimersAndConstants', '', '', 'RLF 선언 후 재수립 셀 탐색, NTN에서는 위성 이동·SIB19 재획득 시간이 더해짐')
L.append('\n## 2. 트래픽\n')
L.append('| 회차 | ping min / avg / max (mdev) ms | ping 손실 | iperf UL Mbps (손실 %, 지터 ms) | iperf DL Mbps (손실 %, 지터 ms) |')
L.append('|---|---|---|---|---|')
for pg in pings:
    u = next((x for x in ips if x['cycle'] == pg['cycle'] and x['dir'] == 'UL'), None); dl = next((x for x in ips if x['cycle'] == pg['cycle'] and x['dir'] == 'DL'), None)
    fi = lambda x: (f"{x['mbps']:.3f} ({x['loss']:.3f}, {x['jitter']:.3f})" + (f" · 배속 {x['spd']:.1f}x → 무선 시간 환산 {x['mbps']/x['spd']:.2f}" if x.get('spd') else '')) if x and x['loss'] is not None else (f"{x['mbps']:.3f}" if x else 'NA')
    L.append(f"| {pg['cycle']} | {pg['min']:.3f} / {pg['avg']:.3f} / {pg['max']:.3f} ({pg['mdev']:.3f}) | {pg['loss']:g}% | {fi(u)} | {fi(dl)} |")
if ips: L.append(f"\nUDP iperf 조건: {ips[0]['dur']} s, 대상 비트율 고정\n")
if tcps:
    L.append('\n### TCP (BDP 대 윈도우)\n')
    L.append('| 회차 | 방향 | Mbps (wall) | rfsim 배속 | 무선 시간 환산 Mbps | 재전송 | 평균 RTT ms wall (최대) | 최대 cwnd KiB | BDP KiB (wall Mbps × wall RTT) | cwnd / BDP |')
    L.append('|---|---|---|---|---|---|---|---|---|---|')
    for t in tcps:
        ratio = f"{t['cwnd'] / t['bdp']:.1f}" if t['cwnd'] and t['bdp'] else 'NA'
        rt = f"{t['rtt']:.2f} ({t['maxrtt']:.2f})" if t['rtt'] else 'NA'
        sp = f"{t['spd']:.1f}x" if t.get('spd') else 'NA'; air = f"{t['mbps']/t['spd']:.1f}" if t.get('spd') else 'NA'
        L.append(f"| {t['cycle']} | {t['dir']} | {t['mbps']:.2f} | {sp} | {air} | {t['retx'] if t['retx'] is not None else 'NA'} | {rt} | {t['cwnd']:.0f} | {t['bdp']:.1f} | {ratio} |" if t['cwnd'] and t['bdp'] else
                 f"| {t['cycle']} | {t['dir']} | {t['mbps']:.2f} | {sp} | {air} | {t['retx'] if t['retx'] is not None else 'NA'} | {rt} | NA | NA | NA |")
    L.append(f"\nTCP {tcps[0]['dur']} s, RTT·cwnd는 송신측 커널 통계(DL은 --get-server-output의 서버 값). cwnd/BDP가 1보다 크면 윈도우가 경로 지연을 채울 만큼 충분, 1 근처면 윈도우 제한. wall Mbps는 rfsim 배속만큼 부풀려진 값이라 셀 용량 비교는 무선 시간 환산 Mbps(= wall Mbps ÷ 배속, 슬롯 시간 기준)로 함, 배속은 data_cNN_marks.txt 구간의 gNB Frame.Slot 앵커 중앙값\n")
L.append('## 3. 회차별 원자료\n')
L.append('| # | 로그 | PRACH | Msg2 | Msg3 | Msg4 ACK | PRACH→RAR | RAR→Msg3 | Msg3→Msg4ACK |')
L.append('|---|---|---|---|---|---|---|---|---|')
sf = lambda s: f'{(s // SPF) % 1024}.{s % SPF}'
for i, r in enumerate(ra, 1):
    L.append(f"| {i} | {r['phase']} | {sf(r['prach'])} | {sf(r['msg2'])} | {sf(r['msg3'])} | {sf(r['msg4ack'])} | {dslot(r['prach'], r['msg2'])} | {dslot(r['msg2'], r['msg3'])} | {dslot(r['msg3'], r['msg4ack'])} |")
if harq:
    L.append('\n## 4. HARQ 프로세스 사용 분포\n')
    for (src, d_), v in sorted(harq.items()):
        tot = sum(c for h, c in v['share']) or 1
        L.append(f"- {src} {'DL' if d_ else 'UL'}: " + ', '.join(f"ID {h} {c*100/tot:.1f}%" for h, c in v['share']))
L.append('\n## 5. 산포 판단\n')
for k, lab in (('prach_rar', 'PRACH → RAR'), ('msg3_msg4ack', 'Msg3 → Msg4 ACK'), ('setupreq_complete', 'RRCSetupReq → Complete'), ('reg_total', 'Registration 전체'), ('pdu_session', 'PDU Session')):
    s = rows.get(k)
    if s: L.append(f"- {lab}: 폭 {s['max'] - s['min']:.1f} {'slot' if k in ('prach_rar','msg3_msg4ack','setupreq_complete') else 'ms'} (n={s['n']})")
out = os.path.join(D, 'baseline.md'); open(out, 'w').write('\n'.join(L) + '\n')
json.dump(dict(rows=rows, cfg=cfg, rlc=rlc, pings=pings, iperf=ips, tcp=tcps, harq={f'{k[0]}_{"DL" if k[1] else "UL"}': v for k, v in harq.items()}, ra=ra), open(os.path.join(D, 'baseline_timing.json'), 'w'), indent=1, default=str)
print(out)
TIMINGPY
  python3 "$py" "$dir" "$spf" && log "타이밍 기준값: $dir/baseline.md"
  rm -f "$py"
  chown "$REAL_USER": "$dir"/baseline.md "$dir"/baseline_timing.json 2>/dev/null
}

# =============================== bundle ======================================
run_conf() {  # run_conf <run_dir> <gnb|ue> → 이 run이 실제로 쓴 구성 파일 경로 (없으면 빈 줄)
  local dir=$1 role=$2 src
  [[ -f $dir/$role.conf ]] && { echo "$dir/$role.conf"; return; }
  src=$(sed -n "s/^${role^^}_CONF=//p" "$dir/run.env" 2>/dev/null | head -1); src=$(eval "printf '%s' $src" 2>/dev/null)
  [[ -n $src && -f $dir/$(basename "$src") ]] && echo "$dir/$(basename "$src")"
  return 0
}

cmd_analyze() {  # analyze <run_dir> — 판정에 필요한 분석을 결과 디렉터리에 만듦 (run 끝에 자동. 업로드 묶음과 무관)
  #   구성 요약, T 이벤트 수, tshark RRC 디코딩·HARQ 필드, b3 암호화 확인, 타이밍 기준값 → 그 뒤 BL 판정을 다시
  need_run_dir analyze "${1:-}"
  local dir=${1%/} f b c src
  shopt -s nullglob
  local raws=("$dir"/*.raw) txts=("$dir"/*.T.txt)
  if (( ${#raws[@]} && ! ${#txts[@]} )); then cmd_post "$dir"; fi
  # 구성 요약 (BL 판정 대상인 기본 구성인지)
  c=$(run_conf "$dir" gnb)
  if [[ -n $c ]]; then
    src=$(sed -n 's/^GNB_CONF=//p' "$dir/run.env" 2>/dev/null | head -1); src=$(eval "printf '%s' $src" 2>/dev/null)
    conf_summary "$c" "${src:-gnb.conf}" >"$dir/conf_summary.txt"
  fi
  # T 이벤트 수 (HARQ 재전송률 등, BL-09)
  for f in "$dir"/*.T.txt; do
    b=$(basename "$f" .T.txt)
    grep -o -E "\b(GNB|NRUE|UE|ENB)_[A-Z0-9_]+" "$f" | sort | uniq -c | sort -rn >"$dir/${b}_T_counts.txt"
  done
  # RRC 디코딩 (tshark 있을 때, gNB 기록만) (BL-01/02/04/06/07)
  if command -v tshark >/dev/null; then
    local H="--enable-heuristic $WS_HEUR" p fr sib
    for p in "$dir"/gnb*.mac_udp.pcap "$dir"/sec_gnb.mac_udp.pcap; do
      b=$(basename "$p" .mac_udp.pcap)
      log "tshark 디코딩: $b"
      tshark -r "$p" $H -Y nr-rrc -T fields -E header=y \
        -e frame.number -e mac-nr.sfn -e mac-nr.slot -e mac-nr.rnti -e udp.length -e _ws.col.Info \
        2>/dev/null | gzip >"$dir/${b}_rrc_fields.tsv.gz"
      tshark -r "$p" $H -Y nr-rrc 2>/dev/null | awk '$NF!="MIB" && $NF!="SIB1"' >"$dir/${b}_rrc_dedicated_list.txt"
      awk '!($0 ~ /NR RRC [0-9]+ Measurement Report/)' "$dir/${b}_rrc_dedicated_list.txt" >"$dir/${b}_rrc_core_list.txt"
      fr=$(awk '{print $1}' "$dir/${b}_rrc_core_list.txt" | paste -sd, -)
      sib=$(zcat "$dir/${b}_rrc_fields.tsv.gz" | awk -F'\t' '$6=="SIB1"{print $1; exit}')
      [[ -n $sib ]] && fr="$sib${fr:+, $fr}"
      [[ -n $fr ]] && tshark -r "$p" $H -Y "frame.number in {$fr}" -V 2>/dev/null | gzip >"$dir/${b}_rrc_core_full.txt.gz"
      # HARQ 프로세스별 사용 시점 (C-RNTI 데이터 PDU, 방향 0=UL 1=DL) → 실효 HARQ RTT·프로세스 분포
      #   + RA-RNTI(RAR) 행: k0 관측(Msg2 DCI 슬롯 대비 RAR PDSCH 슬롯), Info 열: BSR MAC CE 송신 간격 관측
      tshark -r "$p" $H -Y "(mac-nr.rnti-type == 3 && mac-nr.harqid) || mac-nr.rnti-type == 2" -T fields -E header=y \
        -e frame.number -e mac-nr.direction -e mac-nr.rnti -e mac-nr.harqid -e mac-nr.sfn -e mac-nr.slot \
        -e mac-nr.rnti-type -e _ws.col.Info \
        2> >(grep -v "Running as user" >"$dir/${b}_mac_harq.err") | gzip >"$dir/${b}_mac_harq.tsv.gz"
      sleep 1
      [[ -s $dir/${b}_mac_harq.err ]] && log "[경고] HARQ 필드 추출 오류 → ${b}_mac_harq.err (필드 이름: tshark -G fields | grep mac-nr)" || rm -f "$dir/${b}_mac_harq.err"
    done
  else
    log "[경고] tshark 없음 → RRC 디코딩 생략 (sudo apt install tshark): BL-01·02·04·06 일부 미측정"
  fi
  # b3 암호화 확인 (BL-05): MAC 기록 원문에서 ping 기본 내용(0x10 0x11 … 0x27)을 찾음. NEA0 기록엔 있고 NEA2 기록엔 없어야 함
  [[ -f $dir/sec_gnb.mac_udp.pcap ]] && sec_cipher_check "$dir" "$dir"
  # 타이밍 기준값 (BL-03 단계별 지연) → baseline.md, baseline_timing.json
  cmd_timing "$dir" || log "[경고] 타이밍 기준값 계산 실패"
  # BL 판정 (RRC 디코딩·타이밍까지 넣어 다시)
  cmd_summary "$dir" >/dev/null
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  return 0
}

cmd_bundle() {  # bundle <run_dir> — 업로드 묶음 (분석 결과 + 구성 + 로그 압축). 분석이 없으면 먼저 analyze
  need_run_dir bundle "${1:-}"
  local dir=${1%/}
  local up=$dir/upload name f role c
  name=$(basename "$dir")
  shopt -s nullglob
  local dec=("$dir"/*_rrc_fields.tsv.gz) pc=("$dir"/gnb*.mac_udp.pcap)
  if [[ ! -f $dir/bl_dash.json || ! -f $dir/baseline_timing.json ]] || (( ${#pc[@]} && ! ${#dec[@]} )); then cmd_analyze "$dir"; fi
  rm -rf "$up"; mkdir -p "$up"
  # 판정·분석 결과, 회차 지표·데이터 시험
  for f in summary.txt bl_summary.txt bl_dash.json cycles.csv data.csv run.env summary.env runner.log progress.json bl07_entity.txt baseline.md baseline_timing.json \
           conf_summary.txt sec_cipher.json cycles_sec.csv data_sec.csv gnb_sec.conf oai.diff hook_meta.json \
           "$dir"/data_c* "$dir"/data_s* "$dir"/*_T_counts.txt "$dir"/*_rrc_*.txt "$dir"/*_rrc_*.gz "$dir"/*_mac_harq.tsv.gz; do
    f=${f#"$dir"/}; [[ -f $dir/$f ]] && cp "$dir/$f" "$up/"
  done
  # 실제 사용한 구성 (gnb.conf, ue.conf 고정 이름, uecap.xml)
  for role in gnb ue; do
    c=$(run_conf "$dir" $role)
    if [[ -n $c ]]; then cp "$c" "$up/$role.conf"; else log "[경고] $role 구성 파일을 실행 디렉터리에서 찾지 못함"; fi
  done
  [[ -f $dir/uecap.xml ]] && cp "$dir/uecap.xml" "$up/"
  # 로그 (gzip): gNB 단계별, UE 회차별, OAI 통계 파일
  for f in "$dir"/gnb*.log "$dir"/sec_gnb.log "$dir"/ue_c*.log "$dir"/ue_s*.log "$dir"/*nr*_stats.log; do
    [[ $f == *.raw.log || $f == *.mac*.log || $f == *.replay.log ]] && continue
    gzip -c "$f" >"$up/$(basename "$f").gz"
  done
  # NGAP만 (GTP-U 제외) (BL-08/10)
  if [[ -f $dir/ngap_gtpu.pcap ]] && command -v tcpdump >/dev/null; then
    tcpdump -r "$dir/ngap_gtpu.pcap" -w "$up/ngap_only.pcap" sctp >/dev/null 2>&1
  fi
  local tgz=$dir/${name}_upload.tar.gz
  tar czf "$tgz" -C "$up" .
  rm -rf "$up"   # 묶음 안에 다 있으므로 풀어 둔 사본은 지움 (결과 디렉터리에 같은 파일 두 벌 방지)
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  log "업로드 묶음: $tgz ($(du -h "$tgz" | cut -f1), 파일 $(tar tzf "$tgz" | grep -vc '/$')개)"
  if (( CLEAN_RAW )); then
    local before; before=$(du -sh "$dir" | cut -f1)
    rm -f "$dir"/*.raw "$dir"/*.mac.pcap "$dir"/*.mac_udp.pcap "$dir"/*.T.txt
    log "CLEAN_RAW: 원본 삭제 ($before → $(du -sh "$dir" | cut -f1))"
  fi
}

sec_cipher_check() {  # sec_cipher_check <run_dir> <upload> → sec_cipher.json (두 곳에)
  local dir=$1 up=$2 p lc
  python3 - "$dir" <<'PY_CIPH' >"$dir/sec_cipher.json"
import glob, json, os, sys
D = sys.argv[1]
PAT = bytes(range(0x10, 0x28))   # iputils ping 기본 내용 (timeval 16바이트 뒤 0x10, 0x11, …) 중 24바이트
out = {}
for p in sorted(glob.glob(f"{D}/gnb*.mac_udp.pcap") + glob.glob(f"{D}/sec_gnb.mac_udp.pcap")):
    b = open(p, "rb").read()
    out[os.path.basename(p)] = dict(pattern=b.count(PAT), bytes=len(b))
print(json.dumps(dict(pattern="0x10..0x27 (ping 기본 내용 24바이트)", files=out)))
PY_CIPH
  if command -v tshark >/dev/null; then   # NEA2 기록에 DRB(LCID 4) PDU가 실제로 있는지 (없으면 '패턴 없음'이 암호화 증거가 못 됨)
    for p in "$dir"/gnb*.mac_udp.pcap "$dir"/sec_gnb.mac_udp.pcap; do
      lc=$(tshark -r "$p" --enable-heuristic "$WS_HEUR" -Y "mac-nr.ulsch.lcid == 4 || mac-nr.dlsch.lcid == 4" -T fields -e frame.number 2>/dev/null | wc -l)
      python3 -c 'import json,sys; f=sys.argv[1]; d=json.load(open(f)); d["files"].setdefault(sys.argv[2], {})["drb_pdus"]=int(sys.argv[3]); json.dump(d, open(f,"w"))' \
        "$dir/sec_cipher.json" "$(basename "$p")" "$lc"
    done
  fi
  [[ $up -ef $dir ]] || cp "$dir/sec_cipher.json" "$up/"
  log "b3 암호화 확인: $(python3 -c 'import json,sys; print(", ".join(f"{k} 패턴 {v.get("pattern")}·DRB PDU {v.get("drb_pdus","?")}" for k,v in json.load(open(sys.argv[1]))["files"].items()))' "$dir/sec_cipher.json")"
}

# =============================== info ========================================
cmd_info() {  # info --json — 웹 화면(test_web.py)이 쓰는 설정·파일·회차 구조·시험 항목 (root 불필요)
  local v args=()
  for v in SCRIPT_DIR SITE_ENV OAI_DIR BUILD_DIR CONF_DIR OUT_ROOT TRACER_DIR GNB_CONF UE_CONF UECAP_FILE UE_OPTS CYCLES DEBUG_FIRST \
           DATA_CYCLES IPERF_PROTO IPERF_UDP_BW IPERF_TIME PING_COUNT HOLD_SEC T_DB PHASES_DEFAULT SEC_CYCLES SEC_CIPHER SEC_INTEGRITY; do
    args+=("$v=${!v}")
  done
  args+=("SCRIPT=$SCRIPT_DIR/$(basename "$0")")
  python3 - "${args[@]}" <<'PY_INFO'
import json, os, sys
A = dict(a.split('=', 1) for a in sys.argv[1:])
g = lambda k, d='': A.get(k, d)
ex = lambda p: bool(p) and os.path.exists(p)
B = lambda p: os.path.basename(p) if p else ''
cy, dbg = g('CYCLES', '20'), g('DEBUG_FIRST', '1') == '1'
cap = B(g('UECAP_FILE')) if ex(g('UECAP_FILE')) else '기본값(band 1)'
UE = lambda note: dict(label='UE', role='일반 UE', conf=B(g('UE_CONF')), uecap=cap, note=note, opts='UE_OPTS (band 256, 52 PRB)')
data = g('DATA_CYCLES') or '없음'
P = [
    dict(id='b1', title='1회차 · debug 로그', tcs=['BL-07', 'BL-01', 'BL-03', 'BL-04', 'BL-05', 'BL-06', 'BL-08', 'BL-10'], variants=[dict(
        id='b1', title='gNB·UE debug (RLC·PDCP)', mode='sequential', gnb=dict(conf=B(g('GNB_CONF')), note='gnb_dbg: DEBUG_OPTS (PDCP·RLC debug) → BL-07 개체 초기화값'),
        ues=[UE('1회차' + (', 데이터 시험' if data == 'all' or '1' in data.split() else ''))],
        steps=['gNB 기동 (debug) → NG Setup', 'UE 기동 → 접속(TUN) → 데이터(해당 회차) → 유지', 'UE SIGINT → Deregistration → gNB context 삭제 확인', 'BL-07 개체 줄 추출 → gNB 정지',
               '중간 분석: 1회차 기록 변환·판정 (PHASE_ANALYSIS=1)'])],
         looks=['RLC·PDCP 개체가 구성값대로 생성되는가 (BL-07)', 'SN이 4,095를 넘어 18비트로 동작하는가 (부하 회차)', '1회차 접속·해제가 정상인가 (나머지 BL 항목의 첫 표본)'],
         available=dbg, skip='' if dbg else 'DEBUG_FIRST=0'),
    dict(id='b2', title=f'나머지 회차 · info 로그 ({cy}회까지)', tcs=['BL-01', 'BL-02', 'BL-03', 'BL-04', 'BL-05', 'BL-06', 'BL-08', 'BL-09', 'BL-10'], variants=[dict(
        id='b2', title='반복 접속·해제', mode='sequential', gnb=dict(conf=B(g('GNB_CONF')), note='gnb: info 로그, 한 번 기동해 회차 동안 유지'),
        ues=[UE(f'{2 if dbg else 1}~{cy}회차 재기동, 데이터 {data} 회차')],
        steps=['gNB 기동 (info)', f'회차마다 UE 기동 → 접속 → 데이터({g("IPERF_PROTO")} {g("IPERF_UDP_BW")} × {g("IPERF_TIME")} s, ping {g("PING_COUNT")}) → {g("HOLD_SEC")} s 유지 → SIGINT 해제',
               'gNB 정지 → 변환(T 기록) → 판정 → 업로드 묶음'])],
         looks=['접속·해제 성공률 100%, context 누수 0 (BL-03·04·10)', '회차별 NGAP 건수·바이트가 일정한가 (BL-08)', '데이터 손실 0, HARQ 오류 0 (BL-09)',
                'SSB·SIB1 주기, capability 조회 필터 (RRC 디코딩, BL-01·02·06)'], available=True, skip=''),
    dict(id='b3', title=f"암호화 · {g('SEC_CIPHER', 'nea2').upper()} ({g('SEC_CYCLES', '2')}회)", tcs=['BL-05'], variants=[dict(
        id='b3', title=f"{g('SEC_CIPHER', 'nea2')}/{g('SEC_INTEGRITY', 'nia2')} 접속·데이터", mode='sequential',
        gnb=dict(conf='gnb_sec.conf', note=f"실행 때 {B(g('GNB_CONF'))}에서 만듦: security 알고리즘만 {g('SEC_CIPHER', 'nea2')}/{g('SEC_INTEGRITY', 'nia2')}, DRB 암호화 켬"),
        ues=[UE(f"s01~s{int(g('SEC_CYCLES', '2') or 0):02d}, 매 회차 ping·iperf3 UDP")],
        steps=['gNB 재기동 (gnb_sec.conf)', '회차마다 UE 기동 → 접속 → ping·iperf UDP UL·DL → 해제', 'gNB 정지',
               '묶음 단계: MAC 기록에서 ping 내용이 보이는지 (NEA0 회차와 비교), SMC 뒤 SRB1 RRC가 디코딩되는지'])],
         looks=['gNB가 고른 ciphering이 설정한 알고리즘인가', '암호화 상태에서 접속·데이터 손실 0인가',
                '실제로 암호화됐는가: 사용자 데이터 평문(ping 내용)이 NEA2 기록에 없고, SMC 뒤 RRC가 디코딩되지 않음'],
         available=g('SEC_CYCLES', '2') not in ('', '0'), skip='' if g('SEC_CYCLES', '2') not in ('', '0') else 'SEC_CYCLES=0'),
]
TC = lambda tc, item, ph, what: dict(tc=tc, item=item, ph=ph, what=what)
T = dict(intro='RedCap·NTN을 켜기 전 평범한 NR 셀(band 256, 10 MHz, 무잡음 rfsim)에서 셀 탐색부터 해제까지를 반복 기록 → 이후 모든 그룹의 대조군', topics=[
    dict(name='SI·접속', sub='셀이 보이고, SIB1을 받고, 랜덤 액세스가 끝나는지', tcs=[
        TC('BL-01', 'SSB 송출 및 셀 탐색·동기', 'b2', 'SSB(MIB) 송출 주기·위치, UE 셀 탐색·동기 성공'),
        TC('BL-02', 'SIB1 방송 및 SI 스케줄링', 'b2', 'SIB1 송출 주기·크기 여유, SI 윈도우 (SIB2 이후 미구성)'),
        TC('BL-03', '랜덤 액세스 4단계 절차', 'b2', 'RA 성공률, Msg1~Msg4 단계별 지연(slot), 타이머 만료 0 → NT-23·24 대조군')],
         figs=[dict(type='seq', title='셀 탐색부터 RA까지', lanes=['UE', 'gNB'], msgs=[
             dict(f=1, t=0, l='SSB · MIB', sub='주기·위치 (ssb-PeriodicityServingCell)', tc=['BL-01']),
             dict(f=0, t=0, l='셀 탐색 → 동기', tc=['BL-01']),
             dict(f=1, t=0, l='SIB1', sub='주기·크기 여유 (최대 372 B)', tc=['BL-02']),
             dict(f=0, t=1, l='Msg1 PRACH', tc=['BL-03']), dict(f=1, t=0, l='Msg2 RAR', sub='ra-ResponseWindow 안', tc=['BL-03']),
             dict(f=0, t=1, l='Msg3 RRCSetupRequest', tc=['BL-03']), dict(f=1, t=0, l='Msg4 RRCSetup → HARQ-ACK', sub='경합 해소, 단계별 slot 기록', tc=['BL-03'])])]),
    dict(name='연결 수립', sub='RRC 연결, 보안, 능력 조회, DRB, 등록·PDU 세션이 끝나는지', tcs=[
        TC('BL-04', 'RRC 연결 수립', 'b2', 'RRC Setup 성공률, T300 만료 0, SRB1 초기 구성 디코딩'),
        TC('BL-05', '보안 활성화 절차', 'b3', f"NAS·AS 보안 모드 성공 (b1·b2 NEA0), {g('SEC_CIPHER', 'nea2').upper()} 회차에서 실제 암호화·데이터 확인"),
        TC('BL-06', 'UE capability 조회 및 반영', 'b2', 'capability 조회 필터 band, 수신 값의 후속 구성 반영 (mcs-Table)'),
        TC('BL-07', 'DRB 설정 및 RRCReconfiguration', 'b1', 'DRB 생성, RLC·PDCP 개체 초기화값, 18비트 SN 동작 (1회차 debug)'),
        TC('BL-08', 'NAS Registration 및 PDU Session 수립', 'b2', '등록·PDU 세션 성공, 회차당 NGAP 건수·바이트 → OH-06 대조군')],
         figs=[dict(type='seq', title='RRC 연결부터 PDU 세션까지', lanes=['UE', 'gNB', '5GC'], msgs=[
             dict(f=1, t=0, l='RRCSetup', sub='SRB1 RLC AM 초기 구성', tc=['BL-04']), dict(f=0, t=1, l='RRCSetupComplete + Registration Request', tc=['BL-04', 'BL-08']),
             dict(f=2, t=0, l='Authentication · NAS Security Mode', tc=['BL-05']),
             dict(f=1, t=0, l='AS Security Mode Command', sub=f"알고리즘 (b1·b2 NEA0, b3 {g('SEC_CIPHER', 'nea2').upper()})", tc=['BL-05']),
             dict(f=1, t=0, l='UECapabilityEnquiry', sub='frequencyBandListFilter', tc=['BL-06']), dict(f=0, t=1, l='UECapabilityInformation', tc=['BL-06']),
             dict(f=1, t=0, l='RRCReconfiguration', sub='DRB 1, RLC·PDCP 구성, mcs-Table', tc=['BL-07', 'BL-06']),
             dict(f=0, t=2, l='Registration Complete · PDU Session', sub='N3 터널, UE IP', tc=['BL-08'])])]),
    dict(name='데이터·해제', sub='데이터가 손실 없이 오가고, 해제·재접속을 반복해도 상태가 남지 않는지', tcs=[
        TC('BL-09', '상·하향 데이터 전달 및 L2 동작', 'b2', 'ping·iperf3 양방향 손실 0, HARQ 재전송·오류, TCP cwnd/BDP'),
        TC('BL-10', '연결 해제 · 상태 전이 · 재접속', 'b2', '해제·재접속 성공률, gNB context 생성 = 삭제, 1회 재접속 비용')],
         figs=[dict(type='slots', title=f'회차 구성 ({cy}회' + (' 중 앞 10회)' if int(cy) > 10 else ')'), n=min(10, int(cy)), axis='회차', base=1, rows=[
             dict(l='gNB', cells=[dict(s=0, l='dbg')] + [dict(s=i, l='info') for i in range(1, min(10, int(cy)))]),
             dict(l='UE 접속', cells=[dict(s=i, l='접속', k='ul') for i in range(min(10, int(cy)))]),
             dict(l='데이터', cells=[dict(s=0, l='iperf', k='ul')] if (data == 'all' or '1' in data.split()) else [])],
               spans=[dict(r=0, a=0, b=0, l='b1 debug', tc=['BL-07']), dict(r=0, a=1, b=max(1, min(10, int(cy)) - 1), l='b2 info: 매 회차 UE 재기동 → 해제', tc=['BL-10'])],
               note='데이터 회차: DATA_CYCLES (기본 1회차), 손실·HARQ 분포 기록', tc=['BL-09'])])])
files = [dict(role=r, path=p, exists=ex(p)) for r, p in (('gNB conf', g('GNB_CONF')), ('UE conf', g('UE_CONF')), ('UE uecap', g('UECAP_FILE')), ('T 메시지 DB', g('T_DB')))]
print(json.dumps(dict(
    group='BL', title='베이스라인 시험', script=g('SCRIPT'), script_dir=g('SCRIPT_DIR'), env_file=os.path.join(g('SCRIPT_DIR'), 'baseline.env'),
    site_env=g('SITE_ENV'), run_prefix='bl_', hook_tool=(lambda p_: p_ if os.path.isfile(p_) else '')(os.path.join(g('SCRIPT_DIR'), 'bl_hooks.sh')), phase_select=False,   # BL 수정 패치(bl_fix_*)
    paths=dict(OAI_DIR=g('OAI_DIR'), BUILD_DIR=g('BUILD_DIR'), CONF_DIR=g('CONF_DIR'), OUT_ROOT=g('OUT_ROOT')),
    bins={b: ex(os.path.join(g('BUILD_DIR'), b)) for b in ('nr-softmodem', 'nr-uesoftmodem')},
    tracer=ex(os.path.join(g('TRACER_DIR'), 'record')), files=files,
    default_phases=g('PHASES_DEFAULT').split(), phases=P, tests=T,
    run_opts=[dict(k='CYCLES', v=cy, l='회차 수'), dict(k='DATA_CYCLES', v=g('DATA_CYCLES'), l='데이터 회차 (all, 목록, 빈 값=없음)'),
              dict(k='IPERF_PROTO', v=g('IPERF_PROTO'), l='iperf (udp·tcp·both)'), dict(k='IPERF_UDP_BW', v=g('IPERF_UDP_BW'), l='UDP 비트율'),
              dict(k='IPERF_TIME', v=g('IPERF_TIME'), l='iperf 시간 (s)'), dict(k='SEC_CYCLES', v=g('SEC_CYCLES'), l='암호화 회차 b3 (0=생략)'),
              dict(k='SEC_CIPHER', v=g('SEC_CIPHER'), l='b3 암호 알고리즘 (nea1·nea2·nea3)')]), ensure_ascii=False))
PY_INFO
}

cmd_help() {
  case ${1:-} in
    b1) sed -n '/^#   b1 /,/^#   b2 /p' "$0" | sed '$d; s/^# \{0,1\}//' ;;
    b2) sed -n '/^#   b2 /,/^#   b3 /p' "$0" | sed '$d; s/^# \{0,1\}//' ;;
    b3) sed -n '/^#   b3 /,/^#   b1이 /p' "$0" | sed '$d; s/^# \{0,1\}//' ;;
    env) echo "설정 변수 (환경변수, -c <파일>, 스크립트 옆 baseline.env 순으로 덮어씀):"
         sed -n '/^# ---* 설정 -/,/^# -----------------*$/p' "$0" | grep -E '^[A-Z_]+=' | sed -E 's/=\$\{[A-Z_]+[:-]+/  기본 /; s/\}( *#|$)/   #/' ;;
    *) sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'
       echo; echo "자세히: $0 help b1 | b2 | b3 | env" ;;
  esac
}

case "${1:-}" in
  check)   cmd_check ;;
  run)     cmd_run ;;
  post)    cmd_post "${2:-}" ;;
  summary) cmd_summary "${2:-}" ;;
  bundle)  cmd_bundle "${2:-}" ;;
  analyze) cmd_analyze "${2:-}" ;;
  timing)  cmd_timing "${2:-}" ;;
  info)    cmd_info ;;
  cn5g)    need_root; cmd_cn5g "${2:-status}" ;;
  help|-h|--help) cmd_help "${2:-}" ;;
  *) cmd_help; exit 1 ;;
esac
