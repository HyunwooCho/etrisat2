# ETRISat2 — OAI 5G NR L2/L3 기능 시험 묶음 (rfsim)

<!-- weekly:start -->
## 최신 결과 (매주 자동 갱신)

OAI 2026.w52 (b310a6b5c5) · 2026-12-29 12:16 KST 실행 · 시험 묶음 b716046

| 그룹 | Pass | Partial | Fail | Blocked | N/A | Check | 지난 결과(2026.w49)와 비교              |
|------|-----:|--------:|-----:|--------:|----:|------:|-----------------------------------------|
| BL   |   10 |       0 |    0 |       0 |   0 |     0 | 같음                                    |
| RC   |    4 |       1 |    6 |       0 |   5 |     1 | 같음                                    |
| NT   |   23 |       1 |   11 |       3 |   0 |     0 | NT-21 Pass → Fail, NT-29 Pass → Partial |
| RN   |    6 |       0 |    2 |       0 |   0 |     0 | RN-07 Pass → Fail                       |

BL·RC·NT는 수정 패치 없이 시험 (upstream에 고쳐졌는지 확인), RN은 수정 패치 `rc_fix_smallsn_pdcp`·`rc_fix_smallsn_rlc`를 넣고 시험 (RedCap over NTN 기능 확인)
<!-- weekly:end -->

<!-- results:start -->
## 최근 시험 결과 — 2026.w52

_갱신 2026-12-21 · 그룹별 가장 최근 실행 · **그룹 이름을 누르면** TC별 결과 대시보드(GitHub Pages)_

<b>그룹</b> BL 베이스라인 · RC RedCap · NT NTN · RN RedCap×NTN<br>
<b>결과</b> 🟢 Pass · 🟡 Partial · 🔴 Fail · 🔵 확인 필요 · ⚪ 미시행 (Blocked · N-A · 미시험)

<table>
<tr><th width="84" align="center" nowrap>그⁠룹</th><th width="275" align="center" nowrap>실⁠행</th><th width="334" align="center" nowrap>시⁠험⁠ ⁠소⁠스</th><th width="60" align="center" nowrap>🟢</th><th width="60" align="center" nowrap>🟡</th><th width="60" align="center" nowrap>🔴</th><th width="60" align="center" nowrap>🔵</th><th width="60" align="center" nowrap>⚪</th></tr>
<tr><td nowrap><a href="https://hyunwoocho.github.io/etrisat2/test/test_dashboard.html?data=../results/bl_dash.json&amp;name=bl_20261210_180846"><b>B⁠L</b></a></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠0⁠.⁠ ⁠1⁠8⁠시⁠0⁠8⁠분</td><td nowrap>1⁠1⁠4⁠3⁠f⁠7⁠5⁠0⁠0⁠e⁠ ⁠수⁠정⁠ ⁠파⁠일⁠ ⁠0⁠개</td><td align="center">9</td><td align="center">1</td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
<tr><td nowrap><a href="https://hyunwoocho.github.io/etrisat2/test/test_dashboard.html?data=../results/rc_dash.json&amp;name=rc_20261211_134922"><b>R⁠C</b></a></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠1⁠.⁠ ⁠1⁠3⁠시⁠4⁠9⁠분</td><td nowrap>1⁠1⁠4⁠3⁠f⁠7⁠5⁠0⁠0⁠e⁠ ⁠수⁠정⁠ ⁠파⁠일⁠ ⁠8⁠개</td><td align="center">8</td><td align="center">1</td><td align="center">3</td><td align="center"></td><td align="center">5</td></tr>
<tr><td nowrap><a href="https://hyunwoocho.github.io/etrisat2/test/test_dashboard.html?data=../results/nt_dash.json&amp;name=nt_20261215_144047"><b>N⁠T</b></a></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠5⁠.⁠ ⁠1⁠4⁠시⁠4⁠0⁠분</td><td nowrap>1⁠1⁠4⁠3⁠f⁠7⁠5⁠0⁠0⁠e⁠ ⁠수⁠정⁠ ⁠파⁠일⁠ ⁠1⁠8⁠개</td><td align="center">22</td><td align="center">2</td><td align="center">10</td><td align="center">1</td><td align="center">3</td></tr>
<tr><td nowrap><a href="https://hyunwoocho.github.io/etrisat2/test/test_dashboard.html?data=../results/rn_dash.json&amp;name=rn_20261214_164142"><b>R⁠N</b></a></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠4⁠.⁠ ⁠1⁠6⁠시⁠4⁠1⁠분</td><td nowrap>2⁠0⁠2⁠6⁠.⁠w⁠3⁠7</td><td align="center">7</td><td align="center"></td><td align="center">1</td><td align="center"></td><td align="center"></td></tr>
</table>

<!-- results:end -->

## 프로젝트 개요

* OAI gNB·nrUE를 rfsimulator로 돌려(코어망도 도커컨테이너로 띄움) 베이스라인·RedCap·NTN·RedCap×NTN 시험 항목을 자동으로 실행·판정  
* OAI 소스는 본 저장소에 포함하지 않으므로, 각자 기존 OAI 작업 트리를 쓰거나 새롭게 다운로드해야 함(웹 화면과 CLI 모두 가능)  
* 시험용 훅은 시험할 때만 추가(시험 후 삭제 가능)

## 빠른 시작

```
tar xzf etrisat2_<version>.tar.gz                # 어디에 풀어도 됨 (예: home). 폴더 이름도 바꿔도 됨
etrisat2_<version>/run.sh                        # 웹 앱 실행 (sudo 암호를 물음)
(만약 외부 PC에서 접속한다면) ssh -p <port> -L 8765:127.0.0.1:8765 <userid>@<serverip>
```
- 브라우저: http://127.0.0.1:8765  → `환경` 탭에서 OAI 소스·빌드·코어망·훅 준비 → `실행` 탭 클릭
- 스크립트끼리는 서로의 상대 위치(`../common`, `../ntn` …)로 찾으므로 폴더 구조 변경하지 말 것

#### (웹 화면 없이) CLI 사용법
```
cd ~/etrisat2_<version>/baseline # home에 압축을 풀었을 경우
sudo ./baseline_test.sh check
sudo ./baseline_test.sh cn5g up # 코어망이 내려가 있는 상태일 경우
sudo ./baselint_test.sh run

cd ~/etrisat2_<version>/redcap 
sudo ./redcap_test.sh check
sudo ./redcap_test.sh run

cd ~/etrisat2_<version>/ntn
sudo ./ntn_test.sh check
sudo ./ntn_test.sh run

cd ~/etrisat2_<version>/rc_ntn
sudo ./rc_ntn_test.sh check
sudo ./rc_ntn_test.sh run
```


## 폴더

| Folder | Group | Script | Test |
|---|---|---|---|
| `baseline/` | BL | `baseline_test.sh` | 기준 셀 (band 256 rfsim) 접속·트래픽·타이밍 |
| `redcap/` | RC | `redcap_test.sh` | RedCap UE (SIB1 RedCap, small SN, 1Rx/2Rx, MIMO layer…) |
| `ntn/` | NT | `ntn_test.sh` | NTN 셀 (SIB19, Koffset, HARQ, feeder 지연, T430…) |
| `rc_ntn/` | RN | `rc_ntn_test.sh` | RedCap UE + NTN 셀 교집합 (ntn/·redcap/의 conf를 함께 씀) |
| `common/` | | `lib.sh`, `oai_hooks.sh`, `hook_meta.py` | 공통 함수, 훅 넣기·빼기 도구, 훅 정보 |
| `test/` | | `test_web.py` | 웹 화면 (127.0.0.1:8765, `run.sh`로 실행), `test_dashboard.html` 대시보드 |
| `cn5g/` | | `docker-compose.yaml` | OAI 5G 코어망 (모든 그룹이 함께 씀) |

- 각 폴더의 conf·uecap(xml)은 해당 그룹 시험 설정 파일

## OAI 소스 준비
- 웹 화면을 이용하면 클릭 몇 번으로 소스 복제(태그 / 폴더 전환)와 빌드가 가능함  
- 아래는 CLI로 준비하고 싶을 경우의 가이드

1. **OAI 소스와 빌드** — 기준은 OAI `2026.w37` 태그
   - 훅 패치는 이 태그 기준으로 생성
   - 다른 태그의 소스에서 `oai_hooks.sh apply`가 hunk를 못 찾으면 `oai_hooks.sh status`로 확인 후 수정해야 할 수 있음
   ```
   git clone https://gitlab.eurecom.fr/oai/openairinterface5g.git ~/openairinterface5g
   cd ~/openairinterface5g && git checkout 2026.w37
   ```
    - nr-softmodem, nr-uesoftmodem, rfsimulator 빌드
   ```
   cd ~/openairinterface5g/cmake_targets
   ./build_oai -i --ninja --gNB --nrUE -w SIMU # rfsimulator : -w SIMU
   ls ~/openairinterface5g/ran_build/build # nr-softmodem, nr-uesoftmodem 바이너리 확인
   ```
   

2. **도구** — docker(compose), iperf3, tshark(wireshark-common), python3, sudo
3. **경로 설정** — OAI 소스가 `~/openairinterface5g`이면 할 일 없음 (모든 스크립트의 기본값, sudo로 돌려도 원래 사용자의 홈)  
   - 그룹 폴더마다 `*.env.example`을 `*.env`로 복사해 `OAI_DIR` 줄의 주석을 풀고 OAI 소스 경로로 수정
   ```
   cp baseline/baseline.env.example baseline/baseline.env
   cp redcap/redcap.env.example     redcap/redcap.env
   cp ntn/ntn.env.example           ntn/ntn.env
   cp rc_ntn/rn.env.example         rc_ntn/rn.env
   ```
4. **코어망** — `sudo ./baseline/baseline_test.sh cn5g up` (다른 그룹 스크립트로 해도 같음)

## 시험
- NTN 그룹 시험의 예시
  ```
  cd ~/etrisat2_<version>/ntn
  sudo ./ntn_test.sh check        # 구성·빌드·훅·남은 OAI 프로세스 점검 (MISSING·FAIL이 없을 때까지)
  sudo ./ntn_test.sh run          # 전체 회차 실행, 일부만 하고 싶을 경우(예. n1, n7 회차): run n1 n7
  ```
- 결과 저장 폴더: `~/etrisat2/ntn/runs/ntn_<datetime>/` — 판정표 `*_summary.txt`, 대시보드 데이터 `*_dash.json`
- 결과 대시 보드: 웹 화면의 결과 목록에서 열거나, `test/test_dashboard.html`을 브라우저로 열고 `*_dash.json`을 붙임
- 업로드 묶음(`*_upload.tar.gz`, 판정·관측·설정·압축 로그)은 기본적으로는 만들지 않음
   - AI agent에 결과를 통째로 넘겨서 분석을 의뢰할 경우만 사용할 것
  ```
  sudo ./<스크립트> bundle runs/<결과 디렉터리>
  ```
  또는
  ```
  sudo UPLOAD_BUNDLE=1 ./ntn_test.sh run
  ```
   - 대시 보드는 이 묶음도 열 수 있으나 너무 큰 용량일 경우 붙여 넣기가 안될 수 있음
- 웹 화면: `./run.sh` → http://127.0.0.1:8765 (점검·실행·진행·남은 프로세스 정리·대시보드)
- 각 스크립트의 시험 회차 및 설정을 상세히 알고 싶으면
  ``` 
  ./ntn_test.sh help
  ``` 
  혹은
  ```
  ./ntn_test.sh help env
  ```
  

## 시험용 훅 (patch)

- 일부 TC는 OAI에 진단 로그·시험용 수정 패치를 넣은 코드의 빌드 필요

  ```
  common/oai_hooks.sh list                 # 훅 목록 (그룹, 이름, 제목, 실행 파일)
  ntn/ntn_hooks.sh apply rfsimorbit t430   # 넣기 → 알려 주는 명령으로 다시 빌드
  common/oai_hooks.sh status               # 소스·실행 파일 반영 상태
  common/oai_hooks.sh revert               # 모두 빼기 (넣기 전 소스와 바이트 단위로 같아짐)
  ```

- 훅이 더하는 줄에는 모두 표지(`NTN-DIAG`, `REDCAP-DIAG`)가 붙음
- `apply`는 OAI 저장소에 pre-commit·pre-push 보호 훅을 설치해, 표지 줄이 남은 채로 커밋·푸시되지 않게 막음 (**훅은 커밋하거나 푸시하지 않음**)
- `ntn_rfsimorbit` — rfsim이 UE마다 위성 궤도 시작점을 따로 잡는 문제(UE 2대 이상 NTN에서 SIB19·TA가 엇갈림) → 공통 시작점으로 맞춤  
   - NTN 환경에서 순차적으로 UE를 여러 대 접속시키는 시험에서 필요
   - 환경 변수 `OAI_TEST_RFSIM_COMMON_ORBIT`이 있을 때만 동작

## 수정 패치 (upstream에 아직 없는 OAI 수정 후보)

- OAI 결함 중 커밋하지 않고, 수정한 내용에 해당함
- 추후 안정성이 확인되면 ETRISat2_L2L3 repository에 커밋 예정  

  - 이름 `<그룹>_fix_<이름>.patch`, 머리말 `# kind: fix`, 표지 `RCFIX-DIAG`·`NTFIX-DIAG` (보호 훅이 커밋·push를 막음)
  - 넣기·빼기·상태는 훅과 같음: `redcap/rc_hooks.sh apply fix_<이름>` → 빌드 → 시험 → `revert`
  - 만들기: OAI 트리에서 직접 고친 뒤 `common/oai_hooks.sh extract` → 표지 없는 수정을 hunk별로 나눠 항목(TC)마다 패치 하나
    (`common/hook_meta.py` KNOWN_FIX의 파일·문자열로 항목을 가림. 한 파일에 여러 항목이 있어도 hunk로 나뉨, 못 가린 hunk는 목록으로 알림)

- 다른 OAI 버전으로 옮길 때:  
    - 새 버전 트리를 OAI_DIR로 두고 `common/oai_hooks.sh port all` (또는 이름)  
    — 패치 머리말의 `# base:` 커밋 원본·패치·새 HEAD를 세 갈래로 병합해 `<패치>.ported`를 생성  
    — `--write`면 바꿔 쓰고 예전 것은 `.port_backup/<이름>@<커밋>.patch`로 버전별 보관 → 그 버전으로 돌아오면 병합 없이 보관본을 다시 씀 (웹 화면 [맞추기]도 같음)
  - 충돌은 `<그룹 폴더>/.port_work/<이름>/<파일>`에 충돌 표시로 남김 → 고친 뒤 다시 `port`. 훅 패치도 같은 방법으로 옮김 (`--base=<커밋>`)

- 새 OAI 버전을 받으면:
  1. 수정 패치 없이 시험 → 관련 TC가 통과하면 대시보드에 "수정 패치 없이 통과 → upstream에 이미 반영" (패치 불필요)
  2. 실패하면 대시보드가 넣을 패치를 알림 → 수정 패치 넣고 다시 돌려 통과하면 "넣은 상태로 통과 → 이 버전에는 아직 필요" (액션 MODIFIED)
  3. 넣어도 안 되면(또는 hunk가 안 맞아 apply가 거부되면) 그 버전에 맞게 패치를 다시 만들어야 함

- 대시보드 코드 수정 표에서는 초록 칩(…FIX-DIAG)으로 표시

## 알려진 rfsim 현상 (시험 대상 결함 아님)

- **UE가 초기 동기 뒤 멈춤 현상** — `Initial sync successful` 다음 단계로 넘어가지 않고 SIB1을 받지 못함. 스크립트가 동기 뒤 SIB1이 없으면 UE를 다시 띄움 (비고 `ue_retry=N`, 멈춘 로그는 `*.stuck<N>.log`)  
- **남은 OAI 프로세스가 있을 경우 엉킴 현상** — 이전 실행의 nr-softmodem·nr-uesoftmodem이 남아 있으면 rfsim 포트·스레드가 엉킴. `check`가 알려 주고, `KILL_STALE=1`이나 웹 화면의 [모두 정리]로 정리
