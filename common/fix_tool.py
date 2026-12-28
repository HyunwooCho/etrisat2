#!/usr/bin/env python3
"""수정 패치 도구 — oai_hooks.sh extract / port 가 부름 (직접 불러도 됨)

extract <OAI_DIR> <패키지 루트> [--force] [--only TC ...]
    OAI 작업 트리의 커밋하지 않은 수정(git diff HEAD) 가운데 표지 없는 줄(직접 수정)을 hunk별로 나눠,
    common/hook_meta.py KNOWN_FIX(파일 + 추가 줄 문자열 → TC·주제)로 항목을 가린 뒤 항목마다 수정 패치 하나로 저장.
      <그룹 폴더>/<접두사>_fix_<이름>.patch, 머리말 '# kind: fix', '# base: <커밋>' (이 수정을 만든 OAI 커밋)
      더하는 줄마다 표지(RCFIX-DIAG …)를 붙임 → 훅처럼 넣고 빼고, 보호 훅이 커밋·push를 막음
    한 파일에 여러 항목이 있어도 hunk 단위로 나뉨. 어느 항목인지 모를 hunk·두 항목이 섞인 hunk는 목록으로 알려 줌

port <OAI_DIR> <패치> [--base <커밋>] [--write]
    다른 OAI 버전에서 만든 패치(훅·수정 패치 모두)를 지금 OAI 커밋(HEAD)에 맞게 다시 만든다 (세 갈래 병합).
      base = 패치를 만든 커밋 (머리말 '# base:' 또는 --base). 지금 저장소에 그 커밋이 있어야 함 (없으면 git fetch --tags)
      파일마다: base 원본에 패치를 넣은 것 ↔ base 원본 ↔ 지금 HEAD 파일을 git merge-file로 합침
        충돌 없음 → 지금 HEAD 기준 hunk로 새 패치 (<패치>.ported, --write면 바꿔 쓰고 예전 것은 <그룹 폴더>/.port_backup/)
        충돌     → 먼저 '표지 줄만 더한 충돌'은 저절로 풂: 패치 쪽이 base에 표지(…-DIAG) 줄을 앞이나 뒤에 더한 것뿐이면
                   지금 HEAD 쪽을 그대로 두고 그 표지 줄만 같은 쪽에 붙임 (우리 줄을 바꾸지 않으므로 안전)
                   단 더한 줄이 인자 목록의 한 줄(쉼표로 끝남: 함수 인자·호출 인자)이면 순서가 뜻을 가지므로 풀지 않고 남김
                   남은 충돌(우리가 기존 줄을 고친 곳 등)은 <그룹 폴더>/.port_work/<이름>/<파일>에 충돌 표시
                   (<<<<<<< HEAD ||||||| base ======= 패치 >>>>>>>)를 남김. 그 파일을 고친 뒤 port를 다시 부르면 고친 내용으로 패치를 만듦
                   .port_work/<이름>/.target에 그때의 OAI 커밋을 적어 둠: 다른 커밋으로 포팅할 때는 그 손 풀이를 쓰지 않고
                   .port_work/<이름>@<커밋10자>로 옮겨 둔 뒤 새로 병합
    작업 트리는 건드리지 않음 (HEAD의 파일 내용으로만 계산)
"""
import difflib, os, re, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import hook_meta  # noqa: E402

MARK_ANY = re.compile(r"\b[A-Z][A-Z0-9]*-DIAG\b")
# TC 머리 → (그룹 폴더, 패치 접두사, 머리말 그룹, 표지)
GRP = {"RC": ("redcap", "rc", "rc", "RCFIX-DIAG"), "NT": ("ntn", "ntn", "ntn", "NTFIX-DIAG"),
       "BL": ("baseline", "bl", "bl", "BLFIX-DIAG"), "RN": ("rc_ntn", "rn", "rn", "RNFIX-DIAG")}
# 항목(TC) → 패치 이름. 없으면 TC 번호로
SLUG = {"RC-01_1": "cellbarredntn", "RC-09": "mimolayer", "RC-11": "smallsn_rlc", "RC-12": "smallsn_pdcp",
        "RC-07": "msg3lcid", "BL-06": "bandfilter", "BL-09": "srcsi"}
UE_PATH = re.compile(r"NR_MAC_UE|RRC/NR_UE|NR_UE_|nr-ue\.c|nr-uesoftmodem|SCHED_NR_UE")


def git(d, *a, check=True):
    r = subprocess.run(["git", "-C", d, *a], capture_output=True, text=True)
    if check and r.returncode:
        sys.exit(f"git {' '.join(a)}: {r.stderr.strip()}")
    return r.stdout


def hunks_of_diff(text):
    """diff → [{file, head, lines}] (hunk마다). hunk 머리 @@ -a,o +b,n @@의 줄 수만큼 읽음
    (줄 수로 끝을 정해야 다음 파일 머리 '--- a/…'를 앞 hunk의 지울 줄로 잘못 읽지 않음)"""
    out, f, cur, o, n = [], None, None, 0, 0
    for l in text.splitlines():
        if cur is not None and (o > 0 or n > 0):
            t = l[:1] if l else " "
            if t == "\\":
                cur["lines"].append(l); continue
            cur["lines"].append(l if l else " ")
            if t == " ": o -= 1; n -= 1
            elif t == "-": o -= 1
            elif t == "+": n -= 1
            continue
        if cur is not None and l.startswith("\\"):
            cur["lines"].append(l); continue
        cur = None
        if l.startswith("diff --git "):
            f = None
        elif l.startswith("+++ "):
            p = l[4:].strip(); f = p[2:] if p.startswith("b/") else (None if p == "/dev/null" else p)
        elif l.startswith("@@") and f:
            m = re.match(r"@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@", l)
            o = int(m.group(1)) if m and m.group(1) is not None else 1
            n = int(m.group(2)) if m and m.group(2) is not None else 1
            cur = dict(file=f, head=l, lines=[]); out.append(cur)
    return out


def mark_line(s, mk, path):
    """더하는 줄에 표지를 붙임 (C·C++: 줄 끝 // 표지, 매크로 이어짐 '\\' 앞은 /* 표지 */, 그 밖: # 표지)"""
    if MARK_ANY.search(s):
        return s
    if re.search(r"\.(c|h|cc|cpp|hpp)$", path):
        if s.rstrip().endswith("\\"):
            b = s.rstrip()[:-1].rstrip()
            return f"{b} /* {mk} */ \\"
        return f"{s.rstrip()}  // {mk}" if s.strip() else f"// {mk}"
    return f"{s.rstrip()}  # {mk}" if s.strip() else f"# {mk}"


def unmark(s):
    """mark_line의 반대 (검증용): 붙인 표지를 떼어 원래 줄로"""
    s = re.sub(r" /\* [A-Z][A-Z0-9]*-DIAG \*/ \\$", lambda m: " \\", s)
    s = re.sub(r"^(//|#) [A-Z][A-Z0-9]*-DIAG$", "", s)
    return re.sub(r"  (//|#) [A-Z][A-Z0-9]*-DIAG$", "", s)


def recount(head, lines):
    o = sum(1 for l in lines if l[:1] in (" ", "-")); n = sum(1 for l in lines if l[:1] in (" ", "+"))
    m = re.match(r"@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(.*)", head)
    return f"@@ -{m.group(1)},{o} +{m.group(2)},{n} @@{m.group(3)}"


def cmd_extract(oai, root, force=False, only=(), partial=False):
    head = git(oai, "rev-parse", "HEAD").strip(); desc = git(oai, "describe", "--tags", "--always", check=False).strip()
    H = hunks_of_diff(git(oai, "diff", "--no-color", "--no-ext-diff", "HEAD", "--", "*.c", "*.h", "*.cpp", "*.cc"))
    items, unk, mixed = {}, [], []
    for h in H:
        plus = [l[1:] for l in h["lines"] if l.startswith("+")]
        direct = [l for l in plus if l.strip() and not MARK_ANY.search(l)]
        if not direct:
            continue   # 훅 줄(표지)만 있는 hunk: 수정 패치가 아님
        if len(direct) != len([l for l in plus if l.strip()]):
            mixed.append((h, "표지 줄(훅)과 직접 수정이 한 hunk에 섞임 → 훅을 빼고(revert) 다시 extract"))
            continue
        hit = list(dict.fromkeys((tc, txt) for tc, txt in hook_meta.known_fix(os.path.basename(h["file"]), plus)))
        tcs = list(dict.fromkeys(tc for tc, _ in hit))
        if not tcs:
            unk.append(h)
        elif len(tcs) > 1:
            mixed.append((h, f"여러 항목이 한 hunk에 있음: {', '.join(tcs)}"))
        else:
            items.setdefault(tcs[0], dict(topic=hit[0][1], hunks=[]))["hunks"].append(h)
    for h, why in mixed:
        print(f"[MIXED] {h['file']} {h['head']}: {why}")
    for h in unk:
        first = next((l[1:].strip() for l in h["lines"] if l.startswith("+") and l[1:].strip()), "")
        tcs_f = sorted({tc for tc_it, it in items.items() for x in it["hunks"] if x["file"] == h["file"] for tc in [tc_it]})
        print(f"[UNKNOWN] {h['file']} {h['head']}: {first[:70]}" + (f"  (같은 파일의 항목: {', '.join(tcs_f)})" if tcs_f else ""))
    if (mixed or unk) and not partial:
        print(f"→ 패치를 만들지 않음: 항목을 모르는 hunk {len(unk)}개·나누지 못한 hunk {len(mixed)}개가 있어, 만들면 일부 hunk가 빠진 패치가 됨"
              " (예: 함수 선언만 바뀌고 호출부가 빠져 빌드 실패).\n  common/hook_meta.py KNOWN_FIX에 (파일, 추가 줄 문자열, TC, 주제)를 더한 뒤 다시 extract"
              " (빠진 채로라도 만들려면 --partial)")
        return []
    made = []
    for tc, it in items.items():
        if only and tc not in only:
            continue
        g = GRP.get(tc.split("-")[0])
        if not g:
            print(f"[SKIP] {tc}: 그룹을 모름"); continue
        gdir, pre, hg, mk = g
        name = f"{pre}_fix_{SLUG.get(tc, tc.lower().replace('-', ''))}"
        path = os.path.join(root, gdir, name + ".patch")
        if os.path.exists(path) and not force:
            print(f"[EXISTS] {os.path.relpath(path, root)} — 바꾸려면 --force"); it["skip"] = True; continue
        bins = sorted({"nr-uesoftmodem" if UE_PATH.search(h["file"]) else "nr-softmodem" for h in it["hunks"]})
        body, lastf = [], None
        for h in it["hunks"]:
            if h["file"] != lastf:
                body += [f"--- a/{h['file']}", f"+++ b/{h['file']}"]; lastf = h["file"]
            ls = [("+" + mark_line(l[1:], mk, h["file"])) if l.startswith("+") else l for l in h["lines"]]
            body += [recount(h["head"], ls)] + ls
        hdr = [f"# {hg}-hook", "# kind: fix", f"# mark: {mk}", f"# title: {tc} {it['topic']}",
               f"# base: {head} ({desc})", f"# bins: {' '.join(bins)}",
               f"# env: OAI {desc}에서 직접 수정한 것을 fix_tool.py extract로 옮김. 다른 버전에는 port로 맞춤"]
        os.makedirs(os.path.dirname(path), exist_ok=True)
        open(path, "w").write("\n".join(hdr + body) + "\n")
        made.append(path)
        it["text"] = "\n".join(hdr + body) + "\n"
        print(f"[CREATED] {os.path.relpath(path, root)}  {tc} {it['topic']} — hunk {len(it['hunks'])}개, 파일 "
              + ", ".join(dict.fromkeys(os.path.basename(h['file']) for h in it['hunks'])))
    if not (items or mixed or unk):
        print("직접 수정 없음 (표지 없는 .c·.h 변경이 없음)")
    if made:
        verify(oai, list(items.values()))
    return made


def verify(oai, its):
    """만든 패치들을 HEAD 파일에 넣고 표지를 떼면 지금 작업 트리의 직접 수정과 같은지 (빠진 hunk·잘못 나뉜 것을 찾음)"""
    allh = [h for it in its for h in it["hunks"]]
    files = list(dict.fromkeys(h["file"] for h in allh)); bad = []
    for f in files:
        o = subprocess.run(["git", "-C", oai, "show", f"HEAD:{f}"], capture_output=True, text=True).stdout
        t = o
        for h in [h for h in allh if h["file"] == f]:
            pre = "\n".join(l[1:] for l in h["lines"] if l[:1] in (" ", "-")) + "\n"
            post = "\n".join(l[1:] for l in h["lines"] if l[:1] in (" ", "+")) + "\n"   # 표지 붙이기 전 원래 줄 (나눈 것이 빠짐없는지만 봄)
            if cnt(t, pre) != 1:
                bad.append(f"{f}: hunk {h['head']}의 원래 모습이 HEAD 파일에 {cnt(t, pre)}번 (정확히 1번이어야 넣을 수 있음)"); continue
            t = rep(t, pre, post)
        wt = open(os.path.join(oai, f), errors="replace").read()
        wt_direct = "\n".join(l for l in wt.split("\n") if not MARK_ANY.search(l))   # 훅 줄(표지)은 비교에서 뺌
        if "\n".join(t.split("\n")) != wt_direct and t != wt:
            bad.append(f"{f}: 패치를 모두 넣어도 작업 트리와 다름 (빠진 hunk가 있거나 훅 줄과 섞임)")
    if bad:
        print("[VERIFY FAIL]\n  " + "\n  ".join(bad))
    else:
        print(f"[VERIFY OK] 만든 패치를 HEAD에 모두 넣으면(표지 제외) 지금 작업 트리의 직접 수정과 같음 — 파일 {len(files)}개")


# ---------------------------------------------------------------- port
def parse_patch(path):
    t = open(path).read()
    hdr = [l for l in t.splitlines() if l.startswith("# ")]
    H = hunks_of_diff("diff --git x\n" + "\n".join(l if not l.startswith("+++ ") else l for l in t.splitlines() if not l.startswith("# ")))
    for h in H:
        h["pre"] = "\n".join(l[1:] for l in h["lines"] if l[:1] in (" ", "-")) + "\n"
        h["post"] = "\n".join(l[1:] for l in h["lines"] if l[:1] in (" ", "+")) + "\n"
    return hdr, H


cnt = lambda t, s: ("\n" + t).count("\n" + s)
rep = lambda t, a, b: ("\n" + t).replace("\n" + a, "\n" + b, 1)[1:]


def new_hunks(f, ours, merged):
    """ours → merged hunk. 원래 모습이 ours에 정확히 1번 있어야 넣을 수 있으므로, 아니면 문맥을 늘림"""
    def udiff(n):   # git diff --histogram: difflib보다 정렬이 좋아 같은 줄('}'·빈 줄)을 지웠다 다시 넣는 일이 없음
        with tempfile.TemporaryDirectory() as td:
            pa, pb = os.path.join(td, "ours"), os.path.join(td, "merged")
            open(pa, "w").write(ours); open(pb, "w").write(merged)
            r = subprocess.run(["git", "diff", "--no-index", "--no-color", "--histogram", f"-U{n}", pa, pb], capture_output=True, text=True)
        L = r.stdout.splitlines()
        i = next((k for k, l in enumerate(L) if l.startswith("@@")), len(L))
        return [f"--- a/{f}", f"+++ b/{f}"] + L[i:]
    for n in (3, 5, 8, 12):
        d = udiff(n)
        hs = hunks_of_diff("diff --git x\n" + "\n".join(d))
        ok = all(cnt(ours, "\n".join(l[1:] for l in h["lines"] if l[:1] in (" ", "-")) + "\n") == 1 for h in hs)
        if ok:
            return d
    return d


# 인자 목록의 한 줄(함수 인자 'bool redcap,'·호출 인자 'false,'처럼 쉼표로 끝남) — 순서가 뜻을 가지므로 저절로 풀지 않음
#   (upstream이 인자를 더한 자리에 끼우면 순서가 어긋나도 컴파일되는 일이 있음). '{'로 시작하는 표의 한 행은 순서와 무관해 제외
PARAM_LINE = re.compile(r"^\s*[^\s{#].*,\s*$")
CODE_ONLY = lambda l: re.sub(r"/\*.*?\*/|//.*$", "", l.rstrip("\n")).rstrip()
CONFLICT3 = re.compile(r"^<<<<<<< [^\n]*\n(.*?)^\|\|\|\|\|\|\| [^\n]*\n(.*?)^=======\n(.*?)^>>>>>>> [^\n]*\n", re.M | re.S)


def auto_resolve(text):
    """diff3 충돌 가운데 '패치 쪽 = base + 앞·뒤에 모인 표지 줄'인 것만 'HEAD 쪽 + 표지 줄'로 풂 → (글, 푼 수, 남은 수)"""
    done = left = 0
    def fix(m):
        nonlocal done, left
        ours, base, theirs = m.group(1), m.group(2), m.group(3)
        tl = theirs.splitlines(True)
        mk = [bool(MARK_ANY.search(l)) for l in tl]
        if not any(mk) or [l for l, k in zip(tl, mk) if not k] != base.splitlines(True):
            left += 1; return m.group(0)          # 우리가 기존 줄을 고쳤거나 지움 → 판단 필요
        if any(k and PARAM_LINE.match(CODE_ONLY(l)) for l, k in zip(tl, mk)):
            left += 1; return m.group(0)          # 더한 줄이 함수 인자 → 넣을 자리(순서)는 판단 필요
        if all(mk):                               # base가 비어 있던 자리에 표지 줄만: HEAD 쪽 뒤에
            done += 1; return ours + theirs
        i = 0
        while mk[i]: i += 1                       # 앞에 모인 표지 줄
        j = len(tl)
        while mk[j - 1]: j -= 1                   # 뒤에 모인 표지 줄
        if any(mk[i:j]):
            left += 1; return m.group(0)          # base 줄 사이에 끼운 표지 줄 → HEAD 쪽 어디에 둘지 모름
        done += 1
        return "".join(tl[:i]) + ours + "".join(tl[j:])
    return CONFLICT3.sub(fix, text), done, left


def cmd_port(oai, patch, base=None, write=False):
    hdr, H = parse_patch(patch)
    meta = {l[2:].split(":", 1)[0].strip(): l[2:].split(":", 1)[1].strip() for l in hdr if ":" in l}
    base = base or (meta.get("base", "").split() or [""])[0]
    if not base:
        sys.exit(f"{patch}: 머리말 '# base: <커밋>'이 없음 → --base <패치를 만든 OAI 커밋·태그>")
    if subprocess.run(["git", "-C", oai, "cat-file", "-e", f"{base}^{{commit}}"], capture_output=True).returncode:
        sys.exit(f"이 저장소에 base 커밋이 없음: {base} → git -C {oai} fetch --tags origin (또는 그 버전을 받은 원격 추가)")
    head = git(oai, "rev-parse", "HEAD").strip(); desc = git(oai, "describe", "--tags", "--always", check=False).strip()
    up = meta.get("upstream", "").split()   # '# upstream: 2026.w37' = 그 버전부터 upstream에 반영 → 그 뒤 버전에는 맞출 필요 없음
    if up and subprocess.run(["git", "-C", oai, "merge-base", "--is-ancestor", up[0], "HEAD"], capture_output=True).returncode == 0:
        print(f"맞출 필요 없음: {up[0]}부터 upstream에 반영된 수정 (# upstream:) → 지금 {desc}에서는 이 패치를 쓰지 않음")
        return 0
    if git(oai, "rev-parse", f"{base}^{{commit}}").strip() == head:
        print(f"옮길 필요 없음: 지금 OAI({oai}, {desc})가 패치의 base와 같은 커밋 → 그대로 apply 가능.\n"
              f"  다른 버전에 맞추려면 그 트리를 OAI_DIR로: OAI_DIR=<다른 버전 트리> oai_hooks.sh port …")
        return 0
    gdir = os.path.dirname(os.path.abspath(patch)); name = os.path.basename(patch)[:-6]
    # 버전별 보관(.port_backup/<이름>@<커밋 10자>.patch): 지금 HEAD용으로 맞춰 둔 것이 있으면 병합하지 않고 그것으로 바꿈
    bk = os.path.join(gdir, ".port_backup"); kept = os.path.join(bk, f"{name}@{head[:10]}.patch")
    if os.path.isfile(kept):
        if not write:
            print(f"보관해 둔 {desc}용 패치가 있음: {kept} → --write면 병합 없이 그것으로 바꿈"); return 0
        os.makedirs(bk, exist_ok=True)
        cur = os.path.join(bk, f"{name}@{git(oai, 'rev-parse', base).strip()[:10]}.patch")
        if not os.path.exists(cur): import shutil; shutil.copy2(patch, cur)
        import shutil; shutil.copy2(kept, patch)
        print(f"보관해 둔 {desc}용 패치로 바꿈 (병합 없음): {os.path.basename(kept)}  — 지금까지 쓰던 것은 {os.path.basename(cur)}로 보관")
        return 0
    work = os.path.join(gdir, ".port_work", name)
    stamp = os.path.join(work, ".target")   # 손 풀이를 만든 OAI 커밋 (다른 커밋의 것은 쓰지 않음)
    if os.path.isdir(work):
        old = open(stamp).read().strip() if os.path.exists(stamp) else ""
        if old != head:
            import shutil
            dest = f"{work}@{old[:10] or '모름'}"
            shutil.rmtree(dest, ignore_errors=True); os.replace(work, dest)
            print(f"  남은 손 풀이는 다른 OAI 커밋({old[:10] or '기록 없음'})의 것 → 쓰지 않고 {os.path.relpath(dest, gdir)}로 옮겨 둠, 새로 병합")
    files = list(dict.fromkeys(h["file"] for h in H))
    out, conflicts, same = [], [], 0
    for f in files:
        b = subprocess.run(["git", "-C", oai, "show", f"{base}:{f}"], capture_output=True, text=True)
        o = subprocess.run(["git", "-C", oai, "show", f"HEAD:{f}"], capture_output=True, text=True)
        if b.returncode:
            sys.exit(f"base {base}에 파일 없음: {f}")
        if o.returncode:
            conflicts.append(f"{f}: 지금 HEAD에 파일 없음 (옮겨졌거나 이름이 바뀜) → 대상 파일을 찾아 패치를 손으로 옮겨야 함"); continue
        bt, ot = b.stdout, o.stdout
        theirs = bt
        for h in [h for h in H if h["file"] == f]:
            if cnt(theirs, h["pre"]) != 1:
                sys.exit(f"{f}: 패치가 base {base[:10]}와도 맞지 않음 (base가 틀렸거나 패치가 다른 버전에서 만들어짐)")
            theirs = rep(theirs, h["pre"], h["post"])
        wf = os.path.join(work, f)
        if os.path.exists(wf):   # 손으로 푼 결과
            merged = open(wf).read()
            if re.search(r"^(<<<<<<<|>>>>>>>)", merged, re.M):
                conflicts.append(f"{f}: 아직 충돌 표시가 남음 → {wf}"); continue
            print(f"  {f}: 손으로 푼 파일 씀 ({os.path.relpath(wf, gdir)})")
        else:
            with tempfile.TemporaryDirectory() as td:
                p = {k: os.path.join(td, k) for k in ("ours", "base", "theirs")}
                for k, v in (("ours", ot), ("base", bt), ("theirs", theirs)):
                    open(p[k], "w").write(v)
                r = subprocess.run(["git", "merge-file", "-p", "--diff3", "-L", f"HEAD {desc}", "-L", f"base {base[:10]}", "-L", "패치",
                                    p["ours"], p["base"], p["theirs"]], capture_output=True, text=True)
            merged = r.stdout
            if r.returncode:
                merged, done, left = auto_resolve(merged)
                if done:
                    print(f"  {f}: 표지 줄만 더한 충돌 {done}곳은 저절로 풂 ({desc} 쪽 + 표지 줄)")
                if left:
                    os.makedirs(os.path.dirname(wf), exist_ok=True); open(wf, "w").write(merged)
                    open(stamp, "w").write(head + "\n")
                    conflicts.append(f"{f}: 충돌 {left}곳 (우리가 고친 줄이 겹치거나, 인자 목록처럼 넣을 자리를 판단해야 함) → {wf} 를 고친 뒤 다시 port"); continue
        if merged == ot:
            same += 1; print(f"  {f}: 지금 HEAD에 이미 같은 내용 (upstream 반영?) → 이 파일은 패치에서 뺌"); continue
        out += new_hunks(f, ot, merged)
        print(f"  {f}: 자동 병합" + (" (손으로 푼 것)" if os.path.exists(wf) else ""))
    if conflicts:
        print("충돌이 남아 새 패치를 만들지 않음:\n  " + "\n  ".join(conflicts)); return 2
    if not out:
        print(f"모든 파일이 HEAD에 이미 반영됨 → {name}는 이 버전({desc})에서 필요 없어 보임 (시험으로 확인)"); return 0
    newhdr = [l for l in hdr if not l.startswith("# base:") and not l.startswith("# ported-from:")]
    newhdr.insert(min(len(newhdr), 4), f"# base: {head} ({desc})")
    newhdr.insert(min(len(newhdr), 5), f"# ported-from: {base}" + (f" ({meta.get('base', '').split('(', 1)[-1].rstrip(')')})" if "(" in meta.get("base", "") else ""))
    body = [l for l in out if not l.startswith("--- ") or True]
    txt = "\n".join(newhdr + body) + "\n"
    um = [l for l in body if l.startswith("+") and not l.startswith("+++") and l[1:].strip() and not MARK_ANY.search(l)]
    unmarked = len(um)
    if write:
        os.makedirs(bk, exist_ok=True)
        bkp = os.path.join(bk, f"{name}@{git(oai, 'rev-parse', base).strip()[:10]}.patch")   # 버전별 보관 (그 버전으로 돌아오면 병합 없이 다시 씀)
        os.replace(patch, bkp); open(patch, "w").write(txt)
        print(f"바꿔 씀: {patch} (예전 것: {bkp})")
        import shutil; shutil.rmtree(work, ignore_errors=True)
        if os.path.exists(patch + ".ported"): os.remove(patch + ".ported")
    else:
        open(patch + ".ported", "w").write(txt)
        print(f"새 패치: {patch}.ported  (확인 뒤 --write로 바꿔 쓰거나 직접 옮김)")
    if unmarked:
        print(f"[WARN] 표지 없는 더하는 줄 {unmarked}개 → 넣을 때 거부됨. 그 줄 끝에 표지를 붙이거나(손으로 푼 부분), 같은 줄을 지웠다 다시 넣은 것이면 그 -/+ 쌍을 문맥 줄로:\n    " + "\n    ".join(l[:110] for l in um[:6]))
    return 0


if __name__ == "__main__":
    a = sys.argv[1:]
    if len(a) < 3 or a[0] not in ("extract", "port"):
        sys.exit(__doc__)
    if a[0] == "extract":
        only = a[a.index("--only") + 1:] if "--only" in a else []
        cmd_extract(a[1], a[2], force="--force" in a, only=[x for x in only if not x.startswith("--")], partial="--partial" in a)
    else:
        b = a[a.index("--base") + 1] if "--base" in a else None
        sys.exit(cmd_port(a[1], a[2], base=b, write="--write" in a))
