#!/bin/bash
# =============================================================================
# make_pkg.sh — ~/etrisat2 시험 묶음을 다른 사람에게 줄 tar.gz로 만든다
#   ./make_pkg.sh [출력.tar.gz]        기본: ./etrisat2_<연도>.w<주>.tar.gz (ISO 주, OAI 태그처럼 예: etrisat2_2026.w50.tar.gz)
#   ./make_pkg.sh -n                   묶지 않고 넣을 파일·뺄 파일만 보여 줌
#
#   넣는 것: 시험 스크립트, 그룹별 conf·uecap(시험한 그대로), 훅 patch, 공통 도구, 웹 화면, 코어망(cn5g)
#   만드는 것: 그룹별 <그룹>.env.example (이 기계 경로 없이), .MANIFEST.sha256 (숨김)
#   묶음 맨 위에는 run.sh(웹 화면 띄우기)·README.md만 보이고 나머지는 폴더. make_pkg.sh 자신은 넣지 않음
#   빼는 것: runs/, 웹 작업 기록(.test_web), 캐시, 로그, 규격 문서, 옛 대시보드·conf, *.env(이 기계 경로)
# =============================================================================
set -euo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
DRY=0; [[ ${1:-} == -n ]] && { DRY=1; shift; }
VER=${VER:-$(date +%G.w%V)}                        # 다른 이름: VER=2026.w49 ./make_pkg.sh
OUT=${1:-$PWD/etrisat2_$VER.tar.gz}; [[ $OUT == /* ]] || OUT=$PWD/$OUT
NAME=etrisat2_$VER

# ---- 넣을 파일 (ROOT 기준). 없으면 멈춤(필수) / 있으면 넣음(선택) ----
REQ=(
  run.sh README.md
  common/lib.sh common/oai_hooks.sh common/hook_meta.py common/fix_tool.py common/fix_port_conflict.py
  cn5g/docker-compose.yaml cn5g/conf/basic_nrf_config.yaml cn5g/database/oai_db2.sql cn5g/healthscripts/mysql-healthcheck2.sh
  test/test_web.py test/test_web.html test/test_dashboard.html test/tc_catalog.json
  test/art/etri.svg test/art/setup.svg test/art/tenace.png
  baseline/baseline_test.sh baseline/gnb.conf baseline/ue.conf baseline/uecap.xml
  redcap/redcap_test.sh redcap/rc_hooks.sh
  redcap/gnb.conf redcap/ue.conf redcap/uecap.xml redcap/gnb_rc.conf redcap/ue_rc.conf redcap/ue_rc2.conf redcap/uecap_rc.xml
  ntn/ntn_test.sh ntn/ntn_hooks.sh
  ntn/gnb.conf ntn/ue.conf ntn/uecap.xml ntn/gnb_ntn.conf ntn/ue_ntn.conf
  rc_ntn/rc_ntn_test.sh rc_ntn/gnb_rn.conf rc_ntn/ue_rn.conf rc_ntn/ue_rn2.conf rc_ntn/uecap_rn.xml rc_ntn/uecap_rn2.xml
)
OPT=(
  baseline/bl_hooks.sh baseline/gnb_awgn.conf
  ntn/ue_ntn_poserr.conf
)
GLOBS=( ntn/ntn_*.patch redcap/rc_*.patch rc_ntn/rn_*.patch baseline/bl_*.patch )   # 훅·수정 패치 (그룹 폴더의 <그룹>_*.patch 전부)
MUST_HOOKS=( ntn/ntn_rfsimorbit.patch )                             # RN-06 r3에 필요 — 빠지면 멈춤
# 묶음에 들어가면 안 되는 것 (경로에 이 글자가 있으면 멈춤)
DENY='(^|/)runs/|/\.test_web/|__pycache__|\.tshark_cache|bl_smc_check\.py|(^|/)[^/]*\.env$|\.tar\.gz$|^(logs|spec|en3|conf)/|/art/unused/|/\.port_(work|backup)/|\.ported$'

cd "$ROOT"
files=(); miss=()
for f in "${REQ[@]}"; do [[ -f $f ]] && files+=("$f") || miss+=("$f"); done
(( ${#miss[@]} )) && { printf '필수 파일 없음:\n'; printf '  %s\n' "${miss[@]}"; exit 1; }
for f in "${MUST_HOOKS[@]}"; do [[ -f $f ]] || { echo "훅 patch 없음: $f (ntn 폴더에 두어야 함)"; exit 1; }; done
for f in "${OPT[@]}"; do [[ -f $f ]] && files+=("$f"); done
shopt -s nullglob
for g in "${GLOBS[@]}"; do for f in $g; do [[ -f $f ]] && files+=("$f"); done; done
shopt -u nullglob
mapfile -t files < <(printf '%s\n' "${files[@]}" | sort -u)
bad=$(printf '%s\n' "${files[@]}" | grep -E "$DENY" || true)
[[ -n $bad ]] && { echo "넣으면 안 되는 파일이 목록에 있음:"; echo "$bad" | sed 's/^/  /'; exit 1; }

# cn5g는 루트 하나만 넣음 (스크립트가 자기 폴더 cn5g → 없으면 루트 cn5g 순으로 찾음).
# 그룹 폴더 사본이 루트와 다르면 그 그룹은 다른 코어망을 쓰고 있던 것 → 묶지 않고 멈춤 (하나로 맞춘 뒤 다시)
for g in baseline redcap ntn rc_ntn; do
  [[ -d $g/cn5g ]] || continue
  if diff -rq cn5g "$g/cn5g" >/dev/null 2>&1; then echo "[알림] $g/cn5g = 루트 cn5g와 같음 → 넣지 않음 (풀면 $g도 루트 cn5g를 씀)"
  else echo "[멈춤] $g/cn5g가 루트 cn5g와 다름:"; diff -rq cn5g "$g/cn5g" | sed 's/^/  /'; echo "  → 루트 cn5g로 맞추고 $g/cn5g를 지우거나, 다른 점을 확인한 뒤 다시"; exit 1; fi
done
# 시험 스크립트는 실행 권한이 있어야 함
for f in "${files[@]}"; do [[ $f == *.sh || $f == test/test_web.py ]] && [[ ! -x $f ]] && echo "[경고] 실행 권한 없음: $f (chmod +x)"; done

echo "== 넣는 파일 ${#files[@]}개"; for f in "${files[@]}"; do printf '  %-48s %8s\n' "$f" "$(stat -c %s "$f")"; done
echo "== 빼는 것 (참고)"
find . \( -name .git -o -name runs -o -name __pycache__ -o -name .tshark_cache -o -name .test_web \) -prune -printf '  %P/ (폴더째)\n' | sort
find . \( -name .git -o -name runs -o -name __pycache__ -o -name .tshark_cache -o -name .test_web \) -prune -o -type f -printf '%P\n' \
  | grep -vxF -f <(printf '%s\n' "${files[@]}") | sort | sed 's/^/  /' || true
(( DRY )) && exit 0

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
D=$TMP/$NAME; mkdir -p "$D"
cp -p --parents "${files[@]}" "$D/"

# ---- 그룹별 env 예제 (이 기계 경로·사용자 이름 없이) ----
envx() {  # envx <폴더> <파일> <포트 줄...>
  local dir=$1 f=$2; shift 2
  { echo "# $f — 이 파일을 ${f%.example}로 복사해 고치면 스크립트가 자동으로 읽음 (주석 처리된 값은 기본값)"
    echo "#OAI_DIR=/path/to/openairinterface5g           # 시험할 OAI 소스. 없으면 기본 ~/openairinterface5g (sudo로 돌려도 원래 사용자의 홈)"
    echo "#BUILD_DIR=\$OAI_DIR/cmake_targets/ran_build/build"
    echo "#DN_IP=192.168.70.135                           # cn5g의 oai-ext-dn"
    echo "#DN_CONTAINER=oai-ext-dn"
    echo "#CN_IF=demo-oai                                 # cn5g docker 브리지 이름"
    for l in "$@"; do echo "$l"; done
  } >"$D/$dir/$f"
}
envx baseline baseline.env.example
envx redcap   redcap.env.example "#IPERF_PORT_N=5211" "#IPERF_PORT_R=5212"
envx ntn      ntn.env.example    "#IPERF_PORT=5213" "#NTN_REF_CONF=                                 # init을 다시 할 때만: NTN 줄을 옮겨 올 OAI 예제 conf"
envx rc_ntn   rn.env.example     "#IPERF_PORT=5214" "#IPERF_PORT_B=5215" "#R3_ORBIT=1                                    # r3: rfsim 궤도 시작점 공유 (ntn_rfsimorbit 훅이 빌드돼 있을 때)"

# 이 기계의 경로·사용자 이름이 남아 있는지 (멈추지 않고 알려 줌)
leak=$(grep -rIln -e "/home/${SUDO_USER:-${USER:-$(id -un)}}" -e "$(hostname)" "$D" 2>/dev/null || true)
[[ -n $leak ]] && { echo "[경고] 이 기계 경로·호스트 이름이 들어 있는 파일:"; echo "$leak" | sed "s#^$D/#  #"; }

(cd "$D" && find . -type f ! -name .MANIFEST.sha256 -printf '%P\n' | sort | xargs -d '\n' sha256sum) >"$D/.MANIFEST.sha256"
tar --owner=0 --group=0 --numeric-owner -C "$TMP" -czf "$OUT" "$NAME"
echo "== 묶음 ($NAME): $OUT ($(du -h "$OUT" | cut -f1), 파일 $(tar -tzf "$OUT" | grep -vc '/$'))"
