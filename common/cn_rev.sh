#!/usr/bin/env bash
# =============================================================================
# cn_rev.sh — 지금 돌고 있는 코어망 컨테이너의 이미지를 key=value 줄로 출력 (run.env에 덧붙임)
#
#   bash common/cn_rev.sh [AMF 컨테이너 이름, 기본 oai-amf]
#     AMF 컨테이너의 compose 프로젝트를 찾아, 같은 프로젝트의 컨테이너를 서비스 이름 순으로
#
#   cn_project=<compose 프로젝트>
#   cn_<서비스>=<compose에 적힌 이미지> <이미지 ID 12자> <저장소 digest 12자>
#     이미지 ID: 이 기계의 내용 지문 (docker images의 IMAGE ID). 태그(:develop)가 같아도 docker pull로 바뀌면 달라짐
#     digest  : 저장소(Docker Hub)의 지문 (docker images --digests, compose에 @sha256:로 고정할 때 쓰는 값). 직접 빌드한 이미지면 -
#     compare_runs.py는 줄 전체를 비교
#   cn_error=…      docker를 못 쓰거나 AMF가 없을 때 (그래도 시험은 계속)
# =============================================================================
amf=${1:-oai-amf}
command -v docker >/dev/null || { echo "cn_error=docker 없음"; exit 0; }
proj=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$amf" 2>/dev/null) \
  || { echo "cn_error=AMF 컨테이너 없음 ($amf)"; exit 0; }
echo "cn_project=$proj"
docker ps -q --filter "label=com.docker.compose.project=$proj" | while read -r id; do
  docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}} {{.Config.Image}} {{.Image}}' "$id"
done | LC_ALL=C sort | while read -r svc img iid; do
  dg=$(docker image inspect -f '{{range .RepoDigests}}{{.}} {{end}}' "$iid" 2>/dev/null | tr ' ' '\n' | sed -n 's/.*@sha256://p' | head -1)
  [[ -n $dg ]] || dg=-; iid=${iid#sha256:}; echo "cn_${svc//[^A-Za-z0-9_]/_}=$img ${iid:0:12} ${dg:0:12}"
done
