#!/bin/bash
# run.sh — 시험 웹 화면을 띄운다 (127.0.0.1 전용). 브라우저에서 http://127.0.0.1:8765
#   ./run.sh                 sudo로 띄움 (점검·실행·빌드·코어망은 root가 필요)
#   ./run.sh --port 9000     다른 포트. 그 밖의 옵션은 ./run.sh --help
#   끝낼 때 Ctrl-C (돌고 있는 시험이 있으면 중지할지 물음)
set -e
cd "$(dirname "$(readlink -f "$0")")/test"
command -v python3 >/dev/null || { echo "python3이 필요합니다"; exit 1; }
if [[ $EUID -eq 0 ]]; then exec python3 test_web.py "$@"; fi
exec sudo python3 test_web.py "$@"
