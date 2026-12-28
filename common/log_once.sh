#!/bin/bash
# =============================================================================
# common/log_once.sh — 같은 알림이 실행 하나 안에서 되풀이될 때 두 번째부터 짧게 쓰기
#   쓰는 쪽: log()를 정의한 뒤 source "${SCRIPT_DIR%/*}/common/log_once.sh"
#   log_once <키> "<전체 문장>" ["<짧은 문장>"]
#     처음: 전체 문장을 log로 씀
#     두 번째부터: 짧은 문장 + " (위와 같음, N번째)". 짧은 문장이 없으면 전체 문장의 ' → ' 앞부분
#     문장 앞의 공백(들여쓰기)은 짧은 문장에도 그대로 붙임
#     대상마다 한 번씩 전체 문장을 보이려면 키에 대상을 넣음 (예: macpdu:$base)
#   log_once_summary: 두 번 이상 나온 알림의 횟수를 한 줄로 (회차 종료 때 부름)
#   판정에는 영향 없음 (runner.log·화면 출력만 바뀜)
# =============================================================================
declare -gA _LO_N=() _LO_LABEL=()
declare -ga _LO_ORDER=()

log_once() {
  local key=$1 full=$2 short=${3:-}
  local ind=${full%%[![:space:]]*} body=${full#"${full%%[![:space:]]*}"}
  [[ -n $short ]] || short=${body%% → *}
  _LO_N[$key]=$(( ${_LO_N[$key]:-0} + 1 ))
  if (( ${_LO_N[$key]} == 1 )); then
    _LO_ORDER+=("$key"); _LO_LABEL[$key]=$short
    log "$full"
  else
    local l=${_LO_LABEL[$key]} i=0                  # 요약 이름 = 지금까지 짧은 문장들의 공통 앞부분 (대상 이름 등은 빠짐)
    while (( i < ${#l} && i < ${#short} )) && [[ ${l:i:1} == "${short:i:1}" ]]; do i=$(( i + 1 )); done
    l=${l:0:i}; while [[ $l == *[:\ ] ]]; do l=${l%?}; done; _LO_LABEL[$key]=${l:-$short}
    log "${ind}${short} (위와 같음, ${_LO_N[$key]}번째)"
  fi
}

log_once_summary() {
  local k out=()
  for k in "${_LO_ORDER[@]}"; do
    (( ${_LO_N[$k]:-0} >= 2 )) && out+=("$(sed -E 's/^\[(참고|경고)\] //' <<<"${_LO_LABEL[$k]}") ${_LO_N[$k]}회")
  done
  (( ${#out[@]} )) || return 0
  local j; j=$(printf '%s, ' "${out[@]}"); log "반복된 알림: ${j%, }"
}
