#!/bin/bash
# =============================================================================
# common/lib.sh — 시험 스크립트 공용 함수 (지금은 rc_ntn_test.sh가 씀. baseline·redcap·ntn은 검증 뒤 옮길 예정)
#   쓰는 쪽: source "$SCRIPT_DIR/../common/lib.sh" (없으면 LIB_SH로 위치 지정)
#   쓰는 쪽이 정해 두는 변수
#     RUN_DIR(실행 중 결과 디렉터리) OUT_ROOT RUN_PREFIX(예: rn_) ME(안내에 쓸 명령 이름)
#     OAI_DIR BUILD_DIR T_DB TRACER_DIR RECORD_EXTRA TEXTLOG_ARGS REPLAY_PORT WS_UDP_PORT USE_T
#     NS_NAME NS_NET NS_VETH(veth 이름 앞부분) DN_IP DN_CONTAINER UE_TUN IPERF_PORT
#     CN5G_DIR CN5G_COMPOSE MYSQL_CONTAINER HOOK_TOOL DASH_FILE(phase_analysis 안내용)
#   쓰는 쪽이 정의하는 함수 (phase_analysis가 부름): cmd_observe cmd_summary
# =============================================================================

REAL_USER=${REAL_USER:-${SUDO_USER:-${USER:-$(id -un)}}}
RECORD=${RECORD:-$TRACER_DIR/record}
TEXTLOG=${TEXTLOG:-$TRACER_DIR/textlog}
MACPDU=${MACPDU:-$TRACER_DIR/macpdu2wireshark}
REPLAY=${REPLAY:-$TRACER_DIR/replay}
PIDS=()

# ------------------------------- 기록·진행 -----------------------------------
log()  {
  local m; m="$(date +%H:%M:%S) $*"
  if [[ -n "${RUN_DIR:-}" && -d "$RUN_DIR" ]]; then echo "$m" | tee -a "$RUN_DIR/runner.log" >&2; else echo "$m" >&2; fi
}
die()  { log "ERROR: $*"; progress failed "" "$*"; exit 1; }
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
PHASE_ANALYSIS=${PHASE_ANALYSIS:-1}   # 1이면 회차가 끝날 때마다(gNB·UE 정지 상태) 그 회차 기록을 변환·관측·판정 → 중간 결과
phase_analysis() {  # phase_analysis <회차>
  (( PHASE_ANALYSIS )) || return 0
  local t0=$SECONDS
  progress analyzing "$1"
  log "$1 회차 중간 분석 (기록 변환·관측·판정, 다음 회차는 끝난 뒤 시작)"
  ( cmd_post "$RUN_DIR"; cmd_observe "$RUN_DIR"; SUMMARY_PHASES="$PROGRESS_DONE" SUMMARY_PARTIAL="${PROGRESS_DONE# } 회차까지" cmd_summary "$RUN_DIR" ) \
    >>"$RUN_DIR/phase_analysis.log" 2>&1 || log "[경고] 중간 분석 실패 → phase_analysis.log (시험은 계속)"
  log "$1 회차 중간 분석 끝 ($((SECONDS - t0)) s)${DASH_FILE:+ → $DASH_FILE 갱신}"
}

# ------------------------------- 작은 도구 -----------------------------------
now()  { date +%s.%N; }
sub()  { awk -v a="$1" -v b="$2" 'BEGIN{printf "%.3f", b-a}'; }
uptime_s() { cut -d' ' -f1 /proc/uptime; }
need_root() { [[ $EUID -eq 0 ]] || die "sudo로 실행하세요 (ip netns, docker, tcpdump 필요)"; }
t_opts() { (( USE_T )) && printf -- '--T_stdout 2 --T_port %s' "$1"; }
cnt() { local c; c=$(grep -c -- "$2" "$1" 2>/dev/null); echo "${c:-0}"; }
cnt_e() { local c; c=$(grep -cE -- "$2" "$1" 2>/dev/null); echo "${c:-0}"; }
cnt_from() { local c; c=$(tail -n +"$(( $2 + 1 ))" "$1" 2>/dev/null | grep -c -- "$3"); echo "${c:-0}"; }  # cnt_from <file> <line0> <pat>
lines() { wc -l <"$1" 2>/dev/null || echo 0; }
conf_imsi() { grep -vE '^[[:space:]]*#' "$1" 2>/dev/null | grep -oE 'imsi[[:space:]]*=[[:space:]]*"[0-9]+"' | head -1 | grep -oE '[0-9]+'; }
src_has() {  # src_has <고정 문자열> — OAI 소스(C)에 문자열이 있으면 0
  grep -rqsF --include=*.c --include=*.h -- "$1" "$OAI_DIR/openair2" "$OAI_DIR/openair1" "$OAI_DIR/executables" "$OAI_DIR/common" 2>/dev/null
}
conf_key_known() {  # conf_key_known <키> — gNB conf 파라미터 정의 문자열("키")이 소스에 있으면 0
  grep -rqsF --include=*.h --include=*.c -- "\"$1\"" "$OAI_DIR/openair2/GNB_APP" "$OAI_DIR/openair2/LAYER2" "$OAI_DIR/common" 2>/dev/null
}
ue_help() {  # nr-uesoftmodem --help 출력 (한 번만 실행해 재사용). 쓰는 쪽: ue_help; grep … <<<"$UE_HELP_TXT"
  [[ -n ${UE_HELP_TXT+x} ]] || UE_HELP_TXT=$(timeout -k 2 20 "$BUILD_DIR/nr-uesoftmodem" --help </dev/null 2>&1)
}
bin_has() {  # bin_has <실행 파일 이름> <고정 문자열> — 빌드된 실행 파일에 문자열이 있으면 0
  grep -aqF -- "$2" "$BUILD_DIR/$1" 2>/dev/null
}
hook_tool() {  # hook_tool <인자...> — <그룹>_hooks.sh 실행. 없으면 9
  [[ -x ${HOOK_TOOL:-} ]] || return 9
  OAI_DIR=$OAI_DIR BUILD_DIR=$BUILD_DIR "$HOOK_TOOL" "$@"
}
pkt_count() {  # pcap 패킷 수 (capinfos → tshark → tcpdump 순)
  if command -v capinfos >/dev/null; then capinfos -c -M "$1" 2>/dev/null | awk -F: '/Number of packets/{gsub(/ /,"",$2); print $2+0}'
  elif command -v tshark >/dev/null; then tshark -r "$1" 2>/dev/null | wc -l
  else tcpdump -q -r "$1" 2>/dev/null | wc -l; fi
}

# ------------------------------- 프로세스 ------------------------------------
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

# ---------------------------- 네임스페이스 (UE 하나) --------------------------
ns_up() {  # ns_up [이름 망번호 veth] — UE용 네트워크 네임스페이스 (기본 NS_NAME·NS_NET·NS_VETH): 호스트 10.<망>.1.100 ↔ UE 10.<망>.1.1
  local n=${1:-$NS_NAME} b=${2:-$NS_NET} v=${3:-$NS_VETH}
  ip netns list 2>/dev/null | grep -qw "$n" && ns_down "$n" "$b" "$v"
  ip netns add "$n" || die "netns 생성 실패: $n"
  ip link add "${v}v" type veth peer name "${v}u"
  ip link set "${v}u" netns "$n"
  ip addr add "10.$b.1.100/24" dev "${v}v"; ip link set "${v}v" up
  ip netns exec "$n" ip link set lo up
  ip netns exec "$n" ip addr add "10.$b.1.1/24" dev "${v}u"
  ip netns exec "$n" ip link set "${v}u" up
}
ns_down() {  # ns_down [이름 망번호 veth]
  local n=${1:-$NS_NAME} v=${3:-$NS_VETH}
  ip link delete "${v}v" 2>/dev/null
  ip netns delete "$n" 2>/dev/null
  return 0
}
iperf_server() {  # iperf_server start|stop [포트...] — DN 컨테이너에서 이 포트(기본 IPERF_PORT)의 서버만 다룸 (다른 iperf3는 건드리지 않음)
  local act=$1 p; shift
  local ports=("${@:-$IPERF_PORT}") re
  re=$(IFS='|'; echo "${ports[*]}")
  if [[ $act == start ]]; then
    iperf_server stop "${ports[@]}"
    for p in "${ports[@]}"; do
      docker exec -d "$DN_CONTAINER" iperf3 -s -J -p "$p" >/dev/null 2>&1 || log "[경고] $DN_CONTAINER iperf3 -p $p 기동 실패"
    done
    sleep 1
  else
    docker exec "$DN_CONTAINER" sh -c "for q in \$(pidof iperf3); do
        tr '\\0' ' ' </proc/\$q/cmdline | grep -qE -- '-p ($re)( |\$)' && kill \$q; done" >/dev/null 2>&1
  fi
  return 0
}

# ------------------------------- check 출력 ----------------------------------
#   빨강 굵게 = 지금 고쳐야 함(MISSING·FAIL·ERROR), 노랑 = 확인 필요(확인 필요·UNKNOWN·경고·빌드 필요),
#   초록 = OK 글자만, 흐리게 = NA(해당 기능 없이 진행), 굵게 = 소제목(== / --)
paint_on() {
  case ${CHECK_COLOR:-auto} in always) return 0 ;; never) return 1 ;; esac
  [[ -z ${NO_COLOR:-} && ${TERM:-xterm} != dumb ]] && { [[ -t 1 ]] || (( ${PAINT_TTY:-0} )); }
}
check_paint() {
  if ! paint_on; then cat; return; fi
  local aw=(awk); awk -W version 2>&1 | grep -q mawk && aw=(awk -W interactive)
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

# ------------------------------- 결과 디렉터리 -------------------------------
need_run_dir() {  # need_run_dir <명령> <디렉터리> — 실행 결과 디렉터리인지 확인
  local cmd=$1 dir=${2:-} recent
  recent=$(ls -1dt "$OUT_ROOT"/"${RUN_PREFIX:-}"* 2>/dev/null | head -3 | sed 's/^/    /')
  [[ -n $dir ]] || die "결과 디렉터리를 지정하세요: ${ME:-$0} $cmd <결과 디렉터리>${recent:+$'\n'  최근 실행:$'\n'$recent}"
  [[ -d $dir ]] || die "디렉터리 없음: $dir${recent:+$'\n'  최근 실행:$'\n'$recent}"
  [[ -f $dir/run.env || -f $dir/ue_runs.csv || -f $dir/gnb_runs.csv ]] \
    || die "실행 결과 디렉터리가 아님: $dir (run.env, gnb_runs.csv가 없음)"
}
cmd_post() {  # post <run_dir> — T 기록(.raw) → Wireshark용 pcap(mac_udp)·텍스트(T.txt). 이미 변환한 것은 건너뜀
  need_run_dir post "${1:-}"
  local dir=$1 raw base
  shopt -s nullglob
  local raws=("$dir"/*.raw)
  if (( ! ${#raws[@]} )); then log "변환할 T 기록(.raw) 없음: $dir"; return 0; fi
  for raw in "$dir"/*.raw; do
    base=${raw%.raw}
    [[ -s $base.mac_udp.pcap ]] && continue
    if [[ -x $MACPDU ]]; then
      "$MACPDU" -d "$T_DB" -i "$raw" -to-file "$base.mac.pcap" >"$base.mac.log" 2>&1 || log "[경고] macpdu2wireshark 실패 → $base.mac.log"
      if command -v tcpdump >/dev/null; then
        local want got try tp
        want=$(pkt_count "$base.mac.pcap"); want=${want:-0}
        (( want == 0 )) && { log "Wireshark(UDP): $(basename "$base") 원본 기록에 MAC PDU 없음"; continue; }
        for try in 1 2 3; do
          tcpdump -i lo -U -B 65536 -w "$base.mac_udp.pcap" "udp port $WS_UDP_PORT" >"$base.mac_udp.log" 2>&1 &
          tp=$!; sleep 1
          "$MACPDU" -d "$T_DB" -i "$raw" -ip 127.0.0.1 -p "$WS_UDP_PORT" >>"$base.mac_udp.log" 2>&1
          sleep $(( try * 2 )); stop_pid "$tp" INT 10 >/dev/null
          got=$(pkt_count "$base.mac_udp.pcap"); got=${got:-0}
          (( got > 0 && got * 100 >= want * 99 )) && break
          log "  [재시도 $try] $(basename "$base").mac_udp.pcap $got/$want 패킷"
        done
        if (( got == 0 || got * 100 < want * 99 )); then log "[경고] $(basename "$base").mac_udp.pcap $got/$want 패킷 (변환 누락)"
        else log "Wireshark(UDP): $(basename "$base").mac_udp.pcap ($got/$want 패킷)"; fi
      fi
    fi
    if [[ -x $TEXTLOG && -x $REPLAY ]]; then
      "$REPLAY" -i "$raw" -p "$REPLAY_PORT" >"$base.replay.log" 2>&1 &
      local rp=$!; sleep 1
      # shellcheck disable=SC2086
      timeout 600 "$TEXTLOG" -d "$T_DB" $TEXTLOG_ARGS -ip 127.0.0.1 -p "$REPLAY_PORT" >"$base.T.txt" 2>"$base.T.err"
      stop_pid "$rp" INT 5 >/dev/null
    fi
  done
  chown -R "$REAL_USER": "$dir" 2>/dev/null
}

# ------------------------------- 코어망 --------------------------------------
cn5g_copy() {  # cn5g_copy <대상 디렉터리> — CN5G_DIR의 compose와 그것이 ./로 참조하는 파일을 상대 경로 그대로 복사
  local dst=$1 cn=$CN5G_DIR/$CN5G_COMPOSE src
  [[ -f $cn ]] || return 1
  mkdir -p "$dst"; cp "$cn" "$dst/docker-compose.yaml"
  while read -r src; do
    [[ -e $CN5G_DIR/$src ]] || { log "[경고] compose가 참조하는 파일 없음: $CN5G_DIR/$src"; continue; }
    mkdir -p "$dst/$(dirname "$src")"; cp -a "$CN5G_DIR/$src" "$dst/$src"
  done < <(grep -oE '^[[:space:]]*-[[:space:]]*\./[^:]+' "$cn" | sed -E 's/^[[:space:]]*-[[:space:]]*\.\///' | sort -u)
}
cn5g_compose_file() {  # 스크립트 옆 cn5g/ → 공용 ../cn5g/ (예: ~/etrisat2/cn5g) → CN5G_DIR/CN5G_COMPOSE
  if [[ -n ${CN5G_FILE:-} ]]; then echo "$CN5G_FILE"
  elif [[ -f $SCRIPT_DIR/cn5g/docker-compose.yaml ]]; then echo "$SCRIPT_DIR/cn5g/docker-compose.yaml"
  elif [[ -f ${SCRIPT_DIR%/*}/cn5g/docker-compose.yaml ]]; then echo "${SCRIPT_DIR%/*}/cn5g/docker-compose.yaml"
  else echo "$CN5G_DIR/$CN5G_COMPOSE"; fi
}
dc() { if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi; }
cn5g_ready() {  # AMF 실행 중, mysql·DN healthy → 0
  local st c
  [[ $(docker inspect -f '{{.State.Running}}' "${AMF_CONTAINER:-oai-amf}" 2>/dev/null) == true ]] || return 1
  for c in "$MYSQL_CONTAINER" "$DN_CONTAINER"; do
    st=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$c" 2>/dev/null)
    [[ $st == healthy || $st == running ]] || return 1
  done
}
cn_guard() {  # cn_guard <위치> — 코어망 컨테이너가 모두 살아 있는지 확인, 죽은 것은 compose up으로 살리고 run.env에 cn_event로 남김 (common/cn_check.sh)
  local out rc
  out=$(bash "${SCRIPT_DIR%/*}/common/cn_check.sh" "${AMF_CONTAINER:-oai-amf}" --fix "$(cn5g_compose_file)" --state "$RUN_DIR/.cn_state" 2>&1); rc=$?
  [[ $rc == 0 && $out == 정상* ]] && return 0
  while IFS= read -r l; do log "[코어망] $1 전: $l"; done <<<"$out"
  echo "cn_event=$1 rc=$rc $(tr '\n' ' ' <<<"$out" | cut -c1-300)" >>"$RUN_DIR/run.env"
  (( rc < 2 )) || die "코어망 이상, 자동 복구 실패 ($1 전): sudo $0 cn5g status 로 확인"
}
cmd_cn5g() {  # cn5g up|down|status|restart|init
  local act=${1:-status} f t
  if [[ $act == init ]]; then
    [[ -e ${SCRIPT_DIR%/*}/cn5g ]] && die "이미 있음: ${SCRIPT_DIR%/*}/cn5g (다시 가져오려면 지우고 실행)"
    cn5g_copy "${SCRIPT_DIR%/*}/cn5g" || die "코어망 compose 없음: $CN5G_DIR/$CN5G_COMPOSE (CN5G_DIR·CN5G_COMPOSE 확인)"
    chown -R "$REAL_USER": "${SCRIPT_DIR%/*}/cn5g" 2>/dev/null
    log "가져옴: $CN5G_DIR/$CN5G_COMPOSE → ${SCRIPT_DIR%/*}/cn5g/"; return 0
  fi
  f=$(cn5g_compose_file)
  [[ -f $f ]] || die "코어망 compose 파일 없음: $f"
  command -v docker >/dev/null || die "docker 없음"
  case $act in
    up)
      log "코어망 올림: $f"
      dc -f "$f" up -d || die "docker compose up 실패"
      for (( t = 0; t < ${CN5G_WAIT:-180}; t += 5 )); do
        cn5g_ready && { log "코어망 준비 완료 (${t}s)"; dc -f "$f" ps; return 0; }
        sleep 5
      done
      dc -f "$f" ps; die "코어망 준비 시간 초과" ;;
    down) log "코어망 내림: $f"; dc -f "$f" down ;;
    restart) cmd_cn5g down; sleep 2; cmd_cn5g up ;;
    status) echo "compose: $f"; dc -f "$f" ps; cn5g_ready && echo "상태: 준비됨" || echo "상태: 준비 안 됨 (sudo ${ME:-$0} cn5g up)" ;;
    *) die "cn5g 다음은 up | down | restart | status | init: $act" ;;
  esac
}
