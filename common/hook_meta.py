#!/usr/bin/env python3
"""시험용 훅·수정 패치(<그룹 폴더>/*.patch, 첫 줄 '# <그룹>-hook')의 머리말 → JSON.
수정 패치 = 머리말 '# kind: fix'. 훅처럼 넣고 빼는 OAI 코드 수정 후보 (upstream에 아직 없는 수정을 시험해 보는 용도).
  이름 <그룹>_fix_<이름>.patch, 표지 <그룹>FIX-DIAG (RCFIX-DIAG, NTFIX-DIAG …: …-DIAG라 보호 훅이 커밋·push를 막음).
  annotate(): 판정에 '이 run에 수정 패치가 들어 있었는가'를 붙여, 새 OAI 버전에서 수정 패치가 아직 필요한지 가림
대시보드 '코드 수정' 표의 '내용' 칸에 훅 제목을 넣는 데 씀 (run이 결과 폴더에 hook_meta.json으로 남기고, summary가 읽음).

사용: hook_meta.py <패키지 루트(~/etrisat2)> [출력.json]   (출력을 빼면 표준 출력)
항목: name(패치 파일 이름, .patch 뺌), short(그룹 머리 뺀 이름), group(폴더), kind(hook|fix), marker(…-DIAG), title, tcs(제목의 TC 번호),
      files({경로: 더하는 줄 앞부분 최대 8줄}) — 더하는 줄은 '지금 소스에 이 훅이 들어 있는가'를 가리는 데 씀
"""
import glob, json, os, re, sys

TC_RE = re.compile(r"\b(?:NT|RC|RN|BL)-\d+(?:_\d+)?\b")


def scan(root):
    out = []
    for p in sorted(glob.glob(os.path.join(root, "*", "*.patch"))):
        try:
            t = open(p, errors="replace").read()
        except OSError:
            continue
        if not re.match(r"# [a-z0-9]+-hook", t):
            continue
        head = t.split("\n", 1)[0]
        mk = re.search(r"^# mark:\s*([A-Z][A-Z0-9]*-DIAG)", t, re.M) or re.search(r"([A-Z0-9]+-DIAG)", head)
        kd = re.search(r"^# kind:\s*(\w+)", t, re.M)
        title = re.search(r"^# title:\s*(.*)$", t, re.M)
        title = title.group(1).strip() if title else ""
        files, cur = {}, None
        for l in t.splitlines():
            if l.startswith("+++ b/"):
                cur = l[6:].strip(); files.setdefault(cur, [])
            elif cur and l.startswith("+") and not l.startswith("+++") and l[1:].strip() and len(files[cur]) < 8:
                files[cur].append(l[1:].strip())
        name = os.path.basename(p)[:-6]
        out.append(dict(name=name, short=name.split("_", 1)[1] if "_" in name else name, group=os.path.basename(os.path.dirname(p)),
                        kind="fix" if kd and kd.group(1).lower() == "fix" else "hook", marker=mk.group(1) if mk else "", title=title, tcs=list(dict.fromkeys(TC_RE.findall(title))), files=files))
    return out


# 알려진 직접 수정 (표지 없는 줄): 대시보드 '코드 수정' 표의 내용(같은 TC 수정은 같은 한 줄 주제 → 파일마다 한 번)·관련 TC. RC 대시보드(redcap_test.sh PURPOSE)와 같은 목록 — 고치면 둘 다
# (파일 이름, 추가 줄에 있는 문자열, TC, 내용)
KNOWN_FIX = [
    ("nr_radio_config.c", "ntn_Config_r17", "RC-01_1", "cellBarredNTN: NTN 설정이 있는 셀만"),
    ("nr_radio_config.c", "ue_dl_layers_from_fsc", "RC-09", "RedCap MIMO layer"),
    ("nr_radio_config.c", "bool redcap", "RC-09", "RedCap MIMO layer"),
    ("nr_radio_config.h", "bool redcap", "RC-09", "RedCap MIMO layer"),
    ("nr_radio_config.c", "ue_supported_layers = redcap", "RC-09", "RedCap MIMO layer"),
    ("nr_radio_config.c", "set_dl_maxmimolayers(", "RC-09", "RedCap MIMO layer"),
    ("mac_rrc_dl_handler.c", "rlc_long_sn", "RC-11", "RedCap small RLC SN (12비트)"),
    ("mac_rrc_dl_handler.c", "UE->is_redcap, cell", "RC-09", "RedCap MIMO layer"),
    ("rrc_gNB_radio_bearers.c", "pdcp_drb_long_sn_redcap_r17", "RC-12", "RedCap small PDCP SN (12비트)"),
    ("nr_ra_procedures.c", "LCID_CCCH_48_BITS_REDCAP", "RC-07", "RedCap Msg3 LCID 35 (UE --redcap)"),
    ("nr-uesoftmodem.h", "redcap", "RC-07", "RedCap Msg3 LCID 35 (UE --redcap)"),
    ("nr-ue.c", "redcap", "RC-07", "RedCap Msg3 LCID 35 (UE --redcap)"),
    ("mac_defs.h", "bool redcap", "RC-07", "RedCap Msg3 LCID 35 (UE --redcap)"),
    # 베이스라인에서 고친 것 (모든 그룹의 OAI 트리에 같이 들어 있음)
    ("asn1_msg.c", "bandNR = band", "BL-06", "UE capability band filter: 78 고정 → 설정한 셀 밴드"),
    ("asn1_msg.c", "const long band", "BL-06", "UE capability band filter: 78 고정 → 설정한 셀 밴드"),
    ("asn1_msg.h", "const long band", "BL-06", "UE capability band filter: 78 고정 → 설정한 셀 밴드"),
    ("rrc_gNB.c", "do_NR_SA_UECapabilityEnquiry(buffer, xid, band)", "BL-06", "UE capability band filter: 78 고정 → 설정한 셀 밴드"),
    ("test_asn1_msg.cpp", "do_NR_SA_UECapabilityEnquiry(buf, 0, 78)", "BL-06", "UE capability band filter: 78 고정 → 설정한 셀 밴드"),
    ("gNB_scheduler_uci.c", "sr.sr_payload[0] & 0x1", "BL-09", "SR·CSI가 겹칠 때 PUCCH format 2의 SR 처리, 사소한 개선 (2026.w37 이후 패치 불필요)"),
]
# 사소한 개선: 관련 TC로 표시만 하고, '이 수정으로 통과(MODIFIED)' 판단에는 쓰지 않음 (수정 없이도 Pass)
MINOR_FIX = {"gNB_scheduler_uci.c"}
MKD = re.compile(r"\b[A-Z0-9]+-DIAG\b")


def known_fix(fname, plus_lines):
    """표지 없는 추가 줄에서 알려진 직접 수정 찾기 → [(TC, 내용)]"""
    d = [l for l in plus_lines if l.strip() and not MKD.search(l)]
    return [(tc, txt) for fn, sig, tc, txt in KNOWN_FIX if fn == fname and any(sig in l for l in d)]


def hooks_in(meta, path, plus_lines):
    """이 파일의 추가 줄(plus_lines)에 실제로 들어 있는 훅들"""
    ps = {l.strip() for l in plus_lines if l.strip()}
    return [h for h in meta or [] if path in h.get("files", {}) and any(x in ps for x in h["files"][path])]


def applied_fixes(meta, diff_text):
    """이 run의 OAI 수정(oai.diff)에 들어 있던 수정 패치들 → {이름: 항목}. 패치가 더하는 줄이 diff의 더한 줄에 있으면 들어 있음"""
    plus = {}
    cur = None
    for l in (diff_text or "").splitlines():
        if l.startswith("+++ b/"):
            cur = l[6:].strip(); plus.setdefault(cur, set())
        elif cur and l.startswith("+") and not l.startswith("+++") and l[1:].strip():
            plus[cur].add(l[1:].strip())
    out = {}
    for h in meta or []:
        if h.get("kind") != "fix":
            continue
        if any(set(ls) & plus.get(fp, set()) for fp, ls in h.get("files", {}).items()):
            out[h["name"]] = h
    return out


def annotate(V, meta, diff_text):
    """판정(V: {TC: {result, action, checks, …}})에 수정 패치 정보를 붙인다. 돌려줌: {TC: [들어 있던 수정 패치 이름]}
      들어 있었고 Pass   → action MODIFIED + '수정 패치 X로 통과 (이 OAI 버전에는 아직 이 수정이 필요)'
      들어 있었고 그 밖  → '수정 패치 X를 넣은 상태의 결과 (수정 패치로도 안 됨 → 패치 다시 보기)'
      없었고 Pass        → 'upstream에 이미 반영된 것으로 보임 → 수정 패치 X 불필요'
      없었고 Fail·Partial → '수정 패치 X로 고칠 수 있는지: <그룹>_hooks.sh apply X → 빌드 → 이 회차 다시'"""
    if isinstance(V, list):   # 그룹 스크립트마다 판정을 리스트로 두기도 함
        V = {r.get("tc"): r for r in V if isinstance(r, dict)}
    fixes = [h for h in meta or [] if h.get("kind") == "fix" and h.get("tcs")]
    on = applied_fixes(meta, diff_text)
    used = {}
    for h in fixes:
        nm, sh = h["name"], h.get("short", h["name"])
        tool = {"ntn": "ntn/ntn_hooks.sh", "redcap": "redcap/rc_hooks.sh"}.get(h.get("group", ""), "common/oai_hooks.sh")
        for tc in h["tcs"]:
            r = V.get(tc)
            if not r or r.get("result") in ("미시험", "Not run", None):
                continue
            res = r.get("result")
            if nm in on:
                used.setdefault(tc, []).append(nm)
                if res == "Pass":
                    r["action"] = "MODIFIED"
                    line = f"◆ 수정 패치 {sh} 넣은 상태로 통과 → 이 OAI 버전에는 아직 이 수정이 필요 (upstream 미반영). 새 버전에서 패치 없이 다시 보면 반영 여부를 앎"
                else:
                    line = f"◆ 수정 패치 {sh} 넣은 상태의 결과 → 패치로도 해결 안 됨 (패치를 이 OAI 버전에 맞게 다시 보기)"
            elif res == "Pass" and r.get("action") == "MODIFIED":   # 표지 없는 직접 수정으로 통과
                line = f"– 수정 패치 {sh} 대신 직접 수정으로 통과 (직접 수정을 빼고 패치 없이 돌려야 upstream 반영 여부를 앎)"
            elif res == "Pass":
                line = f"– 수정 패치 {sh} 없이 통과 → upstream에 이미 반영된 것으로 보임 (이 버전에서는 패치 불필요)"
            elif res in ("Fail", "Partial"):
                line = f"– 수정 패치 {sh}로 고쳐지는지: {tool} apply {sh} → 빌드 → 이 회차 다시 ({h.get('title', '')[:60]})"
            else:
                continue
            r.setdefault("checks", []).append(line)
            if r.get("table") is not None or r.get("notes") is not None:
                r["notes"] = (r.get("notes") or []) + [line]
            r["fix_patches"] = sorted(set(r.get("fix_patches", []) + ([nm] if nm in on else [])))
    return used


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    r = scan(sys.argv[1])
    if len(sys.argv) > 2:
        with open(sys.argv[2], "w") as f:
            json.dump(r, f, ensure_ascii=False, indent=1)
    else:
        json.dump(r, sys.stdout, ensure_ascii=False)
