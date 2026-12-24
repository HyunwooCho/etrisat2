#!/usr/bin/env bash
# =============================================================================
# suite_rev.sh — 시험 묶음(etrisat2) 자체의 판을 key=value 줄로 출력 (run.env·summary.env에 덧붙임)
#
#   bash common/suite_rev.sh <접두어> <그룹 스크립트 경로>
#     접두어 suite: 실행할 때(run.env)  → 시험 절차를 만든 스크립트의 판
#     접두어 summ : 판정할 때(summary.env) → 판정표(*_dash.json)를 만든 스크립트의 판
#
#   <접두어>_rev    저장소 커밋 (짧은 해시와 제목). git이 없으면 비어 있음
#   <접두어>_dirty  그 그룹 폴더와 common/의 .sh·.py 중 커밋과 다른 파일 수 (패치·설정 파일은 셈하지 않음)
#   <접두어>_code   그룹 폴더와 common/의 .sh·.py 내용 지문 (커밋 안 한 수정까지 반영) ← compare_runs.py가 비교하는 값
#   <접두어>_script 그룹 스크립트 하나의 내용 지문
#
#   훅·수정 패치(*.patch)는 태그마다 판이 달라서 넣지 않음: 그 구성은 *_hooks 줄과 hooks_count.txt로 따로 기록됨
# =============================================================================
pre=${1:?접두어}; script=${2:?그룹 스크립트}
grp=$(cd "$(dirname "$(readlink -f "$script")")" && pwd); root=${grp%/*}
g() { git -c safe.directory='*' -C "$root" "$@" 2>/dev/null; }   # root로 돌 때 사용자 저장소의 소유권 경고를 피함
files() { find "$grp" "$root/common" -maxdepth 1 -type f \( -name '*.sh' -o -name '*.py' \) | LC_ALL=C sort; }
echo "${pre}_rev=$(g log -1 --format='%h %<(60,trunc)%s' | sed 's/ *$//')"   # 제목은 글자 단위로 60자 (cut -c는 바이트라 한글이 깨짐)
echo "${pre}_dirty=$(g status --porcelain --untracked-files=no -- "${grp#$root/}/*.sh" "${grp#$root/}/*.py" 'common/*.sh' 'common/*.py' | grep -c .)"
echo "${pre}_code=$(files | while read -r f; do printf '%s ' "${f#$root/}"; md5sum <"$f"; done | md5sum | cut -c1-12)"
echo "${pre}_script=$(md5sum <"$script" | cut -c1-12)"
