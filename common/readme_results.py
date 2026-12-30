#!/usr/bin/env python3
# =============================================================================
# readme_results.py — 그룹별 최근 시험 결과(<g>_dash.json)를 results/에 모으고 README.md 맨 앞에 결과표를 씀
#   python3 common/readme_results.py                  각 그룹 runs/에서 가장 최근의 완료된 실행을 고름
#   python3 common/readme_results.py a/bl_dash.json …  고른 파일만 바꿈 (나머지 그룹은 results/에 있던 것 그대로)
#   python3 common/readme_results.py -n               README·results를 바꾸지 않고 결과표만 출력
#   VER=2026.w52 …                                    표 제목의 주차 (기본: 오늘의 ISO 주)
#   OAI_TAG=2026.w52 OAI_TAG_REV=<커밋> …              시험 소스 칸: 실행의 OAI 커밋이 이 태그의 커밋이면 '2026.w52 (b310a6b5c5)'로 (주간 시험이 넘겨 줌)
#
#   README.md의 <!-- results:start --> … <!-- results:end --> 사이만 다시 씀 (없으면 맨 위 제목 바로 아래에 넣음)
#   README에는 그룹별 요약 한 줄과 대시보드 링크만. TC별 결과는 GitHub Pages의 대시보드에서
#     (test/test_dashboard.html?data=../results/<g>_dash.json — results/를 push하면 Pages도 갱신)
#   PAGES_URL=https://…/etrisat2/ …                    Pages 주소 (기본: git remote origin에서 https://<소유자>.github.io/<저장소>/)
#   NOTE='…' …                                        표 아래에 붙일 설명 (여러 줄 가능, 주간 시험이 지난 결과와 비교·시험 조건을 넣음)
#   results/에 복사할 때 이 기계의 홈 경로(/home/<사용자>/, /root/)는 ~/로 바꿈 (공개 저장소: OAI assertion 문구 등에 들어감)
# =============================================================================
import datetime, glob, html, json, os, re, subprocess, sys, unicodedata

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GROUPS = [('BL', 'baseline', '베이스라인'), ('RC', 'redcap', 'RedCap'), ('NT', 'ntn', 'NTN'), ('RN', 'rc_ntn', 'RedCap×NTN')]
RES_DIR = os.path.join(ROOT, 'results')
README = os.path.join(ROOT, 'README.md')
START, END = '<!-- results:start -->', '<!-- results:end -->'
ORDER = ['Pass', 'Partial', 'Fail', '확인 필요', 'Blocked', 'N-A', '미시험']
MARK = {'Pass': '🟢', 'Partial': '🟡', 'Fail': '🔴', '확인 필요': '🔵', 'Blocked': '⚪', 'N-A': '⚪', '미시험': '⚪'}


def load(p):
    try:
        d = json.load(open(p, encoding='utf-8'))
        return d if isinstance(d.get('verdict'), list) and d['verdict'] else None
    except Exception as e:
        sys.stderr.write(f'[건너뜀] {p}: {e}\n')
        return None


def group_of(d, p):
    g = (d.get('group') or str(d['verdict'][0].get('tc', '')).split('-')[0] or '').upper()   # nt_dash.json엔 group이 없을 수 있음 → TC 접두사
    return g or os.path.basename(p).split('_')[0].upper()


def latest(sub, g):   # 그 그룹 runs/에서 가장 최근의 완료된 실행 (부분 요약 run.partial은 뺌; 완료된 것이 없으면 가장 최근)
    c = sorted(glob.glob(os.path.join(ROOT, sub, 'runs', f'{g.lower()}_*', f'{g.lower()}_dash.json')), key=os.path.getmtime, reverse=True)
    full = [p for p in c if (load(p) or {}).get('run', {}).get('partial', 'x') in ('', None)]
    return (full or c or [None])[0]


NB = '\u00a0'   # 줄바꿈 안 되는 공백: 한 줄로 둘 칸 (실행·시험 소스·시험 기능)
LEGEND = ('<b>그룹</b> BL 베이스라인 · RC RedCap · NT NTN · RN RedCap×NTN<br>\n'
          '<b>결과</b> 🟢 Pass · 🟡 Partial · 🔴 Fail · 🔵 확인 필요 · ⚪ 미시행 (Blocked · N-A · 미시험)')
COLS = [('🟢', ('Pass',)), ('🟡', ('Partial',)), ('🔴', ('Fail',)), ('🔵', ('확인 필요',)), ('⚪', None)]   # None: 나머지 전부 (미시행)


def esc(s):
    return html.escape(re.sub(r'\s+', ' ', str(s or '')).strip(), quote=False)


def one(s):   # 한 줄로 (공백 → 줄바꿈 안 되는 공백)
    return esc(s).replace(' ', NB)


WJ = '\u2060'   # 글자 사이 줄바꿈 금지 (한글은 글자마다, 하이픈 뒤에서도 줄이 바뀔 수 있어서)
FULL = 1200     # 표 전체 너비 목표(px, 칸 여백 포함). GitHub는 표를 내용 너비로 그리되 본문 칸을 넘지 않게 줄이므로, 이보다 넓게 잡으면 늘 칸을 꽉 채움


def tight(s):   # 짧은 이름(머리글·그룹·TC·실행·시험 소스): 어디서도 줄이 안 바뀜
    t = re.sub(r'\s+', ' ', str(s or '')).strip()
    return html.escape(WJ.join(t), quote=False).replace(' ', NB)


def fill(ws, pad=26):   # 열 너비들을 같은 비율로 늘려 합이 FULL이 되게 (좁은 화면에서는 브라우저가 같은 비율로 줄임)
    k = max(1.0, (FULL - pad * len(ws)) / sum(ws))
    return [round(w * k) for w in ws]


def px(s):   # GitHub 본문 글꼴(16px) 기준 대략 너비 → <th width>
    return sum(16 if unicodedata.east_asian_width(c) in 'WF' else 9 for c in str(s or '')) + 8   # (칸 안쪽 너비: 좌우 여백 13px은 브라우저가 따로 더함)


def when(run):   # 2026.12.10. 18시08분 (run.date, 없으면 실행 이름 <g>_YYYYmmdd_HHMMSS)
    try:
        t = datetime.datetime.fromisoformat(str(run.get('date') or ''))
    except ValueError:
        m = re.search(r'_(\d{8})_(\d{6})', str(run.get('name') or ''))
        if not m:
            return esc(run.get('name') or '—')
        t = datetime.datetime.strptime(m.group(1) + m.group(2), '%Y%m%d%H%M%S')
    return f'{t:%Y.%m.%d.} {t:%H}시{t:%M}분'


def source(run):   # 'OAI 1143f7500e 수정 파일 8개' → '1143f7500e 수정 파일 8개', 태그면 그대로
    s = str(run.get('oai_desc') or run.get('oai', '').split(' ')[0] or '—')
    s = re.sub(r'^OAI\s+', '', s)
    # 그 커밋이 OAI_TAG(주간 시험이 넘겨 줌)의 커밋이면 '2026.w52 (b310a6b5c5) 수정 파일 8개'처럼 태그를 앞에
    tag, rev = os.environ.get('OAI_TAG', ''), os.environ.get('OAI_TAG_REV', '')
    m = re.match(r'([0-9a-f]{7,40})\b(.*)$', s)
    if tag and rev and m and rev.startswith(m.group(1)):
        s = f'{tag} ({m.group(1)[:10]}){m.group(2)}'
    return s


def pages_url():   # GitHub Pages 주소: PAGES_URL, 없으면 origin(github.com:<소유자>/<저장소>)에서
    u = os.environ.get('PAGES_URL')
    if not u:
        try:
            o = subprocess.run(['git', '-C', ROOT, 'config', '--get', 'remote.origin.url'], capture_output=True, text=True).stdout.strip()
        except OSError:
            o = ''
        m = re.search(r'github\.com[:/]([^/]+)/([^/]+?)(?:\.git)?/?$', o)
        u = f'https://{m.group(1).lower()}.github.io/{m.group(2)}/' if m else ''
    return u and u.rstrip('/') + '/'


def table(found, ver):
    groups = [(g, title, found.get(g)) for g, _, title in GROUPS]
    # 요약 표: 그룹 | 실행 | 시험 소스 | 결과 아이콘 5칸
    rows = []
    for g, title, d in groups:
        if not d:
            rows.append(dict(g=g, when='—', src='—', n=[''] * len(COLS)))
            continue
        run, V = d.get('run') or {}, d['verdict']
        known = {x for _, ks in COLS if ks for x in ks}
        n = [sum(1 for r in V if (r.get('result') in ks if ks else r.get('result') not in known)) for _, ks in COLS]
        rows.append(dict(g=g, when=when(run) + (' (부분)' if run.get('partial') else ''), src=source(run), n=[x or '' for x in n]))
    base = pages_url()
    link = lambda g, d: (f'<a href="{html.escape(base)}test/test_dashboard.html?data=../results/{g.lower()}_dash.json&amp;name='
                         f'{html.escape(str((d.get("run") or {}).get("name") or g.lower()))}"><b>{tight(g)}</b></a>') if base and d else f'<b>{tight(g)}</b>'
    heads = [tight('그룹'), tight('실행'), tight('시험 소스')] + [ic for ic, _ in COLS]   # 대시보드는 열을 따로 두지 않고 그룹 이름에 링크 (좁은 화면에서 표가 넘치지 않게)
    w = fill([px('그룹') + 16, max([px('실행')] + [px(r['when']) for r in rows]), max([px('시험 소스')] + [px(r['src']) for r in rows])]
             + [40] * len(COLS))
    L = [START, f'## 최근 시험 결과 — {ver}', '',
         f'_갱신 {datetime.date.today().isoformat()} · 그룹별 가장 최근 실행'
         + (' · **그룹 이름을 누르면** TC별 결과 대시보드(GitHub Pages)_' if base else ' · TC별 결과: `test/test_dashboard.html`에서 `results/<그룹>_dash.json` 열기_'), '',
         LEGEND, '',
         '<table>',
         '<tr>' + ''.join(f'<th width="{w[i]}" align="center" nowrap>{h}</th>' for i, h in enumerate(heads)) + '</tr>']
    for r, (g, _, d) in zip(rows, groups):
        L.append(f'<tr><td nowrap>{link(g, d)}</td><td nowrap>{tight(r["when"])}</td><td nowrap>{tight(r["src"])}</td>'
                 + ''.join(f'<td align="center">{x}</td>' for x in r['n']) + '</tr>')
    L.append('</table>')
    note = os.environ.get('NOTE', '').strip()
    if note:
        L += ['', note]
    return '\n'.join(L) + '\n\n' + END



def main(a):
    dry = '-n' in a
    a = [x for x in a if x != '-n']
    ver = os.environ.get('VER') or datetime.date.today().strftime('%G.w%V')
    found, src = {}, {}
    for g, sub, _ in GROUPS:   # 먼저 results/에 있던 것 (지난주 결과 유지)
        d = load(os.path.join(RES_DIR, f'{g.lower()}_dash.json')) if os.path.isfile(os.path.join(RES_DIR, f'{g.lower()}_dash.json')) else None
        if d: found[g] = d
    picks = a or [p for p in (latest(sub, g) for g, sub, _ in GROUPS) if p]
    for p in picks:
        d = load(p)
        if d:
            g = group_of(d, p); found[g] = d; src[g] = p
    for g, p in src.items():
        print(f'  {g}: {os.path.relpath(p, ROOT)}')
    md = table(found, ver)
    if dry:
        print(md); return
    os.makedirs(RES_DIR, exist_ok=True)
    for g, p in src.items():
        dst = os.path.join(RES_DIR, f'{g.lower()}_dash.json')
        if os.path.abspath(p) != os.path.abspath(dst):
            txt = open(p, encoding='utf-8').read()
            txt = re.sub(r'/home/[^/\s"\\]+/|/root/', '~/', txt)   # 이 기계의 홈 경로를 드러내지 않음
            open(dst, 'w', encoding='utf-8').write(txt)
    t = open(README, encoding='utf-8').read()
    if START in t and END in t:
        t = t[:t.index(START)] + md + t[t.index(END) + len(END):]
    else:   # 처음: 맨 위 제목(# …) 바로 아래에 넣음
        m = re.search(r'^# .*\n', t, re.M)
        i = m.end() if m else 0
        t = t[:i] + '\n' + md + '\n' + t[i:]
    open(README, 'w', encoding='utf-8').write(t)
    print(f'== README.md 결과표 갱신 ({ver}): ' + ', '.join(g for g, _, _ in GROUPS if g in found) + f' → results/ {len(src)}개 바꿈')


if __name__ == '__main__':
    main(sys.argv[1:])
