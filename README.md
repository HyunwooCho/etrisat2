# ETRISat2 — OAI 5G NR L2/L3 기능 시험 묶음 (rfsim)

<!-- results:start -->
## 최근 시험 결과 — 2026.w51

_갱신 2026-12-17 · 그룹별 가장 최근 실행 · 전체 대시보드: `test/test_dashboard.html`에서 `results/<그룹>_dash.json` 열기_

<b>결과</b> 🟢 Pass · 🟡 Partial · 🔴 Fail · 🔵 확인 필요 · ⚪ 미시행 (Blocked · N-A · 미시험)

<table>
<tr><th width="84" align="center" nowrap>그⁠룹</th><th width="275" align="center" nowrap>실⁠행</th><th width="334" align="center" nowrap>시⁠험⁠ ⁠소⁠스</th><th width="60" align="center" nowrap>🟢</th><th width="60" align="center" nowrap>🟡</th><th width="60" align="center" nowrap>🔴</th><th width="60" align="center" nowrap>🔵</th><th width="60" align="center" nowrap>⚪</th></tr>
<tr><td nowrap><b>B⁠L</b></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠0⁠.⁠ ⁠1⁠8⁠시⁠0⁠8⁠분</td><td nowrap>1⁠1⁠4⁠3⁠f⁠7⁠5⁠0⁠0⁠e⁠ ⁠수⁠정⁠ ⁠파⁠일⁠ ⁠0⁠개</td><td align="center">9</td><td align="center">1</td><td align="center"></td><td align="center"></td><td align="center"></td></tr>
<tr><td nowrap><b>R⁠C</b></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠1⁠.⁠ ⁠1⁠3⁠시⁠4⁠9⁠분</td><td nowrap>1⁠1⁠4⁠3⁠f⁠7⁠5⁠0⁠0⁠e⁠ ⁠수⁠정⁠ ⁠파⁠일⁠ ⁠8⁠개</td><td align="center">8</td><td align="center">1</td><td align="center">3</td><td align="center"></td><td align="center">5</td></tr>
<tr><td nowrap><b>N⁠T</b></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠5⁠.⁠ ⁠1⁠4⁠시⁠4⁠0⁠분</td><td nowrap>1⁠1⁠4⁠3⁠f⁠7⁠5⁠0⁠0⁠e⁠ ⁠수⁠정⁠ ⁠파⁠일⁠ ⁠1⁠8⁠개</td><td align="center">22</td><td align="center">2</td><td align="center">10</td><td align="center">1</td><td align="center">3</td></tr>
<tr><td nowrap><b>R⁠N</b></td><td nowrap>2⁠0⁠2⁠6⁠.⁠1⁠2⁠.⁠1⁠4⁠.⁠ ⁠1⁠6⁠시⁠4⁠1⁠분</td><td nowrap>2⁠0⁠2⁠6⁠.⁠w⁠3⁠7</td><td align="center">7</td><td align="center"></td><td align="center">1</td><td align="center"></td><td align="center"></td></tr>
</table>

<details><summary><b>BL</b> 베이스라인 항목별 (10개, 2026.12.10. 18시08분)</summary>

<table>
<tr><th width="106" align="center" nowrap>TC</th><th width="60" align="center" nowrap>결⁠과</th><th width="405" align="center" nowrap>시⁠험⁠ ⁠기⁠능</th><th align="center" nowrap>할⁠ ⁠일</th></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠1</td><td align="center">🟢</td><td nowrap>S⁠S⁠B⁠ ⁠송⁠출⁠ ⁠및⁠ ⁠셀⁠ ⁠탐⁠색⁠·⁠동⁠기</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠2</td><td align="center">🟢</td><td nowrap>S⁠I⁠B⁠1⁠ ⁠방⁠송⁠ ⁠및⁠ ⁠S⁠I⁠ ⁠스⁠케⁠줄⁠링</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠3</td><td align="center">🟢</td><td nowrap>랜⁠덤⁠ ⁠액⁠세⁠스⁠ ⁠4⁠단⁠계⁠ ⁠절⁠차</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠4</td><td align="center">🟢</td><td nowrap>R⁠R⁠C⁠ ⁠연⁠결⁠ ⁠수⁠립</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠5</td><td align="center">🟢</td><td nowrap>보⁠안⁠ ⁠활⁠성⁠화⁠ ⁠절⁠차</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠6</td><td align="center">🟡</td><td nowrap>U⁠E⁠ ⁠c⁠a⁠p⁠a⁠b⁠i⁠l⁠i⁠t⁠y⁠ ⁠조⁠회⁠ ⁠및⁠ ⁠반⁠영</td><td>gNB 코드: capability 조회 필터를 셀 band로 (​asn1_​msg.​c의 78 고정, rrc_​g​NB.​c에서 셀 band 전달)</td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠7</td><td align="center">🟢</td><td nowrap>D⁠R⁠B⁠ ⁠설⁠정⁠ ⁠및⁠ ⁠R⁠R⁠C⁠R⁠e⁠c⁠o⁠n⁠f⁠i⁠g⁠u⁠r⁠a⁠t⁠i⁠o⁠n</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠8</td><td align="center">🟢</td><td nowrap>N⁠A⁠S⁠ ⁠R⁠e⁠g⁠i⁠s⁠t⁠r⁠a⁠t⁠i⁠o⁠n⁠ ⁠및⁠ ⁠P⁠D⁠U⁠ ⁠S⁠e⁠s⁠s⁠i⁠o⁠n⁠ ⁠수⁠립</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠0⁠9</td><td align="center">🟢</td><td nowrap>상⁠·⁠하⁠향⁠ ⁠데⁠이⁠터⁠ ⁠전⁠달⁠ ⁠및⁠ ⁠L⁠2⁠ ⁠동⁠작</td><td></td></tr>
<tr><td nowrap>B⁠L⁠-⁠1⁠0</td><td align="center">🟢</td><td nowrap>연⁠결⁠ ⁠해⁠제⁠ ⁠·⁠ ⁠상⁠태⁠ ⁠전⁠이⁠ ⁠·⁠ ⁠재⁠접⁠속</td><td></td></tr>
</table>

</details>

<details><summary><b>RC</b> RedCap 항목별 (17개, 2026.12.11. 13시49분)</summary>

<table>
<tr><th width="106" align="center" nowrap>TC</th><th width="60" align="center" nowrap>결⁠과</th><th width="405" align="center" nowrap>시⁠험⁠ ⁠기⁠능</th><th align="center" nowrap>할⁠ ⁠일</th></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠1</td><td align="center">🟡</td><td nowrap>S⁠I⁠B⁠1⁠ ⁠R⁠e⁠d⁠C⁠a⁠p⁠ ⁠I⁠E⁠ ⁠생⁠성</td><td>half​Duplex​Red​Cap​Allowed conf 파라미터와 SIB1 인코딩 추가</td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠1⁠_⁠1</td><td align="center">🟢</td><td nowrap>N⁠T⁠N⁠ ⁠미⁠설⁠정⁠ ⁠셀⁠의⁠ ⁠S⁠I⁠B⁠1⁠ ⁠정⁠합⁠성⁠ ⁠(⁠c⁠e⁠l⁠l⁠B⁠a⁠r⁠r⁠e⁠d⁠N⁠T⁠N⁠)</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠2</td><td align="center">⚪</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠전⁠용⁠ ⁠i⁠n⁠i⁠t⁠i⁠a⁠l⁠ ⁠D⁠L⁠ ⁠B⁠W⁠P</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠3</td><td align="center">⚪</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠전⁠용⁠ ⁠i⁠n⁠i⁠t⁠i⁠a⁠l⁠ ⁠U⁠L⁠ ⁠B⁠W⁠P</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠4</td><td align="center">⚪</td><td nowrap>N⁠C⁠D⁠-⁠S⁠S⁠B⁠ ⁠구⁠성⁠ ⁠및⁠ ⁠송⁠출</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠5</td><td align="center">🔴</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠c⁠e⁠l⁠l⁠ ⁠b⁠a⁠r⁠r⁠i⁠n⁠g</td><td>nrUE cell​Barred​Red​Cap 해석 구현 후 p2b 재시험</td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠6</td><td align="center">🔴</td><td nowrap>M⁠s⁠g⁠1⁠ ⁠e⁠a⁠r⁠l⁠y⁠ ⁠i⁠n⁠d⁠i⁠c⁠a⁠t⁠i⁠o⁠n⁠ ⁠(⁠R⁠e⁠d⁠C⁠a⁠p⁠ ⁠전⁠용⁠ ⁠R⁠A⁠C⁠H⁠)</td><td>gNB RedCap 전용 RACH 구성(​conf·​SIB1)과 preamble 기반 RedCap 식별, nrUE preamble 선택 추가</td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠7</td><td align="center">🟢</td><td nowrap>M⁠s⁠g⁠3⁠ ⁠e⁠a⁠r⁠l⁠y⁠ ⁠i⁠n⁠d⁠i⁠c⁠a⁠t⁠i⁠o⁠n⁠ ⁠(⁠L⁠C⁠I⁠D⁠ ⁠3⁠5⁠)</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠8</td><td align="center">🟢</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠U⁠E⁠ ⁠c⁠a⁠p⁠a⁠b⁠i⁠l⁠i⁠t⁠y⁠ ⁠파⁠싱</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠0⁠9</td><td align="center">🟢</td><td nowrap>R⁠e⁠d⁠u⁠c⁠e⁠d⁠ ⁠R⁠x⁠ ⁠/⁠ ⁠M⁠I⁠M⁠O⁠ ⁠l⁠a⁠y⁠e⁠r⁠ ⁠제⁠약</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠1⁠0</td><td align="center">⚪</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠d⁠e⁠d⁠i⁠c⁠a⁠t⁠e⁠d⁠ ⁠R⁠R⁠C⁠R⁠e⁠c⁠o⁠n⁠f⁠i⁠g⁠u⁠r⁠a⁠t⁠i⁠o⁠n</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠1⁠1</td><td align="center">🟢</td><td nowrap>S⁠m⁠a⁠l⁠l⁠ ⁠R⁠L⁠C⁠ ⁠S⁠N⁠ ⁠구⁠성</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠1⁠2</td><td align="center">🟢</td><td nowrap>S⁠m⁠a⁠l⁠l⁠ ⁠P⁠D⁠C⁠P⁠ ⁠S⁠N⁠ ⁠구⁠성</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠1⁠3</td><td align="center">🟢</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠U⁠E⁠ ⁠간⁠ ⁠s⁠c⁠h⁠e⁠d⁠u⁠l⁠e⁠r⁠ ⁠c⁠o⁠n⁠t⁠e⁠x⁠t⁠ ⁠분⁠리</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠1⁠4</td><td align="center">⚪</td><td nowrap>D⁠L⁠/⁠U⁠L⁠ ⁠g⁠r⁠a⁠n⁠t⁠ ⁠R⁠e⁠d⁠C⁠a⁠p⁠ ⁠B⁠W⁠ ⁠제⁠한</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠1⁠5</td><td align="center">🟢</td><td nowrap>T⁠B⁠S⁠ ⁠/⁠ ⁠M⁠C⁠S⁠ ⁠상⁠한⁠ ⁠(⁠변⁠조⁠ ⁠차⁠수⁠)</td><td></td></tr>
<tr><td nowrap>R⁠C⁠-⁠1⁠6</td><td align="center">🔴</td><td nowrap>h⁠a⁠l⁠f⁠-⁠d⁠u⁠p⁠l⁠e⁠x⁠ ⁠F⁠D⁠D⁠ ⁠스⁠케⁠줄⁠링</td><td>HD-FDD 지원 추가: SIB1 half​Duplex​Red​Cap​Allowed(​RC-​01), UE capability half​Duplex​FDD-​Type​A-​Red​Cap-​r17, 스케줄러 HD 제약</td></tr>
</table>

</details>

<details><summary><b>NT</b> NTN 항목별 (38개, 2026.12.15. 14시40분)</summary>

<table>
<tr><th width="106" align="center" nowrap>TC</th><th width="60" align="center" nowrap>결⁠과</th><th width="405" align="center" nowrap>시⁠험⁠ ⁠기⁠능</th><th align="center" nowrap>할⁠ ⁠일</th></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠0</td><td align="center">🔴</td><td nowrap>위⁠성⁠ ⁠정⁠보⁠ ⁠공⁠급⁠ ⁠인⁠터⁠페⁠이⁠스</td><td>위성체 위치 입력 인터페이스 추가 (위성체 탑재 컴퓨터로부터 ephemeris 수신 → gNB가 epoch​Time에 맞춰 GNB_​SAT_​POSITION_​UPDATE); 위성체 시각 입력 인터페이스 추가 (PPS·GNSS 시각 ↔ SFN 대응)</td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠1</td><td align="center">🟢</td><td nowrap>S⁠I⁠B⁠1⁠9⁠ ⁠생⁠성⁠ ⁠및⁠ ⁠스⁠케⁠줄⁠링</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠2</td><td align="center">🟢</td><td nowrap>n⁠t⁠n⁠-⁠C⁠o⁠n⁠f⁠i⁠g⁠-⁠r⁠1⁠7⁠ ⁠내⁠용⁠ ⁠정⁠확⁠성</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠3</td><td align="center">🟢</td><td nowrap>e⁠p⁠h⁠e⁠m⁠e⁠r⁠i⁠s⁠ ⁠표⁠현⁠ ⁠형⁠식⁠ ⁠지⁠원</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠4</td><td align="center">🔴</td><td nowrap>S⁠I⁠B⁠1⁠9⁠ ⁠주⁠기⁠ ⁠갱⁠신⁠ ⁠및⁠ ⁠S⁠I⁠ ⁠c⁠h⁠a⁠n⁠g⁠e⁠ ⁠n⁠o⁠t⁠i⁠f⁠i⁠c⁠a⁠t⁠i⁠o⁠n</td><td>통상 SI 변경 통지·eDRX 구현 필요. 구현 뒤 SIB2 변경 회차(​통지·​value​Tag 증가 기대)와 SIB19 갱신 회차(통지 없음 기대)를 대조해야 SIB19 예외 처리를 판별할 수 있음</td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠5</td><td align="center">🟢</td><td nowrap>e⁠p⁠o⁠c⁠h⁠T⁠i⁠m⁠e⁠ ⁠라⁠벨⁠ ⁠정⁠합⁠성</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠6</td><td align="center">🔴</td><td nowrap>T⁠4⁠3⁠0⁠(⁠n⁠t⁠n⁠-⁠U⁠l⁠S⁠y⁠n⁠c⁠V⁠a⁠l⁠i⁠d⁠i⁠t⁠y⁠D⁠u⁠r⁠a⁠t⁠i⁠o⁠n⁠)⁠ ⁠만⁠료⁠ ⁠시⁠ ⁠동⁠작</td><td>UE: T430 만료 뒤 SIB19 재획득 시 UL 동기 회복 구현 (38.321 §5.2a 상향 재개 또는 C-RNTI RA). gNB 수용은 UE 훅(​resume·​ra)에서 확인됨</td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠7</td><td align="center">🟡</td><td nowrap>c⁠e⁠l⁠l⁠S⁠p⁠e⁠c⁠i⁠f⁠i⁠c⁠K⁠o⁠f⁠f⁠s⁠e⁠t⁠ ⁠적⁠용</td><td>gNB 기동 순서 수정: 첫 SI를 첫 SIB1 뒤에 송출 (​g​NB_​scheduler_​bch.​c SI PDCCH 캐시 시점), 수정 뒤 Koffset 16·​17·​18·​19 재시험; (UE 한계) OAI UE의 상향 앞당김이 Koffset에 묶여, 3 + Koffset이 왕복 지연보다 작은 값은 rfsim에서 멈추거나 늦은 상향을 받아 주는 덕에만 접속됨 → Koffset 하한은 앞당김을 왕복 지연 기준으로 고친 UE로 재시험</td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠8</td><td align="center">🟢</td><td nowrap>k⁠m⁠a⁠c⁠ ⁠미⁠송⁠출⁠ ⁠확⁠인⁠ ⁠(⁠재⁠생⁠형⁠)</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠0⁠9</td><td align="center">🟢</td><td nowrap>t⁠a⁠-⁠C⁠o⁠m⁠m⁠o⁠n⁠ ⁠/⁠ ⁠d⁠r⁠i⁠f⁠t⁠ ⁠/⁠ ⁠d⁠r⁠i⁠f⁠t⁠V⁠a⁠r⁠i⁠a⁠t⁠i⁠o⁠n⁠ ⁠처⁠리</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠0</td><td align="center">🟢</td><td nowrap>폐⁠루⁠프⁠ ⁠T⁠A⁠ ⁠명⁠령⁠과⁠ ⁠U⁠E⁠ ⁠사⁠전⁠ ⁠보⁠정⁠의⁠ ⁠정⁠합</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠1</td><td align="center">🔴</td><td nowrap>동⁠적⁠ ⁠K⁠o⁠f⁠f⁠s⁠e⁠t⁠ ⁠갱⁠신</td><td>Koffset 동적 갱신 추가 (SIB19 셀 Koffset 갱신 또는 UE별 Koffset 조정)</td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠2</td><td align="center">🟢</td><td nowrap>고⁠정⁠ ⁠R⁠T⁠T⁠ ⁠가⁠정⁠ ⁠코⁠드⁠ ⁠탐⁠색⁠·⁠제⁠거</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠3</td><td align="center">🟢</td><td nowrap>k⁠1⁠·⁠k⁠2⁠ ⁠+⁠ ⁠K⁠o⁠f⁠f⁠s⁠e⁠t⁠의⁠ ⁠U⁠E⁠ ⁠처⁠리⁠ ⁠시⁠간⁠(⁠N⁠1⁠·⁠N⁠2⁠)⁠ ⁠여⁠유</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠4</td><td align="center">🟢</td><td nowrap>S⁠F⁠N⁠ ⁠/⁠ ⁠s⁠l⁠o⁠t⁠ ⁠w⁠r⁠a⁠p⁠-⁠a⁠r⁠o⁠u⁠n⁠d⁠ ⁠처⁠리</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠5</td><td align="center">🟢</td><td nowrap>3⁠2⁠ ⁠D⁠L⁠ ⁠H⁠A⁠R⁠Q⁠ ⁠p⁠r⁠o⁠c⁠e⁠s⁠s</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠6</td><td align="center">🟢</td><td nowrap>3⁠2⁠ ⁠U⁠L⁠ ⁠H⁠A⁠R⁠Q⁠ ⁠p⁠r⁠o⁠c⁠e⁠s⁠s</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠7</td><td align="center">🔴</td><td nowrap>H⁠A⁠R⁠Q⁠ ⁠f⁠e⁠e⁠d⁠b⁠a⁠c⁠k⁠ ⁠d⁠i⁠s⁠a⁠b⁠l⁠e⁠d⁠ ⁠동⁠작</td><td>L2(gNB MAC) 수정: openair2/​LAYER2/​NR_​MAC_​g​NB/​g​NB_​scheduler_​ulsch.​c</td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠8</td><td align="center">🔵</td><td nowrap>H⁠A⁠R⁠Q⁠ ⁠f⁠e⁠e⁠d⁠b⁠a⁠c⁠k⁠ ⁠d⁠i⁠s⁠a⁠b⁠l⁠e⁠ ⁠→⁠ ⁠R⁠L⁠C⁠ ⁠A⁠M⁠ ⁠재⁠전⁠송⁠ ⁠위⁠임</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠1⁠9</td><td align="center">🟢</td><td nowrap>R⁠L⁠C⁠ ⁠A⁠M⁠ ⁠윈⁠도⁠우⁠ ⁠정⁠지⁠ ⁠정⁠량⁠ ⁠분⁠석</td><td>실제 서비스 처리율이 정해지면 다시 계산</td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠0</td><td align="center">🔴</td><td nowrap>R⁠L⁠C⁠ ⁠타⁠이⁠머⁠ ⁠N⁠T⁠N⁠ ⁠적⁠합⁠성</td><td>권장: t-​Reassembly ≥ 78 ms (38.331 선택값 중 ms80 이상)</td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠1</td><td align="center">🟢</td><td nowrap>P⁠D⁠C⁠P⁠ ⁠t⁠-⁠R⁠e⁠o⁠r⁠d⁠e⁠r⁠i⁠n⁠g⁠ ⁠/⁠ ⁠C⁠O⁠U⁠N⁠T⁠ ⁠안⁠정⁠성</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠2</td><td align="center">🟢</td><td nowrap>P⁠D⁠C⁠P⁠ ⁠d⁠i⁠s⁠c⁠a⁠r⁠d⁠T⁠i⁠m⁠e⁠r⁠ ⁠적⁠합⁠성</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠3</td><td align="center">🟢</td><td nowrap>r⁠a⁠-⁠R⁠e⁠s⁠p⁠o⁠n⁠s⁠e⁠W⁠i⁠n⁠d⁠o⁠w⁠ ⁠N⁠T⁠N⁠ ⁠확⁠장</td><td>UE: SIB19 직후 송신 타임라인 전환이 끝난 뒤의 PRACH 기회를 고르도록 수정 (UE 결함 ①, 판정 밖)</td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠4</td><td align="center">🟡</td><td nowrap>c⁠o⁠n⁠t⁠e⁠n⁠t⁠i⁠o⁠n⁠ ⁠r⁠e⁠s⁠o⁠l⁠u⁠t⁠i⁠o⁠n⁠ ⁠t⁠i⁠m⁠e⁠r⁠ ⁠확⁠장</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠5</td><td align="center">🟢</td><td nowrap>R⁠A⁠R⁠ ⁠g⁠r⁠a⁠n⁠t⁠의⁠ ⁠K⁠o⁠f⁠f⁠s⁠e⁠t⁠ ⁠반⁠영</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠6</td><td align="center">🟢</td><td nowrap>l⁠o⁠n⁠g⁠-⁠d⁠e⁠l⁠a⁠y⁠ ⁠R⁠R⁠C⁠ ⁠S⁠e⁠t⁠u⁠p⁠ ⁠절⁠차</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠7</td><td align="center">🟢</td><td nowrap>R⁠R⁠C⁠ ⁠타⁠이⁠머⁠ ⁠N⁠T⁠N⁠ ⁠적⁠합⁠성</td><td>권장값 문서화는 n4·n5 결과와 함께</td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠8</td><td align="center">🟢</td><td nowrap>N⁠G⁠ ⁠S⁠e⁠t⁠u⁠p⁠ ⁠및⁠ ⁠R⁠e⁠g⁠i⁠s⁠t⁠r⁠a⁠t⁠i⁠o⁠n⁠ ⁠경⁠로</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠2⁠9</td><td align="center">🟢</td><td nowrap>P⁠D⁠U⁠ ⁠S⁠e⁠s⁠s⁠i⁠o⁠n⁠ ⁠수⁠립⁠ ⁠및⁠ ⁠N⁠3⁠ ⁠t⁠u⁠n⁠n⁠e⁠l</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠0</td><td align="center">🟢</td><td nowrap>f⁠e⁠e⁠d⁠e⁠r⁠-⁠l⁠i⁠n⁠k⁠ ⁠지⁠연⁠ ⁠하⁠ ⁠N⁠G⁠ ⁠절⁠차</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠1</td><td align="center">🔴</td><td nowrap>f⁠e⁠e⁠d⁠e⁠r⁠-⁠l⁠i⁠n⁠k⁠ ⁠단⁠절⁠ ⁠및⁠ ⁠복⁠구</td><td>gNB: 운용 중 N2 SCTP가 끊기면(​COMM_​LOST) AMF·UE context를 정리하고 SCTP 재연결·NG Setup을 다시 시도하는 처리 구현 (지금은 ngap_​g​NB_​handlers.​c:76에서 종료). 끊김 처리 경로 자체가 없어 새로 구현해야 함 (재연결 타이머, AMF 상태 관리, UE context 정리·UE Retention).​ 구현 뒤 n5c 재시험 (NG Setup 재수립·기존 UE 처리·새 UE 접속)</td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠2</td><td align="center">🔴</td><td nowrap>슬⁠롯⁠ ⁠집⁠성⁠(⁠a⁠g⁠g⁠r⁠e⁠g⁠a⁠t⁠i⁠o⁠n⁠)⁠ ⁠설⁠정⁠ ⁠및⁠ ⁠슬⁠롯⁠ ⁠선⁠점</td><td>미지원 → NT-​33·​34·​36 Blocked</td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠3</td><td align="center">⚪</td><td nowrap>반⁠복⁠ ⁠구⁠간⁠과⁠ ⁠피⁠드⁠백⁠ ⁠타⁠이⁠밍⁠의⁠ ⁠정⁠합⁠ ⁠(⁠K⁠o⁠f⁠f⁠s⁠e⁠t⁠ ⁠조⁠합⁠)</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠4</td><td align="center">⚪</td><td nowrap>R⁠V⁠ ⁠순⁠환⁠ ⁠및⁠ ⁠H⁠A⁠R⁠Q⁠ ⁠f⁠e⁠e⁠d⁠b⁠a⁠c⁠k⁠ ⁠d⁠i⁠s⁠a⁠b⁠l⁠e⁠d⁠ ⁠조⁠합</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠5</td><td align="center">🔴</td><td nowrap>M⁠s⁠g⁠3⁠ ⁠r⁠e⁠p⁠e⁠t⁠i⁠t⁠i⁠o⁠n⁠ ⁠요⁠청⁠ ⁠식⁠별⁠ ⁠및⁠ ⁠R⁠A⁠R⁠ ⁠반⁠영</td><td></td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠6</td><td align="center">⚪</td><td nowrap>D⁠M⁠R⁠S⁠ ⁠b⁠u⁠n⁠d⁠l⁠i⁠n⁠g⁠ ⁠윈⁠도⁠우⁠의⁠ ⁠스⁠케⁠줄⁠러⁠ ⁠제⁠약</td><td>도입 때 스케줄러 제약은 설명 참고</td></tr>
<tr><td nowrap>N⁠T⁠-⁠3⁠7</td><td align="center">🔴</td><td nowrap>링⁠크⁠ ⁠적⁠응⁠ ⁠부⁠재⁠ ⁠하⁠ ⁠고⁠정⁠ ⁠M⁠C⁠S⁠·⁠반⁠복⁠ ⁠정⁠책⁠ ⁠결⁠정</td><td>피드백이 꺼진 DL 프로세스의 MCS 정책(​고정값·​상한)과 반복 계수를 설계 문서로 정의 → 구현 (ADD: 프로세스별 정책, PDSCH 반복); 임시: MACRLCs dl_​min_​mcs = dl_​max_​mcs로 MCS 고정 가능 (CONFIG, 단 피드백을 켠 프로세스에도 일괄 적용); UL 링크 adaptation 유지는 NT-17 수정으로 해결</td></tr>
</table>

</details>

<details><summary><b>RN</b> RedCap×NTN 항목별 (8개, 2026.12.14. 16시41분)</summary>

<table>
<tr><th width="106" align="center" nowrap>TC</th><th width="60" align="center" nowrap>결⁠과</th><th width="405" align="center" nowrap>시⁠험⁠ ⁠기⁠능</th><th align="center" nowrap>할⁠ ⁠일</th></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠1</td><td align="center">🟢</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠U⁠E⁠의⁠ ⁠N⁠T⁠N⁠ ⁠셀⁠ ⁠접⁠속⁠ ⁠(⁠S⁠I⁠B⁠1⁠ ⁠R⁠e⁠d⁠C⁠a⁠p⁠ ⁠+⁠ ⁠S⁠I⁠B⁠1⁠9⁠)</td><td></td></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠2</td><td align="center">🟢</td><td nowrap>S⁠I⁠B⁠1⁠·⁠S⁠I⁠B⁠1⁠9⁠ ⁠크⁠기⁠와⁠ ⁠S⁠I⁠ ⁠창</td><td></td></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠3</td><td align="center">🟢</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠e⁠a⁠r⁠l⁠y⁠ ⁠i⁠n⁠d⁠i⁠c⁠a⁠t⁠i⁠o⁠n⁠ ⁠+⁠ ⁠N⁠T⁠N⁠ ⁠R⁠A⁠R⁠ ⁠창</td><td></td></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠4</td><td align="center">🟢</td><td nowrap>R⁠e⁠d⁠C⁠a⁠p⁠ ⁠B⁠W⁠P⁠ ⁠이⁠내⁠ ⁠할⁠당⁠ ⁠+⁠ ⁠K⁠o⁠f⁠f⁠s⁠e⁠t⁠ ⁠슬⁠롯</td><td></td></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠5</td><td align="center">🔴</td><td nowrap>H⁠a⁠l⁠f⁠-⁠D⁠u⁠p⁠l⁠e⁠x⁠ ⁠+⁠ ⁠3⁠2⁠ ⁠H⁠A⁠R⁠Q⁠ ⁠/⁠ ⁠H⁠A⁠R⁠Q⁠ ⁠피⁠드⁠백⁠ ⁠끔</td><td>HD RedCap 지원 추가 (RC-16과 같음: SIB1 half​Duplex​Red​Cap​Allowed, UE capability half​Duplex​FDD-​Type​A-​Red​Cap-​r17, 스케줄러 HD 제약). NTN에서는 Koffset만큼 밀린 PUSCH·​HARQ-​ACK 슬롯과 DL이 겹치지 않게 해야 함. 구현 뒤 HD uecap UE로 r3 재시험</td></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠6</td><td align="center">🟢</td><td nowrap>c⁠a⁠p⁠a⁠b⁠i⁠l⁠i⁠t⁠y⁠가⁠ ⁠다⁠른⁠ ⁠R⁠e⁠d⁠C⁠a⁠p⁠ ⁠U⁠E⁠ ⁠공⁠존</td><td></td></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠7</td><td align="center">🟢</td><td nowrap>s⁠m⁠a⁠l⁠l⁠ ⁠S⁠N⁠ ⁠+⁠ ⁠L⁠E⁠O⁠ ⁠R⁠T⁠T⁠ ⁠창⁠ ⁠멈⁠춤</td><td></td></tr>
<tr><td nowrap>R⁠N⁠-⁠0⁠8</td><td align="center">🟢</td><td nowrap>S⁠I⁠ ⁠갱⁠신⁠ ⁠중⁠ ⁠R⁠e⁠d⁠C⁠a⁠p⁠ ⁠정⁠책⁠ ⁠유⁠지</td><td></td></tr>
</table>

</details>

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
