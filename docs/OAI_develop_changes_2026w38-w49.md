# OAI develop 변경 정리

**2026.w38 \~ 2026.w49 주간 태그의 변경 364건과 NTN 시험 영향 항목**

| 작성자 | 작성일 |
| --- | --- |
| 조현우(tenace) | 2026.12.14. |

## 목차

- [1. 개요](#1-개요)
- [2. RedCap·NTN·rfsim 시험 영향 항목](#2-redcapntnrfsim-시험-영향-항목)
- [3. 계층별 정리](#3-계층별-정리)
  - [3.1. PHY (60건)](#31-phy-60건)
  - [3.2. MAC (58건)](#32-mac-58건)
  - [3.3. RRC (31건)](#33-rrc-31건)
  - [3.4. NAS·USIM·UE 데이터 경로 (21건)](#34-nasusimue-데이터-경로-21건)
  - [3.5. RLC·PDCP·GTP-U (10건)](#35-rlcpdcpgtp-u-10건)
  - [3.6. 인터페이스(NGAP·F1·E1·Xn·NRPPa·E2·FAPI) (38건)](#36-인터페이스ngapf1e1xnnrppae2fapi-38건)
  - [3.7. 시뮬레이터(rfsim·vrtsim·zmq·physim) (26건)](#37-시뮬레이터rfsimvrtsimzmqphysim-26건)
  - [3.8. O-RU·프런트홀·Aerial (24건)](#38-o-ru프런트홀aerial-24건)
  - [3.9. 가속(LDPC·GPU·SIMD) (18건)](#39-가속ldpcgpusimd-18건)
  - [3.10. 공통 런타임 (21건)](#310-공통-런타임-21건)
  - [3.11. CI·빌드·문서 (57건)](#311-ci빌드문서-57건)
- [4. 주차별 태그](#4-주차별-태그)

## 1. 개요

w37 이후 OAI develop 브랜치에 들어간 주간 태그 12개(2026.w38, 9월 20일 \~ 2026.w49, 12월 4일)의 변경을 정리했다. 대상은 364건이며, 이 중 354건에는 PR[^PR] 번호가 있고 10건은 번호 없는 CI 조정이다. 원본은 각 주간 태그 메시지이다. 항목 제목을 한 줄 한국어로 옮겼으며, 자세한 내용은 번호로 원문 PR을 찾아보면 된다.

큰 흐름은 다섯 가지이다.

- **NTN[^NTN]**: LEO[^LEO] 케플러 궤도 ephemeris 도입(#600), SIB19[^SIB19] epoch 계산 수정(#1041), NTN Koffset의 SRS[^SRS] 반영(#717), UE[^UE] 위치 적용(#688)
- **UE 견고성**: RRC[^RRC]·NAS[^NAS] 디코딩의 NULL 역참조와 범위 초과를 막는 수정이 수십 건 들어왔다. 재수립·T304[^T304]·RA[^RA] 절차 수정도 많다.
- **새 기능**: Xn 핸드오버(#333, #666), NR 사이드링크 기본 통합(#870), NR UE split 7(#434), 2-step RA 개선(#246), 디지털 빔포밍(#440, #560)
- **성능**: DFT[^DFT] 재작성(#1101), LDPC[^LDPC] 인코더 4.8\~12배(#514), CUDA LDPC 최대 6배(#664), AMD HIP[^HIP]·Qualcomm 오프로드(#492, #1027)
- **CI[^CI]·빌드**: CentOS Stream 10 전환(#1100), UHD[^UHD] 4.11(#553, #859), CN5G[^CN5G] v2.2.2(#641). v3.0.0 릴리스 노트는 w42에 들어왔다(#699).

RedCap[^RedCap]을 제목에 직접 내건 항목은 없다. 표 1은 분류별 건수이다.

**표 1. 분류별 변경 건수**

| 분류 | 건수 | UE | gNB | 공통 |
| --- | :---: | :---: | :---: | :---: |
| PHY[^PHY] | 60 | 25 | 25 | 10 |
| MAC[^MAC] | 58 | 22 | 32 | 4 |
| CI·빌드·문서 | 57 | - | - | 57 |
| 인터페이스(NGAP[^NGAP]·F1[^F1]·E1[^E1]·Xn[^Xn]·NRPPa[^NRPPa]·E2[^E2]·FAPI[^FAPI]) | 38 | - | 27 | 11 |
| RRC | 31 | 13 | 18 | - |
| 시뮬레이터(rfsim[^rfsim]·vrtsim·zmq[^zmq]·physim) | 26 | 3 | - | 23 |
| O-RU[^ORU]·프런트홀·Aerial | 24 | - | 1 | 23 |
| 공통 런타임 | 21 | 3 | - | 18 |
| NAS·USIM[^USIM]·UE 데이터 경로 | 21 | 19 | 1 | 1 |
| 가속(LDPC·GPU[^GPU]·SIMD[^SIMD]) | 18 | - | - | 18 |
| RLC[^RLC]·PDCP[^PDCP]·GTP-U[^GTPU] | 10 | 1 | 2 | 7 |
| **합계** | **364** | **86** | **106** | **172** |

## 2. RedCap·NTN·rfsim 시험 영향 항목

NTN band 256 rfsim 베이스라인에 바로 닿는 것은 NTN 다섯 건(#1041, #600, #717, #688, #598)이다. 그다음은 UE 동기·RA·재수립 수정이다. 베이스를 w49로 올리면 SIB19·T430[^T430] 관련 판정과 RA·재수립 구간 타이밍부터 다시 확인하는 것이 좋다.

표 2의 "확인할 점"은 제목을 보고 추정한 것이므로, 실제 영향은 PR 본문으로 확인해야 한다. 특히 #758은 channelmod의 ploss 값을 이득이 아니라 경로 손실로 해석하도록 바꾸므로, 잡음·경로 손실을 넣은 시험 설정은 같은 값이 다른 뜻이 될 수 있다.

**표 2. 시험에 영향이 있을 만한 항목**

| 주제 | 주차 | 번호 | 내용 | 확인할 점 |
| :---: | :---: | :---: | --- | --- |
| NTN | w46 | #1041 | NTN SIB19 subframe epoch 계산의 정수 절단 수정 | SIB19 epoch·T430 계산 결과가 달라질 수 있음 |
| NTN | w46 | #600 | LEO 위성용 동적 케플러 궤도 ephemeris 도입 | 새 설정 항목, 기존 GEO/고정 ephemeris 설정과의 호환 |
| NTN | w44 | #717 | 비주기 SRS 스케줄링에 NTN Koffset 반영 | SRS 타이밍 |
| NTN | w44 | #688 | NTN 설정 적용 시 UE 위치 읽기 | UE 위치 설정이 TA 계산에 반영되는지 |
| NTN | w40 | #598 | OCUDU gNB 연동 수정, ZMQ 기반 GEO NTN 구성 문서 | 참고 문서 |
| RRC 타이머 | w40 | #555 | 동기 이탈 중에도 RRC 프레임 타이머 진행 | T430·T310 등 타이머 만료 시점 |
| RRC 타이머 | w44 | #430 | TS 38.331 5.3.5.8.3대로 T304 만료 구현 | HO 실패 경로 |
| UE 동기 | w44 | #719, #825 | 음수 동기 오프셋을 다음 프레임에 정렬, 재동기 주파수 오프셋 수정 | 큰 지연·도플러에서 초기 동기 |
| UE 동기 | w45 | #909, #912 | 주파수 추적 이력 초기화, 재동기 전 TX 비우기 | 재동기 후 UL |
| UE 동기 | w47 | #1134 | 첫 프레임 전 초기 동기 시간 드리프트 보상 | 초기 접속 타이밍 |
| UE 동기 | w48 | #1157 | 두 번째 반프레임 PBCH 참조 시퀀스 선택 수정 | SSB 검출 |
| RA | w43 | #246, #774 | 2-step RA 개선, TC-RNTI 덮어쓰기·Msg3 경합 해소 수정 | RA 성공률, Msg3\~Msg4 흐름 |
| RA | w44 | #840, #920 | 새 RA 전 SRB0 요청 교체, 대기 RA UE 해제 타이머 | RA 재시도 |
| RA | w46 | #939, #911 | UE RA·HARQ 수정 모음, NCS 0 PRACH 상관 창 전체 탐색 | PRACH 검출 |
| RA | w48 | #1156, #1189 | Msg2 거부 후 RAR 창 유지, CFRA RAR 뒤 PUSCH 디코딩 | RAR 창 |
| RA | w49 | #1266, #1197, #903, #1173 | Msg3 재전송 CCE 확인, RA-RNTI 범위 C-RNTI 회피, 오래된 RA 제거, Msg4 HARQ-ACK 경로 | Msg3·Msg4 |
| 재수립 | w41\~w49 | #638, #744, #1018, #985, #660, #1040, #1214 | 다른 DU 재수립, 해제된 UE 거부, shortMAC-I 검증, 측정 보고 보류, PDU 세션 처리, CHOICE 검증, Context Setup Response 처리 | 재수립 시나리오 판정 |
| HARQ | w38, w47, w49 | #384, #782, #924, #998 | LBRM DL HARQ, 디코딩한 TB 재전송 ACK, HARQ 이력 유지, 복구 중 NDI 진행 | 긴 RTT에서 HARQ |
| rfsim | w38, w40 | #534, #609 | RFsim 빔 관리 재작성, 그로 인한 크래시 수정 | rfsim 기동 |
| rfsim | w43 | #758 | channelmod ploss를 이득이 아닌 경로 손실로 해석 | ploss 설정값의 의미가 바뀜 |
| rfsim | w44 | #684, #788 | 단위 이득 정수 누적 복원, 수신 안테나별 채널 입력 초기화 | 잡음·채널 모델 시험 |
| rfsim | w45, w47 | #871, #177 | 다중 UE rfsim CPU 감소, UE 여러 대 인터페이스 하나 | 배속·다중 UE |
| UE 설정 | w43, w47, w49 | #732, #1066, #1198 | PDU 세션 옵션 정리(ifname), USIM hex 엄격 검증, 인터페이스 호스트 마스크 | 기존 UE 실행 옵션·USIM 값이 그대로 통하는지 |
| CN | w45 | #641 | OAI CN5G v2.2.2 | 시험용 코어 버전 |

## 3. 계층별 정리

364건을 모두 11개 분류로 나누었다. 표마다 최신 주가 위에 오고, 같은 주 안에서는 UE, gNB, 공통 순서이다. "대상"은 제목과 코드 위치로 판단한 것이라 양쪽에 걸치는 항목도 있다. 분류도 제목을 보고 정한 것이므로 일부는 다른 분류에 넣을 수도 있다.

### 3.1. PHY (60건)

**표 3. PHY 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #1280 | UE | UE phy_cell_id 타입 수정 |
| w49 | #165 | gNB | gNB DLSCH가 CSI-RS 주위로 rate matching |
| w49 | #518 | gNB | I0 측정 AVX2 인라인 에너지 계산 |
| w49 | #1227 | gNB | TX write 재정렬: USRP TX 스레드용 샘플 유효성 유지 |
| w49 | #356 | 공통 | 2레이어 64/256QAM 저복잡도 near-ML LLR MIMO 검출 |
| w49 | #1174 | 공통 | UE SSB SINR, gNB DC PRB 잡음 측정 수정 |
| w48 | #1157 | UE | 두 번째 반프레임 PBCH 참조 시퀀스 선택 수정 |
| w48 | #560 | gNB | split8·7.2 gNB DL 디지털 빔포밍 |
| w48 | #584 | gNB | 변조·스크램블링을 스레드풀 심볼 작업으로 |
| w48 | #1172 | gNB | UCI 페이로드 누수, dlsch[] 경계 검사 수정 |
| w48 | #1203 | gNB | DLSCH 빔 선택 수정 |
| w48 | #1222 | gNB | TX write 재정렬: 준비된 샘플을 한 번에 write |
| w47 | #782 | UE | 이미 디코딩한 TB 재전송에 ACK |
| w47 | #1067 | UE | UE 수신 레이어 용량 초과 PDSCH 그랜트 폐기 |
| w47 | #1076 | UE | CQI 추정에서 CSI SINR을 부호 있는 값으로 |
| w47 | #1078 | UE | CSI-IM 전력 추정 정수 오버플로 방지 |
| w47 | #1134 | UE | 첫 프레임 전 초기 동기 시간 드리프트 보상 |
| w47 | #823 | gNB | delay·SRS TA 추정 IDFT 입력 사전 스케일 |
| w47 | #904 | gNB | L1→L2 인터페이스 정리 |
| w47 | #1117 | gNB | DLSCH TB 버퍼를 할당 방식대로 해제 |
| w47 | #1102 | 공통 | get_supported_bw_mhz() 경계 off-by-one |
| w46 | #434 | UE | NR UE split 7 초기 구현 |
| w46 | #911 | gNB | NCS 0에서 PRACH 상관 창 전체 탐색 |
| w45 | #619 | UE | UE의 UCI on PUSCH 추가 수정 |
| w45 | #909 | UE | 획득 후 주파수 추적 이력 초기화 |
| w45 | #912 | UE | 재동기 전 TX 후속 작업 비우기 |
| w45 | #918 | UE | RB별 PDCCH 채널 추정 유지 |
| w45 | #979 | UE | 16포트에 24/32포트 CSI-RS 검사 미적용 |
| w45 | #507 | gNB | SRS 8포트 PHY 지원 |
| w45 | #741 | gNB | NR PRACH 수정 |
| w45 | #910 | gNB | 트레이스 샘플 복사 전 PUSCH 워커 대기 |
| w44 | #719 | UE | 음수 동기 오프셋을 다음 프레임에 정렬 |
| w44 | #825 | UE | 재동기 시 주파수 오프셋 수정 |
| w44 | #824 | gNB | PUSCH 1비트 HARQ-ACK의 y placeholder 디스크램블 |
| w44 | #867 | gNB | L1 메모리 사용량 축소 |
| w44 | #789 | 공통 | SSB-pointA 오프셋을 k_SSB 격자로 검증 |
| w44 | #829 | 공통 | 128비트 경로에서 PTRS CPE 적용 |
| w44 | #832 | 공통 | periodicityAndOffset 없는 CSI-RS 자원 SIGFPE 수정 |
| w43 | #776 | gNB | UL 채널 추정 max_ch 누적 최대값 유지 |
| w43 | #749 | 공통 | signal_energy가 길이%4 나머지 샘플 포함 |
| w42 | #651 | 공통 | 심볼 마지막 RE의 2레이어 ML LLR 계산 |
| w41 | #573 | UE | 주파수 홉으로 PUCCH0 시퀀스 그룹 선택 |
| w41 | #620 | UE | TDD 설정 구조체 변경 |
| w41 | #661 | UE | UE LLR segfault 수정 |
| w41 | #266 | gNB | gNB L1 UCI on PUSCH |
| w41 | #582 | gNB | 4포트 교차편파 PDSCH 프리코딩 최적화 |
| w41 | #640 | gNB | PTRS 있을 때 심볼 병렬 처리 |
| w41 | #673 | gNB | SRS indication 메모리 누수 수정 |
| w41 | #659 | 공통 | DMRS 추가 위치 수정 |
| w40 | #537 | UE | PDSCH nvar 수정 |
| w40 | #629 | UE | UE_synch에서 음수 rx_offset 좌시프트 회피 |
| w40 | #626 | 공통 | 256-QAM LLR 비정렬 저장 수정 |
| w39 | #436 | UE | PDSCH 스크래치 버퍼 축소, LLR·레이어 디매핑 결합 |
| w39 | #401 | gNB | SRS 검출 실패 후 잘못된 출력 방지 |
| w38 | #384 | UE | LBRM에서 DL HARQ soft combining 수정, 재사용 HARQ PID 보호 |
| w38 | #447 | UE | PSS 탐색 dot_product 버퍼 오버플로 수정 |
| w38 | #545 | UE | UE PHY에서 FFT-shift 버퍼 사용 |
| w38 | #548 | UE | 주파수 보상의 CFO 양자화 제거 |
| w38 | #183 | gNB | gNB TX 최적화 |
| w38 | #547 | gNB | PUCCH F2 L1 계산 개선 |

### 3.2. MAC (58건)

**표 4. MAC 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #924 | UE | 수락한 DL HARQ 이력·TB 식별 유지 |
| w49 | #1173 | UE | 전용 PUCCH 자원 세트의 Msg4 HARQ-ACK을 일반 경로로 |
| w49 | #1240 | UE | csi_ReportConfigToAddModList 부재 시 방지 |
| w49 | #903 | gNB | 오래된 RA 프로세스 제거 |
| w49 | #998 | gNB | 복구 중 HARQ NDI 진행, 새 UL 그랜트 요청 |
| w49 | #1197 | gNB | RA-RNTI 범위에서 C-RNTI 뽑지 않음 |
| w49 | #1266 | gNB | Msg3 재전송 전 빈 CCE 확인 |
| w48 | #844 | UE | 설정된 P-Max 0 dBm 준수 |
| w48 | #949 | UE | MAC subPDU 길이 처리 수정 |
| w48 | #1156 | UE | Msg2 할당 거부 후에도 RAR 창 유지 |
| w48 | #777 | gNB | 밴드 조합 없는 UE의 최대 레이어 선택 수정 |
| w48 | #1148 | gNB | 셀 해제 함수 개선 |
| w48 | #1189 | gNB | CFRA RAR 뒤 PUSCH 디코딩 |
| w48 | #1220 | 공통 | BLER 표 로딩 경계·메모리 누수 수정 |
| w47 | #667 | UE | UE MAC BSR 수정 |
| w47 | #850 | UE | 수신 PDU 종류로 RAR 피드백 제외 |
| w47 | #1048 | UE | MAC 리셋 시 BSR 트리거 LCID 초기화 |
| w47 | #1143 | UE | data_ind[]가 차면 DL MAC PDU 파싱 중단 |
| w47 | #869 | gNB | gNB MAC 다수 UE 대응 |
| w47 | #928 | gNB | SIB1·other SIB와 슬롯당 SSB 2개의 VRB 예약 수정 |
| w47 | #956 | gNB | 빔 전환 시 기존 CSI-RS·CSI-IM 자원 해제 |
| w47 | #1042 | gNB | 범위 밖 RI·SSBRI/CRI CSI 리포트 폐기 |
| w47 | #1080 | gNB | UE capability를 알기 전엔 MIMO 레이어 1개 |
| w46 | #865 | UE | 예약된 antenna_ports 값의 DCI 1_1 폐기 |
| w46 | #939 | UE | RA·HARQ·다중 UE 수정 모음 |
| w46 | #954 | gNB | 주기당 빔 하나일 때 모든 eAxC에 PDU 빔 전송 |
| w46 | #982 | gNB | CellGroup 없는 UE의 SRB1/SRB2 서브 PDU 폐기 |
| w46 | #1043 | gNB | data_ind[]가 차면 UL MAC PDU 파싱 중단 |
| w45 | #842 | UE | modlist_coreset() NULL 역참조 수정 |
| w45 | #845 | UE | prohibit 타이머 만료 후 PHR 자격 유지 |
| w45 | #706 | gNB | 늦게 시작한 DU의 UL 스케줄링 수정 |
| w45 | #948 | gNB | nr_config_pusch_pdu에서 NULL DMRS 설정 방지 |
| w44 | #708 | UE | MAC이 해제한 전용 CORESET 해제 |
| w44 | #717 | UE | 비주기 SRS 스케줄링에 NTN Koffset 반영 |
| w44 | #840 | UE | 새 RA 전 오래된 SRB0 요청 교체 |
| w44 | #153 | gNB | MAC 스케줄러 UE 목록에 해시테이블 |
| w44 | #519 | gNB | 단순한 빔 전환 히스테리시스 |
| w44 | #920 | gNB | 대기 중 RA UE의 해제 타이머 처리 |
| w44 | #933 | gNB | 멀티셀을 향한 MAC 설정 리팩터링 |
| w44 | #814 | 공통 | LTE MAC dl_Bandwidth 범위 검사 수정 |
| w43 | #716 | UE | SI/RA용 DCI 1_0에 불필요한 PUCCH 검증 생략 |
| w43 | #774 | UE | TC-RNTI 덮어쓰기, C-RNTI Msg3 경합 해소 수정 |
| w43 | - | gNB | sched_lock 해제 후 UL RLC PDU를 RLC로 전달 |
| w43 | #420 | gNB | SRS 스케줄러 재작성 |
| w43 | #462 | gNB | 빔포밍 설정 리팩터링 |
| w43 | #670 | gNB | other SI 스케줄링의 SSB 순서·인덱스 수정 |
| w43 | #764 | gNB | 베어러 변경 시 CellGroupConfig 전달 |
| w43 | #246 | 공통 | 2-step RA 개선 |
| w43 | #734 | 공통 | SFN 랩어라운드에서 주기 occasion 검사 수정 |
| w42 | #689 | UE | 유휴 MAC sync ind, 반송파 미설정 재동조 무시 |
| w42 | #276 | gNB | 전용 BWP가 있는 F1/N2 핸드오버의 BWP 불일치 수정 |
| w41 | #646 | gNB | CORESET#0 스케줄 전 other SI PDCCH 설정 안 함 |
| w40 | #494 | gNB | 예약 UL 슬롯 스펙트럼 센싱 + Spectrum E3 서비스 모델 |
| w40 | #611 | gNB | RI와 무관하게 PMI 리포트 평가 |
| w39 | #593 | UE | DCI 0_0에서 설정된 DMRS 추가 위치 무시 |
| w39 | #561 | gNB | 공통 HARQ-ACK PUCCH 겹침, DCI의 pucch-ResourceCommon 수정 |
| w38 | #546 | UE | TRS가 MAC의 CQI를 덮어쓰는 문제 수정 |
| w38 | #269 | gNB | UE 100대 SR 처리 최적화 |

### 3.3. RRC (31건)

**표 5. RRC 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #1200 | gNB | rrc_send_paging_to_dus()가 페이징 메시지 복사본 소유 |
| w49 | #1214 | gNB | 재수립 시 UE Context Setup Response 받지 않음 |
| w49 | #1229 | gNB | rrc_gNB DRB ID·setup 목록 경계 검사 |
| w48 | #1119 | UE | verify_RRC에서 CSI 자원 포인터·SetupRelease 검사 |
| w48 | #1225 | UE | BCCH 길이·PRACH root index·CORESET shift 보존 |
| w48 | #1122 | gNB | E1 bearer modification 헬퍼 수정, E1 재수립에 적용 |
| w47 | #1040 | UE | RRCReestablishment criticalExtensions 선택 검증 |
| w47 | #666 | gNB | Xn 핸드오버 절차·시뮬레이터·문서 |
| w47 | #1081 | gNB | A3 측정 결과 선택 필드 검사 |
| w47 | #1105 | gNB | HO A3 히스테리시스 재검사에 0.5 dB 단위 적용 |
| w46 | #600 | UE | LEO 위성용 동적 케플러 궤도 ephemeris 도입 |
| w46 | #985 | UE | 재수립 중 측정 보고 보류 |
| w46 | #1031 | UE | RRCRelease IE 접근 전 criticalExtensions 선택 검증 |
| w46 | #1041 | UE | NTN SIB19 subframe epoch 계산 정수 절단 수정 |
| w46 | #660 | gNB | 재수립 후 대기 중 PDU 세션 처리 |
| w46 | #1017 | gNB | failureReportSCG 부재 시 역참조 방지 |
| w46 | #1018 | gNB | RRCReestablishmentRequest의 shortMAC-I 검증 |
| w46 | #1028 | gNB | SecurityModeCommand 없이 온 SecurityModeComplete 무시 |
| w45 | #744 | gNB | 코어가 해제한 UE의 재수립 거부 |
| w44 | #430 | UE | TS 38.331 5.3.5.8.3대로 T304 만료 구현 |
| w44 | #688 | UE | NTN 설정 적용 시 UE 위치 읽기 |
| w44 | #745 | UE | RadioBearerConfig·MeasObjectNR 선택 IE 부재 시 역참조 방지 |
| w44 | #917 | UE | RRCSetup 폴백 시 전용 측정 해제 |
| w44 | #853 | gNB | PDU 세션당 QoS flow 최대 64개 허용 |
| w43 | #704 | UE | dedicatedSIB1과 reconfigurationWithSync 동시 수신 처리 |
| w42 | #352 | gNB | UE capability feature set 처리 수정 |
| w42 | #630 | gNB | SRB1 전체 전송 |
| w42 | #652 | gNB | RRCReconfiguration 인코딩 실패 시 빌린 파라미터 분리 |
| w42 | #695 | gNB | UE capability enquiry에 서빙 셀 밴드 사용 |
| w41 | #638 | gNB | 다른 DU에서의 RRC 재수립 처리 |
| w40 | #555 | UE | 동기 이탈 중에도 RRC 프레임 타이머 진행 |

### 3.4. NAS·USIM·UE 데이터 경로 (21건)

**표 6. NAS·USIM·UE 데이터 경로 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #1198 | UE | PDU 세션 인터페이스 호스트 마스크 |
| w48 | #894 | UE | 무결성 실패 시 DL NAS COUNT 유지, Configuration Update Command 처리 |
| w48 | #916 | UE | PDU 세션 비트맵 선언 길이 준수 |
| w48 | #1194 | UE | UE 인터페이스별 policy routing 표 |
| w47 | #1066 | UE | USIM key·OPc·SQN·AMF 잘못된 hex 거부 |
| w47 | #1103 | UE | UICC PDU 세션 설정 한도 수정 |
| w46 | #1022 | UE | GUTI 아닌 mobile identity 거부 |
| w46 | #984 | 공통 | 5GMM·5GSM 헤더 디코더가 int 반환 |
| w45 | #792 | UE | mobile identity·Service Accept/Reject 디코딩 범위 초과 방지 |
| w44 | #783 | UE | TDD 표 초기화, CCCH 길이 검사, Service Reject 처리 등 견고성 |
| w44 | #849 | UE | Authentication Reject 남은 본문 길이 전달 |
| w44 | #896 | gNB | REGISTRATION ACCEPT 재전송 시 PDU 세션 없이 등록되는 문제 |
| w43 | #503 | UE | 설정한 APN 전송, Network Identifier와 매칭 |
| w43 | #732 | UE | UE PDU 세션 옵션 정리, ifname 옵션, 문서 |
| w41 | #432 | UE | PDU Session Modification 절차, QoS flow별 UL 트래픽 매칭 |
| w41 | #571 | UE | RX-TX UE capability 설정 가능 |
| w41 | #668 | UE | UE capability 파일이 없으면 오류로 종료 |
| w40 | #598 | UE | OCUDU gNB 연동 수정, ZMQ 기반 GEO NTN 구성 문서 |
| w39 | #520 | UE | 유휴 TUN 상향 트래픽 시 UE 발 Service Request |
| w38 | #496 | UE | Registration Accept 선택 IE 무한 루프 수정 |
| w38 | #498 | UE | PCO 컨테이너 루프 경계 검사 |

### 3.5. RLC·PDCP·GTP-U (10건)

**표 7. RLC·PDCP·GTP-U 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #787 | 공통 | PDCP COUNT 랩어라운드 감지·방지 |
| w49 | #866 | 공통 | PDCP RX 재정렬 목록 순차 SDU O(1) 추가 |
| w48 | #988 | gNB | gNB에서 RLC RLF 핸들러 사용 |
| w47 | #1112 | UE | RLC LCID 상태 인덱싱 수정 |
| w47 | #817 | 공통 | GTP-U 잘못된 데이터그램은 건너뜀 |
| w47 | #1145 | 공통 | STATUS 보고당 분할 SDU 재전송 1회 계산 |
| w43 | #773 | 공통 | RLC AM 시험·벤치마크의 수신 시간 진행 |
| w42 | #723 | 공통 | ntoh_int32_buf 부호 시프트 오버플로 수정 |
| w41 | #637 | gNB | N3 GTP Error Indication TEID를 outgoing_teid로 해석 |
| w40 | #614 | 공통 | 길이 0 GTP-U 확장 헤더 거부(무한 루프 방지) |

### 3.6. 인터페이스(NGAP·F1·E1·Xn·NRPPa·E2·FAPI) (38건)

**표 8. 인터페이스(NGAP·F1·E1·Xn·NRPPa·E2·FAPI) 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #1168 | gNB | E1AP UP 파라미터 디코딩 포인터 누적 수정 |
| w49 | #1187 | gNB | E1AP Inactivity·DL Data Notification 코덱 |
| w49 | #1163 | 공통 | F1AP UE Context Modification Required/Confirm/Refuse를 lib로 |
| w48 | #1186 | gNB | E1AP mod response flow_Failed_List 루프 경계 |
| w48 | #1204 | gNB | E1AP mod request flow_Mapping_Information 1회 할당 |
| w48 | #1211 | gNB | ICS의 CN Assistance index·UE Specific DRX 저장 |
| w48 | #891 | 공통 | nearRT-RIC 포트 설정 가능 |
| w47 | #913 | gNB | release 전달 전 UE identity 검증 |
| w47 | #1116 | gNB | decode_bearer_context_mod_req 성급한 DevAssert 제거 |
| w47 | #1133 | gNB | bearer_context_setup_req 비 NG-RAN segfault 방지 |
| w46 | #1021 | gNB | F1 Setup Failure의 Cause·Time To Wait·Transaction ID |
| w46 | #1045 | gNB | 호스트명 기반 node ID 부호 시프트 오버플로(NGAP·S1AP) |
| w46 | #1107 | gNB | NGAP Initial Context Setup 처리 use-after-free 수정 |
| w46 | #1008 | 공통 | NRPPa/F1AP TRP Information Response에 PRS 설정 |
| w46 | #1023 | 공통 | nfapi pullx32() 모든 옥텟 조립 |
| w45 | #822 | gNB | NGAP Served GUAMI·PLMN 수정 |
| w45 | #863 | gNB | E1AP TEID를 unsigned 32비트로 |
| w45 | #936 | gNB | XnAP RAN Paging·Retrieve UE Context Failure 선택 IE |
| w45 | #947 | gNB | NRPPa에서 주기 SRS를 semi-persistent로 보고하지 않음 |
| w45 | #953 | gNB | PUSCH·PUCCH RSSI를 FAPI 범위로 제한 |
| w45 | #753 | 공통 | F1AP 잘못된 목록 항목·확장에서 크래시 방지 |
| w44 | #761 | gNB | GUAMI AMF Set ID·Pointer를 BIT STRING으로 디코딩 |
| w44 | #833 | gNB | E1AP UP 보안 키를 문자열 아닌 바이트로 비교 |
| w44 | #862 | gNB | Bearer Context Modification Request 비트레이트 변환 수정 |
| w44 | #930 | gNB | E1 Setup Failure의 Time To Wait 디코딩 |
| w43 | #683 | gNB | gNB에서 미사용 FAPI PDU를 지우지 않음 |
| w43 | #733 | gNB | XnAP 전송 주소 버퍼 비정렬 접근 회피 |
| w43 | #737 | 공통 | NRPPa ASN.1을 Rel-17(TS 38.455 v17.4.0)로 |
| w43 | #747 | 공통 | nFAPI P7 언패커 개수 경계 검사 |
| w43 | #790 | 공통 | 미사용 FAPI PDU를 지우지 않음 |
| w42 | #680 | 공통 | FlexRIC 서브모듈을 v3.0.0으로 |
| w42 | #715 | 공통 | WLS P7 메시지 전송 수정 |
| w41 | #672 | 공통 | FAPI P5·P7이 전체 메시지 크기 반환 |
| w39 | #530 | gNB | XnAP RETRIEVE UE CONTEXT 인코딩·디코딩, 단위 시험 |
| w38 | #333 | gNB | XnAP 통합(빌드, 태스크, 인코더·디코더, ITTI) |
| w38 | #344 | gNB | E3AP 서비스 모델 기반 + post-FFT IQ L1-KPM |
| w38 | #550 | gNB | E1AP Modification Required에 Required-To-Modify 목록 추가 |
| w38 | #552 | gNB | E2SM-RC 요청형 리포트·핸드오버 제어 구현 |

### 3.7. 시뮬레이터(rfsim·vrtsim·zmq·physim) (26건)

**표 9. 시뮬레이터(rfsim·vrtsim·zmq·physim) 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #1242 | 공통 | 80 MHz, min_rxtxtime=2 vrtsim 성능 시험 |
| w49 | #1288 | 공통 | nr_ulsim 공간 스트림 인덱스 오버플로 |
| w48 | #1019 | 공통 | time server tick write 실패 시 polls[] 동기 유지 |
| w48 | #1217 | 공통 | 채널 모델 종류 출력 루프 경계 |
| w47 | #177 | UE | UE 여러 대가 인터페이스 하나 사용 |
| w47 | #405 | 공통 | PHY 시뮬레이터 자원 정리·종료 개선 |
| w47 | #922 | 공통 | vrtsim 스레드 코어 설정, 상대 종료 처리 |
| w47 | #1014 | 공통 | channelmod 설정 읽기 전 modellist_name 초기화 |
| w46 | #476 | 공통 | rfsim CI 수정 |
| w45 | #871 | UE | 다중 UE rfsim에서 UE CPU 사용 감소 |
| w45 | #830 | 공통 | PRS 물리 시뮬레이터 도입 |
| w45 | #952 | 공통 | NR 물리 시뮬레이터 정리 |
| w45 | #967 | 공통 | FFT + overlap-and-save 채널 파이프라인 |
| w44 | #943 | UE | nr-ue-nas-simulator 시작 시 백그라운드 시스템 기동 |
| w44 | #684 | 공통 | rfsim 단위 이득에서 정수 누적 복원 |
| w44 | #772 | 공통 | noise_device 상태를 인스턴스로, refresher 동작 |
| w44 | #788 | 공통 | rfsim 수신 안테나별 채널 모델 입력 초기화 |
| w43 | #657 | 공통 | zmq tx_poll_thread를 10ms 폴링 대신 큐 푸시로 깨움 |
| w43 | #735 | 공통 | zmq RX 변환 음수 샘플 반올림 수정 |
| w43 | #758 | 공통 | channelmod ploss를 이득이 아닌 경로 손실로 |
| w42 | #610 | 공통 | prach sim 0 나누기 수정 |
| w42 | #714 | 공통 | F1 rfsim 채널 모델에 실제 경로 손실 적용 |
| w40 | #609 | 공통 | #534(RFsim 빔 관리)로 생긴 RFsim 크래시 수정 |
| w38 | #534 | 공통 | RFsim 빔 관리 재작성 |
| w38 | #542 | 공통 | vrtsim taps.fbs 다운로드 재시도, 빈 파일 거부 |
| w38 | #562 | 공통 | vrtsim 채널 모델 5(빔포밍) 지원 |

### 3.8. O-RU·프런트홀·Aerial (24건)

**표 10. O-RU·프런트홀·Aerial 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #1084 | 공통 | UL U-plane 시퀀스 번호·전달 시간 수정 |
| w49 | #1247 | 공통 | 공용 프런트홀 코드를 fronthaul/common으로 |
| w48 | #1127 | 공통 | eAxC ID로 안테나별 SRS 전송 |
| w48 | #1190 | 공통 | DPDK EAL 초기화와 AAL LDPC 초기화 경쟁 수정 |
| w47 | #989 | 공통 | Section Type 3(PRACH) Extension 1+11 파싱 |
| w47 | #1096 | 공통 | O-RU가 PRACH kbar를 설정에서 자동 유도 |
| w47 | #1129 | 공통 | UL 빔 결합에 w 켤레전치 대신 전치 |
| w46 | #416 | 공통 | FHI72 새 split 7.2 API |
| w46 | #864 | 공통 | 여러 Section Type 1·3 C-plane 메시지 파싱 |
| w46 | #955 | 공통 | UL 코드북을 DL과 분리 |
| w45 | #569 | gNB | Nvidia Aerial L1 멀티셀 |
| w44 | #675 | 공통 | C-plane Section Extension 11 파싱 |
| w44 | #775 | 공통 | BFP 압축·해제 벡터화 |
| w42 | #707 | 공통 | O-RU 컴파일 경고 수정, CI에서 -Werror |
| w40 | #440 | 공통 | O-RU 코드북 기반 디지털 빔포밍 |
| w40 | #625 | 공통 | C-plane Section Extension 1 파싱 |
| w40 | #633 | 공통 | DPDK 가상 장치 인자 무관하게 해석 |
| w39 | #574 | 공통 | 광대역 하향 조각 유지, 버린 IQ 미집계 |
| w39 | #575 | 공통 | eAxC별 상향 시퀀스 번호 추적 |
| w39 | #576 | 공통 | 비압축 PRACH 페이로드를 PRB 수만큼 패딩 |
| w39 | #578 | 공통 | UTC 기준점의 분수 심볼 시간 유지 |
| w38 | #524 | 공통 | BFP 압축 O-RU CI 시험 추가 |
| w38 | #544 | 공통 | FHI72 K release 태그 갱신 |
| w38 | #564 | 공통 | O-RU eCPRI를 ethertype으로 매칭 |

### 3.9. 가속(LDPC·GPU·SIMD) (18건)

**표 11. 가속(LDPC·GPU·SIMD) 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #781 | 공통 | CUDA LDPC rate matching에서 Ncb 이후 LLR 0 |
| w48 | #720 | 공통 | CPU LDPC 디코더 반복 횟수·ldpctest 오프셋 수정 |
| w48 | #1027 | 공통 | Qualcomm IQ-9075 크로스컴파일, Hexagon CDSP LDPC 디코더 |
| w48 | #1051 | 공통 | UCI on PUSCH Polar rate matching 임의 E |
| w48 | #1097 | 공통 | aarch64 clang CRC 폴딩에 PMULL |
| w48 | #1101 | 공통 | x86 DFT 재작성, NR shifted-layout DFT/IDFT |
| w47 | #664 | 공통 | CUDA LDPC 동시 디코딩·조기 종료(최대 6배) |
| w47 | #1126 | 공통 | channel_pipeline AVX512 커널 |
| w46 | #514 | 공통 | LDPC 인코더 base graph 복원, 패리티 생성 4.8\~12배 |
| w46 | #959 | 공통 | AVX2 없을 때 c16multaddVectRealComplex 128비트 |
| w46 | #992 | 공통 | AVX2 없을 때 Polar 디코더 128비트 벡터 |
| w46 | #1085 | 공통 | AVX2 없을 때 mult_complex_vectors 128비트 |
| w43 | #713 | 공통 | x86 split-radix DFT 결합에 포화 연산 |
| w41 | #492 | 공통 | LDPC GPU 오프로드에 HIP(AMD ROCm) 백엔드 |
| w41 | #579 | 공통 | filler offset보다 짧은 rate-matched 블록 처리 |
| w41 | #631 | 공통 | channel_pipeline_gpu.cu assert 수정 |
| w38 | #448 | 공통 | NEON·SVE2 NewDFT 전 크기 지원 |
| w38 | #563 | 공통 | GPU channel_pipeline_init을 송수신 안테나 수 기준으로 최적화 |

### 3.10. 공통 런타임 (21건)

**표 12. 공통 런타임 변경**

| 주차 | 번호 | 대상 | 내용 |
| :---: | :---: | :---: | --- |
| w49 | #1256 | 공통 | telnetsrv recv() 오류를 연결 종료로 |
| w48 | #927 | UE | nrUE 메모리 정리 |
| w47 | #1140 | UE | actor 없이 처리한 슬롯 메시지 해제 |
| w46 | #402 | 공통 | 수신한 종료 시그널 보고 |
| w46 | #671 | 공통 | 시간 통계 히스토그램 |
| w46 | #870 | 공통 | NR 사이드링크 기본 통합 |
| w46 | #895 | 공통 | telnetsrv log show 크래시 수정 |
| w46 | #968 | 공통 | exit_function 제거 |
| w46 | #1094 | 공통 | sctp_get_sockinfo() sock 인자 검사 |
| w45 | #479 | 공통 | 수동 계산 대신 다차원 배열 |
| w44 | #838 | 공통 | seq_arr 축소 버퍼를 원소 크기로 계산 |
| w43 | #739 | 공통 | time_meas cpufreq 정리 |
| w43 | #751 | 공통 | 반복 중 컬렉션 변경 제거 |
| w43 | #795 | 공통 | uper_encode_to_new_buffer() 사용 수정 |
| w42 | #697 | UE | actor를 UE_thread 스택으로 이동 |
| w42 | #726 | 공통 | 태스크 완료 카운터 acq_rel 순서 |
| w42 | #727 | 공통 | read_version()이 EOF에서 0 반환 |
| w40 | #617 | 공통 | HMAC을 OpenSSL 기본 컨텍스트에서 가져옴 |
| w40 | #634 | 공통 | 중단된 ITTI·태스크 완료 대기 재시도 |
| w39 | #601 | 공통 | 사이드링크 통합 준비 정리 |
| w38 | #565 | 공통 | log2 올림·내림을 비트 연산으로 |

### 3.11. CI·빌드·문서 (57건)

**표 13. CI·빌드·문서 변경**

| 주차 | 번호 | 내용 |
| :---: | :---: | --- |
| w49 | - | 4x4 시험 may_fail |
| w49 | - | ldpctest test13/14 평균 인코딩 시간 상향 |
| w49 | - | 다중 안테나 처리량 요구치 하향 |
| w49 | - | phytest-timing feprx 기준 상향 |
| w49 | #859 | CI·빌드 UHD v4.11.0.0 |
| w48 | #1013 | HIP LDPC 오프로드 CI 시험 |
| w48 | #1100 | CentOS Stream 10 지원, CI를 RHEL9→CentOS10 |
| w48 | #1138 | PR 코멘트의 통과 단계가 실패로 보고되는 문제 |
| w48 | #1223 | Aerial 파이프라인 가속 |
| w47 | #1093 | Debug/ASan에서 test_channel_pipeline 시간 단축 |
| w47 | #1136 | sdap/nas 파일 끝 개행 |
| w46 | #696 | 커밋 트레일러에서 익명·AI 도구 이메일 거부 |
| w46 | #906 | Jenkins 릴리스 파이프라인, 릴리스 절차 문서 |
| w46 | #986 | Arm clang 단위 시험 |
| w46 | #1046 | arm/x86 단위 시험 UBSan |
| w46 | #1090 | log.h 사용처에 log_headers 링크 |
| w46 | #1095 | 단위 시험을 RelWithDebInfo로 빌드 |
| w45 | #641 | OAI CN5G v2.2.2로 갱신 |
| w45 | #780 | Benetel 550 4T2R n77 동적 압축 설정 문서 |
| w45 | #794 | CUDA 이미지 Ubuntu 24.04·CUDA 13.1 |
| w45 | #821 | aarch64 clang 빌드 |
| w44 | #665 | 소스·타깃 DU에서 F1 HO 재수립 CI 시험(Quectel) |
| w44 | #690 | 문서 개요 재구성 |
| w44 | #932 | Cobra FR1 CI에서 SRS 활성화 |
| w43 | - | UE 실행에 N310 RF2 체인 사용 |
| w43 | - | system_requirements.md에 U26/F44 추가 |
| w43 | #596 | Aerial-OAIUE 시험 GH1→DGX3 |
| w43 | #687 | CI 암묵 상태 정리 |
| w43 | #701 | DPDK를 pkg-config 타깃으로 링크 |
| w43 | #728 | libforms 있을 때만 rftest 빌드 |
| w43 | #736 | 빌드 시스템 include 정리 |
| w43 | #740 | vrtsim README 다중 UE 구성 데모 |
| w43 | #746 | aarch64 rotate_add 시험 1 LSB 오차 허용 |
| w43 | #755 | SA 예제에서 NG-U 포트 파라미터 사용 |
| w43 | #760 | LicenceAndFormattingCheck CI 검사 제거 |
| w43 | #766 | tracer GUI unused-parameter 경고 활성화 |
| w43 | #779 | CI에서 시험 브랜치와 함께 develop fetch |
| w43 | #819 | gNB MAC 시험에서 config 모듈 로드 |
| w42 | #516 | AGENTS.md에 주석·에이전트 커밋 절 추가 |
| w42 | #699 | v3.0.0 릴리스 노트 |
| w41 | #167 | 코드베이스 KPI 문서 |
| w41 | #677 | 문서 링크 수정 |
| w40 | #567 | GitHub PR head 로컬 머지 |
| w40 | #595 | TESTBenches.md 정리 |
| w40 | #624 | develop 푸시 시 내부 저장소 동기화 |
| w39 | - | vrtsim UE phytest 평균 타이밍 값 갱신 |
| w39 | - | phytest vrtsim UE에 NET_ADMIN 권한 부여 |
| w39 | #540 | unittest 이미지 정리 |
| w39 | #568 | 스크립트 기반 로그 수집 |
| w39 | #581 | 40 MHz M-plane 시험 대역폭 수정 |
| w39 | #588 | CI python 정리 |
| w39 | #589 | O-RU 라벨 지원 |
| w38 | - | PhySim GraceHopper 타이밍 기준 조정 |
| w38 | #186 | n100/n101 설정 파일 추가 |
| w38 | #435 | Metanoia Cobra FR1 CI, FR2 설정·문서 |
| w38 | #553 | UHD v4.11.0.0 |
| w38 | #556 | T tracer 컴파일 경고 수정 |

## 4. 주차별 태그

표 14는 태그 커밋으로 체크아웃해 비교할 때 쓰는 표이다. 커밋 해시는 Utah POWDER 미러의 태그 페이지에서 가져온 것이므로, 공식 저장소에서 `git rev-parse 2026.wNN^{commit}`으로 한 번 확인해야 한다. w41 태그 커밋에는 v3.0.0 태그도 함께 붙어 있다(미러 기준).

**표 14. 주차별 태그**

| 태그 | 날짜 | 커밋 | 항목 수 | 눈여겨볼 항목 |
| :---: | :---: | :---: | :---: | --- |
| 2026.w49 | 2026-12-04 | 62a0a27f | 33 | RA 수정 묶음(#1266, #1197, #903, #1173), 재수립 Context Setup(#1214), PDCP COUNT 랩어라운드(#787) |
| 2026.w48 | 2026-11-29 | 1144b7b4 | 38 | RAR 창(#1156), CFRA PUSCH(#1189), x86 DFT 재작성(#1101), CentOS 10 CI(#1100) |
| 2026.w47 | 2026-11-20 | 75d439de | 42 | Xn 핸드오버(#666), 초기 동기 드리프트(#1134), USIM hex 검증(#1066), CUDA LDPC(#664) |
| 2026.w46 | 2026-11-13 | cb98db5b | 42 | SIB19 epoch(#1041), LEO ephemeris(#600), 사이드링크(#870), UE split 7(#434), 재수립 보강 |
| 2026.w45 | 2026-11-06 | dfb296ab | 30 | 재동기(#909, #912), 해제된 UE 재수립 거부(#744), 다중 UE rfsim CPU(#871), CN5G v2.2.2(#641) |
| 2026.w44 | 2026-11-01 | 88245ba8 | 37 | T304(#430), NTN Koffset SRS(#717), NTN UE 위치(#688), rfsim 채널(#684, #788) |
| 2026.w43 | 2026-10-23 | cfee4c20 | 41 | 2-step RA(#246), TC-RNTI(#774), channelmod ploss 의미 변경(#758), SRS 스케줄러(#420) |
| 2026.w42 | 2026-10-16 | f80a8832 | 18 | v3.0.0 릴리스 노트(#699), 핸드오버 BWP(#276), F1 rfsim 경로 손실(#714) |
| 2026.w41 | 2026-10-09 | 6f89078b | 20 | 다른 DU 재수립(#638), PDU Session Modification(#432), HIP LDPC(#492) |
| 2026.w40 | 2026-10-04 | f8f76959 | 17 | RRC 타이머 동기 이탈 중 진행(#555), GEO NTN ZMQ 문서(#598), RFsim 크래시(#609) |
| 2026.w39 | 2026-09-25 | 29d5fa7d | 18 | UE Service Request(#520), O-RU 다수 |
| 2026.w38 | 2026-09-20 | 1c2f4d3c | 28 | XnAP(#333), RFsim 빔 관리(#534), DL HARQ LBRM(#384), CFO(#548) |
| **합계** |  |  | **364** |  |

항목 목록은 공식 GitLab API로 받은 태그 메시지(w38_w49.txt)에서, 태그 커밋 해시는 [POWDER 미러 태그 페이지](https://gitlab.flux.utah.edu/powder-mirror/oai/openairinterface5g/-/tags)에서 가져왔다.

---

[^PR]: PR = Pull Request (병합 요청)
[^NTN]: NTN = Non-Terrestrial Network (비지상 네트워크)
[^LEO]: LEO = Low Earth Orbit (저궤도)
[^SIB19]: SIB19 = System Information Block 19 (NTN 위성 정보·타이밍 정보)
[^SRS]: SRS = Sounding Reference Signal (상향 채널 측정 신호)
[^UE]: UE = User Equipment (단말)
[^RRC]: RRC = Radio Resource Control (무선 자원 제어)
[^NAS]: NAS = Non-Access Stratum (비접속 계층)
[^T304]: T304 = reconfigurationWithSync(핸드오버) 감시 타이머
[^RA]: RA = Random Access (랜덤 액세스)
[^DFT]: DFT = Discrete Fourier Transform (이산 푸리에 변환)
[^LDPC]: LDPC = Low-Density Parity-Check (저밀도 패리티 검사 부호)
[^HIP]: HIP = Heterogeneous-compute Interface for Portability (AMD GPU 프로그래밍 인터페이스)
[^CI]: CI = Continuous Integration (지속적 통합)
[^UHD]: UHD = USRP Hardware Driver
[^CN5G]: CN5G = OAI 5G Core Network
[^RedCap]: RedCap = Reduced Capability (저사양 단말)
[^PHY]: PHY = Physical layer (물리 계층)
[^MAC]: MAC = Medium Access Control (매체 접근 제어)
[^NGAP]: NGAP = NG Application Protocol (gNB와 AMF 사이)
[^F1]: F1 = gNB-CU와 gNB-DU 사이 인터페이스
[^E1]: E1 = gNB-CU-CP와 gNB-CU-UP 사이 인터페이스
[^Xn]: Xn = gNB 사이 인터페이스
[^NRPPa]: NRPPa = NR Positioning Protocol A (측위)
[^E2]: E2 = RAN 노드와 near-RT RIC 사이 인터페이스
[^FAPI]: FAPI = Functional Application Platform Interface (L1과 L2 사이)
[^rfsim]: rfsim = RF simulator (OAI 시뮬레이터, 무선 구간을 소프트웨어로 대신함)
[^zmq]: zmq = ZeroMQ (메시지 큐 라이브러리, 무선 구간 대용)
[^ORU]: O-RU = O-RAN Radio Unit
[^USIM]: USIM = Universal Subscriber Identity Module
[^GPU]: GPU = Graphics Processing Unit
[^SIMD]: SIMD = Single Instruction Multiple Data (벡터 연산 명령)
[^RLC]: RLC = Radio Link Control (무선 링크 제어)
[^PDCP]: PDCP = Packet Data Convergence Protocol
[^GTPU]: GTP-U = GPRS Tunnelling Protocol - User plane
[^T430]: T430 = NTN 상향 동기 유효 타이머 (SIB19 수신 시 시작)
