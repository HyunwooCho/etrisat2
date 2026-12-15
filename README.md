# ETRISat2 — OAI 5G NR L2/L3 기능 시험 묶음 (rfsim)

<!-- results:start -->
## 최근 시험 결과 — 2026.w51

_갱신 2026-12-15 · 그룹별 가장 최근 실행 · 전체 대시보드: `test/test_dashboard.html`에서 `results/<그룹>_dash.json` 열기_

| 그룹 | 실행 | OAI | 🟢 Pass | 🟡 Partial | 🔴 Fail | 🔵 확인 필요 | 그 밖 |
|---|---|---|---:|---:|---:|---:|---:|
| **BL** 베이스라인 | bl_20261210_180846 | `OAI 1143f7500e 수정 파일 0개` | 9 | 1 |  |  |  |
| **RC** RedCap | rc_20261211_134922 | `OAI 1143f7500e 수정 파일 8개` | 8 | 1 | 3 |  | 5 |
| **NT** NTN | nt_20261215_144047 | `OAI 1143f7500e 수정 파일 18개` | 22 | 2 | 10 | 1 | 3 |
| **RN** RedCap×NTN | rn_20261214_164142 | `2026.w37` | 7 |  | 1 |  |  |

<details><summary><b>BL</b> 베이스라인 항목별 (10개, 2026-12-10T18:08:46+09:00)</summary>

| TC | 결과 | 항목 | 할 일 |
|---|---|---|---|
| BL-01 | 🟢 Pass | SSB 송출 및 셀 탐색·동기 |  |
| BL-02 | 🟢 Pass | SIB1 방송 및 SI 스케줄링 |  |
| BL-03 | 🟢 Pass | 랜덤 액세스 4단계 절차 |  |
| BL-04 | 🟢 Pass | RRC 연결 수립 |  |
| BL-05 | 🟢 Pass | 보안 활성화 절차 |  |
| BL-06 | 🟡 Partial | UE capability 조회 및 반영 | gNB 코드: capability 조회 필터를 셀 band로 (asn1_msg.c의 78 고정, rrc_gNB.c에서 셀 band 전달) |
| BL-07 | 🟢 Pass | DRB 설정 및 RRCReconfiguration |  |
| BL-08 | 🟢 Pass | NAS Registration 및 PDU Session 수립 |  |
| BL-09 | 🟢 Pass | 상·하향 데이터 전달 및 L2 동작 |  |
| BL-10 | 🟢 Pass | 연결 해제 · 상태 전이 · 재접속 |  |

</details>

<details><summary><b>RC</b> RedCap 항목별 (17개, 2026-12-11T13:49:22+09:00)</summary>

| TC | 결과 | 항목 | 할 일 |
|---|---|---|---|
| RC-01 | 🟡 Partial | SIB1 RedCap IE 생성 | halfDuplexRedCapAllowed conf 파라미터와 SIB1 인코딩 추가 |
| RC-01_1 | 🟢 Pass | NTN 미설정 셀의 SIB1 정합성 (cellBarredNTN) |  |
| RC-02 | ⚪ N-A | RedCap 전용 initial DL BWP |  |
| RC-03 | ⚪ N-A | RedCap 전용 initial UL BWP |  |
| RC-04 | ⚪ N-A | NCD-SSB 구성 및 송출 |  |
| RC-05 | 🔴 Fail | RedCap cell barring | nrUE cellBarredRedCap 해석 구현 후 p2b 재시험 |
| RC-06 | 🔴 Fail | Msg1 early indication (RedCap 전용 RACH) | gNB RedCap 전용 RACH 구성(conf·SIB1)과 preamble 기반 RedCap 식별, nrUE preamble 선택 추가 |
| RC-07 | 🟢 Pass | Msg3 early indication (LCID 35) |  |
| RC-08 | 🟢 Pass | RedCap UE capability 파싱 |  |
| RC-09 | 🟢 Pass | Reduced Rx / MIMO layer 제약 |  |
| RC-10 | ⚪ N-A | RedCap dedicated RRCReconfiguration |  |
| RC-11 | 🟢 Pass | Small RLC SN 구성 |  |
| RC-12 | 🟢 Pass | Small PDCP SN 구성 |  |
| RC-13 | 🟢 Pass | RedCap UE 간 scheduler context 분리 |  |
| RC-14 | ⚪ N-A | DL/UL grant RedCap BW 제한 |  |
| RC-15 | 🟢 Pass | TBS / MCS 상한 (변조 차수) |  |
| RC-16 | 🔴 Fail | half-duplex FDD 스케줄링 | HD-FDD 지원 추가: SIB1 halfDuplexRedCapAllowed(RC-01), UE capability halfDuplexFDD-TypeA-RedCap-r17, 스케줄러 HD 제약 |

</details>

<details><summary><b>NT</b> NTN 항목별 (38개, 2026-12-15T14:40:47+09:00)</summary>

| TC | 결과 | 항목 | 할 일 |
|---|---|---|---|
| NT-00 | 🔴 Fail | 위성 정보 공급 인터페이스 | 위성체 위치 입력 인터페이스 추가 (위성체 탑재 컴퓨터로부터 ephemeris 수신 → gNB가 epochTime에 맞춰 GNB_SAT_POSITION_UPDATE); 위성체 시각 입력 인터페이스 추가 (PPS·GNSS 시각 ↔ SFN 대응) |
| NT-01 | 🟢 Pass | SIB19 생성 및 스케줄링 |  |
| NT-02 | 🟢 Pass | ntn-Config-r17 내용 정확성 |  |
| NT-03 | 🟢 Pass | ephemeris 표현 형식 지원 |  |
| NT-04 | 🔴 Fail | SIB19 주기 갱신 및 SI change notification | 통상 SI 변경 통지·eDRX 구현 필요. 구현 뒤 SIB2 변경 회차(통지·valueTag 증가 기대)와 SIB19 갱신 회차(통지 없음 기대)를 대조해야 SIB19 예외 처리를 판별할 수 있음 |
| NT-05 | 🟢 Pass | epochTime 라벨 정합성 |  |
| NT-06 | 🔴 Fail | T430(ntn-UlSyncValidityDuration) 만료 시 동작 | UE: T430 만료 뒤 SIB19 재획득 시 UL 동기 회복 구현 (38.321 §5.2a 상향 재개 또는 C-RNTI RA). gNB 수용은 UE 훅(resume·ra)에서 확인됨 |
| NT-07 | 🟡 Partial | cellSpecificKoffset 적용 | gNB 기동 순서 수정: 첫 SI를 첫 SIB1 뒤에 송출 (gNB_scheduler_bch.c SI PDCCH 캐시 시점), 수정 뒤 Koffset 16·17·18·19 재시험; (UE 한계) OAI UE의 상향 앞당김이 Koffset에 묶여, 3 + Koffset이 왕복 지연보다 작은 값은 rfsim에서 멈추거나 늦은 상향을 받아 주는 덕에만 접속됨 → Koffset 하한은 앞당김을 왕복 지연 기준으로 고친 UE로 재시험 |
| NT-08 | 🟢 Pass | kmac 미송출 확인 (재생형) |  |
| NT-09 | 🟢 Pass | ta-Common / drift / driftVariation 처리 |  |
| NT-10 | 🟢 Pass | 폐루프 TA 명령과 UE 사전 보정의 정합 |  |
| NT-11 | 🔴 Fail | 동적 Koffset 갱신 | Koffset 동적 갱신 추가 (SIB19 셀 Koffset 갱신 또는 UE별 Koffset 조정) |
| NT-12 | 🟢 Pass | 고정 RTT 가정 코드 탐색·제거 |  |
| NT-13 | 🟢 Pass | k1·k2 + Koffset의 UE 처리 시간(N1·N2) 여유 |  |
| NT-14 | 🟢 Pass | SFN / slot wrap-around 처리 |  |
| NT-15 | 🟢 Pass | 32 DL HARQ process |  |
| NT-16 | 🟢 Pass | 32 UL HARQ process |  |
| NT-17 | 🔴 Fail | HARQ feedback disabled 동작 | L2(gNB MAC) 수정: openair2/LAYER2/NR_MAC_gNB/gNB_scheduler_ulsch.c |
| NT-18 | 🔵 확인 필요 | HARQ feedback disable → RLC AM 재전송 위임 |  |
| NT-19 | 🟢 Pass | RLC AM 윈도우 정지 정량 분석 | 실제 서비스 처리율이 정해지면 다시 계산 |
| NT-20 | 🔴 Fail | RLC 타이머 NTN 적합성 | 권장: t-Reassembly ≥ 78 ms (38.331 선택값 중 ms80 이상) |
| NT-21 | 🟢 Pass | PDCP t-Reordering / COUNT 안정성 |  |
| NT-22 | 🟢 Pass | PDCP discardTimer 적합성 |  |
| NT-23 | 🟢 Pass | ra-ResponseWindow NTN 확장 | UE: SIB19 직후 송신 타임라인 전환이 끝난 뒤의 PRACH 기회를 고르도록 수정 (UE 결함 ①, 판정 밖) |
| NT-24 | 🟡 Partial | contention resolution timer 확장 |  |
| NT-25 | 🟢 Pass | RAR grant의 Koffset 반영 |  |
| NT-26 | 🟢 Pass | long-delay RRC Setup 절차 |  |
| NT-27 | 🟢 Pass | RRC 타이머 NTN 적합성 | 권장값 문서화는 n4·n5 결과와 함께 |
| NT-28 | 🟢 Pass | NG Setup 및 Registration 경로 |  |
| NT-29 | 🟢 Pass | PDU Session 수립 및 N3 tunnel |  |
| NT-30 | 🟢 Pass | feeder-link 지연 하 NG 절차 |  |
| NT-31 | 🔴 Fail | feeder-link 단절 및 복구 | gNB: 운용 중 N2 SCTP가 끊기면(COMM_LOST) AMF·UE context를 정리하고 SCTP 재연결·NG Setup을 다시 시도하는 처리 구현 (지금은 ngap_gNB_handlers.c:76에서 종료). 끊김 처리 경로 자체가 없어 새로 구현해야 함 (재연결 타이머, AMF 상태 관리, UE context 정리·UE Retention). 구현 뒤 n5c 재시험 (NG Setup 재수립·기존 UE 처리·새 UE 접속) |
| NT-32 | 🔴 Fail | 슬롯 집성(aggregation) 설정 및 슬롯 선점 | 미지원 → NT-33·34·36 Blocked |
| NT-33 | ⚪ Blocked | 반복 구간과 피드백 타이밍의 정합 (Koffset 조합) |  |
| NT-34 | ⚪ Blocked | RV 순환 및 HARQ feedback disabled 조합 |  |
| NT-35 | 🔴 Fail | Msg3 repetition 요청 식별 및 RAR 반영 |  |
| NT-36 | ⚪ Blocked | DMRS bundling 윈도우의 스케줄러 제약 | 도입 때 스케줄러 제약은 설명 참고 |
| NT-37 | 🔴 Fail | 링크 적응 부재 하 고정 MCS·반복 정책 결정 | 피드백이 꺼진 DL 프로세스의 MCS 정책(고정값·상한)과 반복 계수를 설계 문서로 정의 → 구현 (ADD: 프로세스별 정책, PDSCH 반복); 임시: MACRLCs dl_min_mcs = dl_max_mcs로 MCS 고정 가능 (CONFIG, 단 피드백을 켠 프로세스에도 일괄 적용); UL 링크 adaptation 유지는 NT-17 수정으로 해결 |

</details>

<details><summary><b>RN</b> RedCap×NTN 항목별 (8개, 2026-12-14T16:41:42+09:00)</summary>

| TC | 결과 | 항목 | 할 일 |
|---|---|---|---|
| RN-01 | 🟢 Pass | RedCap UE의 NTN 셀 접속 (SIB1 RedCap + SIB19) |  |
| RN-02 | 🟢 Pass | SIB1·SIB19 크기와 SI 창 |  |
| RN-03 | 🟢 Pass | RedCap early indication + NTN RAR 창 |  |
| RN-04 | 🟢 Pass | RedCap BWP 이내 할당 + Koffset 슬롯 |  |
| RN-05 | 🔴 Fail | Half-Duplex + 32 HARQ / HARQ 피드백 끔 | HD RedCap 지원 추가 (RC-16과 같음: SIB1 halfDuplexRedCapAllowed, UE capability halfDuplexFDD-TypeA-RedCap-r17, 스케줄러 HD 제약). NTN에서는 Koffset만큼 밀린 PUSCH·HARQ-ACK 슬롯과 DL이 겹치지 않게 해야 함. 구현 뒤 HD uecap UE로 r3 재시험 |
| RN-06 | 🟢 Pass | capability가 다른 RedCap UE 공존 |  |
| RN-07 | 🟢 Pass | small SN + LEO RTT 창 멈춤 |  |
| RN-08 | 🟢 Pass | SI 갱신 중 RedCap 정책 유지 |  |

</details>

<!-- results:end -->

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
