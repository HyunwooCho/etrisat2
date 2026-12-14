# ETRISat2 — OAI 5G NR L2/L3 기능 시험 묶음 (rfsim)

OAI gNB·nrUE를 rfsimulator로 돌려 베이스라인·RedCap·NTN·RedCap×NTN 시험 항목을 자동으로 실행하고 판정한다.
OAI 소스는 들어 있지 않다. 각자 OAI 작업 트리를 쓰고, 시험용 훅은 시험할 때만 넣었다 뺀다.

## 빠른 시작

```
tar xzf etrisat2_<버전>.tar.gz                # 어디에 풀어도 됨 (예: 홈). 폴더 이름도 바꿔도 됨
etrisat2_<버전>/run.sh                         # 웹 화면 (sudo 암호를 물음)
# 브라우저: http://127.0.0.1:8765  → 환경 탭에서 OAI 소스·빌드·코어망·훅 준비 → 실행 탭
```
스크립트끼리는 서로의 상대 위치(`../common`, `../ntn` …)로 찾으므로 폴더 구조만 그대로 두면 된다.
웹 화면 없이 바로 돌려도 된다: `cd etrisat2_<버전>/ntn && sudo ./ntn_test.sh check`.

## 폴더

| 폴더 | 그룹 | 스크립트 | 시험 |
|---|---|---|---|
| `baseline/` | BL | `baseline_test.sh` | 기준 셀 (band 256 rfsim) 접속·트래픽·타이밍 |
| `redcap/` | RC | `redcap_test.sh` | RedCap UE (SIB1 RedCap, small SN, 1Rx/2Rx, MIMO layer…) |
| `ntn/` | NT | `ntn_test.sh` | NTN 셀 (SIB19, Koffset, HARQ, feeder 지연, T430…) |
| `rc_ntn/` | RN | `rc_ntn_test.sh` | RedCap UE + NTN 셀 교집합 (ntn/·redcap/의 conf를 함께 씀) |
| `common/` | | `lib.sh`, `oai_hooks.sh`, `hook_meta.py` | 공통 함수, 훅 넣기·빼기 도구, 훅 정보 |
| `test/` | | `test_web.py` | 웹 화면 (127.0.0.1:8765 전용, 맨 위 `run.sh`로 띄움), `test_dashboard.html` 대시보드 |
| `cn5g/` | | `docker-compose.yaml` | OAI 5G 코어망 (모든 그룹이 함께 씀) |

conf·uecap은 이 묶음을 시험한 그대로다. `init`을 다시 하지 않아도 된다.

## 준비

1. **OAI 소스와 빌드** — 기준은 OAI `2026.w37` 태그. nr-softmodem, nr-uesoftmodem, rfsimulator를 빌드해 둔다.
   ```
   git clone https://gitlab.eurecom.fr/oai/openairinterface5g.git ~/openairinterface5g
   cd ~/openairinterface5g && git checkout 2026.w37
   ```
   훅 patch는 이 태그 기준으로 만들었다. 다른 커밋에서 `apply`가 hunk를 못 찾으면 `oai_hooks.sh status`로 확인한다.
2. **도구** — docker(compose), iperf3, tshark(wireshark-common), python3, sudo.
3. **경로 설정** — OAI 소스가 `~/openairinterface5g`이면 할 일 없음 (모든 스크립트의 기본값, sudo로 돌려도 원래 사용자의 홈).
   다른 곳이면 웹 화면 환경 탭 OAI 소스 카드의 "다른 경로"에 넣고 [전환] (모든 그룹 env를 한 번에 씀), 또는 그룹 폴더마다 `*.env.example`을 `*.env`로 복사해 `OAI_DIR` 줄의 주석을 풀고 고친다.
   ```
   cp baseline/baseline.env.example baseline/baseline.env
   cp redcap/redcap.env.example     redcap/redcap.env
   cp ntn/ntn.env.example           ntn/ntn.env
   cp rc_ntn/rn.env.example         rc_ntn/rn.env
   ```
4. **코어망** — `sudo ./baseline/baseline_test.sh cn5g up` (다른 그룹 스크립트로 해도 같음).

## 시험

```
cd ntn
sudo ./ntn_test.sh check        # 구성·빌드·훅·남은 OAI 프로세스 점검 (MISSING·FAIL이 없을 때까지)
sudo ./ntn_test.sh run          # 전체 회차. 일부만: run n1 n7
```
- 결과: `<그룹>/runs/<그룹>_<시각>/` — 판정표 `*_summary.txt`, 대시보드 데이터 `*_dash.json`
- 대시보드: 웹 화면의 결과 목록에서 열거나, `test/test_dashboard.html`을 브라우저로 열고 `*_dash.json`을 고른다.
- 업로드 묶음(`*_upload.tar.gz`, 판정·관측·설정·압축 로그를 한 파일로)은 기본으로 만들지 않는다. 남에게 결과를 통째로 넘길 때만
  `sudo ./<스크립트> bundle runs/<결과 디렉터리>` (또는 `UPLOAD_BUNDLE=1`로 run). 대시보드는 이 묶음도 열 수 있다.
- 웹 화면: `./run.sh` → http://127.0.0.1:8765 (점검·실행·진행·남은 프로세스 정리·대시보드)
- 각 스크립트 `help`, `help env`로 회차·설정 상세.

## 시험용 훅 (patch)

일부 TC는 OAI에 진단 로그·시험 스위치를 넣은 빌드가 필요하다. 훅은 그룹 폴더의 `<그룹>_*.patch`다.

```
common/oai_hooks.sh list                 # 훅 목록 (그룹, 이름, 제목, 실행 파일)
ntn/ntn_hooks.sh apply rfsimorbit t430   # 넣기 → 알려 주는 명령으로 다시 빌드
common/oai_hooks.sh status               # 소스·실행 파일 반영 상태
common/oai_hooks.sh revert               # 모두 빼기 (넣기 전 소스와 바이트 단위로 같아짐)
```

- 훅이 더하는 줄에는 모두 표지(`NTN-DIAG`, `REDCAP-DIAG`)가 붙는다.
- `apply`는 OAI 저장소에 pre-commit·pre-push 보호 훅을 설치해, 표지 줄이 남은 채로 커밋·푸시되지 않게 막는다. **훅은 커밋하거나 푸시하지 않는다.**
- `ntn_rfsimorbit` — rfsim이 UE마다 위성 궤도 시작점을 따로 잡는 문제(UE 2대 이상 NTN에서 SIB19·TA가 엇갈림)를 시험 중에만 공통 시작점으로 맞춘다. RN r3(RN-06)에 필요하다. 환경 변수 `OAI_TEST_RFSIM_COMMON_ORBIT`이 있을 때만 동작한다.

## 수정 패치 (upstream에 아직 없는 OAI 수정 후보)

시험이 OAI 결함을 찾았을 때 고친 코드를 훅과 같은 형식의 패치로 둔다. 커밋하지 않고, 시험할 때만 넣었다 뺀다.

- 이름 `<그룹>_fix_<이름>.patch`, 머리말 `# kind: fix`, 표지 `RCFIX-DIAG`·`NTFIX-DIAG` (보호 훅이 커밋·push를 막음)
- 넣기·빼기·상태는 훅과 같다: `redcap/rc_hooks.sh apply fix_<이름>` → 빌드 → 시험 → `revert`
- 만들기: OAI 트리에서 직접 고친 뒤 `common/oai_hooks.sh extract` → 표지 없는 수정을 hunk별로 나눠 항목(TC)마다 패치 하나
  (`common/hook_meta.py` KNOWN_FIX의 파일·문자열로 항목을 가림. 한 파일에 여러 항목이 있어도 hunk로 나뉨, 못 가린 hunk는 목록으로 알려 줌)
- 다른 OAI 버전으로 옮기기: 새 버전 트리를 OAI_DIR로 두고 `common/oai_hooks.sh port all` (또는 이름) —
  패치 머리말의 `# base:` 커밋 원본·패치·새 HEAD를 세 갈래로 병합해 `<패치>.ported`를 만듦. `--write`면 바꿔 쓰고 예전 것은 `.port_backup/<이름>@<커밋>.patch`로 버전별 보관 → 그 버전으로 돌아오면 병합 없이 보관본을 다시 씀 (웹 화면 [맞추기]도 같음).
  충돌은 `<그룹 폴더>/.port_work/<이름>/<파일>`에 충돌 표시로 남김 → 고친 뒤 다시 `port`. 훅 패치도 같은 방법으로 옮김 (`--base=<커밋>`)
- 새 OAI 버전을 받으면:
  1. 수정 패치 없이 돌린다 → 관련 TC가 통과하면 대시보드에 "수정 패치 없이 통과 → upstream에 이미 반영" (패치 불필요)
  2. 실패하면 대시보드가 넣을 패치를 알려 준다 → 넣고 다시 돌려 통과하면 "넣은 상태로 통과 → 이 버전에는 아직 필요" (액션 MODIFIED)
  3. 넣어도 안 되면(또는 hunk가 안 맞아 apply가 거부되면) 그 버전에 맞게 패치를 다시 만든다
- 대시보드 코드 수정 표에서는 초록 칩(…FIX-DIAG)으로 표시

## 알려진 rfsim 현상 (시험 대상 결함 아님)

- **UE가 초기 동기 뒤 멈춤** — `Initial sync successful` 다음 단계로 넘어가지 않고 SIB1을 받지 못함. 스크립트가 동기 뒤 SIB1이 없으면 UE를 다시 띄운다 (비고 `ue_retry=N`, 멈춘 로그는 `*.stuck<N>.log`).
- **남은 OAI 프로세스** — 이전 실행의 nr-softmodem·nr-uesoftmodem이 남아 있으면 rfsim 포트·스레드가 엉킨다. `check`가 알려 주고, `KILL_STALE=1`이나 웹 화면의 [모두 정리]로 정리한다.
