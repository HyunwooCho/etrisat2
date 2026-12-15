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
import datetime, glob, json, os, re, shutil, sys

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


def cell(s):
    return re.sub(r'\s+', ' ', str(s or '')).replace('|', '\\|').strip()


def table(found, ver):
    L = [START, f'## 최근 시험 결과 — {ver}', '',
         f'_갱신 {datetime.date.today().isoformat()} · 그룹별 가장 최근 실행 · 전체 대시보드: `test/test_dashboard.html`에서 `results/<그룹>_dash.json` 열기_', '',
         '| 그룹 | 실행 | OAI | ' + ' | '.join(f'{MARK[r]} {r}' for r in ORDER[:4]) + ' | 그 밖 |',
         '|---|---|---|' + '---:|' * 5]
    det = []
    for g, sub, title in GROUPS:
        d = found.get(g)
        if not d:
            L.append(f'| **{g}** {title} | — | — |' + ' |' * 5)
            continue
        run, V = d.get('run') or {}, d['verdict']
        cnt = {}
        for r in V:
            cnt[r.get('result')] = cnt.get(r.get('result'), 0) + 1
        other = sum(n for k, n in cnt.items() if k not in ORDER[:4])
        oai = cell(run.get('oai_desc') or run.get('oai', '').split(' ')[0])
        L.append(f"| **{g}** {title} | {cell(run.get('name'))}{' (부분)' if run.get('partial') else ''} | `{oai}` | "
                 + ' | '.join(str(cnt.get(k, 0) or '') for k in ORDER[:4]) + f" | {other or ''} |")
        rows = '\n'.join(f"| {cell(r.get('tc'))} | {MARK.get(r.get('result'), '⚪')} {cell(r.get('result'))} | {cell(r.get('item'))} | {cell(r.get('todo'))} |" for r in V)
        det.append(f"<details><summary><b>{g}</b> {title} 항목별 ({len(V)}개, {cell(run.get('date'))})</summary>\n\n"
                   f"| TC | 결과 | 항목 | 할 일 |\n|---|---|---|---|\n{rows}\n\n</details>")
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
