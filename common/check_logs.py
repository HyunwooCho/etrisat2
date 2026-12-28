#!/usr/bin/env python3
# =============================================================================
# check_logs.py — 시험 스크립트가 기대는 OAI 로그 문구가 새 태그에서도 그대로인지 확인
#   OAI가 로그 문구를 바꾸면(예: w49의 "bringing TUN" → "TUN Interface …") 스크립트는 그 사건을 못 알아보고
#   몇 시간 시험 뒤에야 엉뚱한 ✗로 드러남. 그걸 시험 전에(소스) 또는 짧은 시험 한 번 뒤에(로그) 잡는다.
#
#   python3 common/check_logs.py src <기준 OAI 소스> <새 OAI 소스>     소스 대조 (수십 초)
#   python3 common/check_logs.py git <OAI 저장소> <기준 태그·커밋> <새 태그·커밋>   같은 저장소의 두 커밋을 대조 (checkout 없이)
#   python3 common/check_logs.py run <기준 실행 폴더> <새 실행 폴더>   실제 로그 대조 (같은 그룹의 실행 둘)
#   python3 common/check_logs.py list [-v]                            스크립트에서 뽑은 문구 목록
#     -a: 확인 대상이 아닌 것(기준에서도 못 찾음)까지 모두 보여 줌
#
#   목록은 따로 관리하지 않음: 돌릴 때마다 네 그룹 스크립트(+ lib.sh)에서 정규식·grep·문자열 검사를 뽑아
#   "고정된 글자 조각"(예: r"Satellite orbits?: time (-?[\d.]+)" → "Satellite orbit", " time ")으로 바꿈.
#   판정은 기준과 새것의 비교: 기준에서 찾았는데 새것에서 사라진 문구만 ⚠ (OAI 로그가 아닌 정규식은 양쪽 다 없어 조용히 빠짐)
#   "a|b"처럼 예전·새 문구를 둘 다 받는 정규식은 어느 한쪽이라도 있으면 됨
# =============================================================================
import ast, collections, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPTS = ['baseline/baseline_test.sh', 'redcap/redcap_test.sh', 'ntn/ntn_test.sh', 'rc_ntn/rc_ntn_test.sh', 'common/lib.sh']
HOOK_GLOBS = ['baseline', 'redcap', 'ntn', 'rc_ntn']      # 훅 patch가 더하는 로그 줄도 "있음"으로 침 (훅이 찍는 문구)
SRC_EXT = ('.c', '.h', '.cpp', '.hpp', '.cc')
SKIP_DIRS = {'.git', 'ran_build', 'build', 'cmake_targets'}
MINLEN = 6                                               # 조각 최소 길이 (짧으면 아무 데나 걸림)
VAR = '\x01'                                             # 변수 자리 (조각을 여기서 끊음)
# OAI 로그 틀이 붙이는 머리말(소스 문자열에는 없음): "[NR_MAC] " 모듈, "I " 수준 → 조각에서 뺌
# ASN.1 이름(하이픈 표기: si-Periodicity-r17, am-WithLongSN-RedCap-r17, maxNumberMIMO-LayersPDSCH)은 tshark -V 출력·uecap XML에서
# 읽는 문구라 OAI 로그 문구가 아님. OAI C 소스에는 밑줄 표기(_r17)로만 있고 하이픈 표기는 주석에나 있어, 대조하면 주석이 바뀐 것을 ⚠로 냄
ASN1 = re.compile(r'(?<![\w-])[a-z][A-Za-z0-9]*(?:-[A-Za-z0-9]+)*-(?:r1[5-9]|v1[5-9]\d0|[A-Z][A-Za-z0-9]*)(?![\w-])')
LOGHEAD = re.compile(r'^\s*(?:\[[A-Z0-9_]+\]\s*)?(?:[IDWEA]\s+(?=[A-Za-z\[(]))?')

# ---------------------------------------------------------------- 1. 스크립트에서 문구 뽑기
PY_LIT = r'''(?P<pre>[rRfFbBuU]{0,2})(?P<q>"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')'''
RE_PY = re.compile(r'\bre\.(?:compile|search|findall|finditer|match|fullmatch|sub|split)\(\s*' + PY_LIT)
RE_ELSE = re.compile(r'\belse\s+' + PY_LIT)        # re.findall(A if … else B, …) 의 B
RE_IN = re.compile(PY_LIT + r'\s+(?:not\s+)?in\s+[A-Za-z_]')
RE_CNT = re.compile(r'\.count\(\s*' + PY_LIT + r'\s*\)')
RE_GREP = re.compile(r'\b[zx]?grep((?:\s+-{1,2}[A-Za-z][\w=-]*(?:\s+\d+)?)*)\s+(?:-e\s+)?(?P<q>"(?:[^"\\]|\\.)*"|\'[^\']*\')')
RE_TSOF = re.compile(r'\bts_of\s+\S+\s+(?P<q>"(?:[^"\\]|\\.)*"|\'[^\']*\')')


def py_str(pre, q):
    """파이썬 문자열 리터럴 → 값. f-문자열의 {식}은 변수 자리로"""
    p = pre.lower()
    if 'b' in p:
        return None
    if 'f' in p:
        body = q[1:-1].replace('{{', '\x02').replace('}}', '\x03')
        body = re.sub(r'\{[^{}]*\}', VAR, body).replace('\x02', '{').replace('\x03', '}')
        q = q[0] + body + q[-1]
        p = p.replace('f', '')
    try:
        return ast.literal_eval(p + q)
    except Exception:
        return None


def sh_str(q):
    s = q[1:-1]
    if q[0] == '"':
        s = re.sub(r'\$\{[^}]*\}|\$\w+|\$\([^)]*\)', VAR, s).replace('\\"', '"').replace('\\$', '$').replace('\\\\', '\\')
    return s


LINE_TXT, LINE_CUR = {}, ['']     # '파일:줄' → 그 줄 (같은 줄의 다른 문구가 대신 받는지 볼 때)
BRANCHY = re.compile(r'\belse\b|\bnot in\b.*\band\b.*\bnot in\b|\bor\b')   # A if … else B · "A" not in t and "B" not in t · "A" in l or "B" in l


def extract():
    """→ [dict(where=[파일:줄,…], kind, pat, flavor, icase)] (같은 문구는 하나로)"""
    items = collections.OrderedDict()
    def add(f, n, kind, pat, flavor, icase=False, alt=False):
        if pat is None or not pat.strip():
            return
        k = (pat, flavor, icase)
        if k not in items:
            items[k] = dict(where=[], kind=kind, pat=pat, flavor=flavor, icase=icase, alt_where=set())
        items[k]['where'].append(f'{f}:{n}')
        LINE_TXT.setdefault(f'{f}:{n}', LINE_CUR[0])
        if alt:      # A if "…" in t_ else B 의 B: 예전 문구가 없을 때 대신 받는 새 문구
            items[k]['alt_where'].add(f'{f}:{n}')
    for f in SCRIPTS:
        p = os.path.join(ROOT, f)
        if not os.path.isfile(p):
            continue
        for n, l in enumerate(open(p, encoding='utf-8', errors='replace'), 1):
            if l.lstrip().startswith('#'):
                continue
            LINE_CUR[0] = l
            for m in RE_PY.finditer(l):
                v = py_str(m.group('pre'), m.group('q'))
                if v is not None:
                    tail = l[m.end():m.end() + 160]
                    add(f, n, 're', v, 'py', bool(re.search(r'\bre\.I\b|re\.IGNORECASE', tail)) or v.startswith('(?i)'))
            if RE_PY.search(l):
                for m in RE_ELSE.finditer(l):
                    v = py_str(m.group('pre'), m.group('q'))
                    if v is not None:
                        add(f, n, 're', v, 'py', alt=True)
            for R_ in (RE_IN, RE_CNT):
                for m in R_.finditer(l):
                    v = py_str(m.group('pre'), m.group('q'))
                    if v is not None and len(v) >= MINLEN:
                        add(f, n, 'in', v, 'fixed')
            for m in RE_GREP.finditer(l):
                opts = m.group(1) or ''
                fl = 'fixed' if re.search(r'\s-[A-Za-z]*F|--fixed', opts) else 'ere' if re.search(r'\s-[A-Za-z]*E|--extended', opts) else 'bre'
                add(f, n, 'grep', sh_str(m.group('q')), fl, bool(re.search(r'\s-[A-Za-z]*i|--ignore-case', opts)))
            for m in RE_TSOF.finditer(l):
                add(f, n, 'grep', sh_str(m.group('q')), 'bre')
    return list(items.values())


# ---------------------------------------------------------------- 2. 정규식 → 고정 조각
def bre_to_ere(s):
    o, i = [], 0
    while i < len(s):
        c = s[i]
        if c == '\\' and i + 1 < len(s):
            d = s[i + 1]
            o.append({'|': '|', '(': '(', ')': ')', '{': '{', '}': '}', '+': '+', '?': '?'}.get(d, '\\' + d)); i += 2; continue
        o.append('\\' + c if c in '|(){}+?' else c); i += 1
    return ''.join(o)


def top_alts(s):
    """맨 바깥의 | 로 나눔 (괄호·[] 안은 그대로)"""
    out, cur, depth, i = [], [], 0, 0
    while i < len(s):
        c = s[i]
        if c == '\\' and i + 1 < len(s):
            cur.append(s[i:i + 2]); i += 2; continue
        if c == '[':
            j = i + 1
            if j < len(s) and s[j] == '^': j += 1
            if j < len(s) and s[j] == ']': j += 1
            while j < len(s) and s[j] != ']':
                j += 2 if s[j] == '\\' else 1
            cur.append(s[i:j + 1]); i = j + 1; continue
        if c == '(':
            depth += 1
        elif c == ')':
            depth -= 1
        elif c == '|' and depth == 0:
            out.append(''.join(cur)); cur = []; i += 1; continue
        cur.append(c); i += 1
    out.append(''.join(cur))
    return out


def literal_runs(s):
    """정규식 한 갈래에서 반드시 나오는 고정 글자 덩어리들"""
    runs, cur, i = [], [], 0
    def cut():
        if cur: runs.append(''.join(cur))
        cur.clear()
    s = re.sub(r'^\(\?[aiLmsux]+\)', '', s)
    while i < len(s):
        c = s[i]
        if c == VAR:
            cut(); i += 1; continue
        if c == '\\' and i + 1 < len(s):
            d = s[i + 1]
            if d in 'dDwWsSbBAZzG' or d.isdigit():
                cut(); i += 2
                if i < len(s) and s[i] in '?*+': i += 1
                elif i < len(s) and s[i] == '{': i = (s.find('}', i) + 1) or i + 1
                if i < len(s) and s[i] in '?+' and s[i - 1] in '?*+}': i += 1
                continue
            ch = {'n': '\n', 't': '\t'}.get(d, d); i += 2
        elif c == '[':
            j = i + 1
            if j < len(s) and s[j] == '^': j += 1
            if j < len(s) and s[j] == ']': j += 1
            while j < len(s) and s[j] != ']':
                j += 2 if s[j] == '\\' else 1
            cut(); i = j + 1; ch = None
            if i < len(s) and s[i] in '?*+': i += 1
            elif i < len(s) and s[i] == '{': i = (s.find('}', i) + 1) or i + 1
            continue
        elif c in '()|^$.':
            cut(); i += 1
            if c in ').' and i < len(s) and s[i] in '?*+': i += 1          # (…)? .* 의 수량자
            elif c in ').' and i < len(s) and s[i] == '{': i = (s.find('}', i) + 1) or i + 1
            if c in ').' and i < len(s) and s[i] in '?+' and i > 0 and s[i - 1] in '?*+}': i += 1   # .*? 게으른·독점 수량자
            if c == '(' and i < len(s) and s[i] == '?':          # (?: (?P<n> (?= …
                i += 1
                if i < len(s) and s[i] == 'P' and i + 1 < len(s) and s[i + 1] == '<':
                    i = s.index('>', i) + 1
                elif i < len(s) and s[i] in ':=!':
                    i += 1
                elif i < len(s) and s[i] == '<' and i + 1 < len(s) and s[i + 1] in '=!':
                    i += 2
            continue
        else:
            ch = c; i += 1
        if i < len(s) and s[i] in '?*':                     # 없어도 되는 글자 → 버리고 끊음
            i += 1; cut(); continue
        if i < len(s) and s[i] == '{':
            j = s.find('}', i)
            q = s[i + 1:j] if j > 0 else ''
            i = j + 1 if j > 0 else i + 1
            if q.split(',')[0].strip() in ('', '0'):
                cut(); continue
            cur.append(ch); cut(); continue
        cur.append(ch)
        if i < len(s) and s[i] == '+':
            i += 1; cut()
    cut()
    return [LOGHEAD.sub('', r) for r in runs]


def frags_of(it):
    """→ 갈래마다 대표 조각 하나 (가장 긴 덩어리, 앞뒤 공백 정리). 갈래 중 하나라도 있으면 그 문구는 있음"""
    pat = it['pat']
    if it['flavor'] == 'fixed':
        alts = [pat]
    else:
        e = bre_to_ere(pat) if it['flavor'] == 'bre' else pat
        alts = [literal_runs(a) for a in top_alts(e)]
        alts = [max(r, key=len) if r else '' for r in alts]
    out = []
    for a in alts:
        a = a.strip()
        if VAR in a:
            a = max(a.split(VAR), key=len).strip()
        if re.fullmatch(r'[A-Za-z]{1,9}', a):      # config·status·RedCap 같은 흔한 낱말 하나: 어디에나 있어 탐지에 쓸모없음
            continue
        if len(a) >= MINLEN and sum(ch.isalpha() for ch in a) >= 3 and '\n' not in a:
            out.append(a)
    return out


# ---------------------------------------------------------------- 3. 찾기 (grep -F 여러 번: 겹친 조각도 놓치지 않게)
def grep_counts(frags, paths, icase=False, src=False, git=None):
    """조각마다 나온 횟수 (src=True면 소스 파일만, 있음/없음 수준). git=(저장소, 커밋)이면 그 커밋의 파일에서 (checkout 없이)"""
    cnt = collections.Counter()
    left = sorted(set(frags))
    for _ in range(6):
        if not left:
            break
        if git:
            cmd = ['git', '-c', 'safe.directory=*', '-C', git[0], 'grep', '-h', '-o', '-F', '-a', '-f', '-'] + (['-i'] if icase else []) \
                + [git[1], '--'] + [f'*{e}' for e in SRC_EXT]
            paths = []
        else:
            cmd = ['grep', '-ohF', '-a', '-f', '-'] + (['-i'] if icase else [])
            if src:
                cmd += ['-r'] + [f'--include=*{e}' for e in SRC_EXT] + [f'--exclude-dir={d}' for d in SKIP_DIRS]
        r = subprocess.run(cmd + list(paths), input='\n'.join(left) + '\n', capture_output=True, text=True, errors='replace')
        got = collections.Counter(r.stdout.splitlines())
        if icase:
            low = {f.lower(): f for f in left}
            got = collections.Counter({low.get(k.lower(), k): v for k, v in got.items()})
        new = {f: got[f] for f in left if got.get(f)}
        if not new:
            break
        cnt.update(new)
        left = [f for f in left if f not in new]
    return cnt


def hook_added_lines():
    """훅·수정 patch가 더하는 줄 (그 문구는 훅을 넣었을 때만 OAI에 있음)"""
    out = []
    for g in HOOK_GLOBS:
        d = os.path.join(ROOT, g)
        if not os.path.isdir(d):
            continue
        for fn in sorted(os.listdir(d)):
            if fn.endswith('.patch'):
                for l in open(os.path.join(d, fn), encoding='utf-8', errors='replace'):
                    if l.startswith('+') and not l.startswith('+++'):
                        out.append(l[1:])
    return '\n'.join(out)


# ---------------------------------------------------------------- 3b. printf 형식으로 조립되는 문구
FMT_SPEC = re.compile(r'%[-+ #0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|L|z|j|t)?[diouxXeEfgGcsp]')
C_STR = re.compile(r'"((?:[^"\\]|\\.)*)"')


def fmt_finder(grep_lines):
    """grep_lines(조각들) → 새 소스에서 그 조각을 담은 줄들. 반환 함수: 문구 → 그 문구를 만들어 내는 형식 문자열 (없으면 None)
    문구에서 낱말 하나를 뺀 나머지로 새 소스를 찾고, 그 줄의 형식 문자열의 %s·%d 자리에 문구의 낱말을 넣어 문구가 나오는지 봄"""
    cache = {}
    def find(f):
        if f in cache:
            return cache[f]
        w = f.split()
        subs = {' '.join(w[:i] + w[i + 1:]) for i in range(len(w))} | {' '.join(w[i:j]) for i in range(len(w)) for j in range(i + 2, len(w) + 1)}
        subs = sorted(x for x in subs if len(x) >= MINLEN and x != f)
        res = None
        for line in grep_lines(subs) if subs else []:
            m0 = C_STR.search(line)                       # 형식 문자열 = 첫 문자열 + 바로 이어 붙은 문자열들 (뒤 인자의 문자열은 뺌)
            if not m0:
                continue
            fmt, end = m0.group(1), m0.end()
            while (m1 := re.match(r'\s*"((?:[^"\\]|\\.)*)"', line[end:])):
                fmt += m1.group(1); end += m1.end()
            if '%' not in fmt:
                continue
            fmt = fmt.replace('\\n', ' ').replace('%%', '%')
            slots = list(FMT_SPEC.finditer(fmt))
            # 자리에 넣는 것은 문구의 일부(낱말 몇 개)만: 문구 전체를 넣으면 형식 문자열이 무엇이든 맞아 버림. 나머지는 형식의 고정 글자에서 나와야 함
            cands = {' '.join(w[i:j]) for i in range(len(w)) for j in range(i + 1, len(w) + 1) if j - i < len(w)} | {'0'}
            for k in range(len(slots)):           # 한 자리에 문구의 낱말을 넣고 나머지 자리는 X
                for c in cands:
                    parts, last = [], 0
                    for n_, m in enumerate(slots):
                        parts += [fmt[last:m.start()], c if n_ == k else 'X']; last = m.end()
                    if f in ''.join(parts) + fmt[last:]:
                        res = fmt.strip(); break
                if res:
                    break
            if res:
                break
        cache[f] = res
        return res
    return find


def grep_lines_git(repo, rev):
    def g(subs):
        r = subprocess.run(['git', '-c', 'safe.directory=*', '-C', repo, 'grep', '-h', '-F', '-a'] + sum((['-e', x] for x in subs), [])
                           + [rev, '--'] + [f'*{e}' for e in SRC_EXT], capture_output=True, text=True, errors='replace')
        return r.stdout.splitlines()[:400]
    return g


def grep_lines_dir(d):
    def g(subs):
        r = subprocess.run(['grep', '-rhF', '-a'] + sum((['-e', x] for x in subs), []) + [f'--include=*{e}' for e in SRC_EXT]
                           + [f'--exclude-dir={x}' for x in SKIP_DIRS] + [d], capture_output=True, text=True, errors='replace')
        return r.stdout.splitlines()[:400]
    return g


# ---------------------------------------------------------------- 4. 대조
def table(items, base_cnt, new_cnt, hook_txt, show_all, unit, fmt_find=None):
    bad, ok, quiet, hooked, alt, fmtd = [], 0, [], [], [], []
    # 새것에만 있는 문구가 쓰인 줄: 그 줄은 예전·새 문구를 골라 받도록 이미 고친 곳 (예: "A" in t_ 이면 A, 아니면 B)
    new_lines = {w for it in items if it['frags'] and any(new_cnt.get(f) for f in it['frags'])
                 and not any(base_cnt.get(f) for f in it['frags']) for w in it['where']}
    # else 갈래의 새 문구가 새것에 있으면 그 줄도 '대신 받음' (새 문구가 기준에도 이미 있던 경우: w37·w49 둘 다 있는 TA 명령 로그)
    new_lines |= {w for it in items if it['frags'] and any(new_cnt.get(f) for f in it['frags']) for w in it.get('alt_where', ())}
    # 갈래가 있는 줄(else·or·'not in … and … not in')에서 같은 줄의 다른 문구가 새것에 있으면 그 줄은 대신 받음
    live = {w for it in items if it['frags'] and any(new_cnt.get(f) for f in it['frags']) for w in it['where']}
    new_lines |= {w for w in live if BRANCHY.search(LINE_TXT.get(w, ''))}
    for it in items:
        fr = it['frags']
        if not fr:
            continue
        inb = [f for f in fr if base_cnt.get(f)]
        inn = [f for f in fr if new_cnt.get(f)]
        hk = [f for f in fr if hook_txt and (f.lower() in hook_txt.lower() if it['icase'] else f in hook_txt)]
        if inb and not inn:
            if set(it['where']) <= new_lines:
                alt.append((it, inb, hk))
            elif fmt_find and all(fmt_find(f) for f in inb):   # 글자 그대로는 없지만 printf 형식(%s 등)으로 조립되어 나옴
                fmtd.append((it, inb, [fmt_find(f) for f in inb]))
            else:
                bad.append((it, inb, hk))
        elif inb:
            ok += 1
        elif hk:
            hooked.append(it)
        else:
            quiet.append(it)
    def loc(ws):   # baseline/baseline_test.sh:546, 573 · ntn/ntn_test.sh:567 — 파일별로 줄 번호만
        by = collections.OrderedDict()
        for w in ws:
            f, _, n = w.rpartition(':'); by.setdefault(f, []).append(n)
        return ' · '.join(f'{f}:{", ".join(dict.fromkeys(ns))}' for f, ns in by.items())
    groups = collections.OrderedDict()            # 같은 조각이 사라진 것끼리 한 항목으로
    for it, inb, hk in bad:
        g = groups.setdefault(tuple(inb), dict(where=[], pats=[], hook=False))
        g['where'] += it['where']; g['pats'].append(it['pat']); g['hook'] |= bool(hk)
    ok += len(fmtd)
    print(f'== 기준에서 찾은 문구 {ok + len(bad)}개 중 새것에서 사라진 것 {len(bad)}개' + (f' ⚠ (조각 {len(groups)}종)' if bad else ' (모두 그대로)'))
    for fr, g in groups.items():
        print(f'\n⚠ 사라짐: {" | ".join(repr(f) for f in fr)}' + (f'  (기준 {sum(base_cnt[f] for f in fr)}{unit})' if unit else ''))
        print(f'   쓰는 곳: {loc(g["where"])}')
        print(f'   정규식 예: {g["pats"][0][:140]!r}' + (f' 외 {len(g["pats"]) - 1}개' if len(g['pats']) > 1 else ''))
        if g['hook']:
            print('   (훅 patch가 더하는 문구: 새 태그에서 훅이 들어갔는지·포팅됐는지 먼저 확인)')
    if fmtd:
        print(f'\n-- 소스 글자로는 사라졌지만 printf 형식으로 조립되어 로그에는 그대로 나오는 문구 {len(fmtd)}개 (고칠 필요 없음)')
        for it, inb, ex in fmtd:
            print(f'   {" | ".join(repr(f) for f in inb):44}  {loc(it["where"])}\n      ← {ex[0][:110]}')
    if alt:
        print(f'\n-- 예전 문구 {len(alt)}개: 사라졌지만 같은 줄에서 새 문구로 대신 받음 (이미 고친 곳)')
        for it, inb, hk in alt:
            print(f'   {" | ".join(repr(f) for f in inb):44}  {loc(it["where"])}')
    if hooked:
        print(f'\n-- 훅 patch에만 있는 문구 {len(hooked)}개 (훅을 넣은 소스·실행에서만 보임)' + ('' if show_all else ': -a로 목록'))
        if show_all:
            for it in hooked:
                print(f'   {", ".join(it["frags"])!s:60}  {loc(it["where"])}')
    print(f'\n-- 대상 아님 {len(quiet)}개 (기준에서도 못 찾음: OAI 로그가 아니거나 조각이 여러 줄에 걸친 문구)' + ('' if show_all else ': -a로 목록'))
    if show_all:
        for it in quiet:
            print(f'   {", ".join(repr(f) for f in it["frags"])[:70]:72}  {loc(it["where"])}')
    return 1 if bad else 0


def main(a):
    show_all = '-a' in a
    verbose = '-v' in a
    a = [x for x in a if x not in ('-a', '-v')]
    if not a or a[0] not in ('src', 'git', 'run', 'list') or (a[0] in ('src', 'run') and len(a) != 3) or (a[0] == 'git' and len(a) != 4):
        print(__doc__ if __doc__ else open(__file__).read().split('import ast')[0]); return 2
    items = extract()
    for it in items:
        it['frags'] = frags_of(it)
    asn = [it for it in items if it['frags'] and all(ASN1.search(f) for f in it['frags'])]
    for it in asn:
        it['asn'] = True
    usable = [it for it in items if it['frags'] and not it.get('asn')]
    allf = sorted({f for it in usable for f in it['frags']})
    print(f'== 스크립트에서 뽑은 문구 {len(items)}개 (조각을 만든 것 {len(usable)}개, 조각 {len(allf)}개)')
    print(f'   디코더 출력 문구 {len(asn)}개는 대조하지 않음 (tshark·uecap XML의 ASN.1 이름: OAI 로그가 아님)' + ('' if show_all or a[0] == 'list' else ': -a로 목록'))
    if show_all and a[0] != 'list':
        for it in asn:
            print(f'   {", ".join(repr(f) for f in it["frags"])[:70]:72}  {",".join(it["where"][:2])}')
    if a[0] == 'list':
        for it in (items if verbose else usable + asn):
            print(f'{",".join(it["where"][:2]):34} {"asn " if it.get("asn") else it["kind"]:4} {" | ".join(repr(f) for f in it["frags"]) or "(조각 없음)"}'
                  + (f'\n{"":39}{it["pat"][:140]!r}' if verbose else ''))
        return 0
    fi_ = sorted({f for it in usable if it['icase'] for f in it['frags']})
    fc_ = [f for f in allf if f not in set(fi_)]
    if a[0] == 'git':
        repo, base, new = a[1], a[2], a[3]
        rev = lambda r_: subprocess.run(['git', '-c', 'safe.directory=*', '-C', repo, 'rev-parse', '-q', '--verify', r_ + '^{commit}'],
                                        capture_output=True, text=True).stdout.strip()
        desc = lambda r_: subprocess.run(['git', '-c', 'safe.directory=*', '-C', repo, 'describe', '--tags', '--always', r_],
                                         capture_output=True, text=True).stdout.strip()
        rb, rn = rev(base), rev(new)
        if not rb or not rn:
            print(f'커밋을 찾지 못함: {base if not rb else new} (저장소 {repo}에서 fetch 했는지 확인)'); return 2
        print(f'== 소스 대조 (git): {repo}  기준 {base} ({desc(rb)})  →  새것 {new} ({desc(rn)})')
        if rb == rn:
            print('   같은 커밋: 대조할 것 없음'); return 0
        bc, nc = grep_counts(fc_, [], git=(repo, rb)), grep_counts(fc_, [], git=(repo, rn))
        bc.update(grep_counts(fi_, [], icase=True, git=(repo, rb))); nc.update(grep_counts(fi_, [], icase=True, git=(repo, rn)))
        return table(usable, bc, nc, hook_added_lines(), show_all, '', fmt_finder(grep_lines_git(repo, rn)))
    base, new = a[1], a[2]
    for d in (base, new):
        if not os.path.isdir(d):
            print(f'폴더 없음: {d}'); return 2
    fi = sorted({f for it in usable if it['icase'] for f in it['frags']})
    fc = [f for f in allf if f not in set(fi)]
    if a[0] == 'src':
        print(f'== 소스 대조: 기준 {base}  →  새것 {new}')
        bc, nc = grep_counts(fc, [base], src=True), grep_counts(fc, [new], src=True)
        bc.update(grep_counts(fi, [base], icase=True, src=True)); nc.update(grep_counts(fi, [new], icase=True, src=True))
        return table(usable, bc, nc, hook_added_lines(), show_all, '', fmt_finder(grep_lines_dir(new)))
    logs = lambda d: sorted(os.path.join(d, x) for x in os.listdir(d) if x.endswith('.log') and not x.endswith(('.raw.log', '_stats.log')))
    lb, ln = logs(base), logs(new)
    print(f'== 로그 대조: 기준 {base} ({len(lb)}개)  →  새것 {new} ({len(ln)}개)')
    print('   (새 실행에서 돌리지 않은 회차·사건의 문구도 0이 됨: ⚠마다 그 회차를 돌렸는지 같이 볼 것)')
    bc, nc = grep_counts(fc, lb), grep_counts(fc, ln)
    bc.update(grep_counts(fi, lb, icase=True)); nc.update(grep_counts(fi, ln, icase=True))
    return table(usable, bc, nc, '', show_all, '번')


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except BrokenPipeError:          # | head 로 잘라 볼 때
        sys.exit(0)
