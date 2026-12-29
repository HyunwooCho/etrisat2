#!/bin/bash
# =============================================================================
# weekly.sh — 매주 새 OAI 태그로 네 그룹(BL·RC·NT·RN)을 시험하고 README.md 맨 앞 "최신 결과"를 갱신
#
#   sudo common/weekly.sh [옵션]          주간 실행 (systemd 타이머가 부름, 손으로 불러도 됨)
#        common/weekly.sh preview          지금 저장소의 각 그룹 최근 결과로 README 블록만 화면에 출력 (아무것도 바꾸지 않음)
#        common/weekly.sh results <태그> [--save]  .weekly/<태그>/runs의 그룹별 최근 결과로 README 블록을 다시 만들어 출력
#                                          --save: 그 결과를 다음 비교의 기준(last_results)으로 저장 (그룹을 나눠 돌렸을 때)
#   sudo common/weekly.sh install-timer    systemd 타이머 설치·켜기: 매주 월요일 06:00 KST, 그 시각에 꺼져 있었으면 켜진 뒤 바로 (Persistent)
#                                          유닛 파일은 이 기계의 경로로 /etc/systemd/system에 만듦 (저장소에는 경로를 넣지 않음)
#   sudo common/weekly.sh remove-timer     타이머 끄고 유닛 파일 제거
#        common/weekly.sh status           돌고 있는지, 지금 단계, 시험 중인 그룹의 회차와 마지막 몇 줄 (sudo 없이, 아무것도 바꾸지 않음)
#        (진행 기록은 .weekly/weekly.log: 단계마다 한 줄 + 시험 중 각 그룹의 회차 시작·중간 분석 끝, BL은 반복 [sNN] 시작)
#
#   옵션  --force        지난번과 같은 태그여도 다시 실행 (포팅 충돌을 손으로 푼 뒤 다시 돌릴 때)
#         --tag <태그>   최신 태그 대신 이 태그 (예: 2026.w49)
#         --groups "RC NT"  일부 그룹만 (기본: BL RC NT RN)
#         --no-push      커밋만 하고 push하지 않음        --no-commit  README를 고치지도 커밋하지도 않음
#         --no-issue     실패해도 GitHub issue를 만들지 않음 (기록에만 남김)
#
# 하는 일 (한 단계라도 실패하면 거기서 멈추고 issue, 그룹 시험 실패는 그 그룹만 실패로 적고 다음 그룹 계속)
#   1. OAI 작업 트리(WEEKLY_OAI_DIR, 기본 ~/openairinterface5g_new)에서 git fetch --tags → 최신 YYYY.wNN 태그
#      지난번에 시험한 태그와 같으면 건너뜀 (--force로 다시)
#   2. 지난주 훅을 빼고, 커밋 안 된 수정이 남아 있지 않은지 확인한 뒤 그 태그로 checkout (남아 있으면 지우지 않고 멈춤)
#   3. 시험 묶음 사본: 저장소 HEAD를 .weekly/<태그>/suite 에 git worktree로 (git이 무시하는 곳)
#      → 저장소의 patch 파일(w37 판)은 건드리지 않고, 훅 포팅은 이 사본에서만 (oai_hooks.sh port --write)
#      포팅 충돌이 저절로 해결되지 않으면 멈춤: 사본의 <그룹>/.port_work/ 를 고친 뒤 --force로 다시
#   4. 훅(수정 패치 제외)을 넣고 OAI 빌드 (build_oai --gNB --nrUE -w SIMU)
#   5. 코어망: 내려가 있으면 올리고 끝날 때(중단 포함) 내림, 이미 올라가 있으면 그대로 둠
#      그룹마다 check → run (결과는 .weekly/<태그>/runs/<그룹>/)
#   6. 판정표(*_summary.txt)를 모아 README.md의 <!-- weekly:start --> ~ <!-- weekly:end --> 를 다시 쓰고 커밋·push
#   7. 실패(빌드·포팅 충돌·check·스크립트 오류) 또는 지난 결과에서 Pass였던 TC가 Pass가 아니면 GitHub issue
#   README와 issue에는 태그·커밋·TC 판정만 쓴다 (이 기계의 경로·호스트 이름은 쓰지 않음: 공개 저장소)
#
# 설정 (환경 변수, 또는 저장소 맨 위 weekly.env — *.env는 git이 무시)
#   WEEKLY_OAI_DIR  주간 시험용 OAI 작업 트리 (손으로 작업하는 트리와 따로)   WEEKLY_DIR  기록 위치 (기본 <저장소>/.weekly)
#   WEEKLY_USER     git·빌드를 할 사용자 (기본 sudo를 부른 사용자, 없으면 저장소 소유자)
#   WEEKLY_SSH_KEY  push에 쓸 배포 키 (비우면 사용자의 기본 ssh 설정)          WEEKLY_GH_REPO  issue를 만들 저장소 (기본 origin에서)
#   WEEKLY_NINJA    1이면 build_oai --ninja (기본: ninja가 있으면 1)
#   WEEKLY_RN_FIX   RN 앞에 넣을 수정 패치 (기본: rc_fix_smallsn_pdcp rc_fix_smallsn_rlc)
#
# 시험 조건: BL·RC·NT는 훅만 (수정 패치 없이 → upstream에 고쳐졌는지 확인), RN은 훅 + WEEKLY_RN_FIX (RedCap over NTN 기능 확인)
#   RN은 늘 마지막에 돌림 (수정 패치를 넣고 다시 빌드하므로). upstream에 들어간 수정 패치(# upstream:)는 넣지 않음
# =============================================================================
set -uo pipefail
SELF=$(readlink -f "$0"); REPO=$(cd "$(dirname "$SELF")/.." && pwd)
[[ -f $REPO/weekly.env ]] && source "$REPO/weekly.env"
WEEKLY_USER=${WEEKLY_USER:-${SUDO_USER:-$(stat -c %U "$REPO")}}
U_HOME=$(getent passwd "$WEEKLY_USER" | cut -d: -f6)
WEEKLY_OAI_DIR=${WEEKLY_OAI_DIR:-$U_HOME/openairinterface5g_new}
WEEKLY_DIR=${WEEKLY_DIR:-$REPO/.weekly}
WEEKLY_SSH_KEY=${WEEKLY_SSH_KEY:-}
WEEKLY_NINJA=${WEEKLY_NINJA:-$(command -v ninja >/dev/null && echo 1 || echo 0)}
WEEKLY_RN_FIX=${WEEKLY_RN_FIX-rc_fix_smallsn_pdcp rc_fix_smallsn_rlc}   # RN만 이 수정 패치를 넣고 시험 (RedCap over NTN 기능 확인). 비우면 RN도 수정 패치 없이
OAI=$WEEKLY_OAI_DIR; BLD=$OAI/cmake_targets/ran_build/build
declare -A GDIR=([BL]=baseline [RC]=redcap [NT]=ntn [RN]=rc_ntn)
declare -A GSCR=([BL]=baseline_test.sh [RC]=redcap_test.sh [NT]=ntn_test.sh [RN]=rc_ntn_test.sh)

SAVE=0 FORCE=0 TAG="" SEL_GROUPS="BL RC NT RN" PUSH=1 COMMIT=1 ISSUE=1 MODE=run
while (( $# )); do
  case $1 in
    preview) MODE=preview ;;
    status) MODE=status ;;
    install-timer) MODE=install ;;
    remove-timer) MODE=remove ;;
    results) MODE=results; TAG=${2:?results <태그>}; shift ;;
    --save) SAVE=1 ;;
    --force) FORCE=1 ;;
    --tag) TAG=${2:?--tag <태그>}; shift ;;
    --groups) SEL_GROUPS=${2:?--groups \"RC NT\"}; shift ;;
    --no-push) PUSH=0 ;;
    --no-commit) COMMIT=0; PUSH=0 ;;
    --no-issue) ISSUE=0 ;;
    -h | --help | help) sed -n '3,33p' "$SELF"; exit 0 ;;
    *) echo "모르는 인자: $1 (도움말: $0 help)" >&2; exit 2 ;;
  esac; shift
done

as_user() { if (( EUID == 0 )) && [[ $WEEKLY_USER != root ]]; then sudo -u "$WEEKLY_USER" -H "$@"; else "$@"; fi; }
ugit() { as_user git -c safe.directory='*' "$@"; }
summ() { ls "$1"/*_summary.txt 2>/dev/null | grep -v '/conf_summary\.txt$' | head -1; }   # 판정표 (conf_summary.txt는 설정 요약이라 제외)
latest_run() { ls -d "$1"/*_2[0-9]*_[0-9]*/ 2>/dev/null | sort -r | while read -r x; do [[ -n $(summ "${x%/}") ]] && { echo "${x%/}"; break; }; done; }   # 이름의 시각 순 (디렉터리 수정 시각은 summary를 다시 만들면 바뀜)

# ---------------------------------------------------------------- 판정표 → 결과, README 블록 (python)
# results.json: {"tag", "commit", "suite", "date", "groups": {"RC": {"state": "ok"|"check"|"run"|"skip", "tc": {"RC-01": "Pass", …}}}}
py_results() {  # py_results <출력 json> <tag> <commit> <suite> <그룹=결과디렉터리|상태> ...
  python3 - "$@" <<'PY'
import json, re, sys, glob, os, time
os.environ['TZ'] = 'Asia/Seoul'; time.tzset()
out, tag, commit, suite, *items = sys.argv[1:]
R = dict(tag=tag, commit=commit, suite=suite, date=os.environ.get('RUN_DATE') or time.strftime('%Y-%m-%d %H:%M KST'), groups={},
         rn_fix=os.environ.get('RN_FIX_USED', '').split(), rn_fix_up=os.environ.get('RN_FIX_UP', '').split())
for it in items:
    g, _, v = it.partition('=')
    if not os.path.isdir(v):
        R['groups'][g] = dict(state=v or 'skip', tc={}); continue
    s = sorted(x for x in glob.glob(os.path.join(v, '*_summary.txt')) if os.path.basename(x) != 'conf_summary.txt')   # conf_summary.txt는 설정 요약
    tc = {}
    for l in (open(s[0], errors='replace').read().splitlines() if s else []):
        m = re.match(r'^([A-Z]{2}-\d+(?:_\d+)?)\s+(Pass|Partial|Fail|Blocked|N/A|Check|Skip|Error)\b', l)
        if m: tc[m.group(1)] = m.group(2)
    R['groups'][g] = dict(state='ok' if tc else 'run', tc=tc)
json.dump(R, open(out, 'w'), ensure_ascii=False, indent=1)
PY
}
py_block() {  # py_block <results.json> [<지난 results.json>] → README 블록(표지 포함)을 출력
  python3 - "$@" <<'PY'
import json, sys, os
R = json.load(open(sys.argv[1])); P = json.load(open(sys.argv[2])) if len(sys.argv) > 2 and os.path.isfile(sys.argv[2]) else None
K = ['Pass', 'Partial', 'Fail', 'Blocked', 'N/A', 'Check']   # NT는 Blocked(앞 TC 실패로 시험 못 함)도 씀
WHY = dict(check='점검(check) 통과 못 함 → 시험 안 함', run='시험 중단 (판정표 없음)', skip='이번에 돌리지 않음', fix='수정 패치를 넣지 못해 시험 안 함')
import unicodedata
def wid(t): return sum(2 if unicodedata.east_asian_width(c) in 'WF' else 1 for c in t)
def table(head, rows, right):   # 칸 너비를 맞춘 표 (한글은 두 칸으로 셈), right: 오른쪽 정렬할 열 번호
    w = [max(wid(r[i]) for r in [head] + rows) for i in range(len(head))]
    w = [max(x, 3) for x in w]
    pad = lambda t, i: (' ' * (w[i] - wid(t)) + t) if i in right else (t + ' ' * (w[i] - wid(t)))
    line = lambda r: '| ' + ' | '.join(pad(t, i) for i, t in enumerate(r)) + ' |'
    sep = '|' + '|'.join(('-' * (w[i] + 1) + ':') if i in right else ('-' * (w[i] + 2)) for i in range(len(head))) + '|'
    return [line(head), sep] + [line(r) for r in rows]
o = ['<!-- weekly:start -->', '## 최신 결과 (매주 자동 갱신)', '',
     f"OAI {R['tag']} ({R['commit'][:10]}) · {R['date']} 실행 · 시험 묶음 {R['suite']}", '']
head = ['그룹'] + K + [f"지난 결과({P['tag']})와 비교" if P else '지난 결과와 비교']; rows = []
for g in ['BL', 'RC', 'NT', 'RN']:
    x = R['groups'].get(g)
    if not x: continue
    if x['state'] != 'ok':
        rows.append([g] + ['–' for _ in K] + [WHY.get(x['state'], x['state'])]); continue
    n = {k: sum(1 for v in x['tc'].values() if v == k) for k in K}
    pt = ((P or {}).get('groups', {}).get(g) or {}).get('tc', {}) if P else None
    if pt is None or not pt: d = '–' if P is None else '지난 결과 없음'
    else:
        ch = [f'{t} {pt.get(t, "없음")} → {v}' for t, v in sorted(x['tc'].items()) if pt.get(t) != v]
        ch += [f'{t} {v} → 없음' for t, v in sorted(pt.items()) if t not in x['tc']]
        d = '같음' if not ch else ', '.join(ch)
    rows.append([g] + [str(n[k]) for k in K] + [d])
o += table(head, rows, right=set(range(1, len(K) + 1)))
if (R['groups'].get('RN') or {}).get('state') == 'ok':
    fx, up = R.get('rn_fix', []), R.get('rn_fix_up', [])
    o += ['', 'BL·RC·NT는 수정 패치 없이 시험 (upstream에 고쳐졌는지 확인), RN은 ' + ('수정 패치 ' + '·'.join(f'`{x}`' for x in fx) + '를 넣고 시험 (RedCap over NTN 기능 확인)' if fx else '수정 패치 없이 시험')
          + (f". upstream에 반영되어 넣지 않은 수정 패치: {'·'.join(f'`{x}`' for x in up)}" if up else '')]
o += ['<!-- weekly:end -->']
print('\n'.join(o))
PY
}
py_regress() {  # py_regress <results.json> <지난 results.json> → 지난번 Pass였는데 이번에 Pass가 아닌 TC (한 줄에 하나)
  python3 - "$@" <<'PY'
import json, sys, os
R = json.load(open(sys.argv[1]))
if not os.path.isfile(sys.argv[2]): sys.exit(0)
P = json.load(open(sys.argv[2]))
for g, x in R['groups'].items():
    if x['state'] != 'ok': continue
    for t, v in sorted(((P['groups'].get(g) or {}).get('tc') or {}).items()):
        if v == 'Pass' and x['tc'].get(t) != 'Pass': print(f'{t} Pass → {x["tc"].get(t, "없음")}')
PY
}
readme_put() {  # readme_put <블록 파일> — README.md의 표지 사이를 바꿈 (표지가 없으면 첫 제목 줄 다음에 넣음)
  python3 - "$REPO/README.md" "$1" <<'PY'
import sys, re
f, b = sys.argv[1:]; s = open(f).read(); blk = open(b).read().rstrip('\n')
if '<!-- weekly:start -->' in s and '<!-- weekly:end -->' in s:
    s = re.sub(r'<!-- weekly:start -->.*?<!-- weekly:end -->', lambda m: blk, s, count=1, flags=re.S)
else:
    i = s.find('\n') + 1 if s.startswith('# ') else 0
    s = s[:i] + '\n' + blk + '\n' + s[i:]
open(f, 'w').write(s)
PY
}

if [[ $MODE == status ]]; then
  L=$WEEKLY_DIR/weekly.log
  [[ -f $L ]] || { echo "기록 없음 ($L)"; exit 0; }
  if [[ -f $WEEKLY_DIR/lock ]] && ! flock -n "$WEEKLY_DIR/lock" true 2>/dev/null; then st="돌고 있음"; else st="돌고 있지 않음"; fi   # 실행 중에는 잠금이 잡혀 있음
  n=$(grep -n '=== 주간 시험 시작' "$L" | tail -1 | cut -d: -f1)
  echo "== 주간 시험: $st"; tail -n +"${n:-1}" "$L" | tail -15
  t=$(sed -n "${n:-1},\$p" "$L" | sed -n 's/.* 태그: \([^ ]*\) .*/\1/p' | tail -1)
  cur=$(ls -t "$WEEKLY_DIR/$t"/{build,check_*,run_*}.log 2>/dev/null | head -1)
  if [[ $st == "돌고 있음" && -n $cur ]]; then
    echo; echo "== 지금 쓰는 기록: ${cur#$WEEKLY_DIR/} ($(( ($(date +%s) - $(stat -c %Y "$cur")) ))초 전 갱신)"
    grep -E '^[0-9:]{8} (=== |== [a-z]+[0-9]+[a-z]? \(|\[s[0-9]+\] UE 기동)' "$cur" | tail -1 | sed 's/^/지금 회차: /'   # BL은 반복 번호 [sNN]
    tail -4 "$cur" | cut -c1-160
  fi
  exit 0
fi

UNIT=etrisat2-weekly
if [[ $MODE == install ]]; then
  (( EUID == 0 )) || { echo "root로 실행: sudo $0 install-timer" >&2; exit 1; }
  cat >/etc/systemd/system/$UNIT.service <<EOF
[Unit]
Description=ETRISat2 주간 OAI 시험 (새 태그 checkout·빌드·네 그룹 시험·README 갱신)
Wants=network-online.target
After=network-online.target docker.service

[Service]
Type=oneshot
ExecStart=$SELF
Environment=WEEKLY_USER=$WEEKLY_USER
TimeoutStartSec=10h
EOF
  cat >/etc/systemd/system/$UNIT.timer <<EOF
[Unit]
Description=ETRISat2 주간 OAI 시험: 매주 월요일 06:00 KST

[Timer]
OnCalendar=Mon *-*-* 06:00:00 Asia/Seoul
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload && systemctl enable --now "$UNIT.timer" || exit 1
  echo "설치: /etc/systemd/system/$UNIT.service, $UNIT.timer (실행: $SELF, 사용자: $WEEKLY_USER)"
  systemctl list-timers "$UNIT.timer" --no-pager | head -3
  exit 0
fi
if [[ $MODE == remove ]]; then
  (( EUID == 0 )) || { echo "root로 실행: sudo $0 remove-timer" >&2; exit 1; }
  systemctl disable --now "$UNIT.timer" 2>/dev/null
  rm -f /etc/systemd/system/$UNIT.service /etc/systemd/system/$UNIT.timer && systemctl daemon-reload && echo "타이머 제거함"
  exit 0
fi

if [[ $MODE == results ]]; then
  W=$WEEKLY_DIR/$TAG; [[ -d $W/runs ]] || { echo "결과 없음: $W/runs" >&2; exit 1; }
  RN_FIX_USED="" RN_FIX_UP=""; [[ -f $W/rn_fix.env ]] && source "$W/rn_fix.env"
  args=(); for g in BL RC NT RN; do d=$(latest_run "$W/runs/${GDIR[$g]}"); [[ -n $d ]] && args+=("$g=$d"); done
  rd=$(printf '%s\n' "${args[@]#*=}" | sed -nE 's#.*_(20[0-9]{2})([0-9]{2})([0-9]{2})_([0-9]{2})([0-9]{2})[0-9]{2}$#\1-\2-\3 \4:\5 KST#p' | sort | tail -1)   # 시험한 시각 = 가장 늦은 결과 디렉터리 이름
  t=$(mktemp); RUN_DATE=$rd RN_FIX_USED=$RN_FIX_USED RN_FIX_UP=$RN_FIX_UP py_results "$t" "$TAG" "$(git -C "$OAI" rev-parse "$TAG^{commit}" 2>/dev/null || echo '?')" "$(git -C "$W/suite" rev-parse --short HEAD 2>/dev/null || echo '?')" "${args[@]}"
  py_block "$t" "$WEEKLY_DIR/last_results.json"
  if (( SAVE )); then
    if cp "$t" "$W/results.json" && cp "$t" "$WEEKLY_DIR/last_results.json" && echo "$TAG" >"$WEEKLY_DIR/last_tag"; then echo "저장: 다음 비교의 기준 = 위 결과"
    else echo "저장 실패 (위 오류: root 소유 파일이면 sudo chown $(id -un): <파일>)" >&2; rm -f "$t"; exit 1; fi
  fi
  rm -f "$t"; exit 0
fi

if [[ $MODE == preview ]]; then   # 저장소의 각 그룹 최근 결과 디렉터리로 블록만 출력
  args=(); for g in $SEL_GROUPS; do d=$(latest_run "$REPO/${GDIR[$g]}/runs"); args+=("$g=${d:-skip}"); done
  t=$(mktemp); py_results "$t" "$(git -C "$OAI" describe --tags --always 2>/dev/null || echo '?')" "$(git -C "$OAI" rev-parse HEAD 2>/dev/null || echo '?')" "$(git -C "$REPO" rev-parse --short HEAD)" "${args[@]}"
  py_block "$t" "$WEEKLY_DIR/last_results.json"; rm -f "$t"; exit 0
fi

# ---------------------------------------------------------------- 주간 실행
(( EUID == 0 )) || { echo "root로 실행: sudo $0 $*" >&2; exit 1; }
export SUDO_USER=$WEEKLY_USER   # 그룹 스크립트·oai_hooks.sh(root면 이 사용자로 다시 실행)가 원래 사용자(홈·소유권)를 이것으로 판단
mkdir -p "$WEEKLY_DIR"; chown "$WEEKLY_USER": "$WEEKLY_DIR"
exec 9>"$WEEKLY_DIR/lock"; flock -n 9 || { echo "다른 weekly.sh가 돌고 있음" >&2; exit 1; }
LOG=$WEEKLY_DIR/weekly.log
log() { echo "$(date '+%F %T') $*" | tee -a "$LOG"; }
STEP=""; FAILS=(); CN_UP=0
issue() {  # issue <제목> <본문> — 공개 저장소: 경로·호스트 이름을 넣지 않음
  (( ISSUE )) || { log "issue 생략 (--no-issue): $1"; return; }
  local repo=${WEEKLY_GH_REPO:-$(git -C "$REPO" remote get-url origin | sed -E 's#^(git@|https://)github.com[:/]##; s#\.git$##')}
  command -v gh >/dev/null || { log "[경고] gh 없음 → issue 못 만듦: $1"; return; }
  as_user gh issue create --repo "$repo" --title "$1" --body "$2" >>"$LOG" 2>&1 && log "issue 만듦: $1" || log "[경고] issue 만들기 실패: $1"
}
stop() {  # stop <이유> — 이 주의 실행을 멈춤
  log "중단 ($STEP): $1"
  issue "주간 시험 중단: ${TAG:-태그 미정} — $STEP" "$(printf 'OAI 태그: %s\n단계: %s\n이유: %s\n\n자세한 기록은 서버의 .weekly/weekly.log' "${TAG:-?}" "$STEP" "$1")"
  exit 1
}
log "=== 주간 시험 시작 (그룹: $SEL_GROUPS)"

STEP="다른 시험 확인"
if pgrep -f 'nr-(soft|uesoft)modem' >/dev/null; then stop "OAI 프로세스가 돌고 있음 (다른 시험 중이거나 남은 프로세스)"; fi

STEP="태그 확인"
[[ -d $OAI/.git ]] || stop "주간 시험용 OAI 작업 트리 없음 (WEEKLY_OAI_DIR)"
ugit -C "$OAI" fetch --tags --quiet origin || stop "git fetch 실패"
[[ -n $TAG ]] || TAG=$(ugit -C "$OAI" tag -l '20[0-9][0-9].w[0-9][0-9]' | sort -V | tail -1)
[[ -n $TAG ]] || stop "YYYY.wNN 형식의 태그를 찾지 못함"
LAST=$(cat "$WEEKLY_DIR/last_tag" 2>/dev/null || true)
if [[ $TAG == "$LAST" ]] && (( ! FORCE )); then log "새 태그 없음 ($TAG) → 이번 주는 건너뜀"; exit 0; fi
log "태그: $TAG (지난번: ${LAST:-없음})"
W=$WEEKLY_DIR/$TAG; as_user mkdir -p "$W"

STEP="OAI checkout"
# 지금 트리에 들어 있을 수 있는 훅 빼기: 이 태그의 사본(다시 돌릴 때) → 지난번 사본 → 저장소 (들어 있지 않은 것은 그대로)
for hs in "$WEEKLY_DIR/$TAG/suite" ${LAST:+"$WEEKLY_DIR/$LAST/suite"} "$REPO"; do
  [[ -x $hs/common/oai_hooks.sh ]] && OAI_DIR=$OAI BUILD_DIR=$BLD "$hs/common/oai_hooks.sh" revert all >>"$W/checkout.log" 2>&1
done
dirty=$(ugit -C "$OAI" status --porcelain --untracked-files=no | head -5)
[[ -z $dirty ]] || stop "OAI 작업 트리에 커밋 안 된 수정이 남아 있음 (지우지 않고 멈춤): $(awk '{print $2}' <<<"$dirty" | paste -sd' ')"
ugit -C "$OAI" checkout --quiet --detach "$TAG" || stop "checkout 실패"
COMMIT_ID=$(ugit -C "$OAI" rev-parse HEAD)

STEP="시험 묶음 사본"
S=$W/suite
if [[ ! -d $S ]]; then ugit -C "$REPO" worktree add --quiet --detach "$S" HEAD >>"$W/checkout.log" 2>&1 || stop "git worktree add 실패"; fi
SUITE_REV=$(ugit -C "$S" rev-parse --short HEAD)
mapfile -t HOOKS < <(for p in "$S"/*/*_*.patch; do head -1 "$p" | grep -qE '^# [a-z0-9]+-hook' && ! grep -q '^# kind: fix' "$p" && echo "$p"; done)
log "시험 묶음 $SUITE_REV, 훅 ${#HOOKS[@]}개: $(for p in "${HOOKS[@]}"; do basename "$p" .patch; done | paste -sd' ')"

STEP="훅 포팅"
bad=()
for p in "${HOOKS[@]}"; do
  OAI_DIR=$OAI BUILD_DIR=$BLD "$S/common/oai_hooks.sh" port "$p" --write >>"$W/port.log" 2>&1 || bad+=("$(basename "$p" .patch)")
done
(( ${#bad[@]} == 0 )) || stop "자동으로 해결되지 않은 충돌: ${bad[*]} → 사본의 <그룹>/.port_work/ 를 고친 뒤 sudo common/weekly.sh --force"

STEP="훅 넣기"
OAI_DIR=$OAI BUILD_DIR=$BLD "$S/common/oai_hooks.sh" apply "${HOOKS[@]}" >>"$W/port.log" 2>&1 || stop "훅 넣기 실패"

build() {  # build <기록 파일> [새로 만들어져야 할 실행 파일...] (기본: 둘 다) — root로 빌드하고 결과를 사용자에게 돌려줌 (웹 화면의 빌드와 같은 방식: 기존 CMakeCache의 CPM 캐시 경로가 root 기준)
  local t0 rc nj=""; t0=$(date +%s); (( WEEKLY_NINJA )) && nj="--ninja"
  log "빌드 시작"
  (cd "$OAI/cmake_targets" && ./build_oai $nj --gNB --nrUE -w SIMU) >"$1" 2>&1; rc=$?
  chown -R "$WEEKLY_USER": "$OAI/cmake_targets/ran_build" 2>/dev/null
  (( rc == 0 )) || { echo "build_oai 실패"; return 1; }
  local bins=("${@:2}"); (( ${#bins[@]} )) || bins=(nr-softmodem nr-uesoftmodem)
  for b in "${bins[@]}"; do [[ $(stat -c %Y "$BLD/$b" 2>/dev/null || echo 0) -ge $t0 ]] || { echo "빌드 뒤에도 $b 가 새로 만들어지지 않음"; return 1; }; done
  log "빌드 끝 ($(( ($(date +%s) - t0) / 60 ))분)"
}
STEP="OAI 빌드"
build "$W/build.log" >"$W/build.why" || stop "$(tail -1 "$W/build.why")"

STEP="코어망"   # 이미 올라가 있으면 그대로 쓰고 끝나도 그대로 둠, 이 실행이 올렸으면 끝날 때(중단 포함) 내림
cn5g() { OAI_DIR=$OAI BUILD_DIR=$BLD "$S/baseline/baseline_test.sh" cn5g "$1" >>"$W/cn5g.log" 2>&1; }
if OAI_DIR=$OAI BUILD_DIR=$BLD "$S/baseline/baseline_test.sh" cn5g status 2>&1 | tee -a "$W/cn5g.log" | grep -q '상태: 준비됨'; then
  log "코어망: 이미 올라가 있음 → 그대로 쓰고 끝나도 그대로 둠"
else
  cn5g up || stop "코어망 up 실패"
  CN_UP=1; trap '(( CN_UP )) && { cn5g down && log "코어망 내림 (이 실행이 올린 것)" || log "[경고] 코어망 내리기 실패"; }' EXIT
  log "코어망 올림 (끝나면 내림)"
fi

rn_fix() {  # RN 앞: 수정 패치(WEEKLY_RN_FIX)를 이 태그에 맞추고 넣은 뒤 다시 빌드. 실패하면 이유를 출력하고 1
  local p n bad=() use=() o
  for n in $WEEKLY_RN_FIX; do
    p=$(ls "$S"/*/"$n.patch" 2>/dev/null | head -1); [[ -n $p ]] || { bad+=("$n(없음)"); continue; }
    o=$(OAI_DIR=$OAI BUILD_DIR=$BLD "$S/common/oai_hooks.sh" port "$p" --write 2>&1); echo "$o" >>"$W/port.log"
    if grep -q -e '맞출 필요 없음' -e 'HEAD에 이미 반영됨' <<<"$o"; then RN_UPSTREAM+=("$n"); continue; fi   # upstream에 들어감 → 넣지 않음
    grep -q -e '^바꿔 씀' -e '옮길 필요 없음' -e '보관해 둔' <<<"$o" && use+=("$p") || bad+=("$n")
  done
  (( ${#bad[@]} == 0 )) || { echo "수정 패치 포팅 충돌: ${bad[*]}"; return 1; }
  (( ${#use[@]} )) || return 0
  OAI_DIR=$OAI BUILD_DIR=$BLD "$S/common/oai_hooks.sh" apply "${use[@]}" >>"$W/port.log" 2>&1 || { echo "수정 패치 넣기 실패"; return 1; }
  RN_APPLIED=("${use[@]##*/}"); RN_APPLIED=("${RN_APPLIED[@]%.patch}")
  log "RN용 수정 패치 넣음: ${RN_APPLIED[*]}"
  local bins; bins=$(for p in "${use[@]}"; do sed -n 's/^# bins: *//p' "$p" | head -1; done | tr ' ' '\n' | grep . | sort -u)   # 수정 패치가 고치는 실행 파일만 확인 (gNB만 고치면 UE는 다시 링크되지 않음)
  build "$W/build_rn.log" $bins || return 1
}
RN_APPLIED=(); RN_UPSTREAM=()
SEL_GROUPS="$(for g in $SEL_GROUPS; do [[ $g != RN ]] && printf '%s ' "$g"; done)$([[ " $SEL_GROUPS " == *" RN "* ]] && echo RN)"   # RN은 수정 패치를 넣으므로 항상 마지막
ARGS=()
for g in $SEL_GROUPS; do
  STEP="$g 시험"; d=$S/${GDIR[$g]}; sc=$d/${GSCR[$g]}; out=$W/runs/${GDIR[$g]}
  if [[ $g == RN && -n $WEEKLY_RN_FIX ]]; then
    STEP="RN 수정 패치"
    if ! rn_fix >"$W/rn_fix.why" 2>&1; then
      why=$(tail -1 "$W/rn_fix.why"); log "RN: $why → 시험 안 함"; FAILS+=("RN $why"); ARGS+=("RN=fix"); continue
    fi
    STEP="RN 시험"
  fi
  as_user mkdir -p "$out"
  export OAI_DIR=$OAI BUILD_DIR=$BLD OUT_ROOT=$out UPLOAD_BUNDLE=0
  (cd "$d" && "$sc" check) >"$W/check_$g.log" 2>&1   # 종료 코드는 쓰지 않음 (MISSING·FAIL·ERROR 줄로 판단)
  if grep -qE '^(MISSING|FAIL|ERROR)([[:space:]]|$)' "$W/check_$g.log"; then
    log "$g: 점검 통과 못 함 → 시험 안 함"; FAILS+=("$g 점검(check) 통과 못 함"); ARGS+=("$g=check"); continue
  fi
  log "$g: 시험 시작"; t0=$(date +%s)
  # 전체 출력은 run_<그룹>.log, 회차 시작·중간 분석 끝·회차 종료만 weekly.log에도 (status로 보거나 tail -f)
  (cd "$d" && "$sc" run) 2>&1 | tee "$W/run_$g.log" \
    | grep --line-buffered -E '^[0-9:]{8} (=== |== [a-z]+[0-9]+[a-z]? \(|p[0-9a-z]+ 회차 중간 분석 끝|회차 종료|반복 종료|\[s[0-9]+\] UE 기동)' \
    | while IFS= read -r l; do log "  $g ${l#* }"; done
  rc=${PIPESTATUS[0]}
  rd=$(latest_run "$out")
  if [[ -z $rd ]]; then
    log "$g: 판정표 없음 (종료 코드 $rc)"; FAILS+=("$g 시험 중단 (판정표 없음)"); ARGS+=("$g=run"); continue
  fi
  (( rc == 0 )) || FAILS+=("$g 스크립트 종료 코드 $rc (판정표는 있음)")
  log "$g: 끝 ($(( ($(date +%s) - t0) / 60 ))분) $(grep -m1 '^Total' "$(summ "$rd")")"
  ARGS+=("$g=$rd")
done
unset OAI_DIR BUILD_DIR OUT_ROOT UPLOAD_BUNDLE

STEP="결과 정리"
printf 'RN_FIX_USED=%q\nRN_FIX_UP=%q\n' "${RN_APPLIED[*]}" "${RN_UPSTREAM[*]}" >"$W/rn_fix.env"
RN_FIX_USED="${RN_APPLIED[*]}" RN_FIX_UP="${RN_UPSTREAM[*]}" py_results "$W/results.json" "$TAG" "$COMMIT_ID" "$SUITE_REV" "${ARGS[@]}" || stop "판정표 읽기 실패"
py_block "$W/results.json" "$WEEKLY_DIR/last_results.json" >"$W/readme_block.md"
mapfile -t REG < <(py_regress "$W/results.json" "$WEEKLY_DIR/last_results.json")
cat "$W/readme_block.md" | tee -a "$LOG"

STEP="README 커밋"
if (( COMMIT )); then
  if [[ -n $(ugit -C "$REPO" status --porcelain -- README.md) ]]; then
    FAILS+=("README.md에 커밋 안 된 수정이 있어 갱신하지 않음")
  else
    readme_put "$W/readme_block.md"; chown "$WEEKLY_USER": "$REPO/README.md"
    if ugit -C "$REPO" commit --quiet -m "주간 시험 결과: OAI $TAG" -- README.md >>"$LOG" 2>&1; then
      log "커밋: $(ugit -C "$REPO" log -1 --format='%h %s')"
      if (( PUSH )); then
        ssh_cmd=""; [[ -n $WEEKLY_SSH_KEY ]] && ssh_cmd="ssh -i $WEEKLY_SSH_KEY -o IdentitiesOnly=yes"
        as_user env ${ssh_cmd:+GIT_SSH_COMMAND="$ssh_cmd"} git -C "$REPO" push --quiet origin HEAD >>"$LOG" 2>&1 && log "push 완료" || FAILS+=("push 실패")
      fi
    else FAILS+=("README 커밋 실패"); fi
  fi
fi
if [[ $SEL_GROUPS == "BL RC NT RN" ]] && (( COMMIT )); then   # 일부 그룹·시험용(--no-commit) 실행은 다음 비교의 기준을 바꾸지 않음
  cp "$W/results.json" "$WEEKLY_DIR/last_results.json"; echo "$TAG" >"$WEEKLY_DIR/last_tag"
  chown "$WEEKLY_USER": "$WEEKLY_DIR/last_results.json" "$WEEKLY_DIR/last_tag"
else log "일부 그룹이거나 --no-commit → 다음 비교의 기준(last_results)은 그대로 둠"; fi

if (( ${#FAILS[@]} + ${#REG[@]} )); then
  body="OAI 태그: $TAG ($COMMIT_ID)"$'\n'"시험 묶음: $SUITE_REV"$'\n'
  (( ${#FAILS[@]} )) && body+=$'\n'"실패"$'\n'"$(printf -- '- %s\n' "${FAILS[@]}")"$'\n'
  (( ${#REG[@]} )) && body+=$'\n'"지난 결과에서 Pass였는데 이번에 Pass가 아닌 TC"$'\n'"$(printf -- '- %s\n' "${REG[@]}")"$'\n'
  body+=$'\n'"$(cat "$W/readme_block.md" | sed '/^<!--/d')"
  issue "주간 시험: $TAG — 실패 ${#FAILS[@]}건, Pass에서 바뀐 TC ${#REG[@]}개" "$body"
fi
chown "$WEEKLY_USER": "$W"/*.json "$W"/*.md "$W"/*.env "$W"/*.log "$W"/*.why 2>/dev/null   # results 명령(sudo 없이)이 다시 쓸 수 있게
log "=== 주간 시험 끝: $TAG (실패 ${#FAILS[@]}건, Pass에서 바뀐 TC ${#REG[@]}개)"
