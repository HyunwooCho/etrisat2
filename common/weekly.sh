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
#        common/weekly.sh readme <태그> [<비교 태그>]  그 태그의 결과로 README 결과표·results/를 다시 씀 (커밋은 하지 않음)
#                                          비교 태그를 주면 표 아래 "달라진 TC"를 그 태그의 결과와 비교 (기본: 지금 기준 last_results)
#        common/weekly.sh status           돌고 있는지, 지금 단계, 시험 중인 그룹의 회차와 마지막 몇 줄 (sudo 없이, 아무것도 바꾸지 않음)
#        (진행 기록은 .weekly/weekly.log: 단계마다 한 줄 + 시험 중 각 그룹의 회차 시작·중간 분석 끝, BL은 반복 [c01]·[s01] 시작)
#
#   옵션  --force        지난번과 같은 태그여도 다시 실행 (포팅 충돌을 손으로 푼 뒤 다시 돌릴 때)
#         --tag <태그>   최신 태그 대신 이 태그 (예: 2026.w49)
#         --groups "RC NT"  일부 그룹만 (기본: BL RC NT RN)
#         --revert c1951bb2a5[,…]  checkout한 태그에서 이 커밋(병합이면 -m 1)을 되돌린 커밋을 만들어 시험 (결함 원인 확정용, 결과는 .weekly/<태그>-r<커밋>/)
#         --repeat 3     그룹마다 시험을 이 횟수만큼 되풀이 (드물게 나오는 현상 세기, 판정표는 마지막 것)
#         --phases "NT:n3 RN:r3,r4"  그룹별로 일부 회차만 (결함 범위 좁히기용, 판정표는 그 회차 TC만). 커밋·비교 기준은 바꾸지 않음
#         --no-push      커밋만 하고 push하지 않음        --no-commit  README를 고치지도 커밋하지도 않음
#         --no-issue     실패해도 GitHub issue를 만들지 않음 (기록에만 남김)
#         --keep-raw     이 실행의 원본(.raw·pcap·.T.txt)을 남김: 결과 디렉터리마다 KEEP 파일을 만들어 뒤의 정리에서도 빠짐 (pcap으로 확인할 때)
#
# 하는 일 (한 단계라도 실패하면 거기서 멈추고 issue, 그룹 시험 실패는 그 그룹만 실패로 적고 다음 그룹 계속)
#   1. OAI 작업 트리(WEEKLY_OAI_DIR, 기본 ~/openairinterface5g_new)에서 git fetch --tags → 최신 YYYY.wNN 태그
#      지난번에 시험한 태그와 같으면 건너뜀 (--force로 다시)
#   2. 지난주 훅을 빼고, 커밋 안 된 수정이 남아 있지 않은지 확인한 뒤 그 태그로 checkout (남아 있으면 지우지 않고 멈춤)
#   3. 시험 묶음 사본: 저장소 HEAD를 .weekly/<태그>/suite 에 git worktree로 (git이 무시하는 곳)
#      → 저장소의 patch 파일(w37 판)은 건드리지 않고, 훅 포팅은 이 사본에서만 (oai_hooks.sh port --write)
#      포팅 충돌이 저절로 해결되지 않으면 멈춤: 사본의 <그룹>/.port_work/ 를 고친 뒤 --force로 다시
#   4. 그룹마다 그 그룹의 훅·수정 패치만 넣고 OAI 빌드 (build_oai --gNB --nrUE -w SIMU, ninja라 바뀐 파일만)
#   5. 코어망: 내려가 있으면 올리고 끝날 때(중단 포함) 내림, 이미 올라가 있으면 그대로 둠
#      그룹마다 check → run (결과는 .weekly/<태그>/runs/<그룹>/)
#   6. common/readme_results.py로 README 결과표(<!-- results:start --> ~ end)와 results/*_dash.json(Pages 대시보드)을 갱신,
#      표 아래에 지난 결과와 달라진 TC·시험 조건을 적고 README.md·results/를 커밋·push
#   7. 실패(빌드·포팅 충돌·check·스크립트 오류) 또는 지난 결과에서 Pass였던 TC가 Pass가 아니면 GitHub issue
#   8. 원본 정리: 범위 좁히기용 실행(--phases·--repeat·--revert)은 끝나면 이 실행의 원본(.raw·pcap·.T.txt)을 지움 (--keep-raw면 남김).
#      전체 실행은 최근 WEEKLY_KEEP_RAW주 밖의 .weekly/<태그>와 그룹마다 최근 WEEKLY_KEEP_MANUAL개 밖의 손 실행에서 원본만 지움
#      (로그·판정표·대시보드 데이터·obs/는 남김, 디렉터리에 KEEP 파일이 있으면 건드리지 않음, 지운 것은 weekly.log에)
#   README와 issue에는 태그·커밋·TC 판정만 쓴다 (이 기계의 경로·호스트 이름은 쓰지 않음: 공개 저장소)
#
# 설정 (환경 변수, 또는 저장소 맨 위 weekly.env — *.env는 git이 무시)
#   WEEKLY_OAI_DIR  주간 시험용 OAI 작업 트리 (손으로 작업하는 트리와 따로)   WEEKLY_DIR  기록 위치 (기본 <저장소>/.weekly)
#   WEEKLY_USER     git·빌드를 할 사용자 (기본 sudo를 부른 사용자, 없으면 저장소 소유자)
#   WEEKLY_SSH_KEY  push에 쓸 배포 키 (비우면 사용자의 기본 ssh 설정)          WEEKLY_GH_REPO  issue를 만들 저장소 (기본 origin에서)
#   WEEKLY_NINJA    1이면 build_oai --ninja (기본: ninja가 있으면 1)
#   WEEKLY_KEEP_RAW 원본을 남길 최근 주간 실행 수 (기본 2)   WEEKLY_KEEP_MANUAL 손 실행에서 원본을 남길 최근 실행 수 (기본 3)
#   WEEKLY_SET_BL·_RC·_NT·_RN  그룹별로 넣을 훅·수정 패치 이름 (기본: BL·RC·NT는 그 그룹 폴더의 훅, RN은 아래)
#
# 시험 조건: 그룹마다 그 그룹에 필요한 것만 넣고 다시 빌드 (다른 그룹의 훅이 섞이지 않게)
#   BL 그룹 폴더의 훅(지금은 없음) · RC redcap/의 훅 · NT ntn/의 훅 — 수정 패치 없이 (upstream에 고쳐졌는지 확인)
#   RN rc_redcap·ntn_rfsimorbit 훅 + rc_fix_smallsn_pdcp·rc_fix_smallsn_rlc·ntn_fix_ulcfg_ring·ntn_fix_ulharq_drop 수정 패치 (RedCap over NTN 기능 확인)
#   upstream에 들어간 수정 패치(# upstream:, HEAD에 이미 반영)는 넣지 않고 README에 적음
# =============================================================================
set -uo pipefail
SELF=$(readlink -f "$0"); REPO=$(cd "$(dirname "$SELF")/.." && pwd)
[[ -f $REPO/weekly.env ]] && source "$REPO/weekly.env"
WEEKLY_USER=${WEEKLY_USER:-${SUDO_USER:-$(stat -c %U "$REPO")}}
U_HOME=$(getent passwd "$WEEKLY_USER" | cut -d: -f6)
WEEKLY_OAI_DIR=${WEEKLY_OAI_DIR:-$U_HOME/openairinterface5g_new}
WEEKLY_DIR=${WEEKLY_DIR:-$REPO/.weekly}
WEEKLY_SSH_KEY=${WEEKLY_SSH_KEY:-}
WEEKLY_KEEP_RAW=${WEEKLY_KEEP_RAW:-2}          # 원본(.raw·pcap·.T.txt)을 남길 최근 주간 실행 수 (그보다 오래된 주는 원본만 지움, 로그·판정표는 남김)
WEEKLY_KEEP_MANUAL=${WEEKLY_KEEP_MANUAL:-3}    # 손으로 돌린 실행(<그룹>/runs)에서 원본을 남길 최근 실행 수 (KEEP 파일이 있는 디렉터리는 건드리지 않음)
WEEKLY_NINJA=${WEEKLY_NINJA:-$(command -v ninja >/dev/null && echo 1 || echo 0)}
OAI=$WEEKLY_OAI_DIR; BLD=$OAI/cmake_targets/ran_build/build
declare -A GDIR=([BL]=baseline [RC]=redcap [NT]=ntn [RN]=rc_ntn)
declare -A GSCR=([BL]=baseline_test.sh [RC]=redcap_test.sh [NT]=ntn_test.sh [RN]=rc_ntn_test.sh)

SAVE=0 FORCE=0 TAG="" CMP="" PHASE_SEL="" REVERT="" REPEAT=1 SEL_GROUPS="BL RC NT RN" PUSH=1 COMMIT=1 ISSUE=1 KEEPRAW=0 MODE=run
while (( $# )); do
  case $1 in
    preview) MODE=preview ;;
    status) MODE=status ;;
    install-timer) MODE=install ;;
    remove-timer) MODE=remove ;;
    results) MODE=results; TAG=${2:?results <태그>}; shift ;;
    readme) MODE=readme; TAG=${2:?readme <태그> [<비교 태그>]}; shift; [[ ${2:-} != -* && -n ${2:-} ]] && { CMP=$2; shift; } ;;
    --save) SAVE=1 ;;
    --force) FORCE=1 ;;
    --tag) TAG=${2:?--tag <태그>}; shift ;;
    --groups) SEL_GROUPS=${2:?--groups \"RC NT\"}; shift ;;
    --revert) REVERT=${2:?--revert <커밋>[,<커밋>]}; shift ;;
    --repeat) REPEAT=${2:?--repeat <횟수>}; shift ;;
    --phases) PHASE_SEL=${2:?--phases \"NT:n3 RN:r4\"}; shift ;;
    --no-push) PUSH=0 ;;
    --no-commit) COMMIT=0; PUSH=0 ;;
    --no-issue) ISSUE=0 ;;
    --keep-raw) KEEPRAW=1 ;;
    -h | --help | help) sed -n '3,34p' "$SELF"; exit 0 ;;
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
         cond={}, up={})
cf = os.environ.get('CONDS_FILE')
if cf and os.path.isfile(cf):
    for l in open(cf, encoding='utf-8'):
        k, g, v = (l.rstrip('\n').split('\t') + ['', '', ''])[:3]
        if k in ('cond', 'up'): R[k][g] = v
for it in items:
    g, _, v = it.partition('=')
    if not os.path.isdir(v):
        R['groups'][g] = dict(state=v or 'skip', tc={}); continue
    s = sorted(x for x in glob.glob(os.path.join(v, '*_summary.txt')) if os.path.basename(x) != 'conf_summary.txt')   # conf_summary.txt는 설정 요약
    tc = {}
    for l in (open(s[0], errors='replace').read().splitlines() if s else []):
        m = re.match(r'^([A-Z]{2}-\d+(?:_\d+)?)\s+(Pass|Partial|Fail|Blocked|N/A|Check|Skip|Error|Not run)(?!\S)', l)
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
WHY = dict(check='점검(check) 통과 못 함 → 시험 안 함', run='시험 중단 (판정표 없음)', skip='이번에 돌리지 않음', fix='훅·수정 패치를 넣거나 빌드하지 못해 시험 안 함')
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
        ran = {t: v for t, v in x['tc'].items() if v != 'Not run'}   # 이번에 돌리지 않은 TC(회차 지정)는 비교하지 않음
        ch = [f'{t} {pt.get(t, "없음")} → {v}' for t, v in sorted(ran.items()) if pt.get(t) != v and pt.get(t) != 'Not run']
        d = '같음' if not ch else ', '.join(ch)
    rows.append([g] + [str(n[k]) for k in K] + [d])
o += table(head, rows, right=set(range(1, len(K) + 1)))
C = R.get('cond') or {}
if C: o += ['', '시험 조건: ' + ' · '.join(f"{g} {C[g] or '훅 없음'}" for g in ['BL', 'RC', 'NT', 'RN'] if g in C)]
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
        if v == 'Pass' and x['tc'].get(t) not in ('Pass', 'Not run', None): print(f'{t} Pass → {x["tc"][t]}')   # 이번에 돌리지 않은 TC는 빼고
PY
}
readme_strip() {  # 예전 weekly.sh가 README 맨 앞에 따로 넣던 <!-- weekly:start --> 블록을 지움 (이제는 results 표 아래 설명으로)
  python3 - "$REPO/README.md" <<'PY'
import sys, re
f = sys.argv[1]; s = open(f).read()
t = re.sub(r'<!-- weekly:start -->.*?<!-- weekly:end -->\n*', '', s, count=1, flags=re.S)
if t != s: open(f, 'w').write(t)
PY
}
py_note() {  # py_note <results.json> [<지난 results.json>] → README 결과표 아래 설명 (readme_results.py의 NOTE)
  python3 - "$@" <<'PY'
import json, sys, os
R = json.load(open(sys.argv[1])); P = json.load(open(sys.argv[2])) if len(sys.argv) > 2 and os.path.isfile(sys.argv[2]) else None
WHY = dict(check='점검(check) 통과 못 함', run='시험 중단 (판정표 없음)', fix='훅·수정 패치를 넣거나 빌드하지 못해 시험 안 함')
o = [f"<b>주간 자동 시험</b> OAI {R['tag']} ({R['commit'][:10]}) · {R['date']} · 시험 묶음 {R['suite']}"]
ch = []
for g in ['BL', 'RC', 'NT', 'RN']:
    x = R['groups'].get(g)
    if not x: continue
    if x['state'] != 'ok':
        o.append(f"{g}: {WHY.get(x['state'], x['state'])} → 표의 {g}는 지난 결과 그대로"); continue
    pt = ((P or {}).get('groups', {}).get(g) or {}).get('tc') or {}
    if P and pt:
        ch += [f'{t} {pt.get(t, "없음")} → {v}' for t, v in sorted(x['tc'].items()) if v != 'Not run' and pt.get(t) not in (v, 'Not run')]
if P:
    o.append(f"지난 결과({P['tag']})와 달라진 TC: " + (', '.join(ch) if ch else '없음'))
C, U = R.get('cond') or {}, R.get('up') or {}
if C:   # 그룹별 시험 조건: 그 그룹에 필요한 훅·수정 패치만 넣고 빌드
    fmt = lambda v: '훅 없음' if v in ('', '훅 없음') else '·'.join(f'<code>{x}</code>' for x in v.split())
    o.append('시험 조건 (그룹마다 그 그룹 것만 넣고 빌드): ' + ' · '.join(f'{g} {fmt(C[g])}' for g in ['BL', 'RC', 'NT', 'RN'] if g in C)
             + ''.join(f'. {g}: upstream에 반영되어 넣지 않은 수정 패치 ' + '·'.join(f'<code>{x}</code>' for x in U[g].split()) for g in U))
print('<br>\n'.join(o))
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
    grep -E '^[0-9:]{8} (=== |== [a-z]+[0-9]+[a-z]? \(|\[[a-z][0-9]+\] UE 기동)' "$cur" 2>/dev/null | tail -1 | sed 's/^/지금 회차: /'   # BL은 반복 번호 [c01]·[s01]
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
# systemd는 기본으로 SIGPIPE를 무시하게 해서 자식에 물려줌 → 'zcat … | head' 같은 파이프에서 gzip·grep이
# 조용히 끝나지 않고 "Broken pipe" 오류를 내고 실패 코드로 끝남 (pipefail이면 결과가 달라질 수 있음). 터미널에서 돌릴 때와 같게
IgnoreSIGPIPE=no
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
  args=(); for g in BL RC NT RN; do d=$(latest_run "$W/runs/${GDIR[$g]}"); [[ -n $d ]] && args+=("$g=$d"); done
  rd=$(printf '%s\n' "${args[@]#*=}" | sed -nE 's#.*_(20[0-9]{2})([0-9]{2})([0-9]{2})_([0-9]{2})([0-9]{2})[0-9]{2}$#\1-\2-\3 \4:\5 KST#p' | sort | tail -1)   # 시험한 시각 = 가장 늦은 결과 디렉터리 이름
  t=$(mktemp); RUN_DATE=$rd CONDS_FILE=$W/conds.tsv py_results "$t" "$TAG" "$(git -C "$OAI" rev-parse "$TAG^{commit}" 2>/dev/null || echo '?')" "$(git -C "$W/suite" rev-parse --short HEAD 2>/dev/null || echo '?')" "${args[@]}"
  py_block "$t" "$WEEKLY_DIR/last_results.json"
  if (( SAVE )); then
    if cp "$t" "$W/results.json" && cp "$t" "$WEEKLY_DIR/last_results.json" && echo "$TAG" >"$WEEKLY_DIR/last_tag"; then echo "저장: 다음 비교의 기준 = 위 결과"
    else echo "저장 실패 (위 오류: root 소유 파일이면 sudo chown $(id -un): <파일>)" >&2; rm -f "$t"; exit 1; fi
  fi
  rm -f "$t"; exit 0
fi

if [[ $MODE == readme ]]; then
  W=$WEEKLY_DIR/$TAG; [[ -f $W/results.json ]] || { echo "결과 없음: $W/results.json" >&2; exit 1; }
  base=$WEEKLY_DIR/last_results.json; [[ -n $CMP ]] && base=$WEEKLY_DIR/$CMP/results.json
  picks=(); for g in BL RC NT RN; do d=$(latest_run "$W/runs/${GDIR[$g]}"); [[ -n $d && -f $d/${g,,}_dash.json ]] && picks+=("$d/${g,,}_dash.json"); done
  readme_strip
  VER="$TAG" OAI_TAG="$TAG" OAI_TAG_REV="$(ugit -C "$OAI" rev-parse "$TAG^{commit}" 2>/dev/null)" NOTE="$(py_note "$W/results.json" "$base")" python3 "$REPO/common/readme_results.py" "${picks[@]}" || exit 1
  git -C "$REPO" status --short -- README.md results/; exit 0
fi

if [[ $MODE == preview ]]; then   # 저장소의 각 그룹 최근 결과 디렉터리로 블록만 출력
  args=(); for g in $SEL_GROUPS; do d=$(latest_run "$REPO/${GDIR[$g]}/runs"); args+=("$g=${d:-skip}"); done
  t=$(mktemp); py_results "$t" "$(git -C "$OAI" describe --tags --always 2>/dev/null || echo '?')" "$(git -C "$OAI" rev-parse HEAD 2>/dev/null || echo '?')" "$(git -C "$REPO" rev-parse --short HEAD)" "${args[@]}"
  py_block "$t" "$WEEKLY_DIR/last_results.json"; rm -f "$t"; exit 0
fi

# ---------------------------------------------------------------- 주간 실행
(( EUID == 0 )) || { echo "root로 실행: sudo $0 $*" >&2; exit 1; }
export SUDO_UID SUDO_GID; SUDO_UID=$(id -u "$WEEKLY_USER"); SUDO_GID=$(id -g "$WEEKLY_USER")   # git이 root 실행에서도 이 사용자의 저장소를 읽게 (없으면 'dubious ownership'으로 커밋·수정 파일 기록이 비어 시험 소스가 '수정 파일 0개'가 됨)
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
  (cd "$REPO" && as_user gh issue create --repo "$repo" --title "$1" --body "$2") >>"$LOG" 2>&1 && log "issue 만듦: $1" || log "[경고] issue 만들기 실패: $1"   # gh는 저장소 안에서 불러야 함 (밖이면 'not a git repository')
}
stop() {  # stop <이유> — 이 주의 실행을 멈춤
  log "중단 ($STEP): $1"
  issue "주간 시험 중단: ${TAG:-태그 미정} — $STEP" "$(printf 'OAI 태그: %s\n단계: %s\n이유: %s\n\n자세한 기록은 서버의 .weekly/weekly.log' "${TAG:-?}" "$STEP" "$1")"
  exit 1
}
log "=== 주간 시험 시작 (그룹: $SEL_GROUPS)"
STAMP=$WEEKLY_DIR/.stamp_$$; touch "$STAMP"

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
LABEL=$TAG; [[ -n $REVERT ]] && { LABEL+="-r$(tr ',' '\n' <<<"$REVERT" | cut -c1-10 | paste -sd+)"; COMMIT=0; PUSH=0; }   # 되돌린 시험은 따로, README·비교 기준은 그대로
W=$WEEKLY_DIR/$LABEL; as_user mkdir -p "$W"

STEP="OAI checkout"
# 지금 트리에 들어 있을 수 있는 훅 빼기: 이 태그의 사본(다시 돌릴 때) → 지난번 사본 → 저장소 (들어 있지 않은 것은 그대로)
for hs in "$WEEKLY_DIR/$LABEL/suite" $(ls -dt "$WEEKLY_DIR"/*/suite 2>/dev/null) "$REPO"; do   # 이 실행·최근 실행들의 사본 (되돌린 시험의 사본 포함) → 저장소
  [[ -x $hs/common/oai_hooks.sh ]] && OAI_DIR=$OAI BUILD_DIR=$BLD "$hs/common/oai_hooks.sh" revert all >>"$W/checkout.log" 2>&1
done
dirty=$(ugit -C "$OAI" status --porcelain --untracked-files=no | head -5)
[[ -z $dirty ]] || stop "OAI 작업 트리에 커밋 안 된 수정이 남아 있음 (지우지 않고 멈춤): $(awk '{print $2}' <<<"$dirty" | paste -sd' ')"
ugit -C "$OAI" checkout --quiet --detach "$TAG" || stop "checkout 실패"
for c in ${REVERT//,/ }; do   # 커밋을 하나 만들어 되돌림 → 작업 트리는 깨끗 (다음 실행의 checkout이 그대로 덮음)
  m=(); [[ $(ugit -C "$OAI" rev-list --parents -n1 "$c" | wc -w) -gt 2 ]] && m=(-m 1)
  ugit -C "$OAI" -c user.name=weekly -c user.email=weekly@localhost revert --no-edit "${m[@]}" "$c" >>"$W/checkout.log" 2>&1 \
    || { ugit -C "$OAI" revert --abort >/dev/null 2>&1; stop "되돌리기 실패: $c (충돌)"; }
  log "되돌림: $(ugit -C "$OAI" log -1 --format='%h %s' "$c" | cut -c1-90)"
done
COMMIT_ID=$(ugit -C "$OAI" rev-parse HEAD)

STEP="시험 묶음 사본"
S=$W/suite
if [[ ! -d $S ]]; then ugit -C "$REPO" worktree add --quiet --detach "$S" HEAD >>"$W/checkout.log" 2>&1 || stop "git worktree add 실패"; fi
SUITE_REV=$(ugit -C "$S" rev-parse --short HEAD)
# 그룹별 시험 조건: 그 그룹에 필요한 훅·수정 패치만 넣고 그룹마다 다시 빌드 (다른 그룹의 훅이 섞이지 않게)
#   BL·RC·NT: 그 그룹 폴더의 훅 (수정 패치 없음 → upstream에 고쳐졌는지 확인), RN: rc_redcap·ntn_rfsimorbit 훅 + small SN 수정 패치
grp_hooks() { local p; for p in "$S/$1"/*_*.patch; do [[ -f $p ]] && head -1 "$p" | grep -qE '^# [a-z0-9]+-hook' && ! grep -q '^# kind: fix' "$p" && basename "$p" .patch; done | paste -sd' '; }
declare -A SET=([BL]=${WEEKLY_SET_BL-$(grp_hooks baseline)} [RC]=${WEEKLY_SET_RC-$(grp_hooks redcap)} [NT]=${WEEKLY_SET_NT-$(grp_hooks ntn)}
                [RN]=${WEEKLY_SET_RN-rc_redcap ntn_rfsimorbit rc_fix_smallsn_pdcp rc_fix_smallsn_rlc ntn_fix_ulcfg_ring ntn_fix_ulharq_drop})
patch_of() { ls "$S"/*/"$1.patch" 2>/dev/null | head -1; }
is_fix() { grep -q '^# kind: fix' "$1"; }
for g in $SEL_GROUPS; do log "  $g 조건: ${SET[$g]:-훅 없음}"; done
log "시험 묶음 $SUITE_REV"

STEP="훅·수정 패치 포팅"
declare -A PORTED=() UPSTREAM=() PBAD=()
for n in $(for g in $SEL_GROUPS; do echo ${SET[$g]}; done | tr ' ' '\n' | grep . | sort -u); do
  p=$(patch_of "$n"); [[ -n $p ]] || { PBAD[$n]="없음"; continue; }
  o=$(OAI_DIR=$OAI BUILD_DIR=$BLD "$S/common/oai_hooks.sh" port "$p" --write 2>&1); echo "$o" >>"$W/port.log"
  if is_fix "$p" && grep -q -e '맞출 필요 없음' -e 'HEAD에 이미 반영됨' <<<"$o"; then UPSTREAM[$n]=1; continue; fi   # upstream에 들어간 수정 패치 → 넣지 않음
  grep -q -e '^바꿔 씀' -e '옮길 필요 없음' -e '보관해 둔' -e '맞출 필요 없음' <<<"$o" && PORTED[$n]=$p || PBAD[$n]="충돌"
done
hb=$(for n in "${!PBAD[@]}"; do p=$(patch_of "$n"); [[ -n $p ]] && ! is_fix "$p" && echo "$n"; done | paste -sd' ')
[[ -z $hb ]] || stop "자동으로 해결되지 않은 훅 충돌: $hb → 사본의 <그룹>/.port_work/ 를 고친 뒤 sudo common/weekly.sh --force"

build() {  # build <기록 파일> — root로 빌드하고 결과를 사용자에게 돌려줌 (웹 화면의 빌드와 같은 방식: 기존 CMakeCache의 CPM 캐시 경로가 root 기준)
  local t0 rc nj="" b re=(); t0=$(date +%s); (( WEEKLY_NINJA )) && nj="--ninja"
  (cd "$OAI/cmake_targets" && ./build_oai $nj --gNB --nrUE -w SIMU) >"$1" 2>&1; rc=$?
  chown -R "$WEEKLY_USER": "$OAI/cmake_targets/ran_build" 2>/dev/null
  (( rc == 0 )) || { echo "build_oai 실패"; return 1; }
  for b in nr-softmodem nr-uesoftmodem; do
    [[ -x $BLD/$b ]] || { echo "빌드 뒤에 $b 없음"; return 1; }
    [[ $(stat -c %Y "$BLD/$b") -ge $t0 ]] && re+=("$b")
  done
  log "  빌드 끝 ($(( $(date +%s) - t0 )) s, 다시 링크: ${re[*]:-없음})"
}
use_set() {  # use_set <그룹> — 훅·수정 패치를 모두 빼고 그 그룹 것만 넣은 뒤 빌드. 실패하면 이유를 출력하고 1
  local g=$1 n paths=() names=() skip=()
  for n in ${SET[$g]}; do
    if [[ -n ${UPSTREAM[$n]:-} ]]; then skip+=("$n"); continue; fi
    [[ -n ${PORTED[$n]:-} ]] || { echo "수정 패치 포팅 실패: $n (${PBAD[$n]:-?})"; return 1; }
    paths+=("${PORTED[$n]}"); names+=("$n")
  done
  OAI_DIR=$OAI BUILD_DIR=$BLD "$S/common/oai_hooks.sh" revert all >>"$W/port.log" 2>&1
  if (( ${#paths[@]} )); then OAI_DIR=$OAI BUILD_DIR=$BLD "$S/common/oai_hooks.sh" apply "${paths[@]}" >>"$W/port.log" 2>&1 || { echo "훅·수정 패치 넣기 실패"; return 1; }; fi
  COND[$g]=${names[*]:-훅 없음}; [[ ${#skip[@]} -gt 0 ]] && UPC[$g]=${skip[*]}
  log "$g: ${COND[$g]} 넣고 빌드"
  build "$W/build_$g.log" || return 1
}
declare -A COND=() UPC=()

STEP="코어망"   # 이미 올라가 있으면 그대로 쓰고 끝나도 그대로 둠, 이 실행이 올렸으면 끝날 때(중단 포함) 내림
cn5g() { OAI_DIR=$OAI BUILD_DIR=$BLD "$S/baseline/baseline_test.sh" cn5g "$1" >>"$W/cn5g.log" 2>&1; }
if OAI_DIR=$OAI BUILD_DIR=$BLD "$S/baseline/baseline_test.sh" cn5g status 2>&1 | tee -a "$W/cn5g.log" | grep -q '상태: 준비됨'; then
  log "코어망: 이미 올라가 있음 → 그대로 쓰고 끝나도 그대로 둠"
else
  cn5g up || stop "코어망 up 실패"
  CN_UP=1; trap '(( CN_UP )) && { cn5g down && log "코어망 내림 (이 실행이 올린 것)" || log "[경고] 코어망 내리기 실패"; }' EXIT
  log "코어망 올림 (끝나면 내림)"
fi

declare -A GPH=()
for x in $PHASE_SEL; do GPH[${x%%:*}]=${x#*:}; GPH[${x%%:*}]=${GPH[${x%%:*}]//,/ }; done
[[ -n $PHASE_SEL ]] && { COMMIT=0; PUSH=0; log "회차 지정: $PHASE_SEL → README·비교 기준은 바꾸지 않음"; }
ARGS=()
for g in $SEL_GROUPS; do
  STEP="$g 시험"; d=$S/${GDIR[$g]}; sc=$d/${GSCR[$g]}; out=$W/runs/${GDIR[$g]}
  STEP="$g 훅·빌드"
  if ! use_set "$g" >"$W/use_$g.why" 2>&1; then
    why=$(tail -1 "$W/use_$g.why"); log "$g: $why → 시험 안 함"; FAILS+=("$g $why"); ARGS+=("$g=fix"); continue
  fi
  STEP="$g 시험"
  as_user mkdir -p "$out"
  export OAI_DIR=$OAI BUILD_DIR=$BLD OUT_ROOT=$out UPLOAD_BUNDLE=0
  (cd "$d" && "$sc" check) >"$W/check_$g.log" 2>&1   # 종료 코드는 쓰지 않음 (MISSING·FAIL·ERROR 줄로 판단)
  if grep -qE '^(MISSING|FAIL|ERROR)([[:space:]]|$)' "$W/check_$g.log"; then
    log "$g: 점검 통과 못 함 → 시험 안 함"; FAILS+=("$g 점검(check) 통과 못 함"); ARGS+=("$g=check"); continue
  fi
  t0=$(date +%s)
  for (( k = 1; k <= REPEAT; k++ )); do
    log "$g: 시험 시작${GPH[$g]:+ (회차 ${GPH[$g]})}$( (( REPEAT > 1 )) && echo " [$k/$REPEAT]")"
    # 전체 출력은 run_<그룹>.log, 회차 시작·중간 분석 끝·회차 종료만 weekly.log에도 (status로 보거나 tail -f)
    # shellcheck disable=SC2086
    (cd "$d" && "$sc" run ${GPH[$g]:-}) 2>&1 | tee "$W/run_$g$( (( REPEAT > 1 )) && echo "_$k").log" \
      | grep --line-buffered -E '^[0-9:]{8} (=== |== [a-z]+[0-9]+[a-z]? \(|[a-z]+[0-9]+[a-z]* 회차 중간 분석 끝|회차 종료|반복 종료|\[[a-z][0-9]+\] UE 기동)' \
      | while IFS= read -r l; do log "  $g ${l#* }"; done
    rc=${PIPESTATUS[0]}
  done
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
{ for g in "${!COND[@]}"; do printf 'cond\t%s\t%s\n' "$g" "${COND[$g]}"; done
  for g in "${!UPC[@]}"; do printf 'up\t%s\t%s\n' "$g" "${UPC[$g]}"; done; } >"$W/conds.tsv"   # 그룹별 시험 조건 (README 표 아래 설명, readme 명령이 다시 읽음)
CONDS_FILE=$W/conds.tsv py_results "$W/results.json" "$LABEL" "$COMMIT_ID" "$SUITE_REV" "${ARGS[@]}" || stop "판정표 읽기 실패"
py_block "$W/results.json" "$WEEKLY_DIR/last_results.json" >"$W/readme_block.md"
mapfile -t REG < <(py_regress "$W/results.json" "$WEEKLY_DIR/last_results.json")
cat "$W/readme_block.md" | tee -a "$LOG"

STEP="README 커밋"
if (( COMMIT )); then
  picks=(); for a in "${ARGS[@]}"; do g=${a%%=*}; rd=${a#*=}; [[ -f $rd/${g,,}_dash.json ]] && picks+=("$rd/${g,,}_dash.json"); done
  if [[ -n $(ugit -C "$REPO" status --porcelain -- README.md results/) ]]; then
    FAILS+=("README.md·results/에 커밋 안 된 수정이 있어 갱신하지 않음")
  elif (( ${#picks[@]} == 0 )); then
    FAILS+=("대시보드 데이터(*_dash.json)가 하나도 없어 README를 갱신하지 않음")
  else
    # 결과표는 common/readme_results.py가 씀 (README의 results 표 + results/*_dash.json → Pages 대시보드). 비교·시험 조건은 표 아래 NOTE로
    readme_strip
    as_user env VER="$TAG" OAI_TAG="$TAG" OAI_TAG_REV="$COMMIT_ID" NOTE="$(py_note "$W/results.json" "$WEEKLY_DIR/last_results.json")" python3 "$REPO/common/readme_results.py" "${picks[@]}" >>"$LOG" 2>&1 \
      || FAILS+=("readme_results.py 실패")
    ugit -C "$REPO" add README.md results/ >>"$LOG" 2>&1
    if ugit -C "$REPO" commit --quiet -m "주간 시험 결과: OAI $TAG" -- README.md results/ >>"$LOG" 2>&1; then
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
  issue "주간 시험: $LABEL — 실패 ${#FAILS[@]}건, Pass에서 바뀐 TC ${#REG[@]}개" "$body"
fi
RAWPAT=( \( -name '*.raw' -o -name '*.pcap' -o -name '*.pcapng' -o -name '*.T.txt' \) )
strip_raw() {  # [NEWER=표지] strip_raw <이유> <디렉터리…> (NEWER면 그 뒤에 생긴 파일만) — 원본만 지우고 크기를 기록 (KEEP 파일이 있는 디렉터리는 건너뜀)
  local why=$1 d sz; shift; local extra=(); [[ ${NEWER:-} ]] && extra=(-newer "$NEWER")
  for d in "$@"; do
    [[ -d $d ]] || continue
    [[ -e $d/KEEP ]] && { log "  원본 정리 건너뜀 (KEEP): ${d#$REPO/}"; continue; }
    sz=$(find "$d" "${RAWPAT[@]}" "${extra[@]}" -print0 2>/dev/null | du -ch --files0-from=- 2>/dev/null | tail -1 | cut -f1)
    [[ -z $sz || $sz == 0 ]] && continue
    find "$d" "${RAWPAT[@]}" "${extra[@]}" -delete 2>/dev/null && log "  원본 정리 ($why): ${d#$REPO/} $sz"
  done
}
rundirs() { local x; for x; do ls -d "$x"/runs/*/*_2*/ 2>/dev/null | sed 's#/$##'; done; }   # .weekly/<태그> → 그 안의 결과 디렉터리들 (KEEP을 디렉터리마다 보려고)
STEP="원본 정리"
if (( KEEPRAW )); then   # 이 실행이 만든 결과 디렉터리(표지 뒤에 바뀐 것)에 KEEP: 아래 정리와 다음 실행들의 정리에서 빠짐
  for d in $(rundirs "$W"); do
    [[ $d -nt $STAMP ]] || continue
    touch "$d/KEEP"; chown "$WEEKLY_USER": "$d/KEEP" 2>/dev/null
    log "  원본 남김 (--keep-raw, KEEP 표시): ${d#$REPO/}"
  done
fi
if [[ -n $PHASE_SEL || -n $REVERT ]] || (( REPEAT > 1 )); then
  mapfile -t RD < <(rundirs "$W"); NEWER=$STAMP strip_raw "범위 좁히기용, 숫자는 로그로" "${RD[@]}"
else
  mapfile -t OLDW < <(ls -d "$WEEKLY_DIR"/20*/ 2>/dev/null | sed 's#/$##' | grep -vE -- '-r[0-9a-f]' | sort -V | head -n -"$WEEKLY_KEEP_RAW")
  mapfile -t BISW < <(ls -d "$WEEKLY_DIR"/20*-r*/ 2>/dev/null | sed 's#/$##')
  mapfile -t RD < <(rundirs "${OLDW[@]}" "${BISW[@]}"); strip_raw "최근 ${WEEKLY_KEEP_RAW}주 밖" "${RD[@]}"
  for g in BL RC NT RN; do
    mapfile -t OLDM < <(ls -d "$REPO/${GDIR[$g]}"/runs/*_2*/ 2>/dev/null | sed 's#/$##' | sort | head -n -"$WEEKLY_KEEP_MANUAL")
    strip_raw "손 실행 최근 ${WEEKLY_KEEP_MANUAL}개 밖" "${OLDM[@]}"
  done
fi
rm -f "$STAMP"
chown "$WEEKLY_USER": "$W"/*.json "$W"/*.md "$W"/*.env "$W"/*.log "$W"/*.why 2>/dev/null   # results 명령(sudo 없이)이 다시 쓸 수 있게
log "=== 주간 시험 끝: $LABEL (실패 ${#FAILS[@]}건, Pass에서 바뀐 TC ${#REG[@]}개)"
