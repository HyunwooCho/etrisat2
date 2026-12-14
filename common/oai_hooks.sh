#!/bin/bash
# =============================================================================
# oai_hooks.sh — 시험용 훅 패치를 OAI 작업 트리에 넣고 뺀다 (커밋하지 않음). 모든 시험 그룹이 함께 쓰는 도구 하나
#   위치: ~/etrisat2/common/oai_hooks.sh.  훅 패치는 각 그룹 폴더에 둔다 (ntn/ntn_*.patch, redcap/rc_*.patch, rc_ntn/rn_*.patch …)
#   찾는 곳: 이 폴더의 상위(~/etrisat2, HOOK_ROOT로 바꿈) 바로 아래 폴더들 + HOOK_EXTRA_DIRS(dir1:dir2)
#   그룹 = 패치 파일 이름의 접두사 (ntn_t430.patch → 그룹 ntn, 이름 t430)
#
#   oai_hooks.sh [-g 그룹] list                       훅 패치 목록 (그룹, 이름, 제목, 실행 파일, 환경 변수)
#   oai_hooks.sh [-g 그룹] apply  <이름...|all>       보호 훅 설치 → 넣기 (이미 들어간 hunk는 그대로)
#   oai_hooks.sh [-g 그룹] revert [이름...|all]       빼기 → 넣기 전 소스와 바이트 단위로 같아짐 (생략하면 전부)
#   oai_hooks.sh [-g 그룹] status [-q] [이름...]      소스·실행 파일에 들어 있는지, 다시 빌드해야 하는지 (생략하면 전부)
#                                                    -q: 패치마다 한 줄 "<이름> src=… bin=… build=…"
#   oai_hooks.sh hooks | unhooks                     보호 훅(pre-commit·pre-push)만 설치 / 제거 (표지 줄이 남아 있으면 제거 거부)
#
#   -g: 그룹 하나만 (예: -g rc, 쉼표로 여럿 -g ntn,rc). 그룹을 하나로 정하면 출력의 이름에 그룹을 붙이지 않음
#   이름: t430 (모든 그룹에서 하나뿐일 때), ntn:t430 또는 ntn_t430 (그룹 지정), 패치 파일 경로
#   각 그룹 폴더의 <그룹>_hooks.sh(ntn_hooks.sh, rc_hooks.sh …)는 "-g <그룹>"을 붙여 이 도구를 부르는 바로가기
#   예) oai_hooks.sh status      oai_hooks.sh -g rc apply all      ./ntn_hooks.sh apply t430 pdcp      oai_hooks.sh revert
#   status 종료 코드: 0 모두 적용됨, 1 모두 적용 안 됨, 2 섞임·일부만·다른 형식, 3 판단 불가
#   src = applied | none | partial | foreign(패치와 다른 표지 줄: 넣은 뒤 고쳤거나 이전 형식) | unknown(대상 파일 없음)
#   bin = applied | none | partial | nobin(실행 파일 없음) | unknown,  build = ok | needed | nobin | unknown
#   넣거나 뺀 뒤에는 OAI를 다시 빌드해야 실행 파일에 반영된다 (apply·revert가 빌드 명령을 알려 줌)
#   OAI_DIR(기본 ~/openairinterface5g)·BUILD_DIR 환경 변수. sudo로 실행하면 원래 사용자로 다시 실행한다
#
# 훅 패치 형식 — 새 훅은 그룹 폴더에 패치 파일 하나를 더하면 됨 (새 그룹은 새 폴더 + 새 접두사)
#   - 이름 <그룹>_<이름>.patch. 첫 줄이 "# <그룹>-hook"(예: # ntn-hook, # rc-hook)인 파일만 훅으로 읽음 (머리말은 git apply가 무시)
#   - 머리말 "# title: …", "# bins: nr-softmodem nr-uesoftmodem"(훅이 들어가는 실행 파일), "# env: …"(설명, 여러 줄 가능)
#     "# mark: REDCAP-DIAG"(표지, 없으면 그룹 기본: ntn → NTN-DIAG, rc → REDCAP-DIAG, 그 밖 → <그룹 대문자>-DIAG)
#     "# binstr: <문자열>"(실행 파일 판정용, 여러 줄 가능)
#   - 본문은 보통의 unified diff (git diff로 만들면 됨). 더하는 줄은 모두 표지(…-DIAG)를 가져야 함 (아니면 apply 거부)
#   - 수정 패치: 머리말 "# kind: fix" + 이름 <그룹>_fix_<이름>.patch + 표지 "# mark: RCFIX-DIAG"(NTFIX-DIAG …), "# base: <커밋>"
#       extract           지금 OAI 작업 트리의 직접 수정(표지 없는 줄)을 항목(hook_meta.py KNOWN_FIX)별 수정 패치로 저장
#       port <이름|all>   다른 OAI 버전에서 만든 패치(훅도)를 지금 HEAD에 맞게 다시 만듦 (세 갈래 병합, 충돌은 .port_work/에)
#                         --write: 바로 바꿔 씀(예전 것은 .port_backup/), --base=<커밋>: 머리말 base가 없을 때
#       머리말 "# upstream: <태그>": 그 OAI 버전부터 upstream에 반영된 수정 → 그 뒤 버전에서는 port가 건너뛰고 웹 화면은 'upstream 반영'으로 표시
#     훅과 똑같이 넣고 빼고 보호 훅이 막는다. 시험 도구가 아니라 'upstream에 아직 없는 OAI 수정 후보'를 시험해 보는 용도:
#     새 OAI 버전에서 패치 없이 돌려 TC가 통과하면 upstream 반영 → 패치 불필요, 안 되면 패치를 넣고 다시 (summary가 판정에 표시)
#   - 실행 파일 판정: 더하는 줄의 OAI_TEST_* 이름(getenv 문자열)과 binstr이 실행 파일에 모두 있으면 "훅 있음"
#   - 모든 그룹의 훅 패치를 '알려진 훅'으로 읽어, 다른 그룹 훅이 같은 파일에 넣은 줄을 '패치와 다른 표지 줄'로 오인하지 않는다
#
# 넣기·빼기: hunk마다 원래 모습(문맥+지울 줄)을 넣은 모습(문맥+더할 줄)으로 바꾸고, 빼기는 그 반대.
#   원래 모습이 파일에 정확히 1번 있을 때만 넣는다 (하나라도 아니면 아무것도 바꾸지 않음). 줄 번호는 무시.
#   hunk별 상태를 보므로 일부만 들어간 상태도 마저 넣거나 뺄 수 있다. 결과는 git apply와 같다.
#
# GitHub에 올리지 않음
#   - 커밋하지 않는 작업 트리 변경으로만 둔다. 커밋되지 않은 변경은 push로 나갈 수 없다.
#   - 보호 훅이 표지(…-DIAG: NTN-DIAG, REDCAP-DIAG …)가 있는 줄의 커밋(pre-commit)과 push(pre-push), *-diag/* 브랜치 push를 막는다.
#     그룹이 늘어도 보호 훅은 그대로. 보호 훅은 .git 안에만 있어 저장소에 올라가지 않는다. git commit/push --no-verify는 쓰지 말 것.
# =============================================================================
set -u
REAL_USER=${SUDO_USER:-${USER:-$(id -un)}}
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
SELF=$(readlink -f "$0"); SCRIPT_DIR=$(dirname "$SELF")
ME=${HOOKS_CMD:-$0}                                   # 안내 문구에 쓸 명령 이름 (바로가기가 자기 이름을 넘김)
HOOK_ROOT=${HOOK_ROOT:-${SCRIPT_DIR%/*}}
ORIG=("$@")
GROUPS_SEL=""; QUIET=0; ARGS=(); cmd=""
while (( $# )); do
  case $1 in
    -g) GROUPS_SEL+="${2:-},"; shift 2 || shift ;;
    -g*) GROUPS_SEL+="${1#-g},"; shift ;;
    -q) QUIET=1; shift ;;
    *) if [[ -z $cmd ]]; then cmd=$1; else case $1 in -*) ARGS+=("${1#-}") ;; *) ARGS+=("$1") ;; esac; fi; shift ;;
  esac
done
cmd=${cmd:-status}
GROUPS_SEL=${GROUPS_SEL%,}
OAI_DIR=${OAI_DIR:-$REAL_HOME/openairinterface5g}
BUILD_DIR=${BUILD_DIR:-$OAI_DIR/cmake_targets/ran_build/build}
MARKS_RE='[A-Z][A-Z0-9]*-DIAG'                         # 표지 전부 (NTN-DIAG, REDCAP-DIAG, RN-DIAG …)
GUARD="# ntn-diag-guard"; GUARD_VER="guard-v3 any-DIAG"
DEFAULT_BINS="nr-softmodem nr-uesoftmodem"

die() { echo "ERROR: $*" >&2; exit 1; }
if [[ $EUID -eq 0 && -n ${SUDO_USER:-} && $SUDO_USER != root ]] && command -v sudo >/dev/null; then   # 파일 소유자가 root로 바뀌지 않게
  (( QUIET )) || echo "참고: $SUDO_USER 사용자로 다시 실행 (sudo 없이 실행해도 됨)" >&2
  exec sudo -u "$SUDO_USER" env OAI_DIR="$OAI_DIR" BUILD_DIR="$BUILD_DIR" HOOK_ROOT="$HOOK_ROOT" HOOK_EXTRA_DIRS="${HOOK_EXTRA_DIRS:-}" HOOKS_CMD="$ME" "$SELF" "${ORIG[@]}"
fi

# ------------------------------- 훅 패치 ---------------------------------------
is_hook() { [[ -f $1 ]] && head -1 "$1" | grep -qE '^# [a-z0-9]+-hook'; }
group_of() { local b; b=$(basename "$1"); echo "${b%%_*}"; }
known_patches() {  # 알려진 훅 전부: HOOK_ROOT 바로 아래 폴더들 + HOOK_EXTRA_DIRS (같은 파일이 여러 곳이면 하나만)
  local d p; local -a dirs=() x=(); IFS=: read -r -a x <<<"${HOOK_EXTRA_DIRS:-}"
  for d in "$HOOK_ROOT"/*/ ${x[@]+"${x[@]}"}; do [[ -d $d ]] && dirs+=("${d%/}"); done
  for d in ${dirs[@]+"${dirs[@]}"}; do for p in "$d"/*_*.patch; do is_hook "$p" && readlink -f "$p"; done; done | awk '!s[$0]++'
}
in_groups() { [[ -z $GROUPS_SEL ]] || [[ ",$GROUPS_SEL," == *",$(group_of "$1"),"* ]]; }
all_patches() { local p; while IFS= read -r p; do in_groups "$p" && echo "$p"; done < <(known_patches); }   # 대상 그룹의 훅
patch_of() {  # patch_of <이름|그룹:이름|그룹_이름|경로> → 패치 절대 경로 (여럿이면 오류)
  local a=$1 g="" n p; local -a hit=()
  case $a in */* | *.patch) [[ -f $a ]] && readlink -f "$a"; return ;; esac
  [[ $a == *:* ]] && { g=${a%%:*}; a=${a#*:}; }
  while IFS= read -r p; do
    n=$(basename "$p" .patch)
    if [[ -n $g ]]; then [[ $n == "${g}_$a" ]] && hit+=("$p")
    elif [[ $n == "$a" ]] || { in_groups "$p" && [[ ${n#*_} == "$a" ]]; }; then hit+=("$p"); fi
  done < <(known_patches)
  (( ${#hit[@]} == 1 )) && { echo "${hit[0]}"; return; }
  (( ${#hit[@]} > 1 )) && echo "AMBIGUOUS:$(for p in "${hit[@]}"; do echo -n " $(group_of "$p"):$(basename "$p" .patch | cut -d_ -f2-)"; done)"
}
ONE_GROUP=0; [[ -n $GROUPS_SEL && $GROUPS_SEL != *,* ]] && ONE_GROUP=1
name_of() { local b; b=$(basename "$1" .patch); if (( ONE_GROUP )); then echo "${b#*_}"; else echo "$(group_of "$1"):${b#*_}"; fi; }
meta() { sed -n "s/^# $2: *//p" "$1"; }          # meta <패치> <키> — 머리말 값 (여러 줄이면 여러 줄)
bins_of() { local b; b=$(meta "$1" bins | head -1); echo "${b:-$DEFAULT_BINS}"; }
kind_of() { [[ $(meta "$1" kind | head -1 | tr -d ' ') == fix ]] && echo "수정 패치" || echo "시험용 훅"; }
mark_of() {  # 패치의 표지: 머리말 mark, 없으면 그룹 기본
  local m; m=$(meta "$1" mark | head -1 | tr -d ' ')
  [[ -n $m ]] && { echo "$m"; return; }
  case $(group_of "$1") in ntn) echo NTN-DIAG ;; rc) echo REDCAP-DIAG ;; *) echo "$(group_of "$1" | tr a-z A-Z)-DIAG" ;; esac
}

SEL=()   # 명령 대상 패치 (cd 전에 정함: 상대 경로 인자)
PORT_OPTS=(); if [[ $cmd == port ]]; then   # port의 --write·--base=<커밋> (인자 해석에서 앞 '-' 하나가 빠짐)
  A2=(); for a in ${ARGS[@]+"${ARGS[@]}"}; do
    case $a in -write | write) PORT_OPTS+=(--write) ;; -base=* | base=*) PORT_OPTS+=(--base "${a#*=}") ;; *) A2+=("$a") ;; esac
  done; ARGS=(${A2[@]+"${A2[@]}"})
fi
if [[ $cmd == apply || $cmd == revert || $cmd == remove || $cmd == status || $cmd == port ]]; then
  if (( ${#ARGS[@]} == 0 )) || [[ ${ARGS[0]} == all ]]; then
    [[ $cmd == apply && ${#ARGS[@]} -eq 0 ]] && die "넣을 훅을 지정하세요: $ME apply <이름...|all>  (목록: $ME list)"
    [[ $cmd == port && ${#ARGS[@]} -eq 0 ]] && die "옮길 패치를 지정하세요: $ME port <이름...|all> [--write] [--base=<커밋>]"
    mapfile -t SEL < <(all_patches)
    (( ${#SEL[@]} )) || die "훅 패치 없음${GROUPS_SEL:+ (그룹 $GROUPS_SEL)}: $HOOK_ROOT/*/<그룹>_*.patch (첫 줄 '# <그룹>-hook')"
  else
    for a in "${ARGS[@]}"; do
      p=$(patch_of "$a")
      [[ $p == AMBIGUOUS:* ]] && die "이름이 여러 그룹에 있음: $a →${p#AMBIGUOUS:}  (그룹:이름으로 지정)"
      [[ -n $p ]] || die "패치 없음: $a  (목록: $ME list)"; SEL+=("$p")
    done
  fi
fi

[[ -d $OAI_DIR/.git || -f $OAI_DIR/.git ]] || die "OAI git 저장소 없음: $OAI_DIR (OAI_DIR 지정)"
cd "$OAI_DIR" || exit 1
HOOKS=$(git rev-parse --git-path hooks); [[ $HOOKS = /* ]] || HOOKS=$OAI_DIR/$HOOKS

# ------------------------------- 패치 엔진 (python) -----------------------------
# eng <명령> <대상 패치>  (다른 훅 패치들도 넘겨, 그 패치가 넣은 줄을 '다른 형식'으로 오인하지 않게 함)
#   files | state | unmarked | envs | check | apply | revert
eng() {
  python3 - "$1" "$2" $(known_patches) <<'PY'
import sys, re
MARK_RE = re.compile(r"\b[A-Z][A-Z0-9]*-DIAG\b")   # 표지 전부 (NTN-DIAG, REDCAP-DIAG, RN-DIAG …)
marked = lambda l: bool(MARK_RE.search(l))
cmd, target, known = sys.argv[1], sys.argv[2], sys.argv[3:]

def parse(path):
    L = open(path).read().split("\n"); H = []; f = None; i = 0
    while i < len(L):
        l = L[i]
        if l.startswith("+++ "):
            f = l[4:].split("\t")[0].strip(); f = f[2:] if f[:2] in ("a/", "b/") else f; i += 1; continue
        m = re.match(r"@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@", l)
        if m and f:
            o = int(m.group(1) if m.group(1) is not None else 1); n = int(m.group(2) if m.group(2) is not None else 1)
            pre, post, add, ops = [], [], [], []; i += 1
            while o > 0 or n > 0:
                if i >= len(L): sys.exit(f"{path}: hunk가 중간에 끝남")
                s = L[i]; t, s1 = (s[0], s[1:]) if s else (" ", "")
                if t == " ": pre.append(s1); post.append(s1); o -= 1; n -= 1
                elif t == "-": pre.append(s1); o -= 1
                elif t == "+": post.append(s1); add.append(s1); n -= 1
                elif t != "\\": sys.exit(f"{path}:{i + 1}: hunk 줄 형식 오류")
                if t in " -+": ops.append(t)
                i += 1
            if not pre: sys.exit(f"{path}: 문맥 없는 hunk (새 파일 만들기는 지원 안 함)")
            H.append(dict(file=f, pre="\n".join(pre) + "\n", post="\n".join(post) + "\n", add=add, ops=ops))
            continue
        i += 1
    if not H: sys.exit(f"{path}: hunk 없음")
    return H

cnt = lambda t, s: ("\n" + t).count("\n" + s)                  # 줄 경계에서만 셈
rep = lambda t, a, b: ("\n" + t).replace("\n" + a, "\n" + b, 1)[1:]

# 다른 훅의 표지 줄(…-DIAG)이 hunk 문맥 사이에 끼어 있어도 맞춤: 그 줄들을 빼고 찾은 뒤, 바꾼 자리에 그대로 되돌려 놓음
# (예: rc_redcap이 mac_defs.h에 넣은 줄이 ntn_t430 hunk의 문맥 사이에 들어간 경우). 정확히 맞는 곳이 하나면 그것을 먼저 씀
def _fz(t, h, side):
    keep = set(h["add"])
    L = t.split("\n"); idx = [i for i, l in enumerate(L) if not (marked(l) and l not in keep)]
    V = [L[i] for i in idx]; S = h[side].split("\n")[:-1]; n = len(S)
    hits = [k for k in range(len(V) - n + 1) if V[k:k + n] == S] if n else []
    return L, idx, hits, n
def hcnt(t, h, side):
    e = cnt(t, h[side])
    return e if e == 1 else len(_fz(t, h, side)[2])
def hrep(t, h, frm, to):
    if cnt(t, h[frm]) == 1: return rep(t, h[frm], h[to])
    L, idx, hits, n = _fz(t, h, frm)
    if len(hits) != 1: return t
    a, b = idx[hits[0]], idx[hits[0] + n - 1]
    span = L[a:b + 1]; vpos = 0; extra = {}   # 끼어 있던 다른 훅 줄: 앞에 있던 (원래) 줄 수 → 그 줄들
    keep = set(h["add"])
    for l in span:
        if marked(l) and l not in keep: extra.setdefault(vpos, []).append(l)
        else: vpos += 1
    src = {"pre": " -", "post": " +"}[frm]; dst = {"pre": " -", "post": " +"}[to]
    out, ic = [], 0; frm_lines = h[frm].split("\n")[:-1]; to_lines = h[to].split("\n")[:-1]; jf = jt = 0
    for op in h["ops"]:
        if op in src and op in dst:   # 문맥 줄
            out.append(to_lines[jt]); jf += 1; jt += 1; out.extend(extra.pop(jf, []))
        elif op in src:               # 바뀌기 전 쪽에만 있는 줄: 빠짐
            jf += 1; out.extend(extra.pop(jf, []))
        else:                         # 바뀐 뒤 쪽에만 있는 줄: 들어감
            out.append(to_lines[jt]); jt += 1
    for v in extra.values(): out.extend(v)
    return "\n".join(L[:a] + out + L[b + 1:])
P = parse(target)
import os
ALL = P + [h for k in known if os.path.realpath(k) != os.path.realpath(target) for h in parse(k)]
files = list(dict.fromkeys(h["file"] for h in P))
T = {}
for f in files:
    try: T[f] = open(f).read()
    except OSError: T[f] = None
on = lambda t, h: t is not None and hcnt(t, h, "post") >= 1

def foreign(f):   # 알려진 훅 패치가 넣은 줄을 모두 뺀 뒤에도 남는 표지 줄 = 다른 형식(이전 스크립트·패치)
    t = T[f]
    if t is None: return 0
    for h in ALL:
        if h["file"] == f and hcnt(t, h, "post") == 1: t = hrep(t, h, "post", "pre")
    return sum(marked(l) for l in t.splitlines())

def put(write):   # 넣지 않은 hunk를 메모리에서 모두 넣어 본 뒤, 문제가 없을 때만 씀
    if any(foreign(f) for f in files):
        sys.exit("패치와 다른 표지(…-DIAG) 줄이 있음 (넣은 뒤 고쳤거나 이전 형식으로 넣음) → 먼저 정리 (status 참고)")
    N = dict(T); bad = []; msg = []
    for f in files:
        if N[f] is None: bad.append(f"{f}: 파일 없음"); continue
        k = 0
        for j, h in enumerate(h for h in P if h["file"] == f):
            if on(N[f], h): continue
            n = hcnt(N[f], h, "pre")
            if n != 1: bad.append(f"{f}: hunk {j + 1}의 원래 모습이 {n}번 있음 (정확히 1번이어야 함)"); continue
            N[f] = hrep(N[f], h, "pre", "post"); k += 1
        msg.append(f"  {f}: " + (f"hunk {k}개 넣음" if k else "이미 있음 (그대로)"))
    if bad: sys.exit("넣을 수 없음 → 아무것도 바꾸지 않음 (OAI 소스가 패치를 만든 때와 달라졌는지 확인)\n  " + "\n  ".join(bad))
    if write:
        for f in files:
            if N[f] != T[f]: open(f, "w").write(N[f])
        print("\n".join(msg))

if cmd == "files":
    print("\n".join(files))
elif cmd == "state":   # 파일<TAB>들어간 hunk<TAB>전체 hunk<TAB>다른 형식 표지 줄<TAB>파일 없음(1)
    for f in files:
        hs = [h for h in P if h["file"] == f]
        print(f"{f}\t{sum(on(T[f], h) for h in hs)}\t{len(hs)}\t{foreign(f)}\t{1 if T[f] is None else 0}")
elif cmd == "unmarked":
    print(sum(1 for h in P for l in h["add"] if l.strip() and not marked(l)))
elif cmd == "envs":
    print(" ".join(sorted({e for h in P for l in h["add"] for e in re.findall(r"OAI_TEST_[A-Z0-9_]+", l)})))
elif cmd in ("check", "apply"):
    put(cmd == "apply")
elif cmd == "revert":   # 넣은 모습 그대로 남은 hunk만 뺌 (뒤에서부터). 안쪽이 바뀐 hunk는 남기고 알림
    N = dict(T); msg = []
    for f in files:
        if N[f] is None: continue
        k = 0
        for h in reversed([h for h in P if h["file"] == f]):
            if hcnt(N[f], h, "post") == 1: N[f] = hrep(N[f], h, "post", "pre"); k += 1
        if N[f] != T[f]: open(f, "w").write(N[f])
        msg.append(f"  {f}: " + (f"hunk {k}개 뺌" if k else "들어 있지 않음 (그대로)"))
    print("\n".join(msg))
else:
    sys.exit(f"엔진 명령 오류: {cmd}")
PY
}

# ------------------------------- 상태 판정 -------------------------------------
src_state() {  # src_state <패치> → applied | none | partial | foreign | unknown
  eng state "$1" | awk -F'\t' '{a += $2; t += $3; f += $4; m += $5}
    END { if (m) print "unknown"; else if (f) print "foreign"; else if (a == t) print "applied"; else if (a == 0) print "none";
          else print "partial" }'
}
bin_keys() {  # bin_keys <패치> — 실행 파일에서 찾을 문자열 (한 줄에 하나): OAI_TEST_* 이름 + 머리말 binstr
  eng envs "$1" | tr ' ' '\n' | grep .; meta "$1" binstr | grep .
}
KEYC_DIR=${OAI_HOOK_KEYCACHE:-/tmp/oai_hook_keys}   # 실행 파일별 "문자열이 있나" 기억 (경로·크기·시각이 같으면 다시 안 읽음)
keys_in() {  # keys_in <실행 파일> <패치> [키 목록] → "찾은 수 전체 수"
  local bin=$1 keys=${3-$(bin_keys "$2")} cf miss e k=0 t=0 found
  [[ -n $keys ]] || { echo "0 0"; return; }
  mkdir -p -m 1777 "$KEYC_DIR" 2>/dev/null
  cf="$KEYC_DIR/$(printf '%s' "$(readlink -f "$bin"):$(stat -c '%s:%Y' "$bin" 2>/dev/null)" | md5sum | cut -c1-16)"
  # 기억에 없는 키만 모아 실행 파일을 한 번만 읽음 (예전: 키마다 큰 실행 파일 전체를 grep)
  miss=$(grep -vxFf <(cut -f2- "$cf" 2>/dev/null) <<<"$keys")
  if [[ -n $miss ]]; then
    found=$(LC_ALL=C grep -aoF -f <(printf '%s\n' "$miss") -- "$bin" 2>/dev/null | sort -u)
    while IFS= read -r e; do
      [[ -n $e ]] || continue
      if grep -qxF -- "$e" <<<"$found"; then printf '1\t%s\n' "$e"
      elif [[ -n $found ]] && grep -qF -- "$e" <<<"$found"; then   # 더 긴 키 안에 묻혀 -o에 안 나온 경우만 따로 확인
        LC_ALL=C grep -aqF -- "$e" "$bin" && printf '1\t%s\n' "$e" || printf '0\t%s\n' "$e"
      else printf '0\t%s\n' "$e"; fi
    done <<<"$miss" >>"$cf" 2>/dev/null
  fi
  while IFS= read -r e; do
    [[ -n $e ]] || continue
    t=$((t + 1))
    if [[ -r $cf ]] && grep -qxF -- "$(printf '1\t%s' "$e")" "$cf"; then k=$((k + 1))
    elif [[ ! -r $cf ]] && LC_ALL=C grep -aqF -- "$e" "$bin"; then k=$((k + 1)); fi   # 기억 파일을 못 쓰는 곳: 예전처럼
  done <<<"$keys"
  echo "$k $t"
}
fix_bin_state() {  # 수정 패치: 실행 파일에서 찾을 문자열이 없으므로 시각으로 판단. 패치가 고치는 소스가 실행 파일보다 새로우면 stale(빌드 필요)
  local p=$1 b t=0 n=0 newest f m
  newest=0; while IFS= read -r f; do [[ -f $f ]] && { m=$(stat -c %Y "$f"); (( m > newest )) && newest=$m; }; done < <(eng files "$p")
  for b in $(bins_of "$p"); do [[ -x $BUILD_DIR/$b ]] || continue; t=$((t + 1)); (( $(stat -c %Y "$BUILD_DIR/$b") >= newest )) && n=$((n + 1)); done
  if (( t == 0 )); then echo nobin; elif (( n < t )); then echo stale; else src_state "$p"; fi   # 최신이면 소스 상태가 곧 실행 파일 상태
}
bin_state() {  # bin_state <패치> → applied | none | partial | nobin | unknown | stale — bin_keys가 실행 파일에 있는지
  local p=$1 b n=0 t=0 k kt
  [[ $(kind_of "$p") == "수정 패치" ]] && { fix_bin_state "$p"; return; }
  local keys; keys=$(bin_keys "$p")
  [[ -n $keys ]] || { echo unknown; return; }
  for b in $(bins_of "$p"); do
    [[ -x $BUILD_DIR/$b ]] || continue
    t=$((t + 1)); read -r k kt < <(keys_in "$BUILD_DIR/$b" "$p" "$keys")
    (( k == kt )) && n=$((n + 2)) || { (( k )) && n=$((n + 1)); }
  done
  if (( t == 0 )); then echo nobin; elif (( n == 0 )); then echo none; elif (( n == 2 * t )); then echo applied; else echo partial; fi
}
bin_has() {  # bin_has <실행 파일> <패치> → applied | none | partial | unknown
  local k kt; read -r k kt < <(keys_in "$BUILD_DIR/$1" "$2")
  if (( kt == 0 )); then echo unknown; elif (( k == 0 )); then echo none; elif (( k == kt )); then echo applied; else echo partial; fi
}
build_state() {  # build_state <src> <bin>
  case "$1:$2" in
    *:nobin) echo nobin ;; unknown:* | *:unknown) echo unknown ;;
    applied:applied | none:none) echo ok ;;
    *) echo needed ;;
  esac
}
word() { case $1 in applied) echo "적용됨";; none) echo "적용 안 됨";; partial) echo "일부만 적용";; foreign) echo "패치와 다른 표지 줄이 있음";; *) echo "판단 불가";; esac; }
bword() { case $1 in applied) echo "있음";; none) echo "없음";; partial) echo "일부만 있음";; nobin) echo "실행 파일 없음";; stale) echo "?(소스가 더 새로움)";; *) echo "?";; esac; }
build_cmd() {  # build_cmd <패치...> — 대상 실행 파일에 맞는 빌드 명령
  local p g="" u="" r=""
  for p in "$@"; do
    [[ $(bins_of "$p") == *nr-softmodem* ]] && g=" --gNB"
    [[ $(bins_of "$p") == *nr-uesoftmodem* ]] && u=" --nrUE"
    [[ $(bins_of "$p") == *librfsimulator* ]] && r=1   # rfsim 라이브러리 (gNB·UE가 함께 씀)
  done
  # 이미 빌드한 디렉터리면 부분 빌드를 안내 (cmake --build는 그 디렉터리를 만든 도구 ninja·make를 그대로 씀).
  # build_oai를 --ninja 없이 다시 부르면 ninja로 만든 디렉터리와 생성기가 달라 오류가 나거나 전체를 다시 구성하게 됨
  if [[ -f ${BUILD_DIR:-}/CMakeCache.txt ]]; then
    local t=""; [[ -n $g ]] && t+=" nr-softmodem"; [[ -n $u ]] && t+=" nr-uesoftmodem"; [[ -n $r ]] && t+=" rfsimulator"
    echo "cmake --build $BUILD_DIR --target${t} --parallel \$(nproc)   (부분 빌드, 웹 화면의 [부분 빌드]와 같음)"
    return
  fi
  local nj=""; command -v ninja >/dev/null && nj=" --ninja"
  echo "cd $OAI_DIR/cmake_targets && ./build_oai${nj}${g}${u} -w SIMU"
}
next_build() { echo "다음: 다시 빌드 → $(build_cmd "$@")   (확인: $ME status)"; }

# ------------------------------- 보호 훅 --------------------------------------
guard_ok() { grep -qsF "$GUARD_VER" "$HOOKS/pre-commit" && grep -qsF "$GUARD_VER" "$HOOKS/pre-push"; }   # 예전 보호 훅(NTN-DIAG만 등)이면 새로 씀
write_hook() {  # write_hook <이름> <본문>
  local h=$HOOKS/$1
  mkdir -p "$HOOKS"
  if [[ -f $h ]] && ! grep -q "$GUARD" "$h"; then
    mv "$h" "$h.ntn-orig"; echo "  기존 $1 훅 보존: $1.ntn-orig (보호 훅 다음에 실행)"
  fi
  { echo "#!/bin/bash"; echo "$GUARD $GUARD_VER — oai_hooks.sh가 설치. 시험용 훅(표지 …-DIAG)이 커밋·push되지 않게 막음"; echo "$2"
    echo "[ -x \"\$0.ntn-orig\" ] && exec \"\$0.ntn-orig\" \"\$@\""; echo "exit 0"; } >"$h"
  chmod +x "$h"
}
guard_install() {
  write_hook pre-commit '
if git diff --cached -U0 | grep -qE "^\+.*\b[A-Z][A-Z0-9]*-DIAG\b"; then
  echo "[ntn-diag-guard] 커밋 거부: 시험용 훅(표지 …-DIAG) 줄이 스테이징됨." >&2
  git diff --cached --name-only | while read -r f; do git diff --cached -U0 -- "$f" | grep -qE "^\+.*\b[A-Z][A-Z0-9]*-DIAG\b" && echo "  $f" >&2; done
  echo "  → 시험용 훅은 커밋하지 않습니다. git restore --staged <파일> 하거나 oai_hooks.sh revert 뒤 커밋하세요." >&2
  exit 1
fi'
  write_hook pre-push '
z=0000000000000000000000000000000000000000
while read -r lref lsha rref rsha; do
  case "$lref $rref" in *refs/heads/*-diag/*) echo "[ntn-diag-guard] push 거부: *-diag/* 브랜치는 원격에 올리지 않습니다 ($lref → $rref)" >&2; exit 1;; esac
  [ "$lsha" = "$z" ] && continue                       # 원격 브랜치 삭제
  if [ "$rsha" = "$z" ]; then range=$(git rev-list "$lsha" --not --remotes); else range=$(git rev-list "$rsha..$lsha"); fi
  for c in $range; do
    if git show --format= -U0 "$c" | grep -qE "^\+.*\b[A-Z][A-Z0-9]*-DIAG\b"; then
      echo "[ntn-diag-guard] push 거부: 커밋 $(git log -1 --format="%h %s" "$c")에 시험용 훅(표지 …-DIAG)이 들어 있음" >&2; exit 1
    fi
  done
done'
  echo "보호 훅 설치: $HOOKS/pre-commit, $HOOKS/pre-push"
}
guard_remove() {
  local n h
  if [[ ${FORCE:-0} != 1 ]] && git grep -qE "$MARKS_RE" -- '*.c' '*.h' 2>/dev/null; then
    echo "보호 훅을 빼지 않음: 작업 트리에 표지(…-DIAG) 줄이 남아 있음 (먼저 $ME revert, 그래도 빼려면 FORCE=1)" >&2
    git grep -cE "$MARKS_RE" -- '*.c' '*.h' | sed 's/^/  /' >&2; return 1
  fi
  for n in pre-commit pre-push; do
    h=$HOOKS/$n
    if [[ -f $h ]] && grep -q "$GUARD" "$h"; then
      rm -f "$h"; [[ -f $h.ntn-orig ]] && mv "$h.ntn-orig" "$h"; echo "  $n 보호 훅 제거"
    fi
  done
}

# ------------------------------- 명령 -----------------------------------------
cmd_list() {
  local p
  mapfile -t P < <(all_patches)
  (( ${#P[@]} )) || { echo "훅 패치 없음${GROUPS_SEL:+ (그룹 $GROUPS_SEL)}: $HOOK_ROOT/*/<그룹>_*.patch (첫 줄 '# <그룹>-hook')"; return 1; }
  for p in "${P[@]}"; do
    echo "$(name_of "$p")  — $(meta "$p" title | head -1)"
    echo "    $(kind_of "$p"), 그룹 $(group_of "$p") ($(dirname "$p")), 표지 $(mark_of "$p")"
    echo "    파일 $(eng files "$p" | wc -l)개, 실행 파일: $(bins_of "$p"), 환경 변수: $(eng envs "$p")$(meta "$p" binstr | head -1 | sed 's/^/, 실행 파일 확인 문자열: /')"
    meta "$p" env | sed 's/^/    /'
  done
}

base_q() {  # status -q용: 패치 머리말 base의 버전 이름과 지금 OAI HEAD와 같은지 → " base=2026.w37 ver=same|other" (base 없으면 빈 줄)
  local b d c
  b=$(meta "$1" base | head -1); [[ -n $b ]] || return 0
  local u; u=$(meta "$1" upstream | head -1 | awk '{print $1}')   # '# upstream: <태그>' 그 버전부터 upstream 반영
  if [[ -n $u ]] && git merge-base --is-ancestor "$u" HEAD 2>/dev/null; then echo " base=$u ver=upstream"; return 0; fi
  d=$(sed -n 's/.*(\([^)]*\)).*/\1/p' <<<"$b"); c=${b%% *}
  [[ -n $d ]] || d=${c:0:10}
  if [[ $(git rev-parse --verify -q "$c^{commit}" 2>/dev/null) == "$(git rev-parse -q HEAD 2>/dev/null)" ]]; then echo " base=$d ver=same"; else echo " base=$d ver=other"; fi
}
cmd_status() {
  local p s b k f x y nm newer touch_hint any_need=0 n_app=0 n_none=0 n_other=0 line
  for p in "${SEL[@]}"; do
    nm=$(name_of "$p"); s=$(src_state "$p"); b=$(bin_state "$p"); k=$(build_state "$s" "$b")
    case $s in applied) n_app=$((n_app + 1));; none) n_none=$((n_none + 1));; *) n_other=$((n_other + 1));; esac
    if (( QUIET )); then echo "$nm src=$s bin=$b build=$k kind=$( [[ $(kind_of "$p") == "수정 패치" ]] && echo fix || echo hook)$(base_q "$p")"; continue; fi
    case $k in
      ok) x="실행 파일에도 훅 $(bword "$b") (빌드 반영됨)" ;;
      needed) x="다시 빌드 필요 (실행 파일에 훅 $(bword "$b"))"; any_need=1 ;;
      nobin) x="실행 파일 없음 (빌드 전)" ;;
      *) x="실행 파일에 훅 $(bword "$b")" ;;
    esac
    echo "$nm [$(kind_of "$p")] ($(meta "$p" title | head -1)): $(word "$s") — $x"
    echo "  패치      $p"
    while IFS=$'\t' read -r f y t fo miss; do
      if (( miss )); then line="파일 없음"; else line="hunk $y/$t 들어 있음"; fi
      (( fo )) && line+=", 패치와 다른 표지 줄 ${fo}개 (넣은 뒤 고쳤거나 이전 형식으로 넣은 것 → grep -nE '$MARKS_RE' $f)"
      echo "  소스      $f: $line"
    done < <(eng state "$p")
    touch_hint=0
    for y in $(bins_of "$p"); do
      if [[ -x $BUILD_DIR/$y ]]; then
        newer=""; for f in $(eng files "$p"); do [[ -f $f && $f -nt $BUILD_DIR/$y ]] && newer+=" $(basename "$f")"; done
        echo "  실행 파일 $y: 훅 $(bword "$(bin_has "$y" "$p")")${newer:+ (소스가 더 새로움:$newer)}"
        [[ $k == needed && -z $newer ]] && touch_hint=1
      else
        echo "  실행 파일 $y: 없음 ($BUILD_DIR)"
      fi
    done
    [[ $k == needed ]] && echo "  빌드      필요 → $(build_cmd "$p")"
    (( touch_hint )) && echo "            소스 수정 시각이 실행 파일보다 오래돼 빌드가 건너뛸 수 있음 → (cd $OAI_DIR && touch $(eng files "$p" | tr '\n' ' ')) 뒤 빌드"
  done
  if (( ! QUIET )); then
    if guard_ok; then echo "보호 훅 pre-commit·pre-push: 있음"; else echo "보호 훅: 없음 → $ME hooks (apply가 자동 설치)"; fi
    git branch --list '*-diag/*' | grep -q . && echo "[경고] *-diag/* 브랜치 있음: $(git branch --list '*-diag/*' | tr -d ' *' | tr '\n' ' ')"
  fi
  (( n_other == 0 && n_none == 0 )) && return 0
  (( n_other == 0 && n_app == 0 )) && return 1
  [[ $(for p in "${SEL[@]}"; do src_state "$p"; done | grep -c unknown) -gt 0 ]] && return 3
  return 2
}

cmd_apply() {
  local p u
  for p in "${SEL[@]}"; do   # 모두 먼저 확인 (표지, 원래 모습) → 하나라도 안 되면 아무것도 넣지 않음
    u=$(eng unmarked "$p")
    (( u )) && [[ ${FORCE:-0} != 1 ]] && die "$(name_of "$p"): 더하는 줄 중 표지($(mark_of "$p")) 없는 줄 ${u}개 → 보호 훅이 놓칠 수 있어 넣지 않음 (패치를 고치거나 FORCE=1)"
    eng check "$p" >/dev/null || die "$(name_of "$p"): 위 이유로 넣지 않음 (다른 패치도 넣지 않음)"
  done
  guard_ok || guard_install
  for p in "${SEL[@]}"; do echo "[$(name_of "$p")]"; eng apply "$p" || die "$(name_of "$p") 넣기 실패"; done
  echo "적용 완료 (커밋하지 않음)"; next_build "${SEL[@]}"
}

cmd_revert() {
  local p s left=0
  for p in "${SEL[@]}"; do
    echo "[$(name_of "$p")]"; eng revert "$p" || return 1
    s=$(src_state "$p")
    [[ $s == none ]] || { left=1; echo "  남음: $(word "$s") → $ME status $(name_of "$p")로 확인"; }
  done
  (( left )) && echo "[경고] 패치와 다른 표지 줄이 남음: 넣은 뒤 블록 안을 고쳤으면 직접 지우거나 git checkout -- <파일>,
       이전 형식으로 넣었으면 그 형식으로 빼기 (예: $ME revert ./ntn_diag.patch, 또는 이전 스크립트의 revert)"
  next_build "${SEL[@]}"
}

cmd_port() {   # 다른 OAI 버전에서 만든 패치를 지금 HEAD에 맞게 (세 갈래 병합, common/fix_tool.py)
  local p rc=0
  for p in "${SEL[@]}"; do
    echo "[$(name_of "$p")] $(meta "$p" base | head -1 | sed 's/^/base /')"
    python3 "$SCRIPT_DIR/fix_tool.py" port "$OAI_DIR" "$p" ${PORT_OPTS[@]+"${PORT_OPTS[@]}"} || rc=1
  done
  return $rc
}
cmd_extract() {   # 지금 OAI 작업 트리의 직접 수정(표지 없는 줄)을 항목별 수정 패치로 (common/fix_tool.py)
  local a; local -a o=()
  for a in ${ARGS[@]+"${ARGS[@]}"}; do case ${a#-} in force | partial | only) o+=("--${a#-}") ;; *) o+=("$a") ;; esac; done   # --force·-force 모두
  python3 "$SCRIPT_DIR/fix_tool.py" extract "$OAI_DIR" "$HOOK_ROOT" ${o[@]+"${o[@]}"}
}

case $cmd in
  list) cmd_list ;;
  port) cmd_port; exit $? ;;
  extract) cmd_extract ;;
  status) cmd_status; exit $? ;;
  apply) cmd_apply ;;
  revert | remove) cmd_revert ;;
  hooks) guard_install ;;
  unhooks) guard_remove ;;
  *) sed -n '3,20p' "$SELF"; exit 1 ;;
esac
