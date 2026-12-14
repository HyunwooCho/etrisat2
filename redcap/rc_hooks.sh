#!/bin/bash
# <그룹>_hooks.sh — 공용 훅 도구 ../common/oai_hooks.sh를 "-g <그룹>"으로 부르는 바로가기 (모든 그룹에서 내용이 같음)
#   그룹은 이 파일 이름에서 정함: ntn_hooks.sh → ntn, rc_hooks.sh → rc, rn_hooks.sh → rn
#   예) ./ntn_hooks.sh status      ./rc_hooks.sh apply redcap      (도구 위치를 바꾸려면 OAI_HOOKS=/경로/oai_hooks.sh)
self=$(readlink -f "$0"); g=$(basename "$0" .sh); g=${g%_hooks}
tool=${OAI_HOOKS:-$(dirname "$self")/../common/oai_hooks.sh}
[[ -f $tool ]] || { echo "ERROR: 공용 훅 도구 없음: $tool (~/etrisat2/common/oai_hooks.sh에 두거나 OAI_HOOKS 지정)" >&2; exit 9; }
HOOKS_CMD=${HOOKS_CMD:-$0} exec bash "$tool" -g "$g" "$@"
