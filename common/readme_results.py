#!/usr/bin/env python3
# =============================================================================
# readme_results.py — 그룹별 최근 시험 결과(<g>_dash.json)를 results/에 모으고 README.md 맨 앞에 결과표를 씀
#   python3 common/readme_results.py                  각 그룹 runs/에서 가장 최근의 완료된 실행을 고름
#   python3 common/readme_results.py a/bl_dash.json …  고른 파일만 바꿈 (나머지 그룹은 results/에 있던 것 그대로)
#   python3 common/readme_results.py -n               README·results를 바꾸지 않고 결과표만 출력
#   VER=2026.w52 …                                    표 제목의 주차 (기본: 오늘의 ISO 주)
#
#   README.md의 <!-- results:start --> … <!-- results:end --> 사이만 다시 씀 (없으면 맨 위 제목 바로 아래에 넣음)
#   결과는 results/<g>_dash.json으로 git에 올리고, 전체 대시보드는 test/test_dashboard.html로 이 파일을 열어 봄
# =============================================================================
import datetime, glob, html, json, os, re, shutil, sys, unicodedata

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


def todo(s):   # 할 일: 여러 줄 허용. 공백 없는 긴 경로·이름(12자 이상)은 / _ . - ( 뒤와 camelCase 경계에서 줄이 바뀔 수 있게 (보이지 않는 줄바꿈 기회 U+200B)
    #   → 할 일 칸을 좁힐 수 있어야 화면이 좁을 때도 앞 세 열(TC·결과·시험 기능)이 네 표에서 같은 너비로 남음
    zw = lambda t: re.sub(r'(?<=[a-z0-9])(?=[A-Z])', '\u200b', re.sub(r'([/_.(·-])', '\\1\u200b', t))
    return re.sub(r'\S{10,}', lambda m: zw(m.group(0)), esc(s))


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
    return re.sub(r'^OAI\s+', '', s)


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
    w = fill([px('그룹') + 16, max([px('실행')] + [px(r['when']) for r in rows]), max([px('시험 소스')] + [px(r['src']) for r in rows])] + [40] * len(COLS))
    L = [START, f'## 최근 시험 결과 — {ver}', '',
         f'_갱신 {datetime.date.today().isoformat()} · 그룹별 가장 최근 실행 · 전체 대시보드: `test/test_dashboard.html`에서 `results/<그룹>_dash.json` 열기_', '',
         LEGEND, '',
         '<table>',
         '<tr>' + ''.join(f'<th width="{w[i]}" align="center" nowrap>{h}</th>' for i, h in enumerate([tight('그룹'), tight('실행'), tight('시험 소스')] + [ic for ic, _ in COLS])) + '</tr>']
    for r in rows:
        L.append(f'<tr><td nowrap><b>{tight(r["g"])}</b></td><td nowrap>{tight(r["when"])}</td><td nowrap>{tight(r["src"])}</td>'
                 + ''.join(f'<td align="center">{x}</td>' for x in r['n']) + '</tr>')
    L.append('</table>')
    # 그룹별 상세: 네 표의 TC·결과·시험 기능 열 너비를 같게 (모든 그룹에서 가장 긴 값 기준). 할 일만 여러 줄이 될 수 있음
    allV = [r for _, _, d in groups if d for r in d['verdict']]
    w_tc = round(1.5 * max([px('TC')] + [px(r.get('tc')) for r in allV]))
    w_rs = 60
    w_it = max([px('시험 기능')] + [px(r.get('item')) for r in allV])
    # 할 일은 너비를 주지 않음: 앞의 세 열은 정한 너비 그대로, 할 일이 남은 폭을 전부 씀 → 화면이 좁아도 네 표의 앞 세 열이 같음
    #   (할 일에 긴 문장이 있으면 표가 본문 칸을 꽉 채움)
    det = []
    for g, title, d in groups:
        if not d:
            continue
        run, V = d.get('run') or {}, d['verdict']
        body = '\n'.join(f'<tr><td nowrap>{tight(r.get("tc"))}</td><td align="center">{MARK.get(r.get("result"), "⚪")}</td>'
                         f'<td nowrap>{tight(r.get("item"))}</td><td>{todo(r.get("todo"))}</td></tr>' for r in V)
        det.append(f'<details><summary><b>{g}</b> {title} 항목별 ({len(V)}개, {when(run)})</summary>\n\n<table>\n'
                   f'<tr><th width="{w_tc}" align="center" nowrap>TC</th><th width="{w_rs}" align="center" nowrap>{tight("결과")}</th>'
                   f'<th width="{w_it}" align="center" nowrap>{tight("시험 기능")}</th><th align="center" nowrap>{tight("할 일")}</th></tr>\n{body}\n</table>\n\n</details>')
    return '\n'.join(L) + '\n\n' + '\n\n'.join(det) + '\n\n' + END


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
            shutil.copyfile(p, dst)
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
