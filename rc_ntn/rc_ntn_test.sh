#!/bin/bash
# =============================================================================
# rc_ntn_test.sh — RN 그룹(RedCap over NTN: RedCap UE가 재생형 LEO NTN 셀에 접속) 시험 (OAI rfsim + T-tracer)
#        ./rc_ntn_test.sh init                gnb_ntn.conf(+ RedCap 블록) → gnb_rn.conf, ue_ntn.conf(IMSI만) → ue_rn.conf·ue_rn2.conf,
#                                             uecap_rc.xml → uecap_rn.xml(UE A) · uecap_rn2.xml(UE B: 2Rx·긴 SN 보고)
#   sudo ./rc_ntn_test.sh check               도구·환경·입력 파일·NTN+RedCap 설정·시험용 훅 점검
#   sudo ./rc_ntn_test.sh run [r1 .. r4]      회차 실행 (생략 시 전부). 끝나면 post·observe·summary·bundle 자동
#   sudo ./rc_ntn_test.sh post <run_dir>      T 기록(.raw) → Wireshark용 pcap·텍스트
#        ./rc_ntn_test.sh observe <run_dir>   관측 정리 (rn_observations.md, obs/rn.json)
#        ./rc_ntn_test.sh summary <run_dir>   RN 항목별 결과표 (rn_summary.txt) + 대시보드 데이터 (rn_dash.json)
#   sudo ./rc_ntn_test.sh bundle <run_dir>    업로드 묶음 (<run_dir>/<이름>_upload.tar.gz)
#        ./rc_ntn_test.sh help [r1..r4|env]   사용법, 회차별 상세, 설정 변수
#   sudo ./rc_ntn_test.sh cn5g up|down|status|init   코어망 컨테이너 (docker compose)
#
# 시험 대상: NT 그룹의 NTN 셀(gnb_ntn.conf: SIB19·Koffset·rfsim 위성 채널)에 RC 그룹의 RedCap 블록(SIB1 RedCap IE)을 함께 넣은 셀.
#   UE는 모두 RedCap UE: RedCap capability + nrUE --redcap(Msg3 LCID 35, rc_redcap 훅) + NTN UE 동기 옵션
#   (UE_NTN_OPTS: 채널 모델·초기 Doppler·시간 drift). 일반 NR UE는 셀이 받지 않을 것이라 쓰지 않음.
#   UE A(uecap_rn.xml: 1Rx·긴 SN 미보고)는 모든 회차, UE B(uecap_rn2.xml: 2Rx·긴 SN 보고)는 r3에서 A와 함께 (RN-06, RC-13과 같은 방식)
# 공용 함수: ../common/lib.sh (기록·진행·네임스페이스·T 변환·check 출력·코어망)
#
# 회차
#   r1  RN-01, 02, 08   SIB1(RedCap) + SIB19(NTN) 동시 방송 셀 접속: UE 연결 전 R1_PRE s 방송 수집 → 접속·PDU 세션·ping
#                       → R1_HOLD s 유지(그동안 SIB19 갱신 계속) → 다시 ping → 해제. gNB MAC pcap(--opt)로 SI 크기·주기
#   r2  RN-03           반복 접속 R2_CYCLES회 (MAC debug): Msg3 LCID 35 → gNB MAC RedCap 식별, PRACH→RAR 슬롯과 RAR 창,
#                       RAR 창 만료(재전송) 수. RedCap 전용 Msg1 자원은 SIB1에 있는지만 봄 (OAI 미지원이면 해당 없음)
#   r3  RN-04, 05, 06   RedCap UE A·B 동시 접속 + MAC debug: 동시 UDP DL → UL (R3_TIME s) → B 해제 → A 단독 UDP DL·UL. 할당 전수 검사:
#                       상향 슬롯 = DCI 슬롯 + k2 + Koffset (하향 HARQ-ACK은 k1 + Koffset), PRB ⊂ RedCap BWP(셀이 RedCap 대역
#                       이내면 해당 없음), HARQ 32 / 피드백 끔, 같은 슬롯 DL·UL, 두 UE의 구성 분리(SN 길이)·같은 슬롯 PRB 겹침
#   r4  RN-07           긴 전송: TCP DL R4_TIME s (iperf3 1 s 간격) → 처리량 시계열·멈춤 구간, PDCP·RLC SN 길이, SN/COUNT 오류 로그
#
# 파일 (CONF_DIR, 기본: 스크립트 위치)
#   gnb_rn.conf   gNB (gnb_ntn.conf + [RedCap] 블록). init이 ../ntn/gnb_ntn.conf와 ../redcap/gnb_rc.conf에서 만듦
#   ue_rn.conf    RedCap UE A (ue_ntn.conf의 IMSI를 RN_IMSI로, 기본 …037 = RC 그룹 RedCap UE 가입자)
#   uecap_rn.xml  UE A capability (../redcap/uecap_rc.xml 복사: 1Rx·긴 SN 미보고)
#   ue_rn2.conf   RedCap UE B (IMSI RN2_IMSI, 기본 …038 = RC 그룹 RedCap UE 2 가입자)
#   uecap_rn2.xml UE B capability (uecap_rc.xml에서 긴 SN·twoLayers 주석 해제: 2Rx·긴 SN 보고)
# UE 배치: 네트워크 네임스페이스 rn_u(10.234.1.0/24, UE A)·rn_u2(10.235.1.0/24, UE B). iptables는 건드리지 않으며 종료 시 삭제한다.
# 설정은 아래 기본값을 쓰고, 같은 이름의 환경변수나 -c <env 파일>(없으면 스크립트 옆 rn.env)로 덮어쓴다.
#   sudo R2_CYCLES=5 ./rc_ntn_test.sh run r2
# =============================================================================
set -u

REAL_USER=${SUDO_USER:-${USER:-$(id -un)}}
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
ORIG_PWD=$PWD
SCRIPT_DIR=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)
ENV_SNAP=$(export -p)   # 명령행·환경변수로 준 값이 env 파일보다 우선
if [[ "${1:-}" == "-c" ]]; then
  [[ -f "${2:-}" ]] || { echo "설정 파일 없음: ${2:-}" >&2; exit 1; }
  # shellcheck disable=SC1090
  source "$2"; SITE_ENV=$2; shift 2
elif [[ -f $SCRIPT_DIR/rn.env ]]; then
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/rn.env"; SITE_ENV=$SCRIPT_DIR/rn.env
fi
eval "$ENV_SNAP" 2>/dev/null; unset ENV_SNAP
SITE_ENV=${SITE_ENV:-}

# ------------------------------- 설정 ----------------------------------------
OAI_DIR=${OAI_DIR:-$REAL_HOME/openairinterface5g}
BUILD_DIR=${BUILD_DIR:-$OAI_DIR/cmake_targets/ran_build/build}
CONF_DIR=${CONF_DIR:-$SCRIPT_DIR}
GNB_CONF=${GNB_CONF:-$CONF_DIR/gnb_rn.conf}
UE_CONF=${UE_CONF:-$CONF_DIR/ue_rn.conf}
UECAP=${UECAP:-$CONF_DIR/uecap_rn.xml}
UE_CONF_B=${UE_CONF_B:-$CONF_DIR/ue_rn2.conf}   # r3 두 번째 RedCap UE (RN-06)
UECAP_B=${UECAP_B:-$CONF_DIR/uecap_rn2.xml}     # 2Rx + 긴 SN 보고 (UE A와 capability가 다름)
NT_DIR=${NT_DIR:-${SCRIPT_DIR%/*}/ntn}          # init 입력: NT 그룹 폴더 (gnb_ntn.conf, ue_ntn.conf)
RC_DIR=${RC_DIR:-${SCRIPT_DIR%/*}/redcap}       # init 입력: RC 그룹 폴더 (gnb_rc.conf의 RedCap 블록, uecap_rc.xml)
NTN_GNB_SRC=${NTN_GNB_SRC:-$NT_DIR/gnb_ntn.conf}
NTN_UE_SRC=${NTN_UE_SRC:-$NT_DIR/ue_ntn.conf}
RC_GNB_SRC=${RC_GNB_SRC:-$RC_DIR/gnb_rc.conf}
RC_UECAP_SRC=${RC_UECAP_SRC:-$RC_DIR/uecap_rc.xml}
RN_IMSI=${RN_IMSI:-208950000000037}             # init: ue_rn.conf IMSI (RC 그룹 RedCap UE와 같은 가입자)
RN2_IMSI=${RN2_IMSI:-208950000000038}           # init: ue_rn2.conf IMSI (RC 그룹 RedCap UE 2와 같은 가입자)
OUT_ROOT=${OUT_ROOT:-$CONF_DIR/runs}
RUN_PREFIX=rn_
ME=$0
LIB_SH=${LIB_SH:-${SCRIPT_DIR%/*}/common/lib.sh}

# UE: BL과 같은 무선 옵션 + NTN 동기 옵션(ntn_test.sh와 같음) + RedCap 옵션
UE_OPTS=${UE_OPTS:-"-C 2184200000 --CO -190000000 -r 52 --numerology 0 --band 256 --ue-scan-carrier"}
UE_NTN_OPTS=${UE_NTN_OPTS-"--rfsimulator.options chanmod --time-sync-I 0.1 --ntn-initial-time-drift -23 --initial-fo 50332 --cont-fo-comp 3"}
UE_EXTRA_R=${UE_EXTRA_R---redcap}               # Msg3/MsgA CCCH에 RedCap LCID 35 (rc_redcap 훅 필요). 빈 값이면 RedCap capability + 일반 LCID
LOG_OPTS=${LOG_OPTS:-"--log_config.global_log_options level,nocolor,time"}
GNB_EXTRA=${GNB_EXTRA:-""}
UE_EXTRA=${UE_EXTRA:-""}
MAC_DEBUG_OPTS=${MAC_DEBUG_OPTS:-"--log_config.nr_mac_log_level debug"}
UE_PCAP=${UE_PCAP:-1}                           # UE MAC pcap (--opt.type pcap): UE가 받은 SIB1·SIB19
GNB_OPT_PCAP=${GNB_OPT_PCAP:-1}                 # r1 gNB MAC pcap: 송출한 SI 전부 (크기·주기)
UE_SIB1_WAIT=${UE_SIB1_WAIT:-20}                # 동기 뒤 SIB1을 못 읽고 멈춘 UE 재기동 (ntn_test.sh와 같음)
UE_STUCK_RETRY=${UE_STUCK_RETRY:-2}

# T-tracer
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

# 시간 (wall 초). 채널 모델을 켜면 rfsim은 약 2배속 (무선 1 s ≈ wall 0.49 s, ntn_test.sh 실측)
GNB_READY_TIMEOUT=${GNB_READY_TIMEOUT:-90}
ATTACH_TIMEOUT=${ATTACH_TIMEOUT:-90}
RELEASE_TIMEOUT=${RELEASE_TIMEOUT:-20}
IDLE_GAP=${IDLE_GAP:-3}
R1_PRE=${R1_PRE:-5}                             # r1: UE 연결 전 방송 수집
R1_HOLD=${R1_HOLD:-40}                          # r1: 연결 유지 (SIB19 갱신 중 RedCap 정책 유지, RN-08)
R2_CYCLES=${R2_CYCLES:-3}                       # r2: 반복 접속 (모두 MAC debug)
R3_TIME=${R3_TIME:-15}                          # r3: UDP DL·UL 각각 (s)
R3_ORBIT=${R3_ORBIT:-1}                         # r3: 1이면 OAI_TEST_RFSIM_COMMON_ORBIT=1 (NT ntn_rfsimorbit 훅, rfsim 결함 duranta #692 우회: 모든 UE가 같은 위성 궤도)
R3_HARQ=${R3_HARQ-"num_dlharq = 32; num_ulharq = 32;"}   # r3 gNB 사본(gnb_rn_r3.conf)의 gNBs 블록에 넣을 값 (RN-05 32 HARQ, NT n3b와 같음). 빈 값이면 기본 conf(16)
R4_TIME=${R4_TIME:-120}                         # r4: TCP DL (s)
R4_STALL_MAX=${R4_STALL_MAX:-5}                 # r4 판정: 멈춘 1 s 구간 비율 상한 (%)
DUP_MAX_PCT=${DUP_MAX_PCT:-5}                   # r4 판정: PDCP 중복 버림이 12비트 SN 한 바퀴 횟수의 이 비율 미만이고 창 멈춤이 없으면 참고로만 (%)
PHASES_DEFAULT="r1 r2 r3 r4"

# 데이터
DN_IP=${DN_IP:-192.168.70.135}
DN_CONTAINER=${DN_CONTAINER:-oai-ext-dn}
UE_TUN=${UE_TUN:-oaitun_ue1}
PING_COUNT=${PING_COUNT:-20}
IPERF_UDP_BW=${IPERF_UDP_BW:-2M}
IPERF_CONNECT_MS=${IPERF_CONNECT_MS:-5000}   # iperf 제어 연결을 이 시간(ms) 안에 못 맺으면 바로 실패 (데이터가 안 통하는 UE에서 t+30 s를 기다리지 않게)
IPERF_CT_OPT=$(iperf3 --help 2>&1 | grep -q -- --connect-timeout && echo "--connect-timeout $IPERF_CONNECT_MS")   # 이 옵션이 없는 iperf3면 예전처럼
IPERF_PORT=${IPERF_PORT:-5214}                  # UE A. 다른 그룹·기존 iperf3 서버와 겹치지 않는 포트
IPERF_PORT_B=${IPERF_PORT_B:-5215}              # UE B (r3 동시 트래픽)
R3_LOSS_MAX=${R3_LOSS_MAX:-1}                   # r3 판정: UDP 손실 상한 (%)
MYSQL_CONTAINER=${MYSQL_CONTAINER:-mysql}
MYSQL_PASS=${MYSQL_PASS:-linux}
CN5G_DIR=${CN5G_DIR:-$REAL_HOME/oai-cn5g-fed/docker-compose}
CN5G_COMPOSE=${CN5G_COMPOSE:-docker-compose-basic-nrf.yaml}
CN5G_AUTO=${CN5G_AUTO:-0}
HOOKS_COMMON=${HOOKS_COMMON:-${SCRIPT_DIR%/*}/common/oai_hooks.sh}   # 훅 상태: RC(redcap)·NT 훅 모두 (RN 자체 훅은 아직 없음)
NS_NAME=rn_u; NS_NET=234; NS_VETH=rn          # UE A (lib.sh 기본 네임스페이스)
declare -A NSN=([a]=rn_u [b]=rn_u2) NSB=([a]=234 [b]=235) NSV=([a]=rn [b]=rn2) UCONF UCAPF UIMSI IPORT
UCONF=([a]=$UE_CONF [b]=$UE_CONF_B); UCAPF=([a]=$UECAP [b]=$UECAP_B); IPORT=([a]=$IPERF_PORT [b]=$IPERF_PORT_B)
DASH_FILE=rn_dash.json

[[ -f $LIB_SH ]] || { echo "공용 함수 없음: $LIB_SH (~/etrisat2/common/lib.sh에 두거나 LIB_SH 지정)" >&2; exit 1; }
# shellcheck disable=SC1090
source "$LIB_SH"
LOG_ONCE_SH=${SCRIPT_DIR%/*}/common/log_once.sh   # 같은 알림은 두 번째부터 짧게 (log_once, log_once_summary)
if [[ -f $LOG_ONCE_SH ]]; then source "$LOG_ONCE_SH"; else log_once() { log "$2"; }; log_once_summary() { :; }; fi

RN_IMSI_NOW=$(conf_imsi "$UE_CONF"); RN2_IMSI_NOW=$(conf_imsi "$UE_CONF_B")
UIMSI=([a]=$RN_IMSI_NOW [b]=$RN2_IMSI_NOW)
conf_koffset() { grep -vE '^[[:space:]]*#' "$1" 2>/dev/null | grep -oE 'cellSpecificKoffset[A-Za-z0-9_-]*[[:space:]]*=[[:space:]]*[0-9]+' | head -1 | grep -oE '[0-9]+$'; }

cleanup() {
  local p
  for p in "${PIDS[@]+"${PIDS[@]}"}"; do stop_pid "$p" INT 5 >/dev/null; done
  PIDS=()
  [[ $EUID -eq 0 ]] && { ns_down rn_u 234 rn; ns_down rn_u2 235 rn2; iperf_server stop "$IPERF_PORT" "$IPERF_PORT_B"; }
  [[ -n "${RUN_DIR:-}" && -d "$RUN_DIR" ]] && chown -R "$REAL_USER": "$RUN_DIR" 2>/dev/null
}

# -------------------------------- gNB ----------------------------------------
GPID=""; GREC=""; GNB_LOG=""; GNB_NAME=""
start_gnb() {  # start_gnb <이름> <추가 옵션> [opt pcap 0|1]
  local name=$1 extra=$2 pc=""
  GNB_NAME=$name; GNB_LOG=$RUN_DIR/$name.log
  [[ ${3:-0} == 1 ]] && (( GNB_OPT_PCAP )) && pc="--opt.type pcap --opt.path $RUN_DIR/${name}_opt.pcap"
  log "[$name] gNB 기동 ($(basename "$GNB_CONF")${extra:+, $extra})"
  local t0; t0=$(now)
  # shellcheck disable=SC2046,SC2086
  "$BUILD_DIR/nr-softmodem" -O "$GNB_CONF" --rfsim $(t_opts "$GNB_T_PORT") $LOG_OPTS $GNB_EXTRA $pc $extra >"$GNB_LOG" 2>&1 &
  GPID=$!; PIDS+=("$GPID"); GREC=""
  if (( USE_T )); then
    GREC=$(start_record "$GNB_T_PORT" "$RUN_DIR/$name.raw") || die "gNB T record 연결 실패"
    PIDS+=("$GREC")
  fi
  wait_log "$GNB_LOG" "Received NGSetupResponse" "$GNB_READY_TIMEOUT" || die "NGSetup 실패 (5GC 상태 확인, $GNB_LOG)"
  local ngs sib19 chan rc e10=$(( $(date +%s) + 10 )) cpat="Random channel .* activated|Model rfsimu_channel_ue[0-9]+ type SAT_LEO[A-Z_]* allocated"
  ngs=$(sub "$t0" "$(now)")
  while (( $(cnt_e "$GNB_LOG" "$cpat") == 0 && $(date +%s) < e10 )); do sleep 0.2; done
  sib19=$(cnt "$GNB_LOG" "activate SIB19"); chan=$(cnt_e "$GNB_LOG" "$cpat")
  rc=$(grep -m1 -oE "cellBarredRedCap1Rx_r17 -?[0-9]+ cellBarredRedCap2Rx_r17 -?[0-9]+ intraFreqReselectionRedCap_r17 [0-9]+" "$GNB_LOG")
  echo "$name,$(basename "$GNB_CONF"),1,$ngs,$sib19,$chan,${rc:-NONE}" >>"$RUN_DIR/gnb_runs.csv"
  (( sib19 )) || log_once gnb_nosib19 "  [경고] gNB 로그에 'activate SIB19' 없음 → conf의 du_sibs·NTN 블록 확인"
  (( chan )) || log_once gnb_nochan "  [경고] gNB 로그에 채널 모델 활성 표지 없음 → rfsimulator options·channelmod 확인"
  [[ -n $rc ]] || { grep -q "No RedCap configuration found" "$GNB_LOG" && log_once rc_noconf "  [경고] No RedCap configuration found → conf의 RedCap 블록 확인" || log_once rc_nolog "  [경고] RedCap 설정 로그 없음"; }
  log "[$name] gNB 준비 (NGSetup ${ngs} s, SIB19 $( (( sib19 )) && echo OK || echo 없음), 위성 채널 $( (( chan )) && echo OK || echo 없음), RedCap ${rc:-없음})"
  sleep 2
}
stop_gnb() {
  log "[$GNB_NAME] gNB 정지"
  stop_pid "$GPID" INT 20 >/dev/null
  [[ -n $GREC ]] && stop_pid "$GREC" INT 5 >/dev/null
  sleep 3
  local f; for f in "$RUN_DIR"/nr*_stats.log; do [[ -f $f ]] && mv "$f" "$RUN_DIR/${GNB_NAME}_$(basename "$f")"; done
}

# -------------------------------- UE -----------------------------------------
# UE는 역할(a: uecap_rn.xml 1Rx·긴 SN 미보고, b: uecap_rn2.xml 2Rx·긴 SN 보고)별 상태. 둘 다 RedCap UE (일반 UE는 쓰지 않음)
declare -A UPID URPID ULOG UL0 UIP URNTI UT0 UTIP UTAG URETRY
start_ue() {  # start_ue <a|b> <tag>
  local r=$1 tag=$2 pc="" ns=${NSN[$1]}
  [[ ${UE_RESTARTING:-0} == 1 ]] || URETRY[$r]=0
  UTAG[$r]=$tag; ULOG[$r]=$RUN_DIR/ue_${tag}.log; UL0[$r]=$(lines "$GNB_LOG"); UIP[$r]=""; URNTI[$r]=""; UTIP[$r]=""
  (( UE_PCAP )) && pc="--opt.type pcap --opt.path $RUN_DIR/ue_${tag}_mac.pcap"
  log "[ue_$tag] RedCap UE $r 기동 (IMSI ${UIMSI[$r]:-?}, $(basename "${UCAPF[$r]}")${UE_EXTRA_R:+, $UE_EXTRA_R})"
  UT0[$r]=$(now)
  # shellcheck disable=SC2086
  ip netns exec "$ns" "$BUILD_DIR/nr-uesoftmodem" -O "${UCONF[$r]}" --rfsim --rfsimulator.serveraddr "10.${NSB[$r]}.1.100" \
    $UE_OPTS $UE_NTN_OPTS --uecap_file "${UCAPF[$r]}" $(t_opts "$UE_T_PORT") $LOG_OPTS $UE_EXTRA $UE_EXTRA_R $pc >"${ULOG[$r]}" 2>&1 &
  UPID[$r]=$!; PIDS+=("${UPID[$r]}"); URPID[$r]=""; disown "${UPID[$r]}" 2>/dev/null
  if (( USE_T )); then
    URPID[$r]=$(start_record "$UE_T_PORT" "$RUN_DIR/ue_${tag}.raw" "$ns") || log_once ue_trec "  [경고] UE T record 연결 실패"
    [[ -n ${URPID[$r]} ]] && PIDS+=("${URPID[$r]}")
  fi
}
wait_attach() {  # wait_attach <a|b> <timeout> → 0 성공 (동기 뒤 SIB1 없이 멈추면 UE_STUCK_RETRY번까지 다시 띄움)
  local r=$1 to=$2 end ip tsync="" u
  end=$(( $(date +%s) + to ))
  while (( $(date +%s) < end )); do
    u=${ULOG[$r]}
    kill -0 "${UPID[$r]}" 2>/dev/null || { log "  UE $r 프로세스 종료됨 ($u)"; return 1; }
    [[ -z $tsync ]] && grep -q "UE synchronized!" "$u" 2>/dev/null && tsync=$(date +%s)
    if [[ -n $tsync ]] && (( $(date +%s) - tsync >= UE_SIB1_WAIT )) && ! grep -q "SIB1 decoded" "$u" 2>/dev/null && (( URETRY[$r] < UE_STUCK_RETRY )); then
      URETRY[$r]=$(( URETRY[$r] + 1 )); log "  [경고] UE $r 동기 뒤 ${UE_SIB1_WAIT}s 동안 SIB1 없음 → 재기동 ${URETRY[$r]}/${UE_STUCK_RETRY}"
      stop_pid "${UPID[$r]}" INT 5 >/dev/null; [[ -n ${URPID[$r]} ]] && stop_pid "${URPID[$r]}" INT 5 >/dev/null
      mv -f "$u" "${u%.log}.stuck${URETRY[$r]}.log" 2>/dev/null; sleep 2
      UE_RESTARTING=1; start_ue "$r" "${UTAG[$r]}"; UE_RESTARTING=0; tsync=""; end=$(( $(date +%s) + to )); continue
    fi
    if grep -q -E "bringing TUN $UE_TUN up|TUN Interface $UE_TUN successfully configured" "$u" 2>/dev/null; then
      ip=$(ip netns exec "${NSN[$r]}" ip -4 -o addr show "$UE_TUN" 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
      if [[ -n $ip ]]; then
        UIP[$r]=$ip; UTIP[$r]=$(now)
        ip netns exec "${NSN[$r]}" ip route replace "$DN_IP/32" dev "$UE_TUN" 2>/dev/null
        URNTI[$r]=$(tail -n +"$(( UL0[$r] + 1 ))" "$GNB_LOG" | grep -oE "Adding new UE context with RNTI 0x[0-9a-f]+" | tail -1 | grep -oE "[0-9a-f]+$")
        log "  UE $r 접속 성공 ip=$ip rnti=${URNTI[$r]:-?} ($(sub "${UT0[$r]}" "${UTIP[$r]}") s, wall)"
        return 0
      fi
    fi
    sleep 0.2
  done
  log "  UE $r 접속 안 됨 (timeout ${to}s)"
  return 1
}
ue_ping() {  # ue_ping <a|b> <out> → 손실%
  ip netns exec "${NSN[$1]}" ping -D -O -I "$UE_TUN" -c "$PING_COUNT" -i 0.2 -W 5 "$DN_IP" >"$2" 2>&1
  grep -oE '[0-9.]+% packet loss' "$2" | cut -d% -f1
}
ue_iperf() {  # ue_iperf <a|b> <out.json> <시간> <iperf3 옵션...>
  local r=$1 out=$2 t=$3 i; shift 3
  for i in 1 2; do
    log "  UE $r iperf 시작 (${t}s $*)"
    ip netns exec "${NSN[$r]}" timeout $(( t + 30 )) iperf3 $IPERF_CT_OPT -c "$DN_IP" -B "${UIP[$r]}" -p "${IPORT[$r]}" -J -t "$t" "$@" >"$out" 2>&1
    grep -q '"error"' "$out" || { sleep 2; return 0; }
    cp -f "$out" "${out%.json}.try$i.json"   # 다시 시도하면 덮어쓰므로 시도마다 보관 (끊기기 전 1 s 처리량이 여기 남음)
    log "  UE $r iperf 재시도 $i ($(grep -o '"error":[^,}]*' "$out" | head -1)) — ${out##*/} → ${out%.json}.try$i.json 보관"
    grep -q -E "(UL|link) failure timer expiry" "$GNB_LOG" 2>/dev/null && log "  [경고] gNB가 UL failure로 UE를 해제함: $(grep -m1 -E "(UL|link) failure timer expiry" "$GNB_LOG" | cut -c1-90)"   # w49: UL → link failure
    sleep 3
  done
  return 1
}
stop_ue() {  # stop_ue <a|b> <phase> <attach_ok> [<비고>] → ue_runs.csv 한 줄
  local r=$1 ph=$2 ok=$3 note=${4:-} rel=0 rm0 l0=${UL0[$1]} u=${ULOG[$1]}
  (( URETRY[$r] > 0 )) && note="${note:+$note;}ue_retry=${URETRY[$r]}"
  rm0=$(cnt "$GNB_LOG" "Remove UE context")
  stop_pid "${UPID[$r]}" INT 15 || log_once ue_kill "  [경고] UE $r가 SIGINT로 끝나지 않아 KILL" "[경고] UE가 SIGINT로 끝나지 않아 KILL"
  (( ok )) && wait_log "$GNB_LOG" "Remove UE context" "$RELEASE_TIMEOUT" $((rm0 + 1)) && rel=1
  [[ -n ${URPID[$r]} ]] && stop_pid "${URPID[$r]}" INT 5 >/dev/null
  local rnti=${URNTI[$r]} mac_rc lcid_any sib19 t430 rarx ra_ok ctx ex="-" a w att=NA
  mac_rc=$( [[ -n $rnti ]] && cnt_from "$GNB_LOG" "$l0" "UE with RNTI $rnti is RedCap" || echo 0)
  lcid_any=$(cnt_from "$GNB_LOG" "$l0" "UE with RNTI [0-9a-f]* is RedCap")
  sib19=$(cnt "$u" "Found SIB19"); t430=$(cnt "$u" "T430 expired")
  rarx=$(cnt "$u" "RAR reception failed"); ra_ok=$(cnt "$u" "RA procedure succeeded")
  ctx=$(cnt_from "$GNB_LOG" "$l0" "Adding new UE context with RNTI")
  local pdcp12 pdcp12drb
  pdcp12=$(cnt_from "$GNB_LOG" "$l0" "UE is RedCap without long PDCP SN support")                    # gNB PDCP(E1)를 12비트로 (OAI 원래 동작)
  pdcp12drb=$(cnt_from "$GNB_LOG" "$l0" "RedCap without long PDCP SN, DRB [0-9]* PDCP SN size set to 12")   # RC-12 수정 패치: UE에 보내는 DRB도 12비트
  a=$(grep -m1 -oE "Assertion (\(.*\)|\`.*') failed" "$u" 2>/dev/null)
  w=$(grep -m1 -oE "In [a-zA-Z_0-9]+\(\) [^ ]+:[0-9]+" "$u" 2>/dev/null | sed -E 's#.*/##')
  [[ -n $a ]] && ex="ABORT ${a} @ ${w}"; ex=${ex//,/;}
  (( ok )) && att=$(sub "${UT0[$r]}" "${UTIP[$r]}")
  echo "$ph,${UTAG[$r]},$r,${UIMSI[$r]:-NA},$(basename "${UCAPF[$r]}"),${rnti:-NA},$ok,$att,${UIP[$r]:-NA},$mac_rc,$lcid_any,$ctx,$rel,$GNB_NAME,$sib19,$t430,$rarx,$ra_ok,$l0,$(lines "$GNB_LOG"),$ex,${note:-},$pdcp12,$pdcp12drb" >>"$RUN_DIR/ue_runs.csv"
  log "  UE $r 해제 $( ((rel)) && echo 확인 || echo 미확인) | gNB RedCap 식별 ${mac_rc}, SIB19 수신 ${sib19}, RAR 창 만료 ${rarx}, T430 만료 ${t430}, PDCP 12비트 gNB ${pdcp12}·DRB ${pdcp12drb}${a:+ | UE 중단: $ex}"
  # gNB PDCP만 12비트, UE에 보낸 DRB는 원래 길이 → SN 크기 불일치로 데이터가 전혀 안 감 (RC-12 결함, RC 그룹과 같음)
  (( ok && pdcp12 > 0 && pdcp12drb == 0 )) && log_once pdcp_sn "  [참고] gNB PDCP는 12비트, UE에 보낸 DRB는 원래 SN 길이 → PDCP SN 크기 불일치로 이 UE 데이터가 막힘 (RC-12 결함: rc_fix_smallsn_pdcp·rlc 없이 빌드)" "[참고] PDCP SN 크기 불일치로 이 UE 데이터가 막힘"
}

# ------------------------------- 회차 ----------------------------------------
phase_r1() {  # RN-01, 02, 08 — SIB1(RedCap)+SIB19 동시 방송 셀 접속, 연결 유지 중 SIB19 갱신
  log "== r1 (RN-01·02·08): SIB1(RedCap)+SIB19 방송 셀에 RedCap UE 접속 → ${R1_HOLD}s 유지"
  start_gnb gnb_r1 "" 1
  log "  UE 연결 전 방송 수집 ${R1_PRE}s"; sleep "$R1_PRE"
  local ok=0 l1 l2
  start_ue a r1
  wait_attach a "$ATTACH_TIMEOUT" && ok=1
  if (( ok )); then
    l1=$(ue_ping a "$RUN_DIR/data_r1_ping1.txt"); log "  ping 손실 ${l1:-NA}% (접속 직후)"
    log "  연결 유지 ${R1_HOLD}s (SIB19 갱신 동안 RedCap 구성 유지 확인)"; sleep "$R1_HOLD"
    l2=$(ue_ping a "$RUN_DIR/data_r1_ping2.txt"); log "  ping 손실 ${l2:-NA}% (유지 뒤)"
  fi
  stop_ue a r1 "$ok" "ping1=${l1:-NA};ping2=${l2:-NA}"
  stop_gnb
}
phase_r2() {  # RN-03 — 반복 접속 (MAC debug): Msg3 LCID 35, RA 슬롯·RAR 창
  log "== r2 (RN-03): 반복 접속 ${R2_CYCLES}회 (MAC debug)"
  start_gnb gnb_r2dbg "$MAC_DEBUG_OPTS"
  local c ok l t
  for (( c = 1; c <= R2_CYCLES; c++ )); do
    ok=0; t=r2_c$(printf %02d "$c"); start_ue a "$t"
    wait_attach a "$ATTACH_TIMEOUT" && ok=1
    (( ok )) && { l=$(ue_ping a "$RUN_DIR/data_${t}_ping.txt"); log "  ping 손실 ${l:-NA}%"; }
    stop_ue a r2 "$ok" "cycle=$c"
    sleep "$IDLE_GAP"
  done
  stop_gnb
}
r3_both() {  # r3_both <이름> <iperf3 옵션...> — UE A·B 동시 iperf (B는 뒤에서, A는 앞에서)
  local nm=$1 pb; shift
  ue_iperf b "$RUN_DIR/data_r3_b_${nm}.json" "$R3_TIME" "$@" & pb=$!
  ue_iperf a "$RUN_DIR/data_r3_a_${nm}.json" "$R3_TIME" "$@" || log "  [경고] UE A ${nm} 실패"
  wait "$pb" || log "  [경고] UE B ${nm} 실패"
}
phase_r3() {  # RN-04, 05, 06 — RedCap UE 2대(capability 다름) 동시 트래픽 + MAC debug, B 해제 뒤 A 단독
  log "== r3 (RN-04·05·06): RedCap UE A($(basename "$UECAP"))·B($(basename "$UECAP_B")) 동시 접속, UDP DL → UL ${IPERF_UDP_BW} × ${R3_TIME}s (MAC debug${R3_HARQ:+, HARQ 32 사본})"
  # r3 사본 gnb_rn_r3.conf: ① gNB rfsim 채널 모델을 두 번째 UE(rfsimu_channel_ue1)에도 같은 위성 모델로 (없으면 UE B 상향에 지연·Doppler가 빠져
  #   UE A 상향이 깨짐: 'Model rfsimu_channel_ue1 not found'), ② R3_HARQ (32 HARQ, gNBs 블록)
  local gc0=$GNB_CONF
  if python3 - "$GNB_CONF" "$RUN_DIR/gnb_rn_r3.conf" "$R3_HARQ" <<'PY'
import re, sys
s = open(sys.argv[1]).read(); add = sys.argv[3].strip(); note = []
m = re.search(r'\{[^{}]*model_name\s*=\s*"rfsimu_channel_ue0"[^{}]*\}', s)
if m and 'rfsimu_channel_ue1' not in s:
    s = s[:m.end()] + ",\n    " + re.sub(r'rfsimu_channel_ue0', 'rfsimu_channel_ue1', m.group(0)) + "  # [rc_ntn_test.sh r3] 두 번째 UE에도 같은 모델" + s[m.end():]
    note.append("채널 모델 rfsimu_channel_ue1 추가")
elif not m:
    print("  [경고] gNB conf에 rfsimu_channel_ue0 모델 없음 → 두 번째 UE 채널 모델 못 넣음", file=sys.stderr)
if add:
    PAT = r"\n[ \t]*gNBs\s*=\s*\(\s*\{"
    if not re.search(PAT, s): sys.exit("gNBs 블록 없음")
    for kv in re.findall(r"([A-Za-z_]\w*)\s*=", add): s = re.sub(r"\n[ \t]*" + kv + r"[ \t]*=[^;\n]*;[^\n]*", "", s)
    g = re.search(PAT, s)
    s = s[:g.end()] + "\n    # [rc_ntn_test.sh 파생 사본] r3: " + add + "\n    " + "\n    ".join(x.strip() + ";" for x in add.split(";") if x.strip()) + "\n" + s[g.end():]
    note.append("gNBs 블록에 " + add)
open(sys.argv[2], "w").write(s); print(", ".join(note) or "변경 없음")
PY
  then GNB_CONF=$RUN_DIR/gnb_rn_r3.conf; log "  gNB: gnb_rn_r3.conf (gnb_rn.conf 파생 사본: $(grep -c 'rc_ntn_test.sh' "$GNB_CONF") 곳 변경 — 두 번째 UE 채널 모델${R3_HARQ:+, $R3_HARQ})"
  else log "  [경고] r3 사본 생성 실패 → 기본 conf (두 번째 UE에 채널 모델이 없으면 UE A 상향이 깨질 수 있음)"; fi
  # rfsim 결함(duranta-project/openairinterface5g #692): 채널 모델마다 궤도 시작점이 '그 연결 시각'이라 두 UE가 다른 위성을 보고,
  # gNB 쪽 모델들이 SIB19·TA·Doppler 기준을 번갈아 덮어써 먼저 붙은 UE 상향이 깨짐 → ntn_rfsimorbit 훅 + 환경 변수로 궤도 시작점을 0으로 같게
  local orb=off
  if (( R3_ORBIT )); then
    if grep -qa "OAI_TEST_RFSIM_COMMON_ORBIT" "$BUILD_DIR/librfsimulator.so" 2>/dev/null; then
      export OAI_TEST_RFSIM_COMMON_ORBIT=1; orb=common; log "  rfsim 궤도 시작점 공유 (OAI_TEST_RFSIM_COMMON_ORBIT=1, ntn_rfsimorbit 훅): 두 UE가 같은 위성을 봄"
    else
      orb=nohook; log "  [경고] librfsimulator.so에 ntn_rfsimorbit 훅 없음 → 먼저 붙은 UE 상향이 깨질 수 있음 (rfsim 결함 #692). ../ntn/ntn_hooks.sh apply rfsimorbit 뒤 rfsimulator 다시 빌드"
    fi
  fi
  echo "$orb" >"$RUN_DIR/r3_orbit.txt"
  start_gnb gnb_r3dbg "$MAC_DEBUG_OPTS"
  GNB_CONF=$gc0
  local oka=0 okb=0 l0 l1
  l0=$(lines "$GNB_LOG")
  start_ue a r3_a; wait_attach a "$ATTACH_TIMEOUT" && oka=1
  start_ue b r3_b; wait_attach b "$ATTACH_TIMEOUT" && okb=1
  iperf_server start "$IPERF_PORT" "$IPERF_PORT_B"
  (( oka && okb )) && [[ -n ${UIP[a]} && ${UIP[a]} == "${UIP[b]}" ]] && \
    log "  [경고] UE A·B가 같은 IP ${UIP[a]} → 코어망 DB의 두 가입자 static IP 확인 (같으면 한쪽 데이터만 감)"
  log "  UE IP: A ${UIP[a]:-없음} · B ${UIP[b]:-없음}"
  if (( oka && okb )); then
    log "  동시 트래픽 (UE A·B)"
    r3_both udp_dl -u -b "$IPERF_UDP_BW" -R
    r3_both udp_ul -u -b "$IPERF_UDP_BW"
  else
    log "  [경고] 두 UE가 모두 접속하지 않아 동시 트래픽 생략"
  fi
  l1=$(lines "$GNB_LOG")
  echo "r3,$GNB_NAME,$l0,$l1,${URNTI[a]:-NA},${URNTI[b]:-NA},$oka,$okb" >>"$RUN_DIR/r3_pair.csv"
  stop_ue b r3 "$okb" "pair"
  if (( oka )) && kill -0 "${UPID[a]}" 2>/dev/null; then
    log "  UE B 해제 뒤 UE A 단독 트래픽"
    ue_iperf a "$RUN_DIR/data_r3_a_after_udp_dl.json" "$R3_TIME" -u -b "$IPERF_UDP_BW" -R || log "  [경고] UE A 단독 DL 실패"
    ue_iperf a "$RUN_DIR/data_r3_a_after_udp_ul.json" "$R3_TIME" -u -b "$IPERF_UDP_BW" || log "  [경고] UE A 단독 UL 실패"
  fi
  iperf_server stop "$IPERF_PORT" "$IPERF_PORT_B"
  stop_ue a r3 "$oka" "pair"
  kill -0 "$GPID" 2>/dev/null || log "  [경고] gNB가 종료됨 ($GNB_LOG)"
  stop_gnb
  unset OAI_TEST_RFSIM_COMMON_ORBIT
}
phase_r4() {  # RN-07 — 긴 TCP 전송: 처리량 시계열·멈춤, SN 길이, SN/COUNT 오류
  log "== r4 (RN-07): TCP DL ${R4_TIME}s (1 s 간격 처리량)"
  start_gnb gnb_r4 ""
  local ok=0
  start_ue a r4
  wait_attach a "$ATTACH_TIMEOUT" && ok=1
  if (( ok )); then
    local l4; l4=$(ue_ping a "$RUN_DIR/data_r4_ping.txt"); log "  ping 손실 ${l4:-NA}% (TCP 전 경로 확인)"
    iperf_server start
    ue_iperf a "$RUN_DIR/data_r4_tcp_dl.json" "$R4_TIME" -R -i 1 || log "  [경고] TCP DL 실패 ($(grep -o '"error":[^}]*' "$RUN_DIR/data_r4_tcp_dl.json" | head -1 | cut -c1-120))"
    iperf_server stop
  fi
  stop_ue a r4 "$ok"
  stop_gnb
}

# ------------------------------- run -----------------------------------------
RUN_FINISHED=0; CUR_PHASE=""
cmd_run() {
  need_root
  local phases=("$@") p
  (( ${#phases[@]} )) || read -r -a phases <<<"$PHASES_DEFAULT"
  for p in "${phases[@]}"; do [[ " $PHASES_DEFAULT " == *" $p "* ]] || die "모르는 회차: $p (가능: $PHASES_DEFAULT)"; done
  local f; for f in "$GNB_CONF" "$UE_CONF" "$UECAP" "$BUILD_DIR/nr-softmodem" "$BUILD_DIR/nr-uesoftmodem"; do [[ -f $f ]] || die "없음: $f (check·init 확인)"; done
  if [[ " ${phases[*]} " == *" r3 "* ]]; then for f in "$UE_CONF_B" "$UECAP_B"; do [[ -f $f ]] || die "없음: $f (r3 UE B, init 확인)"; done; fi
  # 다른 시험(다른 그룹 포함)이 남긴 OAI 프로세스: CPU·스레드를 차지해 새 UE가 threadCreate() assertion으로 죽거나 결과가 흔들림
  local stale; stale=$(pgrep -af "$BUILD_DIR/nr-(soft|uesoft)modem" 2>/dev/null | grep -v "^$$ ")
  if [[ -n $stale ]]; then
    log "[경고] 이미 돌고 있는 OAI 프로세스 $(wc -l <<<"$stale")개 (다른 시험이 정리하지 못하고 남긴 것):"; sed 's/^/    /' <<<"$stale" | cut -c1-200
    if (( ${KILL_STALE:-0} )); then pkill -INT -f "$BUILD_DIR/nr-(soft|uesoft)modem"; sleep 3; pkill -KILL -f "$BUILD_DIR/nr-(soft|uesoft)modem"; log "  KILL_STALE=1 → 정리함"
    else die "먼저 정리: sudo pkill -f nr-uesoftmodem; sudo pkill -f nr-softmodem (또는 KILL_STALE=1로 실행하면 자동 정리)"; fi
  fi
  if ! cn5g_ready 2>/dev/null; then
    (( CN5G_AUTO )) && cmd_cn5g up || die "코어망 준비 안 됨 → sudo $0 cn5g up (또는 CN5G_AUTO=1)"
  fi
  RUN_DIR=$OUT_ROOT/${RUN_PREFIX}$(date +%Y%m%d_%H%M%S); mkdir -p "$RUN_DIR"
  PROGRESS_PHASES="${phases[*]}"; progress running "" "준비"
  trap 'cleanup; [[ ${RUN_FINISHED:-0} == 1 ]] || progress stopped "$CUR_PHASE" "중지됨"' EXIT
  trap 'exit 130' INT TERM
  cp "$GNB_CONF" "$UE_CONF" "$UECAP" "$UE_CONF_B" "$UECAP_B" "$RUN_DIR/" 2>/dev/null
  echo "phase,gnb,log_line0,log_line1,rnti_a,rnti_b,ok_a,ok_b" >"$RUN_DIR/r3_pair.csv"
  echo "phase,tag,role,imsi,uecap,rnti,attach_ok,attach_s,ip,mac_redcap,mac_redcap_any,ctx,rel,gnb,sib19_rx,t430,rar_fail,ra_ok,log_line0,log_line1,exit,note,pdcp12_forced,pdcp12_drb" >"$RUN_DIR/ue_runs.csv"
  echo "gnb,conf,ok,ngsetup_s,sib19_act,chan,redcap_cfg" >"$RUN_DIR/gnb_runs.csv"
  {
    echo "date=$(date -Is)"
    echo "phases=${phases[*]}"
    echo "oai=$(git -C "$OAI_DIR" log -1 --oneline 2>/dev/null)"
    echo "oai_tag=$(git -C "$OAI_DIR" describe --tags --always 2>/dev/null)"
    echo "oai_dirty=$(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | wc -l)"
    echo "oai_desc=OAI $(git -C "$OAI_DIR" log -1 --format=%h 2>/dev/null) 수정 파일 $(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep -c .)개"   # 다른 그룹과 같은 모양 (README 시험 소스 칸)
    echo "koffset=$(conf_koffset "$GNB_CONF")"
    echo "ue_extra_r=$UE_EXTRA_R"
    echo "tshark=$(tshark -v 2>/dev/null | head -1)"
    [[ -f $HOOKS_COMMON ]] && OAI_DIR=$OAI_DIR BUILD_DIR=$BUILD_DIR bash "$HOOKS_COMMON" status -q 2>/dev/null | while read -r k st; do echo "${k/:/_}_hooks=$st"; done
    echo "bin_redcap=$(bin_has nr-uesoftmodem 'Use RedCap CCCH LCID' && echo 1 || echo 0)"
    for v in R1_PRE R1_HOLD R2_CYCLES R3_TIME R3_HARQ R3_ORBIT R4_TIME IPERF_UDP_BW IPERF_CONNECT_MS R3_LOSS_MAX R4_STALL_MAX DUP_MAX_PCT; do echo "$v=${!v}"; done
  } >"$RUN_DIR/run.env"
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" suite "$SCRIPT_DIR/$(basename "$0")" >>"$RUN_DIR/run.env"   # 시험 묶음의 판 (compare_runs.py가 비교)
  bash "${SCRIPT_DIR%/*}/common/cn_rev.sh" "${AMF_CONTAINER:-oai-amf}" >>"$RUN_DIR/run.env" 2>/dev/null || true   # 코어망 이미지 (docker pull로 바뀌면 compare_runs.py가 경고)
  git -C "$OAI_DIR" diff --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ HEAD >"$RUN_DIR/oai.diff" 2>/dev/null
  python3 "${SCRIPT_DIR%/*}/common/hook_meta.py" "${SCRIPT_DIR%/*}" "$RUN_DIR/hook_meta.json" 2>/dev/null || true   # 훅 패치 제목 (대시보드 코드 수정 표 내용 칸)
  log "RN 시험 시작: ${phases[*]} → $RUN_DIR"
  ns_up rn_u 234 rn
  [[ " ${phases[*]} " == *" r3 "* ]] && ns_up rn_u2 235 rn2
  for p in "${phases[@]}"; do
    CUR_PHASE=$p; progress running "$p"
    cn_guard "$p"
    "phase_$p"
    PROGRESS_DONE+=" $p"
    [[ $p != "${phases[-1]}" ]] && phase_analysis "$p"
  done
  CUR_PHASE=""; ns_down rn_u 234 rn; ns_down rn_u2 235 rn2
  log_once_summary
  progress post "" "변환·관측·판정"
  cmd_post "$RUN_DIR"; cmd_observe "$RUN_DIR"; cmd_summary "$RUN_DIR" >/dev/null
  if (( AUTO_BUNDLE && UPLOAD_BUNDLE )); then cmd_bundle "$RUN_DIR"; else log "업로드 묶음: 만들지 않음 (필요하면 sudo $0 bundle $RUN_DIR)"; fi
  RUN_FINISHED=1; progress done "" "끝"
  echo; cat "$RUN_DIR/rn_summary.txt" 2>/dev/null
  echo; echo "결과: $RUN_DIR  (대시보드: test_dashboard.html에서 rn_dash.json)"
}

# ------------------------------- check ---------------------------------------
cmd_check() {
  local out; out=$OUT_ROOT/check_$(date +%Y%m%d_%H%M%S).txt
  mkdir -p "$OUT_ROOT"
  ue_help; local gh; gh=$(timeout -k 2 20 "$BUILD_DIR/nr-softmodem" --help </dev/null 2>&1)
  check_body "$gh" 2>&1 | tee >(sed -r 's/\x1b\[[0-9;]*m//g' >"$out") | check_paint
  sleep 0.3; check_summary "$out"
  echo; echo "저장: $out (색 없음)"
  chown "$REAL_USER": "$out" "$OUT_ROOT" 2>/dev/null
}
check_body() {
  local gh=$1 f k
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
  echo "수정 파일 수: $(git -C "$OAI_DIR" status --porcelain --untracked-files=no 2>/dev/null | wc -l)"
  for f in nr-softmodem nr-uesoftmodem; do [[ -x $BUILD_DIR/$f ]] && echo "OK  $BUILD_DIR/$f" || echo "MISSING  $BUILD_DIR/$f"; done
  for k in --time-sync-I --ntn-initial-time-drift --initial-fo --cont-fo-comp; do
    grep -q -- "$k" <<<"$UE_HELP_TXT" && echo "OK  nr-uesoftmodem 옵션 $k" || echo "MISSING  nr-uesoftmodem 옵션 $k (UE_NTN_OPTS)"
  done
  if [[ -n $UE_EXTRA_R ]]; then
    grep -q -- "--redcap" <<<"$UE_HELP_TXT" && echo "OK  nr-uesoftmodem 옵션 --redcap (Msg3 LCID 35)" \
      || echo "MISSING  nr-uesoftmodem 옵션 --redcap 없음 → rc_redcap 훅 넣고 UE 다시 빌드 (또는 UE_EXTRA_R= 로 일반 LCID 시험)"
  fi
  if (( R3_ORBIT )); then
    grep -qa "OAI_TEST_RFSIM_COMMON_ORBIT" "$BUILD_DIR/librfsimulator.so" 2>/dev/null && echo "OK  librfsimulator.so: ntn_rfsimorbit 훅 (r3 두 UE가 같은 위성 궤도)" \
      || echo "MISSING  librfsimulator.so에 ntn_rfsimorbit 훅 없음 → ../ntn/ntn_hooks.sh apply rfsimorbit, rfsimulator 다시 빌드 (없으면 r3에서 먼저 붙은 UE 상향이 깨짐: rfsim 결함 #692)"
  fi
  echo "환경 설정 파일: ${SITE_ENV:-없음}  |  CONF_DIR: $CONF_DIR"
  echo; echo "== 입력 파일"
  for f in "$GNB_CONF" "$UE_CONF" "$UECAP" "$UE_CONF_B" "$UECAP_B"; do [[ -f $f ]] && echo "OK  $f" || echo "MISSING  $f"; done
  [[ -f $GNB_CONF ]] || echo "  → 없으면: ./rc_ntn_test.sh init  (입력: $NTN_GNB_SRC, $RC_GNB_SRC, $NTN_UE_SRC, $RC_UECAP_SRC)"
  [[ -f $T_DB ]] && echo "OK  $T_DB" || echo "MISSING  $T_DB"
  echo; echo "== 시험용 훅 (공용 $(basename "$HOOKS_COMMON"): RC·NT 훅)"
  if [[ -f $HOOKS_COMMON ]]; then
    OAI_DIR=$OAI_DIR BUILD_DIR=$BUILD_DIR bash "$HOOKS_COMMON" status -q 2>&1 | while read -r k st; do
      case "$k $st" in
        rc:redcap*src=applied*bin=applied*) echo "OK  $k $st (--redcap에 필요)" ;;
        rc:redcap*) echo "확인 필요  $k $st → --redcap 쓰려면 넣고 UE 다시 빌드" ;;
        *src=none*) echo "NA  $k $st (이 시험에 필요 없음)" ;;
        *) echo "STATUS  $k $st (이 시험에는 필요 없음, 빼 두면 그 수정 없이 돎)" ;;
      esac
    done
  else echo "NA  공용 훅 도구 없음: $HOOKS_COMMON"; fi
  echo; echo "== RN 설정 ($(basename "$GNB_CONF")·$(basename "$UE_CONF"))"
  if [[ -f $GNB_CONF ]]; then
    local kof; kof=$(conf_koffset "$GNB_CONF")
    [[ -n $kof ]] && echo "OK  cellSpecificKoffset_r17 = $kof (NTN)" || echo "MISSING  cellSpecificKoffset 없음 → NTN 블록 확인 (gnb_ntn.conf 기반인지)"
    grep -vE '^[[:space:]]*#' "$GNB_CONF" | grep -qE 'du_sibs|sib19' && echo "OK  SIB19 방송 설정 (du_sibs)" || echo "확인 필요  du_sibs(SIB19) 줄 없음"
    grep -qE '^[[:space:]]*RedCap[[:space:]]*=' "$GNB_CONF" && echo "OK  RedCap 블록 있음 (SIB1 RedCap IE)" || echo "MISSING  RedCap 블록 없음 → init 다시 (FORCE=1)"
    grep -oE 'cellBarredRedCap[12]Rx_r17[[:space:]]*=[[:space:]]*-?[0-9]+' "$GNB_CONF" | sed 's/^/     /'
  fi
  if [[ -f $UECAP ]]; then
    grep -q supportOfRedCap-r17 "$UECAP" && echo "OK  uecap: supportOfRedCap-r17" || echo "MISSING  uecap에 redCapParameters 없음 (uecap_rc.xml 기반인지)"
    grep -q halfDuplexFDD-TypeA-RedCap-r17 "$UECAP" && echo "OK  uecap: Half-Duplex(HD) FDD 보고 (RN-05 위반 검사 대상)" || echo "NA  uecap: HD FDD 미보고 → Full-Duplex(FD) UE (RN-05는 참고로 같은 슬롯 DL·UL 수만 기록)"
  fi
  [[ -f $UECAP_B ]] && { grep -q "am-WithLongSN-RedCap-r17" "$UECAP_B" && grep -qE "^[[:space:]]*<maxNumberMIMO-LayersPDSCH><twoLayers/>" "$UECAP_B" \
    && echo "OK  UE B uecap: 2Rx·긴 SN 보고 (UE A와 capability 다름, RN-06)" || echo "확인 필요  UE B uecap이 2Rx·긴 SN 보고가 아님 (init FORCE=1)"; }
  local r q
  for r in a b; do
    [[ -n ${UIMSI[$r]} ]] && echo "UE ${r^^} IMSI: ${UIMSI[$r]}" || { echo "MISSING  UE ${r^^} conf에 imsi 없음 (${UCONF[$r]})"; continue; }
    [[ $r == b && ${UIMSI[b]} == "${UIMSI[a]}" ]] && echo "MISSING  UE A·B IMSI가 같음 → ue_rn2.conf IMSI를 바꾸세요 (RN2_IMSI)"
    if command -v docker >/dev/null; then
      q=$(docker exec "$MYSQL_CONTAINER" mysql -uroot -p"$MYSQL_PASS" -N -e "select count(*) from oai_db.AuthenticationSubscription where ueid='${UIMSI[$r]}'" 2>/dev/null | tail -1)
      [[ $q == 1 ]] && echo "OK  가입자 ${UIMSI[$r]} (CN5G DB)" || echo "확인 필요  가입자 ${UIMSI[$r]} 조회 안 됨 (코어망이 내려가 있거나 DB에 없음)"
    fi
  done
  echo; echo "== CN5G"
  echo "compose: $(cn5g_compose_file)"
  cn5g_ready 2>/dev/null && echo "OK  코어망 준비됨" || echo "MISSING  코어망 준비 안 됨 → sudo $0 cn5g up"
  echo; echo "== 도구"
  for f in record replay textlog macpdu2wireshark; do [[ -x $TRACER_DIR/$f ]] && echo "OK  $f" || echo "MISSING  $f (cd $TRACER_DIR && make)"; done
  for f in tshark tcpdump iperf3 python3; do command -v "$f" >/dev/null && echo "OK  $f" || echo "MISSING  $f"; done
  docker exec "$DN_CONTAINER" sh -c 'command -v iperf3' >/dev/null 2>&1 && echo "OK  iperf3 in $DN_CONTAINER" || echo "확인 필요  $DN_CONTAINER 안 iperf3"
}

# ------------------------------- init ----------------------------------------
cmd_init() {  # init — gnb_ntn.conf + RedCap 블록 → gnb_rn.conf, ue_ntn.conf(IMSI) → ue_rn.conf, uecap_rc.xml → uecap_rn.xml
  for f in "$NTN_GNB_SRC" "$NTN_UE_SRC" "$RC_GNB_SRC" "$RC_UECAP_SRC"; do [[ -f $f ]] || die "init 입력 없음: $f (NT·RC 그룹 init을 먼저, 또는 NTN_GNB_SRC 등 지정)"; done
  python3 - "$NTN_GNB_SRC" "$RC_GNB_SRC" "$NTN_UE_SRC" "$RC_UECAP_SRC" "$GNB_CONF" "$UE_CONF" "$UECAP" "$RN_IMSI" "${FORCE:-0}" "$UE_CONF_B" "$UECAP_B" "$RN2_IMSI" <<'PY_INIT' || die "init 실패"
import os, re, sys
ntn_g, rc_g, ntn_u, rc_cap, og, ou, oc, imsi, force, ou2, oc2, imsi2 = sys.argv[1:13]
force = force == '1'
def write(path, text):
    if os.path.exists(path) and not force:
        print(f"  그대로 둠 (이미 있음): {path}  (덮어쓰려면 FORCE=1)"); return
    open(path, 'w').write(text); print(f"  만듦: {path}")
def head(text, lines):
    m = re.match(r'((?:#|<!--)[^\n]*SPDX[^\n]*\n)', text)
    return (m.group(1) + lines + text[m.end():]) if m else lines + text
g = open(ntn_g).read()
if re.search(r'^\s*RedCap\s*=', g, re.M): sys.exit(f"{ntn_g}에 이미 RedCap 블록이 있음 (NT의 gnb_ntn.conf를 지정)")
rc = open(rc_g).read()
m = re.search(r'(?ms)^[ \t]*////////// \[RedCap\].*?^[ \t]*RedCap[ \t]*=[ \t]*\{.*?^[ \t]*\};[ \t]*\n', rc) or re.search(r'(?ms)^[ \t]*RedCap[ \t]*=[ \t]*\{.*?^[ \t]*\};[ \t]*\n', rc)
if not m: sys.exit(f"{rc_g}: RedCap = {{ … }}; 블록을 찾지 못함")
blk = m.group(0).replace('redcap_test.sh init이 BL gnb.conf에 더함', 'rc_ntn_test.sh init이 gnb_rc.conf에서 옮김').replace('RC-01 / RC-05', 'RN-01·08 (RC 그룹과 같은 값)')
blk = re.sub(r'(?m)^[ \t]*# RC-05 barred 구성:.*\n', '', blk)
i = g.find('servingCellConfigCommon')
e = re.compile(r'^[ \t]*\);[ \t]*\n', re.M).search(g, i) if i >= 0 else None
if not e: sys.exit(f"{ntn_g}: servingCellConfigCommon 블록 끝(');')을 찾지 못함")
g = g[:e.end()] + '\n' + blk + g[e.end():]
g = head(g, '# gnb_rn.conf — RN 그룹(RedCap over NTN) 시험용. rc_ntn_test.sh init이 만듦\n'
            '# 기준: NT 그룹 gnb_ntn.conf (NTN 블록·SIB19·Koffset) + RC 그룹 gnb_rc.conf의 [RedCap] 블록\n')
write(og, g)
u = open(ntn_u).read()
if not re.search(r'imsi\s*=\s*"\d+"', re.sub(r'^\s*#.*$', '', u, flags=re.M)): sys.exit(f"{ntn_u}: imsi 줄을 찾지 못함")
for out, im, who, cap in ((ou, imsi, 'RedCap UE A (모든 회차)', 'uecap_rn.xml: 1Rx·긴 SN 미보고'), (ou2, imsi2, 'RedCap UE B (r3, RN-06)', 'uecap_rn2.xml: 2Rx·긴 SN 보고')):
    t = re.sub(r'^(\s*imsi\s*=\s*")\d+(";)', lambda mm: f'{mm.group(1)}{im}{mm.group(2)}  # [RN] RedCap UE 가입자', u, count=1, flags=re.M)
    t = head(t, f'# {os.path.basename(out)} — RN 그룹 {who}. rc_ntn_test.sh init이 ue_ntn.conf에서 만듦 (IMSI만 바꿈, 위치·채널 모델은 NT와 같음)\n'
                f'# RedCap 여부·능력은 --uecap_file({cap})과 --redcap 옵션으로 정함\n')
    write(out, t)
c = open(rc_cap).read()
if 'redCapParameters' not in c: sys.exit(f"{rc_cap}에 redCapParameters가 없음 (RC 그룹 uecap_rc.xml을 지정)")
c1 = c.replace('uecap_rc.xml — RC 그룹', 'uecap_rn.xml — RN 그룹 UE A (RC 그룹 uecap_rc.xml 복사)', 1)
write(oc, c1)
# UE B: 2Rx + 긴 SN 보고 (redcap_test.sh의 uecap_rc_2rx.xml과 같은 방법: RC_LONGSN 주석 해제 + twoLayers 줄 주석 해제)
c2 = c.replace('uecap_rc.xml — RC 그룹', 'uecap_rn2.xml — RN 그룹 UE B: 2Rx·긴 SN 보고 (RC 그룹 uecap_rc.xml에서 RC_LONGSN·twoLayers 주석 해제)', 1)
c2 = re.sub(r'<!-- RC_LONGSN_BEGIN', '', c2); c2 = re.sub(r'RC_LONGSN_END -->', '', c2)
c2 = re.sub(r'<!-- (<maxNumberMIMO-LayersPDSCH><twoLayers/></maxNumberMIMO-LayersPDSCH>) -->', r'\1', c2)
if 'am-WithLongSN-RedCap-r17' not in c2 or not re.search(r'^\s*<maxNumberMIMO-LayersPDSCH><twoLayers/>', c2, re.M):
    sys.exit(f"UE B uecap 만들기 실패 ({rc_cap}의 RC_LONGSN 표지·주석 처리된 twoLayers 줄 확인)")
write(oc2, c2)
PY_INIT
  chown "$REAL_USER": "$GNB_CONF" "$UE_CONF" "$UECAP" "$UE_CONF_B" "$UECAP_B" 2>/dev/null
  echo "다음: sudo $0 check"
}

# ------------------------------- observe -------------------------------------
cmd_observe() {  # observe <run_dir> — SI(SIB1·SIB19)·UE별 RRC·RA 슬롯·할당·처리량을 obs/rn.json과 rn_observations.md로
  need_run_dir observe "${1:-}"
  local dir=${1%/}
  shopt -s nullglob
  local raws=("$dir"/*.raw) pcaps=("$dir"/*.mac_udp.pcap "$dir"/*_opt.pcap "$dir"/*_mac.pcap)
  if (( ! ${#raws[@]} && ! ${#pcaps[@]} )); then
    [[ -f $dir/rn_observations.md ]] && die "T 기록·pcap 없음: 이미 관측 정리된 디렉터리(업로드 묶음 등). 결과표는 summary로 보세요"
    die "T 기록(.raw)·pcap 없음: $dir"
  fi
  (( ${#raws[@]} )) && [[ ! -e $(ls "$dir"/*.mac_udp.pcap 2>/dev/null | head -1) ]] && cmd_post "$dir"
  command -v tshark >/dev/null || log "[경고] tshark 없음 → SI·RRC 관측 생략 (로그 기반 항목만)"
  mkdir -p "$dir/obs"
  log "관측 정리 시작 (SIB1·SIB19, UE별 RRC, RA 슬롯, MAC 할당, 처리량)"
  python3 - "$dir" "$WS_HEUR" <<'PY_OBS'
# RN 관측: 판정 없이 값만 → obs/rn.json (summary가 읽음), rn_observations.md (사람이 읽음)
import collections, csv, gzip, json, os, re, shutil, statistics, subprocess, sys, time
D, HEUR = sys.argv[1:3]
OBS = f"{D}/obs"; TS = shutil.which("tshark"); H = ["--enable-heuristic", HEUR]
def P(m): sys.stderr.write(time.strftime("%H:%M:%S") + "   " + m + "\n"); sys.stderr.flush()
TSH_ERR = set()
def tsh(p, *a):
    if not TS or not p or not os.path.exists(p): return ""
    try: r = subprocess.run([TS, "-r", p, *H, *a], capture_output=True, text=True, timeout=900)
    except Exception as e: P(f"  [경고] tshark 실행 실패: {e}"); return ""
    if r.returncode and r.stderr.strip():   # 필드 이름이 틀리면 tshark는 아무것도 내지 않고 끝남 → 조용히 '데이터 없음'이 되지 않게 알림
        m = r.stderr.strip().splitlines()[0]
        if m not in TSH_ERR: TSH_ERR.add(m); P(f"  [경고] tshark: {m}")
    return r.stdout
def rows(n):
    p = f"{D}/{n}"; return list(csv.DictReader(open(p))) if os.path.exists(p) else []
def frames_v(txt):
    out, cur, buf = {}, None, []
    for l in txt.splitlines():
        m = re.match(r"Frame (\d+):", l)
        if m:
            if cur: out[cur] = "\n".join(buf)
            cur, buf = int(m.group(1)), []
        buf.append(l)
    if cur: out[cur] = "\n".join(buf)
    return out
env = {}
for l in (open(f"{D}/run.env").read().splitlines() if os.path.exists(f"{D}/run.env") else []):
    if "=" in l: k, v = l.split("=", 1); env[k] = v
gnbs, ues = rows("gnb_runs.csv"), rows("ue_runs.csv")
conf = next((f"{D}/{g['conf']}" for g in gnbs if os.path.exists(f"{D}/{g['conf']}")), f"{D}/gnb_rn.conf")
ctext = open(conf, errors="replace").read() if os.path.exists(conf) else ""
def ckey(k):
    m = re.search(rf"(?m)^[ \t]*{k}[ \t]*=[ \t]*(-?\d+)", ctext); return int(m.group(1)) if m else None
MU = ckey("dl_subcarrierSpacing") or ckey("subcarrierSpacing") or 0
SPF = 10 << MU; NSLOT = 1024 * SPF
koff = ckey(r"cellSpecificKoffset[\w-]*")
KOFF = (koff << MU) if koff is not None else None
O = dict(mu=MU, koffset=koff, koffset_slots=KOFF, cell_prb=ckey("dl_carrierBandwidth"), si={}, ue={}, ra=[], sched={}, pair={}, thr={}, logs={})
md = []; W = md.append
W(f"# RN 그룹 관측 정리 — {os.path.basename(D)}\n")
W(f"- 일시 {env.get('date','?')}, OAI `{env.get('oai','?')}` ({env.get('oai_tag','?')}), 회차: {env.get('phases','?')}")
W(f"- Koffset {koff} (= {KOFF} slot, μ {MU}), UE 옵션 {env.get('ue_extra_r') or '(--redcap 없음)'}")
W("- 판정 없이 관측값만. 판정은 rn_summary.txt·rn_dash.json\n")

# ---------------- SI: SIB1(RedCap IE) + SIB19 (r1) ----------------
F1 = [("cb1", r"cellBarredRedCap1Rx-r17: (\w+)"), ("cb2", r"cellBarredRedCap2Rx-r17: (\w+)"),
      ("ifr", r"intraFreqReselectionRedCap-r17: (\w+)"), ("hd", r"(halfDuplexRedCapAllowed-r17)"),
      ("ntn_barred", r"cellBarredNTN-r17: (\w+)"), ("vt", r"valueTag(?:-r17)?: (\d+)"), ("fcp", r"(featureCombinationPreambles\w*)"),
      ("bwp_rc", r"(initialDownlinkBWP-RedCap-r17)")]
F19 = [("koffset", r"cellSpecificKoffset-r17: (\d+)"), ("epoch", r"sfn-r17: (\d+)"), ("ta", r"ta-Common-r17: (-?\d+)"),
       ("px", r"positionX-r17: (-?\d+)"), ("py", r"positionY-r17: (-?\d+)"), ("pz", r"positionZ-r17: (-?\d+)")]
srcs = []
for f in sorted(os.listdir(D)):
    m = re.match(r"(gnb_r1)_opt\.pcap$|(ue_r1)_mac\.pcap$|(gnb_r1)\.mac_udp\.pcap$", f)
    if m: srcs.append((f"{D}/{f}", "gnb_opt" if f.endswith("_opt.pcap") else ("ue_opt" if f.endswith("_mac.pcap") else "gnb_T")))
sib1_txt = ""
for p, kind in srcs:
    P(f"SI 디코딩: {os.path.basename(p)}")
    meta = {}
    for l in tsh(p, "-Y", "mac-nr.rnti-type == 4", "-T", "fields", "-e", "frame.number", "-e", "mac-nr.sfn", "-e", "mac-nr.slot",
                 "-e", "frame.len", "-e", "_ws.col.Info").splitlines():   # (mac-nr에는 길이 필드가 없음 → frame.len)
        x = l.split("\t")
        if len(x) >= 5 and x[0].isdigit(): meta[int(x[0])] = x[:4] + [""] + x[4:5]
    if not meta: continue
    s1 = [n for n, x in meta.items() if x[5].strip().startswith("SIB1")]
    s19 = [n for n, x in meta.items() if "SIB19" in x[5]]
    plen = lambda n: int(meta[n][4]) if meta[n][4].strip().isdigit() else int(meta[n][3])
    S = dict(kind=kind, n_sib1=len(s1), n_sib19=len(s19), len_field="mac-nr.length" if any(meta[n][4].strip() for n in s1[:1]) else "frame.len")
    pick = s1[:: max(1, len(s1) // 200)]
    vals = {k: collections.Counter() for k, _ in F1}
    fv = frames_v(tsh(p, "-Y", "frame.number in {" + ", ".join(map(str, pick)) + "}", "-V")) if pick else {}
    for n in pick:
        t = fv.get(n, "")
        if not sib1_txt and t: sib1_txt = t; open(f"{OBS}/sib1.txt", "w").write(t)
        for k, pat in F1:
            m = re.search(pat, t); vals[k][m.group(1) if m else "없음"] += 1
    S["sib1_samples"] = len(pick); S["sib1_vals"] = {k: dict(c) for k, c in vals.items()}
    S["sib1_len"] = [min(map(plen, s1)), max(map(plen, s1))] if s1 else None
    r19 = []
    for i in range(0, len(s19), 400):
        ch = s19[i:i + 400]; v = frames_v(tsh(p, "-Y", "frame.number in {" + ", ".join(map(str, ch)) + "}", "-V"))
        for n in ch:
            t = v.get(n, ""); r = dict(frame=n, sfn=meta[n][1], slot=meta[n][2], len=plen(n))
            for k, pat in F19:
                m = re.search(pat, t); r[k] = m.group(1) if m else ""
            r19.append(r)
    ab = [int(r["sfn"]) * SPF + int(r["slot"] or 0) for r in r19 if r["sfn"].isdigit() and int(r["sfn"]) < 1024]
    gaps = collections.Counter((b - a) % NSLOT for a, b in zip(ab, ab[1:]))
    S["sib19_len"] = [min(r["len"] for r in r19), max(r["len"] for r in r19)] if r19 else None
    S["sib19_gaps"] = {str(k): v for k, v in gaps.most_common(5)}
    S["sib19_koffset"] = dict(collections.Counter(r["koffset"] or "없음" for r in r19))
    S["sib19_epochs"] = len({r["epoch"] for r in r19 if r["epoch"]})
    S["sib19_pos"] = len({(r["px"], r["py"], r["pz"]) for r in r19 if r["px"]})
    S["sib19_slot_in_period"] = ab
    O["si"][f"{os.path.basename(p)}"] = S
if sib1_txt:
    sc = {}
    for k, pat in (("si_period", r"si-Periodicity(?:-r17)?: rf(\d+)"), ("si_wlen", r"si-WindowLength: s(\d+)"),
                   ("si_wpos", r"si-WindowPosition-r17: (\d+)"), ("sib19", r"(sib19)"), ("ra_rw", r"ra-ResponseWindow: sl(\d+)"),
                   ("ra_rw_v1700", r"ra-ResponseWindow-v1700: sl(\d+)"), ("loc_bw", r"locationAndBandwidth: (\d+)")):
        m = re.search(pat, sib1_txt, re.I); sc[k] = m.group(1) if m else None
    O["si_sched"] = sc
    if sc.get("si_period") and sc.get("si_wlen"):
        per = int(sc["si_period"]) * SPF; w = int(sc["si_wlen"]); x = (int(sc["si_wpos"] or 1) - 1) * w
        for S in O["si"].values():
            offs = [a % per for a in S.pop("sib19_slot_in_period")]
            S["sib19_in_window"] = [sum(1 for o in offs if x <= o < x + w), len(offs)]
            S["sib19_offset"] = [min(offs), max(offs)] if offs else None
            S["window"] = [x, x + w, per]
for S in O["si"].values(): S.pop("sib19_slot_in_period", None)
W("## SI (r1: SIB1 RedCap IE + SIB19)\n")
W(f"- SIB1 SI 스케줄: `{json.dumps(O.get('si_sched'), ensure_ascii=False)}`")
for k, S in O["si"].items():
    W(f"- **{k}** ({S['kind']}): SIB1 {S['n_sib1']}개(표본 {S['sib1_samples']}), 길이 {S['sib1_len']} B ({S['len_field']}), SIB19 {S['n_sib19']}개, 길이 {S['sib19_len']} B")
    W(f"  - SIB1 값 (표본별 개수): `{json.dumps(S['sib1_vals'], ensure_ascii=False)}`")
    W(f"  - SIB19 간격(slot) {S['sib19_gaps']}, Koffset {S['sib19_koffset']}, epoch {S['sib19_epochs']}종, 위치 {S['sib19_pos']}종, 창 안 {S.get('sib19_in_window')} (창 {S.get('window')})")
W("")

# ---------------- UE별: Msg3 LCID, RRC 구성 ----------------
def rrc_cfg(t):
    c = {}
    for k, pat in (("ra_rw", r"ra-ResponseWindow: sl(\d+)"), ("ra_rw_v1700", r"ra-ResponseWindow-v1700: sl(\d+)"),
                   ("harq_dl", r"nrofHARQ-ProcessesForPDSCH: n(\d+)"), ("harq_dl_v1700", r"nrofHARQ-ProcessesForPDSCH-v1700: n(\d+)"),
                   ("harq_ul_r17", r"nrofHARQ-ProcessesForPUSCH-r17: n(\d+)"), ("fb_dis", r"(downlinkHARQ-FeedbackDisabled-r17)"),
                   ("pdcp_dl", r"pdcp-SN-SizeDL: (\w+)"), ("pdcp_ul", r"pdcp-SN-SizeUL: (\w+)"), ("first_bwp", r"firstActiveDownlinkBWP-Id: (\d+)")):
        m = re.findall(pat, t); c[k] = m[-1] if m else None
    rl = re.search(r"servedRadioBearer: drb-Identity \(1\)\n(?:.*\n){0,8}?\s*sn-FieldLength: (\w+)", t)
    c["rlc_drb"] = rl.group(1) if rl else None
    c["loc_bw"] = sorted({int(x) for x in re.findall(r"locationAndBandwidth: (\d+)", t)})
    m = re.search(r"dl-DataToUL-ACK: (\d+) items", t)
    c["k1"] = [int(x) for x in re.findall(r"dl-DataToUL-ACK item: (\d+)", t[m.end():])[:int(m.group(1))]] if m else []
    md_ = re.search(r"pusch-TimeDomainAllocationList: setup.*?(?=\n\s{0,40}\w+-Config|$)", t, re.S)
    c["k2_ded"] = [int(x) for x in re.findall(r"\bk2: (\d+)", md_.group(0))] if md_ else []
    c["cap_redcap"] = "supportOfRedCap-r17: supported" in t
    c["cap_longsn"] = "longSN-RedCap-r17: supported" in t or "am-WithLongSN-RedCap-r17: supported" in t
    c["cap_hd"] = "halfDuplexFDD-TypeA-RedCap-r17" in t
    return c
k2c = re.search(r"pusch-TimeDomainAllocationList.*?(?=pucch-ConfigCommon|$)", sib1_txt, re.S)
O["k2_common"] = [int(x) for x in re.findall(r"\bk2: (\d+)", k2c.group(0))] if k2c else []
W("## UE 접속별 (Msg3 LCID, RRC 구성)\n")
W("| 회차 | UE | RNTI | 접속 | gNB RedCap 식별 | Msg3 LCID | PDCP SN | RLC SN(DRB) | HARQ DL/UL | RAR 창 | BWP | k1 | k2 |\n|---|---|---|---|---|---|---|---|---|---|---|---|---|")
for u in ues:
    tag, rn = u["tag"], u["rnti"]; c = {}; lc = None
    if rn not in ("", "NA"):
        p = f"{D}/{u['gnb']}.mac_udp.pcap"
        P(f"UE RRC 디코딩: {tag}")
        lc = next((l.strip().split(",")[0] for l in tsh(p, "-Y", f"mac-nr.rnti == 0x{rn} && mac-nr.direction == 0 && mac-nr.ulsch.lcid",
                                                          "-T", "fields", "-e", "mac-nr.ulsch.lcid").splitlines() if l.strip()), None)
        t = tsh(p, "-Y", f"nr-rrc && mac-nr.rnti == 0x{rn}", "-V")
        if t:
            with gzip.open(f"{OBS}/{tag}_rrc_full.txt.gz", "wt") as f: f.write(t)
            c = rrc_cfg(t)
    c["msg3_lcid"] = lc
    O["ue"][tag] = c
    W(f"| {u['phase']} | {tag} | {rn} | {'O ' + u['attach_s'] + 's' if u['attach_ok'] == '1' else 'X'} | {u['mac_redcap']} | {lc or '-'} | "
      f"{c.get('pdcp_dl') or '-'} | {c.get('rlc_drb') or '-'} | {c.get('harq_dl_v1700') or c.get('harq_dl') or '-'}/{c.get('harq_ul_r17') or '-'} | "
      f"{c.get('ra_rw') or '-'}{'/v1700 ' + c['ra_rw_v1700'] if c.get('ra_rw_v1700') else ''} | {c.get('loc_bw') or '-'} | {c.get('k1') or '-'} | {c.get('k2_ded') or '-'} |")
W("")

# ---------------- gNB 로그: RA 슬롯 (MAC debug 기동) ----------------
fs = lambda s: int(s.split(".")[0]) * SPF + int(s.split(".")[1])
for u in ues:
    lf = f"{D}/{u['gnb']}.log"
    if not os.path.exists(lf) or "dbg" not in u["gnb"]: continue
    l0, l1 = int(u["log_line0"] or 0), int(u["log_line1"] or 0); cur = None
    with open(lf, errors="replace") as fh:
        for i, l in enumerate(fh):
            if i < l0: continue
            if i >= l1: break
            m = re.search(r"\[RAPROC\] (\d+\.\d+) Initiating RA procedure with preamble (\d+)", l)
            if m: cur = dict(tag=u["tag"], prach=fs(m.group(1)), preamble=int(m.group(2))); O["ra"].append(cur); continue
            if not cur: continue
            m = re.search(r"(\d+\.\d+) Generating RA-Msg2 DCI", l)
            if m and "msg2" not in cur: cur["msg2"] = (fs(m.group(1)) - cur["prach"]) % NSLOT
            m = re.search(r"Msg3 scheduled at (\d+\.\d+)", l)
            if m and "msg3" not in cur: cur["msg3"] = (fs(m.group(1)) - cur["prach"]) % NSLOT
            if "Received Ack of Msg4" in l: cur["msg4_ack"] = 1
W("## RA 슬롯 (MAC debug gNB 로그)\n")
for r in O["ra"]: W(f"- {r['tag']}: preamble {r['preamble']}, PRACH→Msg2 {r.get('msg2','-')} slot, PRACH→Msg3 {r.get('msg3','-')} slot, Msg4 ACK {'O' if r.get('msg4_ack') else 'X'}")
W("")

# ---------------- r3: MAC 할당 전수 (PRB ⊂ BWP, 슬롯 = k + Koffset, 같은 슬롯 DL·UL, HARQ) ----------------
RDL = re.compile(r"(\d+)\.\s*(\d+) \[DLSCH/PDSCH/PUCCH\] RNTI ([0-9a-f]{4}) DCI L \d+ start\s+(\d+) RBs\s+(\d+) startSymbol\s+(\d+) nb_symbol\s+(\d+)"
                 r".*?MCS\s+(\d+) nrOfLayers (\d+) TBS\s+(\d+) HARQ PID\s+(\d+) round (\d+).*?dl_data_to_ULACK (\d+) \(\s*(\d+)\.\s*(\d+)\)")
RUL = re.compile(r"ULSCH/PUSCH:\s+(\d+)\.\s*(\d+) RNTI ([0-9a-f]{4}) UL sched\s+(\d+)\.\s*(\d+) DCI L \d+ start\s+(\d+) RBS\s+(\d+) TDA\s+(\d+)")
RPID = re.compile(r"HARQ PID\s+(\d+)")
for u in ues:
    if u["phase"] != "r3" or u["rnti"] in ("", "NA"): continue
    lf = f"{D}/{u['gnb']}.log"
    if not os.path.exists(lf): continue
    P(f"MAC 할당 추출: {u['tag']}")
    c = O["ue"].get(u["tag"], {}); k1 = set(c.get("k1") or []); k2 = c.get("k2_ded") or O["k2_common"]
    l0, l1, rn = int(u["log_line0"] or 0), int(u["log_line1"] or 0), u["rnti"]
    al = []; dl_bad = ul_bad = 0; dld = collections.Counter(); uld = collections.Counter()
    pid_dl, pid_ul, retx = set(), set(), 0; dslots, uslots = set(), set(); prev = None; wrap = 0
    with open(lf, errors="replace") as fh:
        for i, l in enumerate(fh):
            if i < l0: continue
            if i >= l1: break
            m = RDL.search(l)
            if m and m.group(3) == rn:
                a = int(m.group(1)) * SPF + int(m.group(2))
                if prev is not None and a < prev - NSLOT // 2: wrap += 1
                prev = a; A = a + wrap * NSLOT
                d = (int(m.group(14)) * SPF + int(m.group(15)) - a) % NSLOT; dld[d] += 1
                if KOFF is not None and k1 and d - KOFF not in k1: dl_bad += 1
                pid_dl.add(int(m.group(11))); retx += int(m.group(12)) > 0
                dslots.add(A); uslots.add(A + d)   # PUCCH(HARQ-ACK)도 상향 송신
                al.append(["DL", A, int(m.group(4)), int(m.group(5)), int(m.group(8)), int(m.group(10)), int(m.group(11)), int(m.group(12)), d, ""])
                continue
            m = RUL.search(l)
            if m and m.group(3) == rn:
                a = int(m.group(1)) * SPF + int(m.group(2))
                if prev is not None and a < prev - NSLOT // 2: wrap += 1
                prev = a; A = a + wrap * NSLOT
                d = (int(m.group(4)) * SPF + int(m.group(5)) - a) % NSLOT; uld[d] += 1; tda = int(m.group(8))
                if KOFF is not None and tda < len(k2) and d - KOFF != k2[tda]: ul_bad += 1
                mp = RPID.search(l[m.end():]); mp and pid_ul.add(int(mp.group(1)))
                uslots.add(A + d)
                al.append(["UL", A, int(m.group(6)), int(m.group(7)), "", "", mp.group(1) if mp else "", "", d, tda])
    with gzip.open(f"{OBS}/{u['tag']}_alloc.csv.gz", "wt") as f:
        w = csv.writer(f); w.writerow(["dir", "slot_abs", "prb_start", "prb_num", "mcs", "tbs", "pid", "round", "delta", "tda"]); w.writerows(al)
    O["sched"][u["tag"]] = dict(dl_n=sum(dld.values()), ul_n=sum(uld.values()), dl_delta=dict(dld.most_common(6)), ul_delta=dict(uld.most_common(6)),
                                dl_bad=dl_bad, ul_bad=ul_bad, k1=sorted(k1), k2=k2,
                                prb=[min((x[2] for x in al), default=None), max((x[2] + x[3] - 1 for x in al), default=None), max((x[3] for x in al), default=None)],
                                pid_dl=len(pid_dl), pid_dl_max=max(pid_dl, default=None), pid_ul=len(pid_ul), pid_ul_max=max(pid_ul, default=None),
                                retx=retx, same_slot=len(dslots & uslots), dl_slots=len(dslots))
# 두 UE 동시 구간: 같은 슬롯에 두 UE의 PRB가 겹치는지 (UE별 스케줄러 상태가 섞이면 생김), 둘 다 배정받는지
for pr in rows("r3_pair.csv"):
    lf = f"{D}/{pr['gnb']}.log"
    if not os.path.exists(lf) or pr["rnti_a"] in ("", "NA") or pr["rnti_b"] in ("", "NA"): continue
    P("두 UE 동시 구간 할당 대조")
    who = {pr["rnti_a"]: "a", pr["rnti_b"]: "b"}; l0, l1 = int(pr["log_line0"]), int(pr["log_line1"])
    occ = {"DL": collections.defaultdict(list), "UL": collections.defaultdict(list)}; n = collections.Counter(); prev = None; wrap = 0
    with open(lf, errors="replace") as fh:
        for i, l in enumerate(fh):
            if i < l0: continue
            if i >= l1: break
            m = RDL.search(l); kind = "DL"
            if not m: m = RUL.search(l); kind = "UL"
            if not m or m.group(3) not in who: continue
            a = int(m.group(1)) * SPF + int(m.group(2))
            if prev is not None and a < prev - NSLOT // 2: wrap += 1
            prev = a; A = a + wrap * NSLOT
            if kind == "DL": st, ln, tgt = int(m.group(4)), int(m.group(5)), A
            else: st, ln, tgt = int(m.group(6)), int(m.group(7)), A + (int(m.group(4)) * SPF + int(m.group(5)) - a) % NSLOT
            occ[kind][tgt].append((who[m.group(3)], st, st + ln)); n[f"{kind}_{who[m.group(3)]}"] += 1
    ov = {k: sum(1 for v in occ[k].values() for x in v for y in v if x[0] == "a" and y[0] == "b" and x[1] < y[2] and y[1] < x[2]) for k in occ}
    both = {k: sum(1 for v in occ[k].values() if {x[0] for x in v} == {"a", "b"}) for k in occ}
    O["pair"] = dict(counts=dict(n), overlap=ov, both_slots=both)
W("## r3 MAC 할당 (MAC debug)\n")
if O["pair"]: W(f"- 두 UE 동시 구간: 할당 수 {O['pair']['counts']}, 같은 슬롯 두 UE 배정 {O['pair']['both_slots']}, 그중 PRB 겹침 {O['pair']['overlap']}")
for t, s in O["sched"].items():
    W(f"- {t}: DL {s['dl_n']}건 (PDSCH→ACK 차 {s['dl_delta']}, 위반 {s['dl_bad']}, k1 {s['k1']}), UL {s['ul_n']}건 (DCI→PUSCH 차 {s['ul_delta']}, 위반 {s['ul_bad']}, k2 {s['k2']}), "
      f"PRB {s['prb'][0]}~{s['prb'][1]} (최대 {s['prb'][2]} RB), HARQ DL {s['pid_dl']}개(최대 {s['pid_dl_max']}) UL {s['pid_ul']}개, 재전송 {s['retx']}, 같은 슬롯 DL 수신·UL 송신 {s['same_slot']}/{s['dl_slots']}")
W("")

# ---------------- 처리량: r3 UDP, r4 TCP 시계열 ----------------
def ij(n):
    p = f"{D}/{n}"
    try: return json.load(open(p)) if os.path.exists(p) else None
    except Exception: return None
for n in sorted(f for f in os.listdir(D) if re.match(r"data_.*\.json$", f)):
    j = ij(n)
    if not j or ("end" not in j and "error" not in j): continue
    j.setdefault("end", {})
    ser = [round(x["sum"]["bits_per_second"] / 1e6, 3) for x in j.get("intervals", []) if "sum" in x]
    e = j["end"]; s = e.get("sum") or e.get("sum_received") or {}
    T = dict(mbps=round((e.get("sum_received") or s).get("bits_per_second", 0) / 1e6, 3), loss=s.get("lost_percent"),
             retx=(e.get("sum_sent") or {}).get("retransmits"), series=ser, error=(j.get("error") or "")[:200])
    if ser:
        med = statistics.median(ser); st = [x < max(0.01, med * 0.1) for x in ser]; run = best = 0
        for b in st: run = run + 1 if b else 0; best = max(best, run)
        T.update(median=med, stall=sum(st), stall_pct=round(100 * sum(st) / len(ser), 1), stall_longest=best)
    O["thr"][n[5:-5]] = T
for g in sorted({u["gnb"] for u in ues if u["phase"] == "r4"} | {f"ue_{u['tag']}" for u in ues if u["phase"] == "r4"}):
    lf = f"{D}/{g}.log"
    if not os.path.exists(lf): continue
    c = collections.Counter(); kinds = collections.Counter(); sample = {}
    for l in open(lf, errors="replace"):
        if re.search(r"\[PDCP\]\s+[EW] ", l): c["pdcp_ew"] += 1
        if re.search(r"\[RLC\]\s+[EW] ", l): c["rlc_ew"] += 1
        if re.search(r"\[(PDCP|RLC)\].*(out of window|outside.*window|too old|discard|COUNT|integrity)", l, re.I):
            c["sn_window"] += 1
            m = re.search(r"ack_sn \((\d+)\) not valid \(tx_next_ack (\d+) tx_next (\d+)\)", l)
            if m:   # STATUS PDU의 ACK_SN이 유효 범위 밖: 뒤(이미 확인받은 옛 STATUS, 늦게·중복 도착 → 버려도 무해) / 앞(tx_next를 넘음 → SN 처리 이상)
                a_, n_, x_ = map(int, m.groups()); M = 4096 if max(a_, n_, x_) < 4096 else 262144
                b_ = (n_ - a_) % M
                if 0 < b_ < M // 2: c["ack_stale"] += 1; c["ack_lag_sum"] += b_; c["ack_lag_max"] = max(c["ack_lag_max"], b_)
                else: c["ack_ahead"] += 1
            elif re.search(r"error decoding control PDU|bad so\b", l): c["pdu_bad"] += 1   # 무선 오류로 깨진 PDU 한두 개
            elif re.search(r"PDU discarded \(rcvd_count < rx_deliv or duplicate\)", l): c["pdcp_dup"] += 1   # PDCP가 이미 받은·오래된 PDU를 버림 (규격 동작). 횟수로 판단 (summary)
            else: c["sn_real"] += 1
            k = re.sub(r"\d+", "N", re.sub(r"^\d+\.\d+\s+", "", l.strip()))[:140]   # 숫자를 지운 문구 = 종류
            kinds[k] += 1; sample.setdefault(k, l.strip()[:220])
    O["logs"][g] = dict(c, classified=1, sn_kinds=[dict(kind=k, n=n, ex=sample[k]) for k, n in kinds.most_common(6)])
W("## 처리량·오류 로그\n")
for k, t in O["thr"].items():
    W(f"- {k}: {t['mbps']} Mbps, 손실 {t['loss']}, 재전송 {t['retx']}, 멈춘 1 s {t.get('stall')}/{len(t['series'])} ({t.get('stall_pct')}%, 최장 {t.get('stall_longest')} s)")
for g, c in O["logs"].items():
    W(f"- {g}.log: PDCP E/W {c.get('pdcp_ew', 0)}, RLC E/W {c.get('rlc_ew', 0)}, SN·창 관련 {c.get('sn_window', 0)}")
    for x in c.get("sn_kinds", []): W(f"  - {x['n']}줄: `{x['ex']}`")
json.dump(O, open(f"{OBS}/rn.json", "w"), ensure_ascii=False, indent=1)
open(f"{D}/rn_observations.md", "w").write("\n".join(md) + "\n")
print(f"{D}/rn_observations.md")
PY_OBS
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  log "관측 정리: $dir/rn_observations.md"
}

# ------------------------------- summary -------------------------------------
cmd_summary() {  # summary <결과 디렉터리 또는 풀어 둔 업로드 묶음> — rn_summary.txt + rn_dash.json
  need_run_dir summary "${1:-}"
  local dir=${1%/}
  bash "${SCRIPT_DIR%/*}/common/suite_rev.sh" summ "$SCRIPT_DIR/$(basename "$0")" >"$dir/summary.env" 2>/dev/null || true   # 판정표를 만든 스크립트의 판
  [[ -f $dir/obs/rn.json ]] || log "[경고] obs/rn.json 없음 (observe 전) → 로그·CSV로만 판정"
  HOOK_ROOT="${SCRIPT_DIR%/*}" python3 - "$dir" <<'PY_SUMMARY'
# RN 항목별 자동 판정 → rn_summary.txt (표), rn_dash.json (test_dashboard.html). 근거 표 한 행 = 표지 | 항목 | 실측 | 설정 | 기대 동작
import csv, json, os, re, sys
D = sys.argv[1]; RUN = os.path.basename(os.path.normpath(D))
def rd(n):
    p = os.path.join(D, n); return open(p, errors="replace").read() if os.path.exists(p) else None
def rows(n):
    t = rd(n); return list(csv.DictReader(t.splitlines())) if t else []
env = {}
for l in (rd("run.env") or "").splitlines():
    if "=" in l: k, v = l.split("=", 1); env[k] = v
phases = set((os.environ.get("SUMMARY_PHASES") or env.get("phases") or "").split())
ue = {r["tag"]: r for r in rows("ue_runs.csv")}; gnb = {r["gnb"]: r for r in rows("gnb_runs.csv")}
try: O = json.load(open(f"{D}/obs/rn.json"))
except Exception: O = {}
SI, UEO, SCH, THR, LOGS = O.get("si", {}), O.get("ue", {}), O.get("sched", {}), O.get("thr", {}), O.get("logs", {})
SC = O.get("si_sched") or {}
KOFF, MU = O.get("koffset"), O.get("mu", 0)
REDCAP_OPT = "--redcap" in (env.get("ue_extra_r") or "")
ITEM = {"RN-01": "RedCap UE의 NTN 셀 접속 (SIB1 RedCap + SIB19)", "RN-02": "SIB1·SIB19 크기와 SI 창",
        "RN-03": "RedCap early indication + NTN RAR 창", "RN-04": "RedCap BWP 이내 할당 + Koffset 슬롯",
        "RN-05": "Half-Duplex + 32 HARQ / HARQ 피드백 끔", "RN-06": "capability가 다른 RedCap UE 공존",
        "RN-07": "small SN + LEO RTT 창 멈춤", "RN-08": "SI 갱신 중 RedCap 정책 유지"}
ITEM_EN = {"RN-01": "RedCap UE access to NTN cell", "RN-02": "SIB1/SIB19 size & SI window", "RN-03": "RedCap early indication + NTN RAR window",
           "RN-04": "Grant within RedCap BWP + Koffset timing", "RN-05": "Half-Duplex + 32 HARQ / feedback disabled",
           "RN-06": "Two RedCap UEs, different capability", "RN-07": "Small SN + LEO RTT window stall", "RN-08": "RedCap policy across SI updates"}
PH = {"RN-01": "r1", "RN-02": "r1", "RN-08": "r1", "RN-03": "r2", "RN-04": "r3", "RN-05": "r3", "RN-06": "r3", "RN-07": "r4"}
TOPICS = [("SI·접속", 1, 3), ("스케줄링", 4, 6), ("데이터·SI 갱신", 7, 8)]
V = {}
def crow(mark, item, meas="", cfg="", exp="", ph="", brief=None, sub=None):
    r = dict(mark=mark, item=item, meas=meas, cfg=cfg, exp=exp, ph=ph, brief=brief or item)
    if sub: r["sub"] = [dict(meas=a, cfg=b, exp=c) for a, b, c in sub]; r.update(r["sub"][0])
    return r
def crow_txt(r):
    one = lambda x: (x["meas"] + (f" · 설정: {x['cfg']}" if x["cfg"] else "") + (f" · 기대: {x['exp']}" if x["exp"] else "")).replace("\n", " / ")
    return f"{r['mark']} {r['item']}: " + " ‖ ".join(one(x) for x in (r.get("sub") or [r]))
def put(tc, res, act, checks, ev="", todo=""):
    tbl = [c for c in checks if isinstance(c, dict)]
    V[tc] = dict(tc=tc, item=ITEM[tc], phase=PH[tc], result=res, action=act, checks=[crow_txt(c) if isinstance(c, dict) else c for c in checks],
                 evidence=ev, todo=todo)
    if tbl: V[tc].update(table=tbl, notes=[c for c in checks if not isinstance(c, dict)])
def notrun(tc, why): put(tc, "미시험", "", ["– " + why])
mk = lambda ok: "✓" if ok else "✗"
def verdict(rs, partial_ok=False):
    # RN은 RedCap × NTN 교집합 시험: 한쪽 조건만 통과해도 교집합 요구는 못 지킨 것 → ✗가 하나라도 있으면 Fail (Partial 없음)
    m = [r["mark"] for r in rs if isinstance(r, dict)]
    if "✗" in m: return ("Partial" if partial_ok and "✓" in m else "Fail")
    if "△" in m: return "확인 필요"
    return "Pass"
def riv(v, N=275):
    L, S = v // N + 1, v % N
    if S + L > N: L, S = N - L + 2, N - 1 - S
    return S, L
src = lambda kind: next((s for s in SI.values() if s["kind"] == kind), None)
G1 = src("gnb_opt") or src("gnb_T"); U1 = src("ue_opt")
# OAI gNB의 opt·T pcap에는 SI-RNTI 방송이 실리지 않는 경우가 많음(NT 그룹에서 확인) → gNB 쪽 SI가 없으면 UE가 받은 SI(UE MAC pcap)로
S1 = G1 or U1; S1N = "gNB 송출" if G1 else ("UE 수신" if U1 else "")
NOSI = "SI 디코딩 없음 (gNB opt·T pcap에 SI-RNTI 없음, UE MAC pcap(UE_PCAP=1)도 없거나 tshark 없음)"
def one(s, k):
    c = (s or {}).get("sib1_vals", {}).get(k) or {}
    return "/".join(sorted(c)) if c else "-"
u1 = ue.get("r1", {})
ok1 = u1.get("attach_ok") == "1"
ping = lambda n: (re.search(r"([\d.]+)% packet loss", rd(n) or "") or [None, None])[1]
NARROW = 106 if MU == 0 else 51   # RedCap FR1 최대 20 MHz (15 kHz 106 PRB, 30 kHz 51 PRB)

# ---------------- RN-01 ----------------
if "r1" not in phases: notrun("RN-01", "r1 회차를 돌리지 않음")
else:
    cb = one(S1, "cb1"), one(S1, "cb2")
    rr = [crow(mk("notBarred" in cb[0] and "notBarred" in cb[1]) if S1 else "△", "SIB1 RedCap 접근 허용",
               f"cellBarredRedCap1Rx {cb[0]}, 2Rx {cb[1]} ({S1N} SIB1)" if S1 else NOSI,
               (gnb.get("gnb_r1") or {}).get("redcap_cfg", "-"), "RedCap UE가 받을 수 있는 셀: 1Rx·2Rx notBarred (없으면 RedCap UE는 barred로 간주)", "r1", brief="SIB1 RedCap IE"),
          crow(mk(one(S1, "ntn_barred") == "notBarred") if S1 else "△", "SIB1 cellBarredNTN",
               f"cellBarredNTN-r17 {one(S1, 'ntn_barred')} ({S1N} SIB1)" if S1 else NOSI, "NTN 셀",
               "NTN 셀은 cellBarredNTN-r17 = notBarred 방송 (없으면 NTN UE는 barred로 간주, TS 38.304 §5.3.1)", "r1", brief="cellBarredNTN"),
          crow(mk(int(u1.get("sib19_rx") or 0) > 0 and (not S1 or S1["n_sib19"] > 0)), "SIB19 방송·수신",
               (f"{S1N} SIB19 {S1['n_sib19']}개, " if S1 else "") + f"UE 로그 'Found SIB19' {u1.get('sib19_rx', '-')}회", f"cellSpecificKoffset {KOFF}",
               "SIB1(RedCap)과 SIB19를 함께 방송하고 RedCap UE가 SIB19를 읽음", "r1", brief="SIB19"),
          crow(mk(ok1), "접속·PDU 세션", f"{'성공 ' + u1.get('attach_s', '') + ' s (wall)' if ok1 else '실패'}, ping 손실 {ping('data_r1_ping1.txt') or '-'}%",
               os.path.basename(env.get("UECAP", "uecap_rn.xml")), "RRC 연결 + PDU 세션 + 데이터 경로", "r1", brief="접속"),
          crow(mk(u1.get("mac_redcap") not in (None, "", "0")) if REDCAP_OPT else "–", "gNB MAC RedCap 식별",
               f"'UE with RNTI {u1.get('rnti', '?')} is RedCap' {u1.get('mac_redcap', '-')}회", "--redcap" if REDCAP_OPT else "--redcap 없음",
               "RedCap UE로 식별된 상태로 NTN 셀에 접속", "r1", brief="RedCap 식별")]
    put("RN-01", verdict(rr), "KEEP" if verdict(rr) == "Pass" else "MODIFY", rr)

# ---------------- RN-02 ----------------
if "r1" not in phases: notrun("RN-02", "r1 회차를 돌리지 않음")
elif not S1: put("RN-02", "확인 필요", "", ["△ " + NOSI])
else:
    L1, L19 = S1.get("sib1_len") or [0, 0], S1.get("sib19_len") or [0, 0]
    lim = 372   # 2976 bit (TS 38.331: BCCH-DL-SCH 메시지 최대 크기)
    lf = S1.get("len_field")
    sz = lambda L: "✓" if L[1] and L[1] <= lim else "△"
    win = S1.get("sib19_in_window"); W_ = S1.get("window")
    gaps = S1.get("sib19_gaps") or {}; per = int(SC["si_period"]) * (10 << MU) if SC.get("si_period") else None
    rr = [crow(sz(L1), "SIB1 크기", f"{L1[0]}~{L1[1]} B ({S1N}, pcap 프레임 길이: MAC 패딩·UDP 헤더 포함이라 실제 SIB1보다 큼)", "RedCap 블록 + NTN cellBarredNTN",
               f"≤ {lim} B (2976 bit). 프레임 길이가 그 이하면 확정, 넘으면 SIB1 자체 크기 확인 필요", "r1", brief="SIB1 크기"),
          crow(sz(L19), "SIB19 SI 메시지 크기", f"{L19[0]}~{L19[1]} B ({lf})", "ephemeris 형식·NTN 필드", f"≤ {lim} B", "r1", brief="SIB19 크기"),
          crow(mk(win and win[0] == win[1] and win[1] > 0) if win else "△", "SIB19 송출이 SI 창 안",
               f"{win[0]}/{win[1]}개가 창 [{W_[0]}, {W_[1]}) slot 안 (주기 {W_[2]} slot)" if win else "SI 스케줄 디코딩 없음",
               f"si-Periodicity rf{SC.get('si_period')}, si-WindowLength s{SC.get('si_wlen')}, si-WindowPosition-r17 {SC.get('si_wpos') or '-'}",
               "SIB19는 자기 SI 창 안에서만 송출 (TS 38.331 §5.2.2.3.2)", "r1", brief="SI 창"),
          crow(mk(per is not None and str(per) in gaps) if per else "–", "SIB19 주기", f"간격 {gaps} slot", f"주기 {per} slot" if per else "-",
               "가장 흔한 간격 = si-Periodicity", "r1", brief="SIB19 주기")]
    put("RN-02", verdict(rr), "KEEP" if verdict(rr) == "Pass" else "MODIFY", rr)

# ---------------- RA 시도 분류 (NT-23과 같은 방법): UE 로그의 첫 RA PRACH 시도마다 결과, gNB 로그의 검출 ----------------
import gzip
def _olog(n):
    for p_ in (f"{D}/{n}.log", f"{D}/{n}.log.gz"):
        if os.path.exists(p_): return gzip.open(p_, "rt", errors="replace") if p_.endswith(".gz") else open(p_, errors="replace")
    return None
RE_GI = re.compile(r"(\d+\.\d+) \[NR_PHY\]\s+A \[RAPROC\] (\d+)\.(\d+) Initiating RA procedure with preamble (\d+), energy ([\d.]+) dB")
_GDET = {}
def gdet(g):
    if g not in _GDET:
        out = []; f_ = _olog(g)
        if f_:
            with f_:
                for l in f_:
                    if "Initiating RA procedure" in l:
                        m = RE_GI.match(l)
                        if m and float(m.group(5)) >= 30: out.append((float(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4))))
        _GDET[g] = out
    return _GDET[g]
def ra_attempts(tag, g):
    """[{f, s, idx, out: ok|mis|norar|None, rx, det}] — 첫 RA 절차의 PRACH 시도들"""
    at = []; cur = None; f_ = _olog(f"ue_{tag}")
    if not f_: return at
    with f_:
        for l in f_:
            if "PRACH [UE" not in l and "RAR" not in l and "RAPID" not in l and "RA procedure succeeded" not in l: continue
            m = re.match(r"(\d+\.\d+) ", l); ts = float(m.group(1)) if m else None
            m = re.search(r"PRACH \[UE \d+\] in frame\.slot (\d+)\.(\d+),.*preambleIndex = (\d+)", l)
            if m: cur = dict(t=ts, f=int(m.group(1)), s=int(m.group(2)), idx=int(m.group(3)), out=None, rx=None, det=None); at.append(cur); continue
            if cur and cur["out"] is None:
                m = re.search(r"Received RAR preamble \((\d+)\) doesn't match the intended RAPID", l)
                if m: cur["rx"] = int(m.group(1)); continue
                if "Found RAR with the intended RAPID" in l: cur["out"] = "ok"; continue
                if "RAR reception failed" in l: cur["out"] = "mis" if cur["rx"] is not None else "norar"; continue
            if "RA procedure succeeded" in l: break
    det = gdet(g)
    for p_ in at:
        c_ = [d for d in det if d[1] == p_["f"] and d[2] == p_["s"] and abs(d[0] - (p_["t"] or 0)) < 1.0]
        p_["det"] = c_[0][3] if c_ else None
    return at

# ---------------- RN-03 ----------------
r2 = [t for t, u in ue.items() if u["phase"] == "r2"]
if "r2" not in phases or not r2: notrun("RN-03", "r2 회차를 돌리지 않음")
else:
    lc = [(UEO.get(t) or {}).get("msg3_lcid") for t in r2]
    def lv(x):
        try: return int(str(x), 0)
        except (TypeError, ValueError): return None
    l35 = sum(1 for x in lc if lv(x) == 35); att = sum(1 for t in r2 if ue[t]["attach_ok"] == "1")
    mrc = sum(1 for t in r2 if ue[t].get("mac_redcap") not in ("", "0", None))
    ra = [r for r in O.get("ra", []) if r["tag"] in r2 and "msg2" in r]
    rw = SC.get("ra_rw_v1700") or SC.get("ra_rw"); rwv = int(rw) if rw else None
    d2 = sorted({r["msg2"] for r in ra}); rarf = sum(int(ue[t].get("rar_fail") or 0) for t in r2)
    fcp = one(S1, "fcp")
    rr = [crow(mk(l35 == len(r2)) if REDCAP_OPT else "–", "Msg3 CCCH LCID 35", f"{l35}/{len(r2)} 접속 (값 {sorted({str(x) for x in lc})})",
               "--redcap" if REDCAP_OPT else "--redcap 없음 (일반 LCID 52)", "RedCap UE는 Msg3에 LCID 35 (TS 38.321 표 6.2.1-2)", "r2", brief="Msg3 LCID"),
          crow(mk(mrc == len(r2)) if REDCAP_OPT else "–", "gNB MAC RedCap 식별", f"{mrc}/{len(r2)} 접속에서 'is RedCap'", "", "Msg3로 RedCap 조기 식별", "r2", brief="MAC 식별"),
          crow(mk(bool(ra) and rwv is not None and max(d2) <= rwv) if ra and rwv else "△", "RAR 수신 시점 (Msg1 → Msg2)",
               f"PRACH→Msg2 {d2} slot (gNB 기준), 접속 {att}/{len(r2)}",
               f"ra-ResponseWindow sl{SC.get('ra_rw')}" + (f", v1700 sl{SC['ra_rw_v1700']}" if SC.get("ra_rw_v1700") else ""),
               "UE는 창을 'PRACH + UE–gNB 왕복'부터 열므로 창은 gNB 처리 시간(PRACH→Msg2)만 담으면 됨", "r2", brief="RAR 수신 시점")]
    # RAR 창 만료를 PRACH 시도마다 나눔 (NT-23과 같은 방법): 창이 짧아서 생긴 것만 판정, UE 결함·gNB L1 검출 문제는 참고
    inw = bool(ra) and rwv is not None and max(d2) <= rwv
    cl = [ra_attempts(t, ue[t].get("gnb") or "gnb_r2dbg") for t in r2]
    n_first = sum(1 for a_ in cl for k_, p_ in enumerate(a_) if p_["out"] == "norar" and k_ == 0 and p_["det"] is None)
    mis = [(t, p_["idx"], p_["rx"]) for t, a_ in zip(r2, cl) for p_ in a_ if p_["out"] == "mis"]
    n_other = sum(1 for a_ in cl for k_, p_ in enumerate(a_) if p_["out"] == "norar" and not (k_ == 0 and p_["det"] is None))
    parsed = any(cl)
    expl = rarf > 0 and parsed and n_other == 0 and n_first + len(mis) >= rarf
    split = ", ".join(x for x in ((f"첫 PRACH 미검출 {n_first}건" if n_first else ""), (f"RAPID 불일치 {len(mis)}건" if mis else ""),
                                  (f"원인 모를 만료 {n_other}건" if n_other else "")) if x)
    rr.append(crow(("✓" if inw else "✗") if rarf == 0 or expl else ("△" if inw else "✗"), "RAR 창 만료 (창이 짧아서 생긴 것)",
                   ("창 밖에 온 RAR 0건" if inw else "창 밖에 온 RAR 있음")
                   + (f"\nUE 창 만료 {rarf}건 (= 프리앰블 재전송)은 모두 아래 참고 줄의 원인" if expl
                      else f"\nUE 창 만료 {rarf}건" + (f": {split}" if split else (" (UE 로그에서 PRACH 시도를 나누지 못함)" if not parsed else "")) if rarf else ""),
                   "–", "창 때문에 생긴 만료 0건" + ("\n(NOTE) 만료가 있어도 원인이 UE 결함·gNB L1이면 창 설정은 정상으로 봄 (NT-23과 같은 기준)" if expl else ""),
                   "r2", brief="창 때문에 생긴 만료 0건" if rarf == 0 or expl else f"RAR 창 만료 {rarf}건"))
    if n_first:
        rr.append(crow("◆", "참고: 첫 PRACH 미송신 → 창 만료 [UE 결함]", f"{n_first}건: 첫 PRACH가 gNB 검출 기록 없이 RAR 창 만료, 두 번째 이후 PRACH는 검출", "–",
                       "SIB19 직후 OAI UE 송신 타임라인 전환(앞당김 3 → 3 + Koffset 슬롯) 구간의 PRACH 기회를 고르지 않음 (NT-23의 UE 결함 ①과 같음)", "r2",
                       brief=f"첫 PRACH 미송신 {n_first}건 (참고)"))
    if mis:
        rr.append(crow("–", "참고: RAPID 불일치 → 창 만료 [gNB 개선 (구현)]",
                       f"{len(mis)}건: gNB가 옆 번호로 검출 (" + ", ".join(f"{t} 보냄 {a_} → 검출 {b_}" for t, a_, b_ in mis) + ")", "–",
                       "조금 일찍 도착한 프리앰블도 제 번호로 검출 (nr_prach.c). 규격 위반이 아닌 구현 품질 (NT-23과 같음)", "r2", brief=f"RAPID 불일치 {len(mis)}건 (참고)"))
    rr.append(crow("–", "Msg1 RedCap 전용 RACH (참고)", f"SIB1 featureCombinationPreambles {fcp}", "", "있으면 Msg1에서 식별. OAI 미지원이면 Msg3 식별만 해당", "r2", brief="Msg1 RACH"))
    put("RN-03", verdict(rr), "KEEP" if verdict(rr) == "Pass" else "MODIFY", rr)

# ---------------- RN-04 / 05 / 06 (r3: RedCap UE A·B 동시) ----------------
T3 = {u["role"]: t for t, u in ue.items() if u["phase"] == "r3"}           # a, b → tag
S3 = {r: SCH.get(t) for r, t in T3.items() if SCH.get(t)}
C3 = {r: UEO.get(t) or {} for r, t in T3.items()}
CELL = O.get("cell_prb")
def gaps(d):   # {'26': 302} → "26 slot 302건"
    return ", ".join(f"{k_} slot {v_}건" for k_, v_ in sorted((d or {}).items(), key=lambda x: -x[1])) or "기록 없음"
def kset(nm, ks):   # k 목록 + Koffset → 맞는 간격
    K_ = O.get("koffset_slots"); ks = ks if isinstance(ks, list) else ([ks] if ks not in (None, "") else [])
    try: ok_ = sorted({int(k_) + int(K_) for k_ in ks})
    except (TypeError, ValueError): ok_ = []
    st_ = lambda v: f"({v[0]})" if len(v) == 1 else ("{" + ", ".join(map(str, v)) + "}" if v else "(?)")   # 값 하나는 괄호, 여럿은 집합
    return (f"{nm} {st_(ks)} + Koffset ({K_ if K_ is not None else '?'})"
            + (f" = {ok_[0] if len(ok_) == 1 else '{' + ', '.join(map(str, ok_)) + '}'} slot" if ok_ else ""))
NAME = {"a": "UE A (1Rx·긴 SN 미보고)", "b": "UE B (2Rx·긴 SN 보고)"}
def oai_ue_koffset():   # OAI 소스에서 UE별 Koffset·TA 보고 구현 여부 (run.env의 OAI_DIR, 없으면 '확인 못 함')
    import subprocess
    oai = env.get("OAI_DIR", "")
    if not oai or not os.path.isdir(os.path.join(oai, "openair2")):
        return "OAI 소스를 못 찾아 확인 못 함 (run.env OAI_DIR)"
    def g(pat, *dirs):
        r = subprocess.run(["grep", "-rIn", "-E", pat, *[os.path.join(oai, d) for d in dirs]], capture_output=True, text=True)
        return [l for l in r.stdout.splitlines() if l.strip()]
    ta = [l for l in g(r"UL_SCH_LCID_TIMING_ADVANCE_REPORT", "openair1", "openair2") if "#define" not in l]
    dk = g(r"[Dd]ifferential.?[Kk]_?[Oo]ffset|DIFF.?KOFFSET|ue_?[Ss]pecific_?[Kk]_?offset", "openair2/LAYER2")
    return (f"TA Report MAC CE 처리 {'있음 (' + str(len(ta)) + '곳)' if ta else '없음 (LCID 정의만)'}, "
            f"Differential Koffset MAC CE {'있음' if dk else '없음'} → gNB는 셀 공통 Koffset(cellSpecificKoffset) 하나로 모든 UE를 스케줄")


if "r3" not in phases or not T3: notrun("RN-04", "r3 회차를 돌리지 않음"); notrun("RN-05", "r3 회차를 돌리지 않음"); notrun("RN-06", "r3 회차를 돌리지 않음")
else:
    if not any(s_["dl_n"] or s_["ul_n"] for s_ in S3.values()):
        put("RN-04", "확인 필요", "", ["△ MAC debug 할당 추출 0건 (MAC_DEBUG_OPTS, RNTI 확인)"]); put("RN-05", "확인 필요", "", ["△ MAC debug 할당 추출 0건"])
    else:
        sub_prb, sub_ul, sub_dl = [], [], []
        ulbad = dlbad = 0; prb_ok = True
        for r, s_ in sorted(S3.items()):
            lo, hi, mx = s_["prb"]; bw = [riv(v) for v in C3[r].get("loc_bw") or []]; act = max(bw, key=lambda x: x[1]) if bw else None
            prb_ok &= bool(act and lo is not None and lo >= act[0] and hi < act[0] + act[1] and act[1] <= NARROW)
            sub_prb.append((f"{NAME[r]}: PRB {lo}~{hi} (최대 {mx} RB)", ", ".join(f"BWP start {a_} · {l_} PRB" for a_, l_ in bw) or "BWP 디코딩 없음", ""))
            sub_ul.append((f"{NAME[r]}: PUSCH {s_['ul_n']}건\nDCI 슬롯 → PUSCH 슬롯 간격 {gaps(s_['ul_delta'])}\n어긋난 건 {s_['ul_bad']}", kset("k2", s_["k2"]), ""))
            sub_dl.append((f"{NAME[r]}: PDSCH {s_['dl_n']}건\nPDSCH 슬롯 → HARQ-ACK 슬롯 간격 {gaps(s_['dl_delta'])}\n어긋난 건 {s_['dl_bad']}", kset("k1", s_["k1"]), ""))
            ulbad += s_["ul_bad"]; dlbad += s_["dl_bad"]
        narrow_cell = CELL is not None and CELL <= NARROW
        sub_prb[0] = (sub_prb[0][0], sub_prb[0][1], f"셀 {CELL} PRB ≤ RedCap 상한 {NARROW} PRB → 어떤 할당도 RedCap 대역 이내 (해당 없음, 참고)" if narrow_cell
                      else f"모든 할당이 RedCap BWP(≤ {NARROW} PRB) 안")
        kx = None
        rr = [crow("–" if narrow_cell else mk(prb_ok), "PRB ⊂ RedCap BWP", ph="r3", brief="PRB ⊂ BWP" + (" 해당 없음" if narrow_cell else ""), sub=sub_prb),
              crow(mk(ulbad == 0) if KOFF is not None else "△", "PUSCH 시점: DCI 뒤 k2 + Koffset 슬롯", ph="r3", brief="UL Koffset",
                   sub=[(m_, c_, "DCI를 보낸 슬롯과 PUSCH 슬롯 사이의 간격 − Koffset = TDA(Time Domain resource Allocation, DCI가 고른 PUSCH 시간 할당 표 항목) 상의 k2 값 (TS 38.214 §6.1.2.1)")
                        for m_, c_, _ in sub_ul]),
              crow(mk(dlbad == 0) if KOFF is not None else "△", "HARQ-ACK 시점: PDSCH 뒤 k1 + Koffset 슬롯", ph="r3", brief="DL Koffset",
                   sub=[(m_, c_, "PDSCH 슬롯과 HARQ-ACK(PUCCH) 슬롯 사이의 간격 − Koffset ∈ DCI가 가리키는 dl-DataToUL-ACK 목록 상의 k1 값 집합 (TS 38.213 §9.2.3)")
                        for m_, c_, _ in sub_dl])]
        v4 = verdict(rr, False)
        put("RN-04", v4, "KEEP" if v4 == "Pass" else "MODIFY", rr + (["– 셀이 RedCap 대역 이내라 판정은 Koffset 시점으로만 함"] if narrow_cell else []))
        sa = S3.get("a") or next(iter(S3.values())); ca = C3.get("a", {})
        hd_cap = bool(ca.get("cap_hd"))
        h32 = {r: (c_.get("harq_dl_v1700") or c_.get("harq_dl")) == "32" or bool(c_.get("fb_dis")) for r, c_ in C3.items()}
        hd_sib = ("halfDuplexRedCapAllowed-r17" in ((S1.get("sib1_vals") or {}).get("hd") or {})) if S1 else None   # SIB1 표본에 실제로 있는지 (없는 표본은 "없음"으로 셈)
        r3conf = (gnb.get("gnb_r3dbg") or {}).get("conf", "")
        h32cfg = (env.get("R3_HARQ") or "num_dlharq = 32; num_ulharq = 32;") if (r3conf == "gnb_rn_harq32.conf"
                  or (r3conf == "gnb_rn_r3.conf" and re.search(r"num_dlharq\s*=\s*32", rd("gnb_rn_r3.conf") or ""))) else ""
        rr = [crow(("✓" if hd_sib else "✗") if hd_sib is not None else "△", "gNB의 Half-Duplex(HD) RedCap 허용 (SIB1 halfDuplexRedCapAllowed-r17)",
                   (f"SIB1에 {'있음' if hd_sib else '없음'} ({S1N} SIB1)" if hd_sib is not None else NOSI), "gnb_rn.conf (RC-16: OAI에 conf 정의·SIB1 인코딩 없음)",
                   "HD FDD RedCap UE를 받는 셀이면 SIB1에 허용 표시 (TS 38.331). 없으면 HD UE는 이 셀에 접속하지 않음 → HD 스케줄링 자체를 시험할 수 없음",
                   "r1", brief="HD 허용 " + ("있음" if hd_sib else "없음 (OAI 미지원, RC-16)" if hd_sib is not None else "확인 불가")),
              crow("✓" if hd_cap and sa["same_slot"] == 0 else ("✗" if hd_cap else "–"), "HD 제약: 같은 슬롯 DL 수신·UL 송신 (UE A)",
                   f"{sa['same_slot']}/{sa['dl_slots']} DL 슬롯에 같은 슬롯 UL(PUSCH 또는 Koffset만큼 밀린 HARQ-ACK)도 배정"
                   + ("" if hd_cap else ("\nHD UE였다면 이 슬롯들은 위반 → gNB 스케줄러에 HD 제약이 없다는 근거 (참고)" if sa["same_slot"]
                                         else "\n이번에는 겹친 슬롯 없음 (부하가 낮아서일 수 있음, 제약이 있다는 근거는 아님)")),
                   "uecap halfDuplexFDD-TypeA-RedCap-r17 " + ("보고" if hd_cap else "미보고 → Full-Duplex(FD) UE로 접속 (OAI UE도 HD 동작 없음)"),
                   "HD UE면 0. Koffset 때문에 밀린 상향 슬롯과 DL이 겹치지 않게 피하고, 전환 간격도 둠 (TS 38.214 §5.1, 38.213 §11.1)",
                   "r3", brief="HD 제약 " + ("위반 " + str(sa["same_slot"]) if hd_cap and sa["same_slot"] else "지킴" if hd_cap else f"시험 불가 (FD UE, 겹친 슬롯 {sa['same_slot']})")),
              crow(mk(all(h32.values())) if h32cfg or all(h32.values()) else "△", "HARQ 프로세스 32 / 피드백 끔", ph="r3",
                   brief="HARQ 32" + ("" if h32cfg or all(h32.values()) else " 판정 못 함 (r3를 기본 conf 16으로 돌림 → HARQ 32 사본으로 재시험)"),
                   sub=[(f"{NAME[r]}: DL {c_.get('harq_dl_v1700') or c_.get('harq_dl') or '기본 16'}, UL {c_.get('harq_ul_r17') or '기본 16'}, 피드백 끔 {'있음' if c_.get('fb_dis') else '없음'}",
                         (f"{r3conf} ({h32cfg})" if h32cfg else f"{r3conf or '기본 conf'} (HARQ 32 설정 없음 → 16이 정상, 이 run으로는 판정 못 함)") + " → RRCReconfiguration",
                         "RedCap UE에도 32개(또는 피드백 끔)가 구성됨 (Rel-17 NTN). 일반 UE는 NT-15·16에서 확인") for r, c_ in sorted(C3.items())]),
              crow("–", "실제 사용 HARQ 번호", ph="r3", brief="HARQ 사용",
                   sub=[(f"{NAME[r]}: DL {s_['pid_dl']}개 (최대 {s_['pid_dl_max']}), UL {s_['pid_ul']}개, 재전송 {s_['retx']}", "", "구성한 수까지 쓰는지 (참고)") for r, s_ in sorted(S3.items())])]
        v5 = verdict(rr)
        hd_no = hd_sib is False
        act5 = "KEEP" if v5 == "Pass" else ("ADD" if hd_no or (h32cfg and not all(h32.values())) else ("" if v5 == "확인 필요" else "MODIFY"))
        put("RN-05", v5, act5, rr, todo=("HD RedCap 지원 추가 (RC-16과 같음: SIB1 halfDuplexRedCapAllowed, UE capability halfDuplexFDD-TypeA-RedCap-r17, 스케줄러 HD 제약). "
                                         "NTN에서는 Koffset만큼 밀린 PUSCH·HARQ-ACK 슬롯과 DL이 겹치지 않게 해야 함. 구현 뒤 HD uecap UE로 r3 재시험" if hd_no else ""))
    # RN-06: capability가 다른 RedCap UE 두 대의 공존 (RC-13과 같은 방식, 일반 UE는 허용하지 않으므로 쓰지 않음)
    ua, ub = ue.get(T3.get("a"), {}), ue.get(T3.get("b"), {})
    both = ua.get("attach_ok") == "1" and ub.get("attach_ok") == "1"
    def udp(n):
        t_ = THR.get(n); return (t_["mbps"], t_.get("loss")) if t_ else None
    pair_rows = []
    for nm in ("udp_dl", "udp_ul"):
        A_, B_ = udp(f"r3_a_{nm}"), udp(f"r3_b_{nm}")
        pair_rows.append((nm.upper().replace("UDP_", "UDP "), A_, B_))
    lmax = float(env.get("R3_LOSS_MAX") or 1)
    lok = lambda x: x is not None and x[1] is not None and x[0] > 0 and x[1] <= lmax
    conc_ok = both and all(lok(a_) and lok(b_) for _, a_, b_ in pair_rows)
    aft = [udp("r3_a_after_udp_dl"), udp("r3_a_after_udp_ul")]
    sn = {r: (C3.get(r, {}).get("pdcp_dl"), C3.get(r, {}).get("rlc_drb")) for r in ("a", "b")}
    sn_ok = sn["a"] == ("len12bits", "size12") and sn["b"] == ("len18bits", "size18")
    pr = O.get("pair") or {}; ov = pr.get("overlap") or {}; cn = pr.get("counts") or {}
    def ierr(n):   # iperf3 JSON의 오류 문구 (A 없음·0 Mbps일 때 왜 그런지)
        t_ = rd(f"data_{n}.json") or ""
        m_ = re.search(r'"error"\s*:\s*"([^"]+)"', t_)
        return m_.group(1) if m_ else ("결과 파일 없음" if not t_ else "")
    def fmtn(n, x):
        if x and x[0] and x[1] is not None: return f"{x[0]} Mbps / 손실 {x[1]}%"
        e_ = ierr(n); return "실패" + (f" ({e_})" if e_ else "")
    fmt = lambda x: f"{x[0]} Mbps / 손실 {x[1]}%" if x else "없음"
    same_ip = ua.get("ip") not in (None, "", "NA") and ua.get("ip") == ub.get("ip")
    rr = [crow(mk(both and ua.get("rnti") != ub.get("rnti") and ua.get("mac_redcap") not in ("", "0") and ub.get("mac_redcap") not in ("", "0")),
               "두 RedCap UE 동시 접속·식별", f"A {'접속' if ua.get('attach_ok') == '1' else '실패'} RNTI {ua.get('rnti', '-')} RedCap {ua.get('mac_redcap', '-')}, "
               f"B {'접속' if ub.get('attach_ok') == '1' else '실패'} RNTI {ub.get('rnti', '-')} RedCap {ub.get('mac_redcap', '-')}",
               f"{ua.get('uecap', '-')} / {ub.get('uecap', '-')}", "RNTI가 다르고 둘 다 RedCap으로 식별", "r3", brief="동시 접속"),
          crow(mk(sn_ok) if all(all(v) for v in sn.values()) else "△", "capability별 구성 분리 (SN 길이)",
               f"A PDCP {sn['a'][0] or '-'}·RLC {sn['a'][1] or '-'} / B PDCP {sn['b'][0] or '-'}·RLC {sn['b'][1] or '-'}", "A 긴 SN 미보고, B 보고",
               "A 12비트, B 18비트 — 한 UE의 capability가 다른 UE 구성에 섞이지 않음", "r3", brief="구성 분리"),
          crow(mk(conc_ok), "동시 트래픽", ph="r3", brief="동시 트래픽",
               sub=[(f"{nm}: A {fmtn('r3_a_' + nm.lower().replace(' ', '_'), a_)}, B {fmtn('r3_b_' + nm.lower().replace(' ', '_'), b_)}"
                      + (f"\nUE IP A {ua.get('ip', '-')} · B {ub.get('ip', '-')}" + (" ← 같은 IP: 코어망이 두 가입자에게 같은 주소를 줌 (DB static IP 확인)" if same_ip else "") if i_ == 0 else ""),
                      f"{env.get('IPERF_UDP_BW', '?')} × 각 UE", f"두 UE 모두 손실 ≤ {lmax:g}%") for i_, (nm, a_, b_) in enumerate(pair_rows)]),
          crow(mk(not ov.get("DL") and not ov.get("UL") and cn.get("DL_a", 0) > 0 and cn.get("DL_b", 0) > 0) if pr else "△", "같은 슬롯 두 UE PRB 겹침",
               f"겹침 DL {ov.get('DL', '-')}건 · UL {ov.get('UL', '-')}건\n두 UE가 함께 배정된 슬롯 DL {(pr.get('both_slots') or {}).get('DL', '-')} · UL {(pr.get('both_slots') or {}).get('UL', '-')}"
               f"\n할당 A DL {cn.get('DL_a', 0)} · UL {cn.get('UL_a', 0)} / B DL {cn.get('DL_b', 0)} · UL {cn.get('UL_b', 0)}", "MAC debug, 동시 구간",
               "두 UE 모두 배정받고 같은 슬롯의 PRB가 겹치지 않음 (UE별 스케줄러 상태 분리)", "r3", brief="PRB 겹침"),
          crow(mk(all(lok(x) for x in aft)), "B 해제 뒤 A 단독 트래픽", f"DL {fmtn('r3_a_after_udp_dl', aft[0])}, UL {fmtn('r3_a_after_udp_ul', aft[1])}, B 해제 {'확인' if ub.get('rel') == '1' else '미확인'}", "",
               "한 UE 해제가 남은 UE에 영향 없음", "r3", brief="해제 영향")]
    g3 = rd("gnb_r3dbg.log") or ""
    nomodel = sorted(set(re.findall(r"Model (rfsimu_channel_ue\d+) not found", g3)))
    orbit = (rd("r3_orbit.txt") or "").strip()   # common: 궤도 시작점 공유(훅+환경 변수), nohook: 훅 없음, off: R3_ORBIT=0, "": 이 기능 전 run
    noorbit = orbit != "common"
    env_bad = bool(nomodel) or noorbit
    if env_bad:   # 시험 환경(rfsim) 문제로 두 UE의 위성 채널이 맞지 않으면 공존 결과를 gNB 결함으로 판정하지 않음
        if nomodel:
            rr.insert(0, crow("△", "시험 환경: UE마다 위성 채널 모델 [rfsim 한계]", f"gNB 로그 'Model {', '.join(nomodel)} not found' → 그 UE 상향에 지연·Doppler 없음",
                              r3conf or "gnb_rn.conf", "UE마다 같은 SAT_LEO 모델 (rfsimu_channel_ue0, ue1 …). 새 스크립트는 r3 사본에 ue1 모델을 넣음", "r3", brief="채널 모델 없음"))
        if noorbit:
            rr.insert(0, crow("△", "시험 환경: 모든 UE가 같은 위성 궤도 [rfsim 한계]",
                              {"nohook": "librfsimulator.so에 ntn_rfsimorbit 훅 없음", "off": "R3_ORBIT=0으로 끔"}.get(orbit, "이 run은 궤도 시작점 공유 기능 전 (연결마다 다른 궤도)"),
                              "OAI_TEST_RFSIM_COMMON_ORBIT (ntn_rfsimorbit 훅)",
                              "rfsim 채널 모델이 연결마다 궤도 시작점을 따로 잡으면 두 UE가 다른 위성을 보고, gNB 쪽 모델들이 SIB19·TA·Doppler 기준을 번갈아 덮어써 먼저 붙은 UE 상향이 깨짐 (rfsim 결함 duranta #692) → 이 run의 공존 결과는 판정 못 함",
                              "r3", brief="궤도 시작점 공유 없음"))
        for x in rr:
            if x.get("mark") == "✗": x["mark"] = "△"
    ue_koff = oai_ue_koffset()
    rr.append(crow("–", "참고: UE별 Koffset·TA 보고", ue_koff, "",
                   "판정 밖: 같은 자리의 UE끼리는 셀 공통 Koffset으로 충분. 셀이 크면 UE별 Koffset이 지연·HARQ 효율을 높임 (아래 상자)", "r3",
                   brief="UE별 Koffset 참고"))
    v6 = verdict(rr)
    need_ = (["ntn_rfsimorbit 훅 넣고 rfsimulator 다시 빌드"] if orbit == "nohook" or orbit == "" else []) + (["새 스크립트(r3 사본에 ue1 채널 모델)"] if nomodel else [])
    put("RN-06", v6, "KEEP" if v6 == "Pass" else ("" if env_bad else "MODIFY"), rr,
        todo=("r3 재시험: " + " · ".join(need_ or ["R3_ORBIT=1"])) if env_bad else "")
    if env_bad:
        L_ = ["증상: 두 번째 UE(B)가 붙는 순간부터 gNB가 먼저 붙은 UE(A)의 상향(PUCCH·PUSCH)을 못 들음 (TA 65535, PUCCH DTX 증가). A의 하향은 정상(bad DCI 0) → A는 재수립을 시도하다 T301 만료로 DRB·TUN을 내림",
              "RedCap과 무관: RedCap 설정·--redcap을 모두 뺀 일반 UE 2대(NTN 셀)로도 그대로 재현. 지상 셀 UE 2대(RC-13)·NTN 셀 UE 1대(NT 전체)는 정상",
              "원인 (rfsim 결함, duranta-project/openairinterface5g #692): 채널 모델의 궤도 위치·지연·Doppler는 start_TS(연결 시각)부터 흐른 시간으로 계산하는데, start_TS를 연결마다 따로 잡음 "
              "(simulator.cpp startClient()·add_client()). 두 UE가 다른 시각에 붙으면 궤도 위상이 다른 채널 두 개가 생기고, gNB 쪽 모델들이 nr_update_sib19()로 SIB19·TA·Doppler 기준을 gNB MAC에 번갈아 써서 마지막에 쓰지 않은 UE가 어긋남",
              "우회 (이 스크립트): ntn_rfsimorbit 훅 — OAI_TEST_RFSIM_COMMON_ORBIT=1이면 start_TS = 0 (모든 연결이 같은 궤도 위상). r3만 켬: NT 시험은 '연결마다 시작 앙각 0°'를 전제로 Koffset·패스 시험을 설계해서 그대로 둠",
              "그래서 이 run은 판정하지 않고 r3 재시험 (gNB·RedCap 결함으로 보지 않음)"]
        if nomodel: L_.insert(3, f"이 run에는 두 번째 UE 채널 모델도 없었음 (gNB 로그 'Model {', '.join(nomodel)} not found') → 새 스크립트는 r3 사본에 ue1 모델(ue0 복사)을 넣음")
        V["RN-06"]["fix"] = dict(
            title="시험 환경 문제 (gNB·UE 결함 아님): rfsim이 여러 UE에게 서로 다른 위성 궤도를 줌", file="radio/rfsimulator/simulator.cpp → ntn_rfsimorbit 훅 (librfsimulator.so)",
            lines=L_,
            code=("@@ startClient() @@\n"
                  "-    b->channel_model->start_TS = t->nextRxTstamp;\n"
                  "+    b->channel_model->start_TS = getenv(\"OAI_TEST_RFSIM_COMMON_ORBIT\") ? 0 : t->nextRxTstamp;  // NTN-DIAG\n"
                  "@@ add_client() @@\n"
                  "-    new_buf->channel_model->start_TS = t->lastWroteTS;\n"
                  "+    new_buf->channel_model->start_TS = getenv(\"OAI_TEST_RFSIM_COMMON_ORBIT\") ? 0 : t->lastWroteTS;  // NTN-DIAG"),
            note="넣는 법: ../ntn/ntn_hooks.sh apply rfsimorbit → cmake --build <BUILD_DIR> --target rfsimulator (웹 화면 [부분 빌드]도 rfsimulator 포함). "
                 "훅을 넣고 다시 돌린 r3에서도 A 상향이 끊기면, 그때가 RN-06이 찾는 gNB의 UE별 TA·Koffset 처리 문제")

# ---------------- RN-07 ----------------
def _num0(x):
    try: return float(x)
    except (TypeError, ValueError): return None
t4 = THR.get("r4_tcp_dl"); u4 = next((t for t, u in ue.items() if u["phase"] == "r4"), None)
if t4 is not None and not t4.get("series"):   # 마지막 시도가 접속 실패면, 앞 시도(끊기기 전까지의 1 s 처리량)를 씀
    t4 = next((dict(THR[k], tried=k) for k in sorted(THR) if k.startswith("r4_tcp_dl.try") and THR[k].get("series")), t4)
g4 = rd("gnb_r4.log") or ""
ulf = [l for l in g4.splitlines() if "UL failure timer expiry" in l or "link failure timer expiry" in l]   # w49: UL → link failure
if "r4" not in phases: notrun("RN-07", "r4 회차를 돌리지 않음")
elif not t4: put("RN-07", "Fail" if u4 and ue[u4]["attach_ok"] != "1" else "확인 필요", "", ["△ TCP 결과 없음 (접속·iperf3 확인)"])
else:
    c4 = UEO.get(u4) or {}; smax = float(env.get("R4_STALL_MAX") or 5)
    real = lambda v: (v.get("sn_real", 0) + v.get("ack_ahead", 0)) if v.get("classified") else v.get("sn_window", 0)   # 예전 관측(분류 없음)은 걸린 줄 전부
    err = sum(real(v) for v in LOGS.values())
    stale = sum(v.get("ack_stale", 0) for v in LOGS.values()); bad = sum(v.get("pdu_bad", 0) for v in LOGS.values())
    small = c4.get("pdcp_dl") == "len12bits" and c4.get("rlc_drb") == "size12"
    # PDCP 중복 버림: 12비트 COUNT 계산 결함이면 SN이 0으로 넘어갈 때마다(수천 PDU마다) 되풀이되고 창이 멈춤.
    # 넘어간 횟수의 DUP_MAX_PCT % 미만이고 창 멈춤이 없으면 우연한 중복(HARQ·MAC 오류 순간)으로 보고 참고로만
    dup = sum(v.get("pdcp_dup", 0) for v in LOGS.values())
    ser4 = t4.get("series") or []; mb4 = _num0(t4.get("mbps"))
    wraps = (mb4 * 1e6 / 8 * len(ser4) / 1500 / 4096) if mb4 and ser4 and small else None   # 12비트 SN이 0으로 넘어간 대략 횟수 (PDU 1,500 B 가정)
    dup_max = float(env.get("DUP_MAX_PCT") or 5)
    dup_ok = dup == 0 or (wraps is not None and dup < max(1.0, wraps * dup_max / 100) + 1e-9 and t4.get("stall_pct", 100) <= smax)
    if dup and not dup_ok: err += dup
    dup_by = ", ".join(k + ":" + str(v.get("pdcp_dup", 0)) for k, v in LOGS.items() if v.get("pdcp_dup"))
    rr = [crow(mk(small) if not c4.get("cap_longsn") else "–", "PDCP·RLC SN 12비트", f"PDCP {c4.get('pdcp_dl') or '-'}, RLC AM {c4.get('rlc_drb') or '-'}",
               "uecap 긴 SN " + ("보고" if c4.get("cap_longsn") else "미보고"), "긴 SN 미보고 RedCap UE에 12비트 (창 2048)", "r4", brief="small SN"),
          crow("✗" if ulf else "△", "LEO RTT에서 창 멈춤", "TCP 측정 안 됨 — iperf3: " + (t4.get("error") or "1 s 구간 기록 없음"), f"R4_STALL_MAX {smax:g}%",
               "TCP 120 s가 돌아야 창 멈춤을 셀 수 있음" + ("" if ulf else " [시험 환경 확인: iperf3 서버·UE 경로]"), "r4", brief="TCP 측정 안 됨")
          if not t4.get("series") else
          crow(mk(t4.get("stall_pct", 100) <= smax and not ulf), "LEO RTT에서 창 멈춤", ("(끊기기 전 시도 " + t4["tried"].split(".")[-1] + ") " if t4.get("tried") else "") + f"TCP {t4['mbps']} Mbps, 멈춘 1 s {t4.get('stall')}/{len(t4['series'])} ({t4.get('stall_pct')}%, 최장 {t4.get('stall_longest')} s), 재전송 {t4.get('retx')}",
               f"R4_STALL_MAX {smax:g}%", "12비트 창(2048 SN)이 RTT 동안 다 차서 멈추는 구간 없음", "r4", brief="창 멈춤"),
          crow(mk(err == 0), "SN·COUNT 오류 로그", f"{err}줄 ({', '.join(f'{k}:{real(v)}' for k, v in LOGS.items())})"
               + ("" if any(v.get("classified") for v in LOGS.values()) else "".join(f"\n{k}: {x['n']}줄 — {x['ex'][:150]}" for k, v in LOGS.items() for x in (v.get('sn_kinds') or [])[:3])),
               "", "창 밖·COUNT·무결성 오류, tx_next를 넘는 ACK_SN 없음 (12비트 SN이 4096에서 돌 때 계산 이상)", "r4", brief="SN 오류")]
    rr.insert(1, crow(mk(not ulf), "TCP 동안 연결 유지", (f"gNB가 UL failure로 UE 해제 {len(ulf)}회 — " + ulf[0].strip()[:110]) if ulf else "UL failure 해제 없음", "",
                      "DL을 길게 흘리는 동안 gNB가 UE의 상향(PUCCH·PUSCH)을 계속 받아 out-of-sync·UL failure로 끊지 않음", "r4", brief="연결 유지"))
    if stale:
        rr.append(crow("–", "참고: 옛 STATUS 버림 (무해)", f"{stale}건: ACK_SN이 tx_next_ack보다 뒤 — " + ", ".join(
            f"{k} {v.get('ack_stale', 0)}건 (평균 {v.get('ack_lag_sum', 0) / max(1, v.get('ack_stale', 0)):.0f}, 최대 {v.get('ack_lag_max', 0)} SN 뒤)" for k, v in LOGS.items() if v.get("ack_stale")),
            "", "이미 확인받은 옛 STATUS PDU가 늦게·중복으로 도착 → RLC가 버림 (데이터 손실 없음). NTN에서는 HARQ 재전송이 Koffset만큼 늦어 옛 STATUS가 새 것보다 늦게 올 수 있음. tx_next를 넘는 쪽이면 위 줄에서 ✗",
            "r4", brief=f"옛 STATUS {stale}건 (참고)"))
    if dup:
        rr.append(crow("–" if dup_ok else "✗", ("참고: " if dup_ok else "") + "PDCP 중복 버림 (rcvd_count < rx_deliv or duplicate)",
                       f"{dup}건 ({dup_by})"
                       + (f", 12비트 SN이 0으로 넘어간 횟수 약 {wraps:,.0f}번 (TCP {mb4:g} Mbps × {len(ser4)} s ÷ 1,500 B ÷ 4,096)" if wraps else ""),
                       f"DUP_MAX_PCT {dup_max:g}%",
                       "PDCP가 이미 받았거나 rx_deliv보다 오래된 PDU를 버림 (TS 38.323 5.2.2.1, 규격 동작). COUNT 계산 결함이면 SN이 넘어갈 때마다 되풀이되고 창이 멈춤 → "
                       "넘어간 횟수의 그 비율 미만이고 멈춤이 없으면 우연한 중복(HARQ·MAC 오류 순간)으로 보고 판정에 넣지 않음, 넘으면 위 'SN·COUNT 오류'에 더함",
                       "r4", brief=f"PDCP 중복 버림 {dup}건" + (" (참고)" if dup_ok else "")))
    if bad:
        rr.append(crow("–", "참고: 깨진 RLC PDU", f"{bad}건 (error decoding control PDU, bad so)", "", "무선 오류로 깨진 PDU 한두 개 — RLC가 버리고 재전송으로 메움", "r4", brief=f"깨진 PDU {bad}건 (참고)"))
    put("RN-07", verdict(rr), "KEEP" if verdict(rr) == "Pass" else ("" if verdict(rr) == "확인 필요" else "MODIFY"), rr,
        ev="data_r4_tcp_dl.json (1 s 처리량·재전송), " + ", ".join(f"{k}.log" for k in LOGS) + ", obs/rn.json (SN·창 관련 줄 종류)",
        todo="" if t4.get("series") and not ulf else ("r4: TCP 중 UL failure 원인 분석 (gnb_r4.log out-of-sync 시작 시점·그 전 PUCCH/PUSCH DTX)" if ulf else "r4 재시험: TCP DL이 돌지 않음 — data_r4_tcp_dl.json의 error, iperf3 서버(DN) 확인"))

# ---------------- RN-08 ----------------
if "r1" not in phases: notrun("RN-08", "r1 회차를 돌리지 않음")
else:
    keys = ("cb1", "cb2", "ifr")
    const = S1 and all(len((S1["sib1_vals"].get(k) or {})) == 1 for k in keys)
    vt = (S1 or {}).get("sib1_vals", {}).get("vt", {})
    upd = S1 and (S1.get("sib19_epochs", 0) > 1 or S1.get("sib19_pos", 0) > 1)
    p2 = ping("data_r1_ping2.txt")
    rr = [crow(mk(upd) if S1 else "△", "SIB19 갱신", f"epoch {S1.get('sib19_epochs') if S1 else '-'}종, 위성 위치 {S1.get('sib19_pos') if S1 else '-'}종", f"R1_HOLD {env.get('R1_HOLD', '?')} s",
               "연결 유지 동안 SIB19(ephemeris·epoch) 갱신", "r1", brief="SIB19 갱신"),
          crow(mk(const) if S1 else "△", "SIB1 RedCap IE 유지", "; ".join(f"{k} {S1['sib1_vals'].get(k)}" for k in keys) if S1 else "-",
               f"SIB1 표본 {S1['sib1_samples'] if S1 else 0}개", "SIB19가 바뀌어도 SIB1 RedCap 값은 그대로", "r1", brief="RedCap IE 유지"),
          crow(mk(len(vt) <= 1) if vt else "–", "SIB1 valueTag", f"{vt or '없음'}", "", "SIB19 갱신은 valueTag 변경 대상 아님 (SIB19는 areaScope 밖 갱신)", "r1", brief="valueTag"),
          crow(mk(ok1 and p2 is not None and float(p2) < 100 and int(u1.get("ctx") or 0) <= 1), "연결 유지·RedCap 구성 유지",
               f"유지 뒤 ping 손실 {p2 or '-'}%, gNB UE context 생성 {u1.get('ctx', '-')}회, RedCap 식별 {u1.get('mac_redcap', '-')}", "",
               "재접속 없이 같은 RedCap 구성으로 데이터 유지", "r1", brief="연결 유지")]
    put("RN-08", verdict(rr), "KEEP" if verdict(rr) == "Pass" else "MODIFY", rr)

import math
# ---------- TC별 설명 (이 TC가 보는 것 + RedCap Only·NTN Only 시험과 다른 점 + 그림) ----------
INK, SUB, RCC, NTC, BAD, OKC = "var(--ink)", "var(--ink3)", "var(--accent)", "var(--l1)", "var(--fail)", "var(--pass)"
BG = {RCC: "var(--accent-bg)", NTC: "var(--l1-bg)", BAD: "var(--fail-bg)", OKC: "var(--pass-bg)", SUB: "var(--sunk)", INK: "var(--sunk)"}
def _t(x, y, s, a="middle", c=INK, w=400, sz=12):
    return f'<text x="{x:.1f}" y="{y:.1f}" text-anchor="{a}" style="fill:{c};font-size:{sz}px;font-weight:{w}">{s}</text>'
def _bx(x, y, w, h, t1, t2="", c=SUB, t3=""):
    yy = y + h / 2 + (4 if not t2 else -3 if not t3 else -9)
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5" style="fill:{BG.get(c, "var(--sunk)")};stroke:{c};stroke-width:1.2"/>'
            + _t(x + w / 2, yy, t1, c=INK, w=600, sz=12) + (_t(x + w / 2, yy + 15, t2, c=SUB, sz=10.5) if t2 else "")
            + (_t(x + w / 2, yy + 29, t3, c=SUB, sz=10.5) if t3 else ""))
class _Fig:
    def __init__(s, mid, W, H, label): s.mid, s.W, s.H, s.label, s.g, s.cols = mid, W, H, label, [], set()
    def ar(s, x1, y1, x2, y2, c=SUB, dash=False, w=1.4):
        s.cols.add(c); k = {SUB: "s", INK: "i", RCC: "r", NTC: "n", BAD: "b", OKC: "o"}[c]
        s.g.append(f'<line x1="{x1:.1f}" y1="{y1:.1f}" x2="{x2:.1f}" y2="{y2:.1f}" style="stroke:{c};stroke-width:{w}'
                   + (';stroke-dasharray:5 3' if dash else '') + f'" marker-end="url(#{s.mid}{k})"/>')
    def add(s, *x): s.g += list(x)
    def brace(s, x1, x2, y, lab, c):   # 위쪽 괄호 + 이름
        s.add(f'<path d="M{x1} {y + 8} V{y} H{x2} V{y + 8}" style="fill:none;stroke:{c};stroke-width:1.6"/>', _t((x1 + x2) / 2, y - 6, lab, c=c, w=650, sz=11.5))
    def svg(s):
        mk = "".join(f'<marker id="{s.mid}{k}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
                     f'<path d="M0,0 L10,5 L0,10 z" style="fill:{c}"/></marker>' for c, k in ((SUB, "s"), (INK, "i"), (RCC, "r"), (NTC, "n"), (BAD, "b"), (OKC, "o")))
        return (f'<svg viewBox="0 0 {s.W} {s.H}" width="100%" style="max-width:{s.W}px;height:auto;display:block;margin:6px 0 4px" role="img" aria-label="{s.label}">'
                f'<defs>{mk}</defs>' + "".join(s.g) + "</svg>")
def _key(f, y):   # 색 범례: RedCap 쪽 / NTN 쪽
    f.add(f'<rect x="20" y="{y - 9}" width="12" height="12" rx="2" style="fill:var(--accent-bg);stroke:{RCC}"/>', _t(38, y + 1, "RedCap 쪽 조건 (RC 그룹이 보는 것)", "start", SUB, 400, 11),
          f'<rect x="300" y="{y - 9}" width="12" height="12" rx="2" style="fill:var(--l1-bg);stroke:{NTC}"/>', _t(318, y + 1, "NTN 쪽 조건 (NT 그룹이 보는 것)", "start", SUB, 400, 11))
def _cmp(rc, nt, rn, rc_tc, nt_tc):
    return dict(table=dict(head=["", "RedCap Only 시험 (RC 그룹)", "NTN Only 시험 (NT 그룹)", "이 TC (RedCap UE + NTN 셀)"],
                           rows=[["보는 것", rc, nt, rn], ["대응 TC", rc_tc, nt_tc, "두 조건이 한 셀·한 UE에서 동시에"]]))
def _num(x):
    try: return float(x)
    except (TypeError, ValueError): return None
def _rtt():
    m = re.search(r"= [\d.]+/([\d.]+)/", rd("data_r4_ping.txt") or "") or re.search(r"= [\d.]+/([\d.]+)/", rd("data_r1_ping1.txt") or "")
    return float(m.group(1)) if m else None
SLOT_MS = 1.0 / (1 << MU)

def fig01():
    f = _Fig("rn01", 760, 196, "RedCap UE가 NTN 셀에 들어가는 관문")
    xs = [20, 170, 330, 490, 640]
    f.add(_bx(xs[0], 70, 120, 50, "SIB1 수신", "MIB → SIB1"),
          _bx(xs[1], 70, 130, 50, "RedCap 접근", "cellBarredRedCap", RCC, "1Rx·2Rx notBarred"),
          _bx(xs[2], 70, 130, 50, "NTN 접근", "cellBarredNTN-r17", NTC, "notBarred"),
          _bx(xs[3], 70, 120, 50, "SIB19 수신", "위성 위치·Koffset", NTC, "ta-Common"),
          _bx(xs[4], 70, 100, 50, "RA → 접속", "Msg3 LCID 35", RCC, "RedCap 식별"))
    for a, b in ((xs[0] + 120, xs[1]), (xs[1] + 130, xs[2]), (xs[2] + 130, xs[3]), (xs[3] + 120, xs[4])): f.ar(a + 2, 95, b - 2, 95, INK)
    f.brace(xs[1], xs[1] + 130, 44, "RC 그룹 (지상 셀)", RCC); f.brace(xs[2], xs[3] + 120, 44, "NT 그룹 (일반 UE)", NTC)
    f.add(_t(380, 150, "하나라도 빠지면 UE는 그 셀을 barred로 간주 → RedCap UE는 두 관문을 다 지나야 SIB19를 읽고 RA를 시작", c=INK, sz=11.5))
    f.add(_t(380, 168, "RC 그룹: NTN이 아닌 셀이라 cellBarredNTN이 없어야 정상(RC-01_1) · NT 그룹: 일반 UE라 RedCap 관문을 안 지남", c=SUB, sz=11))
    _key(f, 188)
    return f.svg()

def fig02(S1):
    f = _Fig("rn02", 760, 236, "SIB1 크기와 SIB19 SI 창")
    lim = 372; L1 = (S1 or {}).get("sib1_len") or [0, 0]; L19 = (S1 or {}).get("sib19_len") or [0, 0]
    X0, X1 = 170, 700; X = lambda b: X0 + (X1 - X0) * min(b, lim * 1.15) / (lim * 1.15)
    f.add(_t(20, 22, "① 메시지 크기 (pcap 프레임 길이, MAC 패딩·헤더 포함)", "start", INK, 650, 12))
    for i, (lab, L, c) in enumerate((("SIB1 (RedCap + NTN)", L1, RCC), ("SIB19", L19, NTC))):
        y = 36 + i * 30
        f.add(_t(X0 - 8, y + 14, lab, "end", INK, 500, 11.5),
              f'<rect x="{X0}" y="{y}" width="{max(0, X(L[1]) - X0):.1f}" height="18" rx="3" style="fill:{BG[c]};stroke:{c}"/>',
              _t(X(L[1]) + 6, y + 14, f"{L[1]} B" if L[1] else "디코딩 없음", "start", SUB, 400, 11))
    f.add(f'<line x1="{X(lim):.1f}" y1="30" x2="{X(lim):.1f}" y2="96" style="stroke:{BAD};stroke-width:1.5;stroke-dasharray:5 3"/>',
          _t(X(lim), 108, f"상한 {lim} B (2976 bit)", c=BAD, w=600, sz=11))
    # ② SI 창 타임라인
    y0 = 150; f.add(_t(20, y0 - 16, "② SIB19는 자기 SI 창 안에서, si-Periodicity마다", "start", INK, 650, 12))
    f.add(f'<line x1="40" y1="{y0 + 30}" x2="720" y2="{y0 + 30}" style="stroke:{SUB};stroke-width:1"/>')
    for k in range(3):
        x = 60 + k * 230
        f.add(f'<rect x="{x}" y="{y0 + 8}" width="70" height="22" rx="3" style="fill:var(--l1-bg);stroke:{NTC};stroke-dasharray:4 2"/>',
              f'<rect x="{x + 22}" y="{y0 + 12}" width="18" height="18" rx="2" style="fill:{NTC};opacity:.75"/>',
              _t(x + 35, y0 + 46, "SI 창", c=NTC, sz=10.5))
        if k < 2: f.ar(x + 2, y0 + 58, x + 228, y0 + 58, SUB, True, 1); f.add(_t(x + 115, y0 + 72, "si-Periodicity", c=SUB, sz=10.5))
    return f.svg()

def fig03(rwv):
    f = _Fig("rn03", 760, 300, "NTN 지연 아래의 RedCap 조기 식별")
    XU, XG = 230, 560
    f.add(_t(XU, 22, "RedCap UE", c=INK, w=650), _t(XG, 22, "gNB (위성)", c=INK, w=650),
          f'<line x1="{XU}" y1="30" x2="{XU}" y2="290" style="stroke:{SUB};stroke-width:1"/>', f'<line x1="{XG}" y1="30" x2="{XG}" y2="290" style="stroke:{SUB};stroke-width:1"/>')
    f.ar(XU, 50, XG, 80, INK); f.add(_t((XU + XG) / 2, 56, "Msg1 (PRACH 프리앰블)", c=INK, w=600, sz=11.5))
    f.add(f'<rect x="{XU - 26}" y="52" width="10" height="56" rx="2" style="fill:var(--l1-bg);stroke:{NTC}"/>',
          _t(XU - 32, 76, "UE–gNB 왕복", "end", NTC, 650, 11.5), _t(XU - 32, 91, "만큼 늦춰서", "end", NTC, 400, 11))
    f.add(f'<rect x="{XU - 26}" y="110" width="10" height="64" rx="2" style="fill:var(--l1-bg);stroke:{NTC};stroke-width:1.6"/>',
          _t(XU - 32, 138, "RAR 창", "end", NTC, 650, 11.5), _t(XU - 32, 153, f"ra-ResponseWindow{' sl' + str(rwv) if rwv else ''}", "end", NTC, 400, 11))
    f.ar(XG, 95, XU, 130, INK); f.add(_t((XU + XG) / 2, 104, "Msg2 (RAR: Msg3 grant)", c=INK, w=600, sz=11.5))
    f.ar(XU, 190, XG, 222, RCC, False, 2); f.add(_t((XU + XG) / 2 + 20, 192, "Msg3: CCCH LCID 35 = 'RedCap UE'", c=RCC, w=650, sz=11.5))
    f.add(f'<rect x="{XU + 6}" y="132" width="10" height="56" rx="2" style="fill:var(--l1-bg);stroke:{NTC}"/>',
          _t(XU + 22, 158, "Msg3 슬롯 = RAR 슬롯 + k2 + Δ + Koffset", "start", NTC, 600, 11))
    f.add(_bx(XG + 14, 208, 170, 38, "RedCap으로 식별", "이후 RedCap 구성", RCC))
    f.ar(XG, 236, XU, 270, INK); f.add(_t((XU + XG) / 2, 248, "Msg4 → RRCSetup", c=INK, w=600, sz=11.5))
    return f.svg()

def fig04(cell, koff):
    f = _Fig("rn04", 760, 262, "RedCap BWP와 Koffset 시점")
    # 왼쪽: 주파수
    f.add(_t(170, 20, "주파수: 할당이 RedCap BWP 안", c=INK, w=650))
    f.add(f'<rect x="40" y="40" width="260" height="150" rx="4" style="fill:var(--sunk);stroke:{SUB}"/>', _t(170, 206, f"셀 {cell or '?'} PRB", c=SUB, sz=11))
    bw = 260 * min(1.0, (NARROW / cell)) if cell else 180
    f.add(f'<rect x="40" y="70" width="{bw:.0f}" height="90" rx="3" style="fill:var(--accent-bg);stroke:{RCC};stroke-width:1.5"/>',
          _t(40 + bw / 2, 90, f"RedCap BWP ≤ {NARROW} PRB (20 MHz)", c=RCC, w=600, sz=11),
          f'<rect x="{60:.0f}" y="105" width="{bw * 0.45:.0f}" height="36" rx="2" style="fill:{RCC};opacity:.55"/>', _t(60 + bw * 0.225, 128, "PDSCH·PUSCH", c=INK, w=600, sz=11))
    if cell and cell <= NARROW: f.add(_t(170, 224, "이번 셀은 상한 이하 → 셀 전체가 BWP 안 (해당 없음)", c=SUB, sz=11))
    # 오른쪽: 시간
    f.add(_t(560, 20, "시간: 지연만큼 뒤로 미룬 슬롯", c=INK, w=650))
    X = lambda i: 380 + i * 17
    for i in range(22): f.add(f'<rect x="{X(i)}" y="70" width="15" height="24" style="fill:var(--sunk);stroke:var(--line)"/>')
    f.add(f'<rect x="{X(0)}" y="70" width="15" height="24" style="fill:{INK};opacity:.6"/>', _t(X(0) + 7, 64, "DCI", c=INK, w=600, sz=10.5))
    f.add(f'<rect x="{X(3)}" y="70" width="15" height="24" style="fill:var(--sunk);stroke:{SUB};stroke-dasharray:3 2"/>', _t(X(3) + 7, 112, "지상 셀", c=SUB, sz=10.5))
    f.add(f'<rect x="{X(20)}" y="70" width="15" height="24" style="fill:{NTC};opacity:.75"/>', _t(X(20) + 7, 64, "PUSCH", c=NTC, w=650, sz=10.5))
    f.ar(X(0) + 8, 132, X(3) + 8, 132, SUB); f.add(_t(X(1.5) + 8, 147, "k2", c=SUB, sz=11))
    f.ar(X(3) + 8, 132, X(20) + 8, 132, NTC); f.add(_t(X(11.5) + 8, 147, f"+ Koffset{(' ' + str(koff) + ' slot') if koff else ''}", c=NTC, w=600, sz=11))
    f.add(_t(560, 182, "DL도 같음: HARQ-ACK 슬롯 = PDSCH + k1 + Koffset", c=SUB, sz=11),
          _t(560, 200, "gNB 기록의 간격이 k2 + Koffset, k1 + Koffset 값 중 하나인지 셈", c=SUB, sz=11))
    _key(f, 254)
    return f.svg()

def fig05(koff):
    f = _Fig("rn05", 760, 306, "HD + 지연된 HARQ")
    f.add(_t(20, 20, "① Half-Duplex(HD) RedCap UE: 받는 슬롯과 보내는 슬롯이 겹치면 안 됨", "start", INK, 650, 12))
    X = lambda i: 60 + i * 30
    pat = "DDDDDDUUDDDDDDUUDDDDDDUU"[:22]
    for i, ch in enumerate(pat):
        f.add(f'<rect x="{X(i)}" y="34" width="28" height="22" style="fill:var(--sunk);stroke:var(--line)"/>', _t(X(i) + 14, 50, "", c=SUB))
    for i in (0, 1, 2): f.add(f'<rect x="{X(i)}" y="34" width="28" height="22" style="fill:{RCC};opacity:.55"/>', _t(X(i) + 14, 50, "DL", c=INK, w=600, sz=10.5))
    f.add(f'<rect x="{X(4)}" y="64" width="28" height="22" style="fill:var(--sunk);stroke:{SUB};stroke-dasharray:3 2"/>', _t(X(4) + 14, 80, "ACK", c=SUB, sz=10),
          _t(X(4) + 34, 80, "← 지상 셀이면 여기", "start", SUB, 400, 10.5))
    k = 17
    f.add(f'<rect x="{X(k)}" y="64" width="28" height="22" style="fill:{NTC};opacity:.75"/>', _t(X(k) + 14, 80, "ACK", c=INK, w=650, sz=10))
    for i in (k - 1, k, k + 1): f.add(f'<rect x="{X(i)}" y="34" width="28" height="22" style="fill:{RCC};opacity:.25;stroke:{BAD};stroke-dasharray:3 2"/>')
    f.add(_t(X(k) + 14, 132, "Koffset만큼 밀린 ACK 슬롯에는 DL을 주면 안 됨", c=BAD, w=600, sz=11))
    f.ar(X(2) + 28, 100, X(k), 100, NTC); f.add(_t((X(2) + X(k)) / 2 + 14, 114, f"k1 + Koffset{(' ' + str(koff)) if koff else ''}", c=NTC, w=600, sz=11))
    # ② HARQ 수
    y = 186; f.add(_t(20, y - 16, "② HARQ 번호: 결과(ACK)가 돌아올 때까지 번호를 못 다시 씀 → 왕복이 길면 16개로 모자람", "start", INK, 650, 12))
    need = (koff or 20) + 8   # Koffset(≈ 왕복 slot) + 지상 셀 HARQ 한 바퀴(약 8 slot)
    S = lambda n: 160 + 520 * n / 40
    for i, (lab, n, c, pre) in enumerate((("지상 셀에서 필요", 8, SUB, ""), ("NTN 셀에서 필요", need, NTC, "약 "), ("구성(기본): 16", 16, RCC, ""), ("구성(Rel-17): 32", 32, RCC, ""))):
        yy = y + i * 24
        f.add(_t(150, yy + 13, lab, "end", INK, 500, 11), f'<rect x="160" y="{yy}" width="{S(n) - 160:.0f}" height="17" rx="2" style="fill:{BG[c]};stroke:{c}"/>',
              _t(S(n) + 6, yy + 13, f"{pre}{n}개", "start", SUB, 400, 11))
    f.add(_t(160, y + 112, "피드백을 끄면(HARQ feedback disabled) 결과를 기다리지 않고 바로 다시 씀", "start", SUB, 400, 11))
    return f.svg()

def fig06():
    f = _Fig("rn06", 760, 260, "capability가 다른 RedCap UE 두 대")
    f.add(_bx(30, 40, 200, 58, "UE A", "1Rx · 긴 SN 미보고", RCC, "→ PDCP·RLC 12비트"),
          _bx(30, 150, 200, 58, "UE B", "2Rx · 긴 SN 보고", RCC, "→ PDCP·RLC 18비트"),
          _bx(300, 80, 160, 80, "gNB (위성)", "UE마다 따로:", NTC, "RNTI·구성·TA·Koffset"))
    f.ar(232, 69, 298, 105, NTC); f.ar(232, 179, 298, 140, NTC)
    f.add(_t(265, 125, "긴 지연", c=NTC, w=600, sz=11))
    # 같은 슬롯 PRB 나눔
    f.add(_t(610, 30, "같은 슬롯의 PRB", c=INK, w=650))
    for j in range(6):
        x = 500 + j * 37
        f.add(f'<rect x="{x}" y="44" width="35" height="140" style="fill:var(--sunk);stroke:var(--line)"/>')
        a = 44 + (j % 3) * 10; f.add(f'<rect x="{x + 2}" y="{a}" width="31" height="46" rx="2" style="fill:{RCC};opacity:.55"/>', _t(x + 17, a + 28, "A", c=INK, w=650, sz=11))
        if j % 2 == 0: f.add(f'<rect x="{x + 2}" y="{a + 60}" width="31" height="46" rx="2" style="fill:{RCC};opacity:.25;stroke:{RCC}"/>', _t(x + 17, a + 88, "B", c=INK, w=650, sz=11))
    f.add(_t(610, 202, "슬롯 →  (두 UE 할당이 겹치지 않음)", c=SUB, sz=11))
    f.add(_t(380, 238, "일반(non-RedCap) UE는 이 셀에 받지 않으므로 공존 대상은 RedCap UE끼리", c=SUB, sz=11.5))
    return f.svg()

def fig07(mbps, rtt):
    f = _Fig("rn07", 760, 230, "작은 SN 창과 왕복 시간")
    pdu = 1500 * 8
    rsrc = "ping 평균"
    if not rtt and (O.get("koffset_slots") or KOFF): rtt, rsrc = (O.get("koffset_slots") or KOFF) * SLOT_MS, "Koffset 기준 UE–gNB 왕복"
    inf = (mbps * 1e6 * rtt / 1e3 / pdu) if mbps and rtt else None
    geo = (mbps * 1e6 * 0.6 / pdu) if mbps else None
    f.add(_t(20, 22, "확인 응답을 기다리는 PDU 수 ≈ 처리율 × 왕복 시간 ÷ PDU 크기(1,500 B)  vs  창 크기 (가로 로그 눈금)", "start", INK, 650, 12))
    lg = lambda v: math.log10(max(v, 1))
    X0, X1, VMAX = 230, 720, 6.0
    X = lambda v: X0 + (X1 - X0) * lg(v) / VMAX
    bars = [(f"이번 시험 (LEO, {rtt:.0f} ms)" if rtt else "이번 시험 (LEO)", inf, NTC),
            ("같은 처리율, GEO 가정 (600 ms)", geo, SUB),
            ("12비트 SN 창 = 2,048", 2048, RCC), ("18비트 SN 창 = 131,072", 131072, SUB)]
    for i, (lab, v, c) in enumerate(bars):
        y = 40 + i * 30
        f.add(_t(X0 - 8, y + 14, lab, "end", INK, 500, 11.5))
        if v: f.add(f'<rect x="{X0}" y="{y}" width="{max(2, X(v) - X0):.1f}" height="18" rx="3" style="fill:{BG.get(c, "var(--sunk)")};stroke:{c}"/>',
                    _t(X(v) + 6, y + 14, f"{v:,.0f}", "start", SUB, 400, 11))
        else: f.add(_t(X0 + 4, y + 14, "측정값 없음", "start", SUB, 400, 11))
    for e in range(0, 7): f.add(f'<line x1="{X(10 ** e):.1f}" y1="36" x2="{X(10 ** e):.1f}" y2="160" style="stroke:{SUB};stroke-width:.5;opacity:.35"/>',
                                _t(X(10 ** e), 174, f"{10 ** e:,}", c=SUB, sz=10))
    f.add(_t(380, 198, "기다리는 PDU가 창을 다 채우면 송신이 멈춤 (멈춘 1 s 구간으로 셈)", c=INK, sz=11.5),
          _t(380, 216, "처리율은 이번 TCP DL" + (f" {mbps:g} Mbps" if mbps else "") + (f", 왕복은 {rsrc} {rtt:.0f} ms" if rtt else ""), c=SUB, sz=11))
    return f.svg()

def fig08():
    f = _Fig("rn08", 760, 200, "SIB19 갱신 중 RedCap 정책 유지")
    X0, X1 = 170, 730
    rows_ = [("SIB19 (epoch·위치)", NTC, "change"), ("SIB1 RedCap IE", RCC, "flat"), ("SIB1 valueTag", SUB, "flat"), ("RedCap UE 연결", RCC, "bar")]
    for i, (lab, c, kind) in enumerate(rows_):
        y = 30 + i * 36
        f.add(_t(X0 - 10, y + 14, lab, "end", INK, 550, 11.5))
        if kind == "change":
            for k in range(8):
                x = X0 + k * 70
                f.add(f'<rect x="{x}" y="{y}" width="62" height="20" rx="3" style="fill:var(--l1-bg);stroke:{NTC};opacity:{0.45 + 0.07 * k:.2f}"/>', _t(x + 31, y + 14, f"epoch {k + 1}", c=INK, sz=10))
        elif kind == "flat":
            f.add(f'<line x1="{X0}" y1="{y + 10}" x2="{X1}" y2="{y + 10}" style="stroke:{c};stroke-width:3"/>', _t(X1, y + 4, "그대로", "end", c, 600, 10.5))
        else:
            f.add(f'<rect x="{X0}" y="{y}" width="{X1 - X0}" height="20" rx="3" style="fill:var(--accent-bg);stroke:{RCC}"/>', _t((X0 + X1) / 2, y + 14, "재접속 없이 같은 RedCap 구성으로 데이터", c=INK, sz=10.5))
    f.add(_t(450, 186, "SIB19는 위성이 움직여 계속 바뀌지만, RedCap 쪽 값과 valueTag가 같이 흔들리면 안 됨", c=SUB, sz=11))
    return f.svg()

SEE = {
 "RN-01": (["RedCap UE가 NTN 셀에 들어가려면 SIB1의 두 관문(RedCap 접근 허용·NTN 접근 허용)을 모두 지나고, SIB19로 위성 위치·Koffset을 알아야 RA를 시작할 수 있음",
            "한쪽만 시험하면 안 보이는 것: NTN 셀용 SIB1을 만들 때 RedCap 블록이 빠지거나, RedCap 셀 설정에 cellBarredNTN이 빠지는 'IE 조합' 문제"],
           ["지상 셀에서 SIB1 RedCap IE·RedCap 식별. NTN이 아니라 cellBarredNTN은 없어야 정상", "일반 UE로 SIB19 방송·수신과 접속. RedCap IE는 안 봄",
            "같은 SIB1에 RedCap 블록과 cellBarredNTN이 함께 있고, RedCap UE가 SIB19까지 읽고 접속", "RC-01·01_1·05·07", "NT-01·02"]),
 "RN-02": (["SIB1 하나에 RedCap 블록과 NTN 필드가 함께 들어가 커짐. 방송 메시지 상한은 2976 bit(372 B)",
            "SIB19(ephemeris 등)는 자기 SI 창 안에서 주기적으로 나가야 함. RedCap UE는 대역이 좁고 수신 안테나가 적을 수 있어 SI를 받는 여유가 일반 UE보다 작음 → 크기·창·주기를 함께 봄"],
           ["SIB1 RedCap IE 내용 (NTN 필드가 없어 크기 걱정이 작음)", "SIB19 내용·주기 (SIB1에 RedCap 블록 없음)",
            "두 확장이 겹친 SIB1 크기 + RedCap UE가 받을 SIB19 크기·SI 창", "RC-01", "NT-01·02"]),
 "RN-03": (["RedCap UE는 Msg3의 LCID 35로 'RedCap UE'임을 알림(early indication). NTN에서는 UE가 RAR 창을 왕복 시간만큼 늦게 열고, Msg3 슬롯에 Koffset이 더해짐",
            "보는 것: 지연·Koffset이 끼어도 RAR 창이 만료되지 않고, Msg3의 RedCap 표지가 그대로 전달돼 gNB가 RedCap으로 식별하는가"],
           ["Msg3 LCID 35 식별, 지연이 거의 없는 지상 셀", "RAR 창·Msg3 Koffset, 일반 UE (LCID 52)",
            "NTN 지연·Koffset 아래에서 RedCap 조기 식별", "RC-06·07", "NT-23·25"]),
 "RN-04": (["주파수: RedCap UE는 20 MHz(15 kHz면 106 PRB) 이하 BWP 안에서만 받고 보냄. 시간: PUSCH·HARQ-ACK 슬롯에 Koffset이 더해짐",
            "한 할당이 두 제약을 동시에 지키는지 gNB MAC 기록(할당 PRB, DCI → PUSCH 간격, PDSCH → HARQ-ACK 간격)으로 셈"],
           ["할당이 RedCap 대역 안 (Koffset 없음)", "Koffset 시점 (넓은 대역의 일반 UE)", "좁은 대역 + Koffset 시점을 한 할당에서", "RC-14", "NT-07·13·25"]),
 "RN-05": (["Half-Duplex(HD) RedCap UE는 같은 시간에 받고 보낼 수 없음. NTN에서는 HARQ-ACK·PUSCH가 Koffset만큼 뒤로 밀려, 지상 셀에서는 비어 있던 슬롯에서 DL 수신과 부딪칠 수 있음",
            "왕복이 길면 HARQ 번호 16개로 모자라 32개 또는 피드백 끔(Rel-17 NTN)이 필요 → RedCap UE에도 그 구성이 나가는가 (r3는 HARQ 32 사본 gnb_rn_r3.conf로 기동)",
           "HD 부분은 gNB가 HD RedCap을 허용(SIB1)하고 스케줄러가 제약을 지켜야 시험됨. OAI는 둘 다 없고(RC-16) OAI UE도 HD로 동작하지 않아, "
           "지금은 'HD UE였다면 부딪쳤을 슬롯 수'를 FD UE로 세어 제약이 없다는 근거로만 씀"],
           ["HD 스케줄링, HARQ 16개로 충분", "32 HARQ·피드백 끔, Full-Duplex(FD) 일반 UE", "HD 제약 + 밀린 슬롯 + 32 HARQ를 한 UE에서", "RC-16", "NT-15·16·17"]),
 "RN-06": (["capability가 다른 RedCap UE 두 대(A: 1Rx·긴 SN 미보고, B: 2Rx·긴 SN 보고)를 같은 NTN 셀에 동시에 붙임",
            "보는 것: 둘 다 RedCap으로 식별되고, UE마다 구성이 따로 나가며(A 12비트·B 18비트 SN), 같은 슬롯 PRB가 겹치지 않고, 한쪽 해제가 다른 쪽에 영향 없는가",
            "일반(non-RedCap) UE는 이 셀에 허용하지 않으므로 공존 대상에서 뺌",
            "NTN 셀에 UE 두 대를 rfsim으로 붙이려면 시험 도구 쪽 준비가 따로 필요함 → 아래 노란 상자"],
           ["같은 시험을 지상 셀에서", "UE 1대 (공존 시험 없음)", "긴 지연·Koffset이 있는 NTN 셀에서 RedCap UE 두 대 공존", "RC-13", "–"]),
 "RN-07": (["긴 SN을 보고하지 않은 RedCap UE에는 PDCP·RLC SN을 12비트로 줄여 줌 → 창 2,048. 왕복 동안 확인을 못 받은 PDU가 창을 다 채우면 송신이 멈춤",
            "필요한 창 ≈ 처리율 × 왕복 ÷ PDU 크기. LEO(이 시험)는 작은 창으로도 충분한지 TCP 120 s 동안 멈춘 구간으로 확인. GEO처럼 왕복이 훨씬 길면 같은 계산이 다르게 나옴(아래 막대)"],
           ["12비트 SN 구성 자체 (왕복이 짧아 창이 차지 않음)", "RLC 창 멈춤 (일반 UE는 18비트 창 131,072라 여유가 큼)",
            "작은 창 + 긴 왕복 조합에서 실제로 멈추는가", "RC-11·12", "NT-19·21"]),
 "RN-08": (["SIB19(위성 위치·epoch)는 연결 중에도 계속 바뀜. 그동안 SIB1의 RedCap 값과 RedCap UE 구성이 그대로이고, SIB19 갱신 때문에 valueTag가 바뀌지 않는가",
            "보는 것: 연결을 유지하는 동안(R1_HOLD) SIB19가 실제로 갱신되면서도 RedCap 정책·연결이 흔들리지 않는가"],
           ["SIB1 RedCap IE (한 번 만들면 고정, SIB19 없음)", "SIB19 갱신·SI 변경 통지 (일반 UE)", "SIB19가 바뀌는 동안 RedCap 정책 유지", "RC-01", "NT-04·05"]),
}
def legend_of(tc):
    see, (rc, nt, rn, rct, ntt) = SEE[tc]
    rwv = None
    try: rwv = int(SC.get("ra_rw_v1700") or SC.get("ra_rw"))
    except (TypeError, ValueError): pass
    t4_ = THR.get("r4_tcp_dl") or {}
    figs = {"RN-01": fig01, "RN-02": lambda: fig02(S1), "RN-03": lambda: fig03(rwv), "RN-04": lambda: fig04(CELL, O.get("koffset_slots") or KOFF),
            "RN-05": lambda: fig05(O.get("koffset_slots") or KOFF), "RN-06": fig06, "RN-07": lambda: fig07(_num(t4_.get("mbps")), _rtt()), "RN-08": fig08}
    lines = list(see) + [dict(sub="RedCap Only·NTN Only 시험과 다른 점"), _cmp(rc, nt, rn, rct, ntt)]
    if tc == "RN-06":
        lines += [dict(sub="시험 환경 차이 (NT·RC 그룹과)"), dict(table=dict(
            head=["", "NT 그룹 (모든 회차)", "RC 그룹 (RC-13, p4)", "RN-06 (r3)"],
            rows=[["동시에 붙는 UE", "1대 (n2 반복 접속도 한 대씩)", "2대", "2대"],
                  ["셀", "NTN (Koffset·SIB19)", "지상 셀", "NTN (Koffset·SIB19)"],
                  ["UE 실행", "network namespace 1개", "UE마다 namespace (rcu-…)", "UE마다 namespace (rn_u, rn_u2)"],
                  ["이 조합에서 처음 드러나는 것", "–", "–", "gNB가 UE별 TA·Koffset 상태를 따로 관리해야 함 (시험 대상)"]]))]
    lines += [dict(gap=1)]
    try: lines.append(dict(svg=figs[tc]()))
    except Exception as e: lines.append(f"그림 생략 ({type(e).__name__}: {e})")
    out = [dict(title="이 TC가 보는 것", lines=lines)]
    if tc == "RN-06": out += [rn06_tool_box(), rn06_koffset_box()]
    return out
def rn06_koffset_box():   # UE별 Koffset이 왜 있는지 (NTN 최적화) — 참고 상자
    return dict(title="참고: UE별 Koffset — NTN 셀에서 지연·HARQ 효율을 높이는 최적화", lines=[
        "NTN 셀은 지상 셀보다 훨씬 커서, 같은 셀 안에서도 UE 위치에 따라 지연이 꽤 다름. "
        "3GPP NTN 연구(TR 38.821)가 정리한 셀 내 최대 지연 차이: GEO 10.3 ms, LEO 600 km·1200 km에서 각각 3.12 ms·3.18 ms",
        dict(sub="셀 공통 Koffset의 손해"),
        "셀 공통 Koffset(SIB의 cellSpecificKoffset)은 가장 먼 UE(최대 왕복 지연)에 맞춰야 함 → 셀 중심 가까이의 UE는 필요 없는 슬롯을 매번 더 기다림",
        "LEO에서 수 ms이므로 15 kHz SCS(슬롯 1 ms)라면 PUSCH·HARQ-ACK마다 몇 슬롯씩 → 그만큼 지연과 HARQ 순환이 손해",
        dict(sub="UE별 Koffset (Rel-17)"),
        "① UE가 자기 TA를 보고 (Timing Advance Report MAC CE) → ② gNB가 그 UE의 실제 왕복을 앎 → ③ gNB가 그 UE의 Koffset을 줄여 줌 (Differential UE-specific Koffset MAC CE)",
        dict(sub="정리"),
        "없어도 동작은 함 (공통 Koffset이 최악을 덮으므로). 셀이 크고 처리량·지연을 따질 때 의미가 있음. 지상망은 왕복 지연이 1 ms에도 못 미쳐 Koffset 자체가 없음",
        "이 시험의 UE들은 rfsim에서 사실상 같은 자리 → 차이가 드러나지 않아 판정에 쓰지 않음. 위치가 다른 UE를 시험할 때 실제 차이로 나타날 수 있음",
        "출처: 3GPP RAN2#116-e NTN 요약 문서(TR 38.821 표 인용), TS 38.321 Rel-17 MAC CE"])


def rn06_tool_box():   # 시험 도구(rfsim) 쪽 준비와 훅: 시험 대상(gNB·RedCap)과 구분해 노란 상자로
    orb = (rd("r3_orbit.txt") or "").strip()
    now = {"common": "이 run: 궤도 시작점 공유로 돌림 (훅 있음, OAI_TEST_RFSIM_COMMON_ORBIT=1)",
           "nohook": "이 run: librfsimulator.so에 훅이 없어 공유하지 못함 → 두 UE가 서로 다른 위성을 봤을 수 있음 (판정 보류)",
           "off": "이 run: R3_ORBIT=0으로 일부러 끄고 돌림 (훅 효과 비교용)"}.get(orb, "이 run: 궤도 시작점 기록 없음 (이 기능 전 run)")
    return dict(title="시험 도구(rfsim) 준비 — 시험 대상이 아님", tone="tool", lines=[
        "rfsim은 위성 지연·Doppler를 UE 연결마다 '채널 모델'로 넣음. gNB 쪽 이름은 연결 순서대로 rfsimu_channel_ue0, ue1 …, UE 쪽은 각자 rfsimu_channel_enB0",
        "① 채널 모델 두 개: gnb_rn.conf에는 ue0 하나뿐 → r3는 ue0을 복사해 ue1을 더한 사본 gnb_rn_r3.conf로 기동 (스크립트가 자동으로 만듦)",
        "② 궤도 시작점 맞추기: rfsim은 채널 모델마다 궤도 시작점을 그 연결 시각으로 잡음 → 그대로면 두 UE가 서로 다른 위치의 위성을 봄. "
        "gNB SIB19는 하나라 두 궤도 사이를 오가고, 먼저 붙은 UE의 TA가 틀어져 상향이 깨짐 (rfsim 결함, duranta #692)",
        "→ ntn_rfsimorbit 훅(librfsimulator.so, NTN-DIAG 표지)이 OAI_TEST_RFSIM_COMMON_ORBIT=1일 때 궤도 시작점을 모두 0으로 맞춤. r3가 R3_ORBIT=1(기본)이면 이 환경 변수를 켬",
        dict(table=dict(head=["", "NT 그룹", "RC 그룹 (RC-13)", "RN-06 (r3)"],
                        rows=[["gNB 채널 모델", "ue0 하나 (UE 1대)", "없음 (지상 셀, 지연 0)", "ue0 + ue1 (사본 conf)"],
                              ["궤도 시작점", "연결 순간 (UE 1대라 문제없음, '시작 앙각 0°' 전제)", "해당 없음", "모두 0 (ntn_rfsimorbit 훅)"]])),
        now,
        "이 둘은 rfsim(시험 도구)을 실제 위성처럼 맞추는 준비일 뿐, gNB·RedCap 코드를 고치는 것이 아님. 이것 없이 생긴 상향 실패는 RN-06 결함으로 보지 않음"])
CELL = O.get("cell_prb")
for tc in list(V):
    if tc in SEE:
        try: V[tc]["legend"] = legend_of(tc) + (V[tc].get("legend") or [])
        except Exception as e: sys.stderr.write(f"[경고] {tc} 설명 그림 실패: {e}\n")

def rn07_explain():   # RN-07 결과를 숫자로 풀어 쓴 상자 (이번 run의 처리량·왕복·로그 값으로)
    t_ = THR.get("r4_tcp_dl") or {}
    if t_ is not None and not t_.get("series"):
        t_ = next((THR[k] for k in sorted(THR) if k.startswith("r4_tcp_dl.try") and THR[k].get("series")), t_)
    mbps, rtt = _num(t_.get("mbps")), _rtt()
    if not mbps or not rtt: return None
    WIN, PDU = 2048, 1500
    inflight = mbps * 1e6 / 8 * rtt / 1000 / PDU
    thr_at = lambda r_ms: WIN * PDU * 8 / (r_ms / 1000) / 1e6      # 창이 다 차는 처리량 (Mbps)
    ff = lambda x: f"{x:,.0f}" if x >= 10 else f"{x:.1f}"
    L = [dict(sub="1. 무엇을 걱정했나"),
         "데이터는 PDU 조각마다 번호(SN)를 달고 나감. 받는 쪽이 '받았다'(RLC STATUS)를 보내야 그 번호를 다시 쓸 수 있음",
         f"확인을 기다리며 동시에 나가 있을 수 있는 조각 수 = 창. 일반 UE는 18비트 SN(창 131,072), 긴 SN을 보고하지 않은 RedCap UE는 12비트 SN(창 {WIN:,})",
         "위성은 확인이 늦게 돌아옴 → 확인을 기다리는 동안 창이 다 차면 송신이 멈추고 처리량이 떨어짐. 이 TC는 그 멈춤이 실제로 생기는지 봄",
         dict(sub="2. 이번 결과를 숫자로"),
         f"처리량 {mbps:g} Mbps × 왕복 {rtt:.0f} ms ÷ PDU {PDU:,} B ≈ 확인을 기다리는 조각 {inflight:,.0f}개",
         f"창 {WIN:,}개 중 약 {100 * inflight / WIN:.0f}%만 씀 → 창이 찰 일이 없음. TCP {len(t_.get('series') or [])} s 동안 멈춘 1 s 구간 {t_.get('stall', '-')}개"]
    L.append(dict(sub="3. 그 밖의 줄"))
    L.append("TCP 동안 연결 유지: " + (f"gNB가 UL failure로 UE를 해제함 ({len(ulf)}회) → 창과 별개로 상향이 끊긴 것" if ulf else "끝까지 끊기지 않음 (UL failure 해제 없음)"))
    L.append(f"SN·COUNT 오류 {err}줄: 12비트 번호가 4,095 → 0으로 넘어갈 때 계산이 어긋나지 않음" if not err else f"SN·COUNT 오류 {err}줄: 번호 계산 이상 의심 → 위 표의 ✗ 줄")
    if stale: L.append(f"옛 STATUS {stale}건 (참고): 이미 처리한 확인의 늦은·중복 사본을 버린 것, 데이터 손실 없음. 위성에서는 재전송이 Koffset만큼 늦어 더 잦음")
    if t_.get("retx"): L.append(f"TCP 재전송 {t_['retx']:,}건: 창과는 관계없음 (멈춤 {t_.get('stall', '-')}개). 지연이 들쭉날쭉한 rfsim NTN에서 TCP가 일찍 재전송한 흔적으로 보임")
    L += [dict(sub="4. 한계 처리량 역산 — 창(2,048)이 다 차기 시작하는 처리량 = 창 × PDU 크기 ÷ 왕복"),
          dict(table=dict(head=["왕복", "창이 차기 시작하는 처리량", "이번 처리량과 비교"],
                          rows=[[f"이번 시험 (LEO) {rtt:.0f} ms", f"약 {ff(thr_at(rtt))} Mbps", f"이번 {mbps:g} Mbps의 약 {thr_at(rtt) / mbps:,.0f}배 → 여유 큼"],
                                ["GEO 600 ms (가정)", f"약 {ff(thr_at(600))} Mbps",
                                 f"이번 처리량이면 조각 {mbps * 1e6 / 8 * 0.6 / PDU:,.0f}개로 아직 여유, 약 {thr_at(600) / mbps:.1f}배 빨라지면 멈춤"]])),
          "→ LEO에서는 12비트 SN으로 충분. GEO에서는 처리량에 따라 창이 모자랄 수 있음 (이 TC는 GEO까지 보증하지 않음)"]
    # 왕복 시간 출처와 대략적인 분해
    def avg(txt, pat):
        v = [float(x) for x in re.findall(pat, txt or "")]
        return sum(v) / len(v) if v else None
    ul = avg(rd("gnb_r4.log"), r"Uplink delay ([\d.]+) ms"); dl = avg(rd("ue_r4.log"), r"Downlink delay ([\d.]+) ms")
    prop = (ul or 0) + (dl if dl is not None else (ul or 0)) if ul or dl else None
    kms = (O.get("koffset_slots") or 0) * SLOT_MS if O.get("koffset_slots") else None
    src = "data_r4_ping.txt (r4에서 TCP 직전 UE → DN ping 평균)" if rd("data_r4_ping.txt") else "data_r1_ping1.txt (r1 접속 직후 UE → DN ping 평균, r4 ping 없음)"
    rows = [["위성 전파 지연 (갈 때 + 올 때)", f"약 {prop:.0f} ms" if prop else "-", f"gNB 로그 Uplink delay 평균 {ul:.1f} ms" + (f" + UE 로그 Downlink delay 평균 {dl:.1f} ms" if dl is not None else " × 2") if ul else "로그에 지연 값 없음"],
            ["상향 스케줄링 대기 (SR → 허가 → PUSCH)", f"{kms:.0f} ms 이상" if kms else "-", f"Koffset {O.get('koffset_slots')} slot: UE는 허가를 받은 뒤에도 Koffset만큼 늦게 보냄" if kms else "Koffset 없음"],
            ["처리·코어망 등 나머지", f"약 {max(0, rtt - (prop or 0) - (kms or 0)):.0f} ms" if prop and kms else "-", "왕복에서 위 둘을 뺀 값 (gNB·UE 처리, GTP, DN)"]]
    L += [dict(sub=f"5. 왕복 {rtt:.0f} ms는 어디서 — {src}"),
          "순수 전파 시간이 아니라 데이터가 갔다가 응답이 돌아오는 실제 왕복. RLC 창이 기다리는 STATUS도 같은 상향 스케줄링·Koffset 대기를 거치므로 창 계산에는 이 값이 맞음",
          dict(table=dict(head=["구성", "크기", "근거"], rows=rows)),
          "분해는 대략값: 전파 지연은 로그 값, 스케줄링 몫은 Koffset 설정, 나머지는 차이"]
    return dict(title="결과 풀어 보기", lines=L)
if "RN-07" in V and V["RN-07"].get("result") not in ("미시험",):
    try:
        b_ = rn07_explain()
        if b_: V["RN-07"]["legend"] = (V["RN-07"].get("legend") or []) + [b_]
    except Exception as e: sys.stderr.write(f"[경고] RN-07 풀어 보기 실패: {e}\n")

SEV = {"✗": 0, "△": 1, "◆": 1.5}
def headline(r):
    items = [(t["mark"], t.get("brief") or t["item"]) for t in r.get("table") or []] or [(c.strip()[:1], c.strip()[1:].strip()[:48]) for c in r.get("checks") or []]
    if not items: return ""
    rk = lambda m: SEV.get(m, 3 if m in "–-" else 2); best = min(rk(m) for m, _ in items)
    same = [x for x in items if rk(x[0]) == best]
    return f"{same[0][0]} {same[0][1]}" + (f" 외 {len(same) - 1}건" if best < 2 and len(same) > 1 else "")
R = [V[k] for k in sorted(V)]
for r in R:
    r["headline"] = headline(r)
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
try:   # 수정 패치(# kind: fix): 이 run에 들어 있었는지 판정에 표시 → 새 OAI 버전에서 아직 필요한지 가림 (common/hook_meta.py annotate)
    sys.path.insert(0, os.path.join(os.environ.get("HOOK_ROOT") or "", "common")); import hook_meta as _hm
    _hm.annotate(R, HOOKS_META, rd("oai.diff") or "")
except Exception as e_:
    sys.stderr.write(f"[경고] 수정 패치 표시 실패: {e_}\n")
# RC-11·12 수정(small SN)이 이 run에 들어 있었는지: RN은 RC 수정 패치를 TC로 갖지 않아 annotate가 표시하지 않음 → 따로 표시
#   들어 있음: 긴 SN 미보고 UE A의 DRB가 gNB·UE 모두 12비트. 없음: OAI 원래 동작이면 gNB PDCP만 12비트 → SN 크기 불일치로 데이터가 막힘
try:
    if rd("oai.diff") is None: raise LookupError("oai.diff 없음")   # 예전 결과: 들어 있었는지 모름 → '없음'이라 쓰지 않음
    _on = _hm.applied_fixes(HOOKS_META, rd("oai.diff") or "")
    SNFIX = sorted(n for n, h in _on.items() if {"RC-11", "RC-12"} & set(h.get("tcs") or []))
except Exception:
    SNFIX = None                                  # 판정 못 함 (hook_meta 없음)
SNFIX_TXT = None if SNFIX is None else ("RC-11·12 수정 포함 (" + "·".join(n.split("_", 1)[-1] for n in SNFIX) + ")" if SNFIX else "RC-11·12 수정 없음")
_I = lambda v: int(v) if str(v or "").isdigit() else None
def sn_blocked(u):   # 이 접속: gNB PDCP만 12비트(E1), UE에 보낸 DRB는 원래 길이 (예전 결과처럼 열이 없으면 None)
    f, d = _I(u.get("pdcp12_forced")), _I(u.get("pdcp12_drb"))
    return None if f is None or d is None else (u.get("attach_ok") == "1" and f > 0 and d == 0)
SNBLK_NOTE = "PDCP SN 크기 불일치: gNB는 12비트, UE에 보낸 DRB는 원래 길이 → 데이터가 전혀 안 감 (RC-12 결함)"
for r in R:
    if r.get("result") in ("Pass", "미시험", None):
        continue
    blk = sorted({u["tag"] for u in ue.values() if u.get("phase") == r.get("phase") and sn_blocked(u)})
    lines_ = []
    if blk:
        lines_.append(f"△ 데이터가 막힌 원인: {', '.join(blk)} — {SNBLK_NOTE}. "
                      + ("RC-11·12 수정 패치가 들어 있는데도 그럼 → 패치를 이 OAI 버전에 맞게 다시 보기" if SNFIX else
                         "redcap/rc_hooks.sh apply fix_smallsn_rlc · apply fix_smallsn_pdcp → gNB 다시 빌드 → 이 회차 다시 (RN 항목 자체의 결과가 아님)"))
    if r.get("tc") == "RN-07" and SNFIX_TXT:
        lines_.append(("◆ " if SNFIX else "– ") + SNFIX_TXT + (": 긴 SN 미보고 UE에 gNB·UE 모두 12비트" if SNFIX else ": gNB PDCP만 12비트가 되어 SN 크기가 어긋날 수 있음"))
    for line in lines_:
        r.setdefault("checks", []).append(line)
        if r.get("table") is not None or r.get("notes") is not None:
            r["notes"] = (r.get("notes") or []) + [line]
_rn07 = next((r for r in R if r.get("tc") == "RN-07" and r.get("result") == "Pass"), None)
if _rn07 and SNFIX_TXT:   # 통과해도 어느 쪽으로 통과했는지는 남김
    line = ("◆ " if SNFIX else "– ") + SNFIX_TXT + (" 상태로 통과 → 이 OAI 버전에는 아직 RC-11·12 수정이 필요" if SNFIX else " 상태로 통과 → upstream에 반영된 것으로 보임")
    _rn07.setdefault("checks", []).append(line)
    if _rn07.get("table") is not None or _rn07.get("notes") is not None:
        _rn07["notes"] = (_rn07.get("notes") or []) + [line]
dash = dict(schema=1, group="RN",
            run=dict(name=RUN, partial=os.environ.get("SUMMARY_PARTIAL", ""), date=env.get("date", ""), oai=env.get("oai", ""), oai_desc=env.get("oai_desc") or (f"OAI {env['oai'].split()[0]} 수정 파일 {env.get('oai_dirty', '?')}개" if env.get("oai") else env.get("oai_tag", "")),
                     phases=sorted(phases), conf=[f"Koffset {KOFF}", f"UE {env.get('ue_extra_r') or '-'}"] + ([SNFIX_TXT] if SNFIX_TXT else []), hooks=" ".join(f"{k}={v}" for k, v in env.items() if k.endswith("_hooks"))),
            verdict=R, topics=[dict(name=n, first=f"RN-{a:02d}", last=f"RN-{b:02d}") for n, a, b in TOPICS],
            ue_runs=list(ue.values()), gnb_runs=list(gnb.values()), obs=dict(si_sched=SC, sched=SCH, pair=O.get("pair"), thr={k: {x: y for x, y in v.items()} for k, v in THR.items()}), code_files=CODE)
json.dump(dash, open(f"{D}/rn_dash.json", "w"), ensure_ascii=False, default=str)
RES_EN = {"미시험": "Not run", "확인 필요": "Check", "N-A": "N/A"}
T = [(r["tc"], RES_EN.get(r["result"], r["result"]), r["action"] or "-", ITEM_EN[r["tc"]], r["headline"]) for r in R]
ws = [max(len(x[i]) for x in T + [("TC", "Result", "Action", "Item", "")]) for i in range(4)]
line = "  ".join("-" * x for x in ws) + "  " + "-" * 40
out = [f"RN summary  ({RUN}, phases: {env.get('phases', '?')})", "", "  ".join(h.ljust(ws[i]) for i, h in enumerate(("TC", "Result", "Action", "Item"))) + "  근거", line]
out += ["  ".join(t[i].ljust(ws[i]) for i in range(4)) + "  " + t[4] for t in T] + [line]
cnt = {}
for t in T: cnt[t[1]] = cnt.get(t[1], 0) + 1
ORD = ["Pass", "Partial", "Fail", "N/A", "Check", "Not run"]
out.append(f"Total {len(T)}: " + ", ".join(f"{k} {v}" for k, v in sorted(cnt.items(), key=lambda kv: ORD.index(kv[0]) if kv[0] in ORD else 9)) + f"  |  Pass {cnt.get('Pass', 0)}/{len(T)}")
txt = "\n".join(out); open(f"{D}/rn_summary.txt", "w").write(txt + "\n"); print(txt)
PY_SUMMARY
}

# ------------------------------- bundle --------------------------------------
cmd_bundle() {  # bundle <run_dir> — 업로드 묶음 (판정·관측·설정·로그 압축, pcap은 SI 목록만)
  need_run_dir bundle "${1:-}"
  local dir=${1%/} up name f
  [[ -f $dir/rn_observations.md ]] || cmd_observe "$dir"
  [[ -f $dir/rn_summary.txt && -f $dir/rn_dash.json ]] || cmd_summary "$dir" >/dev/null
  up=$dir/upload; name=$(basename "$dir"); rm -rf "$up"; mkdir -p "$up"
  shopt -s nullglob
  for f in rn_dash.json rn_summary.txt rn_observations.md run.env summary.env runner.log oai.diff hook_meta.json gnb_runs.csv ue_runs.csv r3_pair.csv phase_analysis.log \
           "$(basename "$GNB_CONF")" "$(basename "$UE_CONF")" "$(basename "$UECAP")" "$(basename "$UE_CONF_B")" "$(basename "$UECAP_B")" gnb_rn_harq32.conf gnb_rn_r3.conf r3_orbit.txt; do
    [[ -f $dir/$f ]] && cp "$dir/$f" "$up/"
  done
  cp "$dir"/data_* "$up/" 2>/dev/null
  [[ -d $dir/obs ]] && cp -r "$dir/obs" "$up/"
  log "업로드 묶음 만드는 중: 로그 압축"
  for f in "$dir"/gnb_*.log "$dir"/ue_*.log "$dir"/*nr*_stats.log; do
    [[ $f == *.raw.log || $f == *.mac*.log || $f == *.replay.log ]] && continue
    if [[ $(basename "$f") == gnb_*dbg.log ]]; then   # MAC debug 로그: 할당은 obs/*_alloc.csv.gz로 뽑았으므로 debug 줄을 뺀 사본만
      grep -v -E '\[[A-Z_]+\][[:space:]]+D ' "$f" | gzip >"$up/$(basename "$f" .log).nodebug.log.gz"; continue
    fi
    gzip -c "$f" >"$up/$(basename "$f").gz"
  done
  for f in "$dir"/gnb_r1_opt.pcap "$dir"/ue_r1_mac.pcap; do   # SI는 r1 pcap이 작으므로 그대로
    [[ -f $f ]] && cp "$f" "$up/"
  done
  local tgz=$dir/${name}_upload.tar.gz
  tar czf "$tgz" -C "$up" .
  chown -R "$REAL_USER": "$dir" 2>/dev/null
  log "업로드 묶음: $tgz ($(du -h "$tgz" | cut -f1), 파일 $(find "$up" -type f | wc -l)개)"
}

# ------------------------------- info ----------------------------------------
cmd_info() {  # info --json — 웹 화면(test_web.py)이 쓰는 설정·파일·회차 구조 (root 불필요)
  local v args=()
  for v in SCRIPT_DIR SITE_ENV OAI_DIR BUILD_DIR CONF_DIR OUT_ROOT TRACER_DIR HOOKS_COMMON GNB_CONF UE_CONF UECAP NTN_GNB_SRC RC_GNB_SRC \
           UE_CONF_B UECAP_B RN2_IMSI_NOW UE_EXTRA_R R1_PRE R1_HOLD R2_CYCLES R3_TIME R3_HARQ R3_ORBIT R4_TIME IPERF_UDP_BW PHASES_DEFAULT RN_IMSI_NOW; do
    args+=("$v=${!v}")
  done
  args+=("SCRIPT=$SCRIPT_DIR/$(basename "$0")" "KOFF=$(conf_koffset "$GNB_CONF")")
  python3 - "${args[@]}" <<'PY_INFO'
import json, os, sys
A = dict(a.split('=', 1) for a in sys.argv[1:]); g = lambda k, d='': A.get(k, d) or d
ex = lambda p: bool(p) and os.path.exists(p); B = lambda p: os.path.basename(p) if p else ''
gnb = dict(conf=B(g('GNB_CONF')), note=f"gnb_ntn.conf(SIB19·Koffset {g('KOFF', '?')}) + RedCap 블록")
UE = dict(label='UE A', role='RedCap UE (NTN)', conf=B(g('UE_CONF')), uecap=B(g('UECAP')), note=f"IMSI …{g('RN_IMSI_NOW', '?')[-3:]}, 1Rx·긴 SN 미보고",
          opts=(g('UE_EXTRA_R') or '없음') + ' + NTN 동기 옵션')
UEB = dict(label='UE B', role='RedCap UE 2 (NTN)', conf=B(g('UE_CONF_B')), uecap=B(g('UECAP_B')), note=f"IMSI …{g('RN2_IMSI_NOW', '?')[-3:]}, 2Rx·긴 SN 보고",
           opts=(g('UE_EXTRA_R') or '없음') + ' + NTN 동기 옵션')
P = [
 dict(id='r1', title='SIB1(RedCap)+SIB19 셀 접속 · 유지', tcs=['RN-01', 'RN-02', 'RN-08'], variants=[dict(id='r1', title='접속·유지', mode='sequential', gnb=dict(gnb, note=gnb['note'] + ', gNB MAC pcap'), ues=[UE],
      steps=['gNB 기동 → NG Setup', f"방송 수집 {g('R1_PRE', '5')} s", 'RedCap UE 접속·PDU 세션·ping', f"연결 유지 {g('R1_HOLD', '40')} s (SIB19 갱신)", '다시 ping → 해제 → gNB 정지'])],
      looks=['SIB1의 RedCap 허용·cellBarredNTN과 SIB19를 함께 받고 접속하는가 (RN-01)', 'SIB1·SIB19 크기, SIB19가 SI 창 안에 나가는가 (RN-02)',
             'SIB19가 바뀌는 동안 SIB1 RedCap 값·연결이 그대로인가 (RN-08)']),
 dict(id='r2', title='반복 접속 · RA', tcs=['RN-03'], variants=[dict(id='r2', title=f"{g('R2_CYCLES', '3')}회 반복", mode='sequential', gnb=dict(gnb, note='MAC debug 로그'), ues=[UE],
      steps=['gNB 기동 (MAC debug)', f"접속·ping·해제 {g('R2_CYCLES', '3')}회", 'gNB 정지'])],
      looks=['Msg3 LCID 35 → gNB가 RedCap으로 식별하는가', 'PRACH→RAR가 ra-ResponseWindow 안인가, RAR 창 만료 없는가']),
 dict(id='r3', title='RedCap UE 2대 동시 · 할당 전수', tcs=['RN-04', 'RN-05', 'RN-06'], variants=[dict(id='r3', title='동시 UDP → 한쪽 해제', mode='simultaneous', gnb=dict(gnb, note='MAC debug 로그'), ues=[UE, UEB],
      steps=['gNB 기동 (MAC debug' + ', 사본 gnb_rn_r3.conf: 두 번째 UE 채널 모델' + (' + HARQ 32' if g('R3_HARQ', 'num_dlharq = 32;') else '') + (', 궤도 시작점 공유(ntn_rfsimorbit 훅)' if g('R3_ORBIT', '1') != '0' else '') + ')', 'UE A → UE B 접속 (동시 연결)', f"동시 UDP DL → UL {g('IPERF_UDP_BW', '2M')} × {g('R3_TIME', '15')} s (UE마다)", 'UE B 해제 → UE A 단독 UDP DL·UL', '해제 → gNB 정지'])],
      looks=['상향 슬롯 = k + Koffset인가 (RN-04, 셀이 RedCap 대역 이내라 PRB 범위는 해당 없음)', 'RedCap UE에도 HARQ 32가 구성·사용되는가, HD 허용·제약이 있는가 (RN-05)',
             'capability가 다른 두 RedCap UE의 구성·스케줄링이 섞이지 않고, 한쪽 해제가 다른 쪽에 영향 없는가 (RN-06)']),
 dict(id='r4', title='긴 TCP 전송', tcs=['RN-07'], variants=[dict(id='r4', title=f"TCP DL {g('R4_TIME', '120')} s", mode='sequential', gnb=gnb, ues=[UE],
      steps=['gNB 기동', 'RedCap UE 접속', f"TCP DL {g('R4_TIME', '120')} s (1 s 간격)", '해제 → gNB 정지'])],
      looks=['PDCP·RLC SN 12비트에서 LEO RTT 동안 창이 차 멈추는 구간이 없는가', 'SN·COUNT 오류 로그'])]
for p in P: p['available'], p['skip'] = True, ''
files = [dict(role=r, path=p, exists=ex(p)) for r, p in (('gNB conf', g('GNB_CONF')), ('UE A conf', g('UE_CONF')), ('UE A uecap', g('UECAP')),
                                                        ('UE B conf', g('UE_CONF_B')), ('UE B uecap', g('UECAP_B')),
                                                        ('init: NT gNB conf', g('NTN_GNB_SRC')), ('init: RC gNB conf', g('RC_GNB_SRC')))]
TC = lambda tc, item, ph, what: dict(tc=tc, item=item, ph=ph, what=what)
T = dict(intro='RedCap UE가 재생형 LEO NTN 셀(SIB19·Koffset)에 붙어, RedCap 제약과 NTN 시간 보정을 함께 지키는지 rfsim으로 확인', topics=[
 dict(name='SI·접속', sub='한 셀이 RedCap과 NTN을 함께 알리고, RedCap UE가 위성 지연을 넘어 접속하는지', tcs=[
   TC('RN-01', 'RedCap UE의 NTN 셀 접속', 'r1', 'SIB1 RedCap IE·cellBarredNTN + SIB19 → RRC 연결·PDU 세션'),
   TC('RN-02', 'SIB1·SIB19 크기와 SI 창', 'r1', 'SI 메시지 크기 상한, SIB19 송출 위치'),
   TC('RN-03', 'RedCap early indication + NTN RAR 창', 'r2', 'Msg3 LCID 35 식별, RTT를 더한 RAR 창')],
   figs=[dict(type='seq', title='SI와 랜덤 액세스 (위성 경유)', lanes=['RedCap UE', 'gNB (위성)'], msgs=[
     dict(f=1, t=0, l='SIB1', sub='cellBarredRedCap notBarred, cellBarredNTN notBarred', tc=['RN-01', 'RN-02']),
     dict(f=1, t=0, l='SIB19', sub='ephemeris, epoch, cellSpecificKoffset', tc=['RN-01', 'RN-02']),
     dict(f=0, t=1, l='Msg1 PRACH (TA 선보정)'), dict(f=1, t=0, l='Msg2 RAR', sub='창 = PRACH + RTT부터 ra-ResponseWindow', tc=['RN-03']),
     dict(f=0, t=1, l='Msg3 RRCSetupRequest', sub='LCID 35 → RedCap 식별, 슬롯 = RAR + k2 + Δ + Koffset', tc=['RN-03']), dict(f=1, t=0, l='Msg4 RRCSetup')])]),
 dict(name='스케줄링', sub='RedCap 대역폭 안에서, NTN Koffset을 더한 시점으로 배정하는지', tcs=[
   TC('RN-04', 'RedCap BWP 이내 할당 + Koffset 슬롯', 'r3', '상향 = k + Koffset (PRB ⊂ RedCap BWP는 셀이 RedCap 대역 이내라 해당 없음)'),
   TC('RN-05', 'Half-Duplex + 32 HARQ / 피드백 끔', 'r3', 'HD 제약, LEO RTT용 HARQ 수'),
   TC('RN-06', 'capability가 다른 RedCap UE 공존', 'r3', '1Rx·12비트 SN UE와 2Rx·18비트 SN UE 동시: 구성 분리, PRB 겹침 없음, 한쪽 해제 무영향')],
   figs=[dict(type='slots', title='DCI → PUSCH (k2 + Koffset)', n=10, rows=[
     dict(l='DL DCI', cells=[dict(s=0, l='DCI')]), dict(l='UL PUSCH', cells=[dict(s=8, l='PUSCH', k='ul')])],
     notes=[dict(s=8, l='= DCI + k2 + Koffset', tc=['RN-04'])], note='셀(52 PRB)이 RedCap 상한(106 PRB) 이내 → PRB 범위는 저절로 만족', tc=['RN-04']),
    dict(type='matrix', title='두 RedCap UE의 구성 (r3)', cols=['UE A · 1Rx, 긴 SN 미보고', 'UE B · 2Rx, 긴 SN 보고'], rows=[
     dict(l='PDCP SN', tc=['RN-06'], cells=['!12비트', '18비트']), dict(l='RLC AM SN', tc=['RN-06'], cells=['!12비트', '18비트']),
     dict(l='Koffset 반영', tc=['RN-04'], cells=['k + Koffset', 'k + Koffset'])])]),
 dict(name='데이터·SI 갱신', sub='작은 SN 창이 위성 RTT를 견디고, SIB19가 바뀌어도 RedCap 구성이 유지되는지', tcs=[
   TC('RN-07', 'small SN + LEO RTT 창 멈춤', 'r4', '12비트 SN에서 긴 TCP 전송의 멈춤·오류'),
   TC('RN-08', 'SI 갱신 중 RedCap 정책 유지', 'r1', 'SIB19 갱신 동안 SIB1 RedCap 값·연결 유지')],
   figs=[dict(type='bars', title='SN 창 (12비트) 대 RTT', unit='SN', rows=[dict(l='RLC/PDCP 12비트 창', v=2048, k='ue'), dict(l='18비트 창', v=131072)],
              note='창이 RTT 동안 다 차면 송신이 멈춤', tc=['RN-07'])])])
print(json.dumps(dict(group='RN', title='RedCap over NTN 시험', script=g('SCRIPT'), script_dir=g('SCRIPT_DIR'), env_file=os.path.join(g('SCRIPT_DIR'), 'rn.env'),
    site_env=g('SITE_ENV'), run_prefix='rn_', hook_tool='', hook_groups=['RC', 'NT'], hook_need={'RC': ['redcap'], 'NT': ['rfsimorbit']},   # RN 자체 훅 없음. RC 훅 중 redcap(--redcap)만 필요 (ntnbar 등은 RC 단독용)
    paths=dict(OAI_DIR=g('OAI_DIR'), BUILD_DIR=g('BUILD_DIR'), CONF_DIR=g('CONF_DIR'), OUT_ROOT=g('OUT_ROOT')),
    bins={b: ex(os.path.join(g('BUILD_DIR'), b)) for b in ('nr-softmodem', 'nr-uesoftmodem')},
    tracer=ex(os.path.join(g('TRACER_DIR'), 'record')), files=files, default_phases=g('PHASES_DEFAULT').split(), phases=P, tests=T), ensure_ascii=False))
PY_INFO
}

# ------------------------------- help ----------------------------------------
cmd_help() {
  case "${1:-}" in
    env) grep -E '^[A-Z0-9_]+=\$\{[A-Z0-9_]+:?-' "$0" | grep -vE '^(REAL_USER|SITE_ENV)=' | sed -E 's/=\$\{[A-Z0-9_]+:?-/ = /; s/\}([[:space:]]*#)/  #/; s/\}$//' ;;
    r1|r2|r3|r4) sed -n "/^#   $1 /,/^#   r[0-9] \|^#$/p" "$0" | sed '$d; s/^# \{0,1\}//' ;;
    *) cat <<HELP
RN 그룹 시험 (RedCap UE × 재생형 LEO NTN 셀, OAI rfsim)

       ./rc_ntn_test.sh init                 gnb_rn.conf·ue_rn.conf·uecap_rn.xml 만들기 (입력: ../ntn, ../redcap)
  sudo ./rc_ntn_test.sh check                도구·입력·설정·훅 점검
  sudo ./rc_ntn_test.sh run [r1 .. r4]       회차 실행 (생략 시 전부), 끝나면 post·observe·summary·bundle
       ./rc_ntn_test.sh summary <결과 디렉터리>   결과표 다시 만들기 (풀어 둔 업로드 묶음도 됨)
  sudo ./rc_ntn_test.sh post|observe|bundle <결과 디렉터리>
  sudo ./rc_ntn_test.sh cn5g up|down|status|init
       ./rc_ntn_test.sh help [r1..r4|env]

회차
  r1  RN-01, 02, 08   SIB1(RedCap)+SIB19 셀 접속, ${R1_HOLD}s 유지 (SIB19 갱신 중 RedCap 유지)
  r2  RN-03           반복 접속 ${R2_CYCLES}회 (MAC debug): Msg3 LCID 35, RAR 창
  r3  RN-04, 05, 06   RedCap UE A(1Rx·12비트 SN)·B(2Rx·18비트 SN) 동시 UDP (MAC debug) → B 해제 → A 단독:
                      슬롯 = k + Koffset, HARQ 32, 두 UE 구성 분리·PRB 겹침·해제 영향
  r4  RN-07           TCP DL ${R4_TIME}s: 12비트 SN 창 멈춤, SN 오류
  일반 UE는 쓰지 않음 (셀이 받지 않을 것). UE B 가입자 ${RN2_IMSI_NOW:-…038}가 CN5G DB에 있어야 함

결과 (OUT_ROOT/rn_<시각>/): rn_summary.txt 결과표 · rn_dash.json 대시보드 · rn_observations.md 관측 · <이름>_upload.tar.gz
훅: RN 자체 훅은 없음. --redcap에는 RC 그룹 rc_redcap 훅, r3(UE 2대)에는 NT 그룹 ntn_rfsimorbit 훅(rfsim 결함 #692 우회)이 필요
    (../redcap/rc_hooks.sh apply redcap · ../ntn/ntn_hooks.sh apply rfsimorbit, 웹 화면 훅 카드)
HELP
    ;;
  esac
}

case "${1:-}" in
  init)    cmd_init ;;
  info)    cmd_info ;;
  check)   cmd_check ;;
  run)     shift; cmd_run "$@" ;;
  post)    cmd_post "${2:-}" ;;
  observe) cmd_observe "${2:-}" ;;
  summary) cmd_summary "${2:-}" ;;
  bundle)  cmd_bundle "${2:-}" ;;
  cn5g)    [[ ${2:-status} == init ]] || need_root; cmd_cn5g "${2:-status}" ;;
  help|-h|--help) cmd_help "${2:-}" ;;
  *) cmd_help; exit 1 ;;
esac
