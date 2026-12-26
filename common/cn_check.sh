#!/usr/bin/env bash
# =============================================================================
# cn_check.sh — 코어망 컨테이너가 모두 살아 있는지 확인하고, 필요하면 compose up으로 살림
#
#   bash common/cn_check.sh <AMF 컨테이너> [--fix <compose 파일>] [--state <파일>]
#     AMF의 compose 프로젝트에 속한 컨테이너 전부(멈춘 것 포함)를 봄
#       문제: 실행 중이 아님(exited 139 등) · healthcheck가 unhealthy · 지난 확인 뒤 다시 시작됨(--state의 RestartCount와 비교)
#     --fix  : 문제가 있으면 docker compose up -d (멈춘 컨테이너만 다시 띄움, 돌고 있는 것은 건드리지 않음) 뒤 최대 CN_FIX_WAIT초(기본 120) 기다림
#     --state: 컨테이너별 RestartCount를 저장·비교할 파일 (실행 폴더에 두면 그 실행 동안 다시 시작된 것을 잡음)
#
#   출력: 문제가 없으면 '정상 N개' 한 줄. 문제·복구 내용은 줄마다 하나
#   종료 코드: 0 정상 또는 복구함 · 1 문제 있음(--fix 없음) · 2 복구 실패 또는 확인 불가
# =============================================================================
amf=${1:?AMF 컨테이너}; shift
fix= state=
while (( $# )); do case $1 in --fix) fix=$2; shift 2 ;; --state) state=$2; shift 2 ;; *) shift ;; esac; done
command -v docker >/dev/null || { echo "확인 불가: docker 없음"; exit 2; }
proj=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$amf" 2>/dev/null) \
  || { echo "확인 불가: AMF 컨테이너 없음 ($amf) — 코어망이 내려가 있음"; [[ -n $fix ]] || exit 2; proj=; }

scan() {   # 컨테이너마다 '이름 상태 health 재시작수 종료코드'
  [[ -n $proj ]] || return 0
  docker ps -aq --filter "label=com.docker.compose.project=$proj" | while read -r id; do
    docker inspect -f '{{.Name}} {{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}-{{end}} {{.RestartCount}} {{.State.ExitCode}}' "$id"
  done | sed 's#^/##' | LC_ALL=C sort
}
problems() {   # scan 결과 → 문제 줄
  local n st hl rc ex prev
  while read -r n st hl rc ex; do
    [[ -n $n ]] || continue
    if [[ $st != running ]]; then echo "$n: 실행 중 아님 ($st, 종료 코드 $ex)"
    elif [[ $hl == unhealthy ]]; then echo "$n: healthcheck unhealthy"
    elif [[ -n $state && -f $state ]]; then
      prev=$(awk -v n="$n" '$1 == n {print $2}' "$state")
      [[ -n $prev ]] && (( rc > prev )) && echo "$n: 지난 확인 뒤 다시 시작됨 (재시작 $prev → $rc회, 그 사이 죽었다 살아남)"
    fi
  done
}
save_state() { [[ -n $state ]] && scan | awk '{print $1, $4}' >"$state" 2>/dev/null; }

S=$(scan); P=$(problems <<<"$S")
if [[ -z $P && -n $proj ]]; then
  echo "정상 $(grep -c . <<<"$S")개"; save_state; exit 0
fi
[[ -n $P ]] && echo "$P"
# 다시 시작됐을 뿐 지금 모두 돌고 있으면 복구할 것은 없음 (알리기만)
if [[ -n $proj ]] && ! grep -q '실행 중 아님\|unhealthy' <<<"$P"; then save_state; exit 0; fi
[[ -n $fix ]] || exit 1
[[ -f $fix ]] || { echo "복구 불가: compose 파일 없음 ($fix)"; exit 2; }
dc() { if docker compose version >/dev/null 2>&1; then docker compose "$@"; else docker-compose "$@"; fi; }
echo "복구 시도: docker compose -f $fix up -d"
dc -f "$fix" up -d >/dev/null 2>&1 || { echo "복구 실패: docker compose up 오류"; exit 2; }
[[ -n $proj ]] || proj=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$amf" 2>/dev/null)
for (( t = 0; t <= ${CN_FIX_WAIT:-120}; t += 5 )); do
  S=$(scan); P=$(problems <<<"$S" | grep '실행 중 아님\|unhealthy')
  # healthcheck가 아직 starting이면 기다림
  if [[ -z $P && -n $S ]] && ! awk '$3 == "starting"' <<<"$S" | grep -q .; then
    echo "복구함: $(grep -c . <<<"$S")개 모두 실행 중 (${t}s)"; save_state; exit 0
  fi
  sleep 5
done
[[ -n $S ]] || P="코어망 컨테이너를 찾지 못함 (AMF·프로젝트 없음)"
echo "복구 실패: ${CN_FIX_WAIT:-120}s 뒤에도 문제 — ${P:-healthcheck가 아직 starting}"
exit 2
