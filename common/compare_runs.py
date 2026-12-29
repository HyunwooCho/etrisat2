#!/usr/bin/env python3
# =============================================================================
# compare_runs.py — 같은 그룹의 두 실행을 비교해, 판정이 바뀐 곳을 원인 쪽으로 나눠 보여 줌
#
#   python3 common/compare_runs.py <기준 실행> <새 실행>        실행 폴더 또는 *_dash.json
#   python3 common/compare_runs.py --set <묶음 폴더>            <태그>/<그룹>/ 아래의 실행을 그룹마다 태그 순서로 이어서 비교
#     -v: 판정(표시)은 같고 값만 바뀐 행도 보여 줌     --md <파일>: 결과를 Markdown으로도 저장
#
#   먼저 '조건'을 맞춰 봄: 시험 설정(run.env), conf 지문, 훅·수정 패치 구성, 시험 묶음 스크립트의 판. 다르면 결과 차이가 OAI 탓인지 가릴 수 없어 맨 위에 경고
#     스크립트의 판 (common/suite_rev.sh가 남김): run.env의 suite_* = 시험을 돌린 스크립트, summary.env의 summ_* = 판정표를 만든 스크립트
#       판정 스크립트만 다르면 두 실행을 같은 스크립트로 다시 summary 하면 됨 (시험을 다시 돌릴 필요 없음)
#     코어망 이미지 (common/cn_rev.sh가 run.env에 남김: cn_<서비스>=<이미지> <이미지 ID>): docker pull 등으로 바뀌면 경고
#   그다음 TC마다 판정표 행을 짝지어(행 이름으로, 안 되면 숫자를 뺀 이름으로) 바뀐 행을 넷으로 나눔
#     측정 의심    새 쪽 측정값이 '?·측정 없음·확인 불가·NA'처럼 값을 못 얻은 모양 → 먼저 스크립트·로그 문구(check_logs.py)를 볼 것
#     값이 바뀜    양쪽 다 값이 있고 숫자가 달라짐 → OAI 동작이 바뀌었을 가능성 (같은 조건이면)
#     판정만 바뀜  측정값(숫자)은 같은데 표시(✓✗△)만 바뀜 → 판정 규칙(스크립트)이 바뀜
#     간헐적      같은 조건에서도 결과가 달라지는 행 (판정표 기대 칸에 '간헐적' 메모, 또는 아래 INTERMITTENT 목록) → 한 번의 차이로 OAI 탓이라 하지 말 것
#     행 추가·삭제 한쪽에만 있는 행 → 스크립트가 바뀌었거나, 결과에 따라 생기는 행 (예: 접속된 Koffset에서만 나오는 행)
#   '값만 바뀜'(표시 같음), '참고:' 관찰 행, 한쪽에만 있는 정보 행(–)은 -v에서만 목록에 보임 (개수는 요약에)
# =============================================================================
import collections, glob, json, os, re, sys

MARKS = '✓✗△–'
RANK = {'✓': 0, '–': 1, '△': 2, '✗': 3}
SUSPECT = re.compile(r'\?|측정 (?:무효|없음)|확인 불가|기록 없음|로그 없음|결과 없음|찾지 못함|못 찾|읽지 못|\bNA\b|N/A|없음 \(|해당 로그 없음')
# 결과가 아니라 실행마다 달라지는 설정 값 (비교에서 뺌)
ENV_SKIP = re.compile(r'^(date|oai|oai_desc|oai_tag|oai_dirty|tshark|src_hooks|bin_hooks)$|_hooks$|_sha256$|^oai_diff_sha$|^suite_|^cn_|^_')
NUM = re.compile(r'-?\d+(?:\.\d+)?')
# 간헐적 행 (메모가 들어가기 전에 만든 판정표용): (TC, 행 이름 앞부분) → 근거
INTERMITTENT = {
    ('NT-17', '부하 중 연결 유지'): '끊김 횟수·연쇄 길이가 실행마다 크게 달라짐',
    ('NT-18', '연결 유지 (n8f)'): '같은 빌드에서도 끊기기도 하고 유지되기도 함',
}


def load(p):
    """실행 폴더 또는 dash.json → dict(name, dash, env, hooks)"""
    d = p if os.path.isdir(p) else os.path.dirname(p)
    f = p if p.endswith('.json') else (glob.glob(os.path.join(d, '*_dash.json')) or [None])[0]
    if not f:
        sys.exit(f'판정 파일(*_dash.json) 없음: {p}')
    env = {}
    if os.path.exists(os.path.join(d, 'run.env')):
        for l in open(os.path.join(d, 'run.env'), errors='replace'):
            if '=' in l:
                k, v = l.rstrip('\n').split('=', 1)
                if k == 'cn_event':   # 여러 줄 (회차마다 하나)
                    env.setdefault('_cn_events', []).append(v)
                    continue
                env[k] = v.strip('\'"').replace('\\ ', ' ')
    hooks = ''
    if os.path.exists(os.path.join(d, 'hooks_count.txt')):
        hooks = ' '.join(open(os.path.join(d, 'hooks_count.txt')).read().split())
    elif os.path.exists(os.path.join(d, 'oai.diff')):
        c = collections.Counter(re.findall(r'\b[A-Z][A-Z0-9]*-DIAG\b', open(os.path.join(d, 'oai.diff'), errors='replace').read()))
        hooks = ' '.join(f'{v} {k}' for k, v in sorted(c.items()))
    summ = {}
    if os.path.exists(os.path.join(d, 'summary.env')):
        for l in open(os.path.join(d, 'summary.env'), errors='replace'):
            if '=' in l:
                k, v = l.rstrip('\n').split('=', 1); summ[k] = v
    name = open(os.path.join(d, 'run_name.txt')).read().strip() if os.path.exists(os.path.join(d, 'run_name.txt')) else os.path.basename(d.rstrip('/'))
    return dict(name=name, dash=json.load(open(f)), env=env, hooks=hooks, summ=summ, dir=d)


def rev_txt(m, pre):
    """스크립트 판 한 줄: 커밋 + 커밋 안 한 수정 수 + 내용 지문"""
    r = m.get(f'{pre}_rev') or '커밋 모름'
    d = m.get(f'{pre}_dirty', '0')
    return f"{r.split()[0] if r.split() else r}{' + 수정 ' + d + '개' if d not in ('', '0') else ''} (지문 {m.get(f'{pre}_code', '?')})"


def tag_of(r):
    e = r['env']
    return e.get('oai_tag') or (e.get('oai', '').split() or ['?'])[0]


# ---------------------------------------------------------------- 행 짝짓기
def rows_of(v):
    """TC 하나 → [dict(mark, label, meas, exp)] (판정표가 없으면 checks 문장에서)"""
    out = []
    for r in v.get('table') or []:
        if isinstance(r, dict):
            out.append(dict(mark=r.get('mark', ''), label=r.get('item', ''), meas=str(r.get('meas', '')), exp=str(r.get('exp', ''))))
    if not out:
        for c in v.get('checks') or []:
            c = str(c).strip()
            m = c[:1] if c[:1] in MARKS else ''
            out.append(dict(mark=m, label=c[1:].strip() if m else c, meas=c[1:].strip() if m else c, exp=''))
    return out


def key1(label):           # 행 이름 (':' 앞, 끝에 붙는 [원인 NT-17]·[L1 관찰] 같은 꼬리표는 뺌: 결과에 따라 붙었다 빠짐)
    return re.sub(r'\s+', ' ', re.sub(r'\s*\[[^\]]*\]', '', label.split('\n')[0].split(':')[0])).strip()


def key2(label):           # 숫자를 뺀 이름 (BL처럼 문장에 값이 섞인 경우)
    return NUM.sub('#', key1(label))


def pair(A, B):
    """두 행 목록을 짝지음 → [(a, b)] (한쪽만 있으면 None)"""
    used_b, out = set(), []
    for kf in (key1, key2):
        idx = collections.defaultdict(list)
        for j, b in enumerate(B):
            if j not in used_b:
                idx[kf(b['label'])].append(j)
        for i, a in enumerate(A):
            if a.get('_paired'):
                continue
            js = idx.get(kf(a['label']))
            if js:
                j = js.pop(0); used_b.add(j); a['_paired'] = True
                out.append((a, B[j]))
    out += [(a, None) for a in A if not a.get('_paired')]
    out += [(None, b) for j, b in enumerate(B) if j not in used_b]
    return out


def nums(s):
    return NUM.findall(s or '')


def intermittent(tc, a, b):
    """간헐적 행이면 근거 문구, 아니면 None"""
    for r in (b, a):
        if r and '간헐적' in r.get('exp', ''):
            m = re.search(r'간헐적: ([^\n]+)', r['exp'])
            return m.group(1)[:90] if m else '판정표에 간헐적 표시'
    lab = key1((b or a)['label'])
    return next((v for (t, k), v in INTERMITTENT.items() if t == tc and lab.startswith(k)), None)


def classify(a, b):
    """바뀐 행 → (분류, 설명) / 안 바뀌면 None"""
    if a is None:
        return '행 추가·삭제', '새 실행에만 있는 행: 스크립트가 바뀌었거나, 결과에 따라 생기는 행'
    if b is None:
        return '행 추가·삭제', '기준 실행에만 있는 행: 스크립트가 바뀌었거나, 결과에 따라 생기는 행'
    mark_ch = a['mark'] != b['mark']
    na, nb = nums(a['meas']), nums(b['meas'])
    if SUSPECT.search(b['meas']) and not SUSPECT.search(a['meas']) and a['meas'] != b['meas']:
        return '측정 의심', '새 쪽에서 값을 얻지 못함 (판정 표시가 같아도): 스크립트·로그 문구(check_logs.py)부터'
    if not mark_ch and na == nb:
        return None
    if na != nb:
        return '값이 바뀜' if mark_ch else '값만 바뀜', ''
    return '판정만 바뀜', '측정값 같음, 표시만 다름'


# ---------------------------------------------------------------- 비교
def short(s, n=150):
    s = ' / '.join(x.strip() for x in str(s).split('\n') if x.strip())
    return s if len(s) <= n else s[:n - 1] + '…'


def compare(ra, rb, verbose=False):
    L = []
    ta, tb = tag_of(ra), tag_of(rb)
    L.append(f"## {ra['name']} ({ta}) → {rb['name']} ({tb})\n")
    # 1) 조건
    ea, eb = ra['env'], rb['env']
    envd = [(k, ea.get(k, '(없음)'), eb.get(k, '(없음)')) for k in sorted(set(ea) | set(eb))
            if not ENV_SKIP.search(k) and ea.get(k) != eb.get(k)]
    conf = [k for k in sorted(set(ea) | set(eb)) if k.endswith('_sha256') and ea.get(k) != eb.get(k)]
    warn = []
    if ra['hooks'] != rb['hooks']:
        warn.append(f"훅·수정 패치 구성이 다름: `{ra['hooks'] or '없음'}` → `{rb['hooks'] or '없음'}`")
    if conf:
        warn.append('conf 파일이 다름: ' + ', '.join(conf))
    # 스크립트의 판: 시험 절차(run.env suite_*), 판정(summary.env summ_*)
    sa, sb = ea.get('suite_code'), eb.get('suite_code')
    if sa and sb and sa != sb:
        warn.append(f"시험을 돌린 스크립트가 다름: {rev_txt(ea, 'suite')} → {rev_txt(eb, 'suite')} — 회차 구성·순서·시간이 달라졌을 수 있음")
    qa, qb = ra['summ'].get('summ_code'), rb['summ'].get('summ_code')
    if qa and qb and qa != qb:
        warn.append(f"판정표를 만든 스크립트가 다름: {rev_txt(ra['summ'], 'summ')} → {rev_txt(rb['summ'], 'summ')} — "
                    f"판정 차이가 스크립트 탓일 수 있음 → 두 실행을 지금 스크립트로 다시 summary 한 뒤 비교")
    unk = [r['name'] for r, e in ((ra, ea), (rb, eb)) if not e.get('suite_code') or not r['summ'].get('summ_code')]
    # 코어망 이미지: 둘 다 기록이 있을 때만 비교 (서비스가 한쪽에만 있어도 다름)
    ca = {k: v for k, v in ea.items() if k.startswith('cn_') and k not in ('cn_project', 'cn_error')}
    cb = {k: v for k, v in eb.items() if k.startswith('cn_') and k not in ('cn_project', 'cn_error')}
    if ca and cb and ca != cb:
        cd = [f"{k[3:]} {ca.get(k, '(없음)').split()[-1]} → {cb.get(k, '(없음)').split()[-1]}" for k in sorted(set(ca) | set(cb)) if ca.get(k) != cb.get(k)]
        warn.append('코어망 이미지가 다름 (docker pull?): ' + ', '.join(cd))
    for r, e in ((ra, ea), (rb, eb)):
        if e.get('_cn_events'):
            warn.append(f"{r['name']}: 시험 중 코어망 이상 {len(e['_cn_events'])}회 (자동 복구·재시작) — "
                        + '; '.join(x.split(' rc=')[0] + ' ' + x.split(' ', 2)[-1][:60] for x in e['_cn_events'][:3])
                        + " → 그 회차 전후의 접속 실패는 OAI 탓이 아닐 수 있음")
        if e.get('cn_error'):
            L.append(f"_{r['name']}: 코어망 이미지 기록 실패 ({e['cn_error']})_\n")
    if envd:
        warn.append('시험 설정이 다름: ' + '; '.join(f'{k} {short(x, 40)} → {short(y, 40)}' for k, x, y in envd[:8]) + (f' 외 {len(envd) - 8}개' if len(envd) > 8 else ''))
    if warn:
        L.append('**⚠ 조건이 다름 — 아래 차이가 OAI 탓인지 이 차이 탓인지 먼저 가를 것**\n')
        L += [f'- {w}' for w in warn] + ['']
    else:
        L.append(f"조건 같음: 훅 `{ra['hooks'] or '없음'}`, conf·시험 설정" + ('' if unk else '·스크립트 판') + ('·코어망 이미지' if ca and cb else '') + f" 동일 → 차이는 OAI({ta} → {tb})" + (' 또는 스크립트 쪽' if unk else '') + "\n")
    if unk:
        L.append(f"_스크립트 판 기록 없음 ({', '.join(unk)}: suite_rev.sh 전에 돈 실행) → 스크립트가 같았는지 확인할 수 없음. "
                 f"판정 쪽만이라도 맞추려면 두 실행을 지금 스크립트로 다시 summary_\n")
    # 2) TC별
    VA = {v['tc']: v for v in ra['dash'].get('verdict', [])}
    VB = {v['tc']: v for v in rb['dash'].get('verdict', [])}
    cnt = collections.Counter()
    body = []
    for tc in sorted(set(VA) | set(VB), key=lambda t: [int(x) if x.isdigit() else x for x in re.split(r'(\d+)', t)]):
        va, vb = VA.get(tc), VB.get(tc)
        if not va or not vb:
            body.append(f"### {tc}: {'새 실행에만' if vb else '기준 실행에만'} 있음\n"); cnt['TC 추가·삭제'] += 1
            continue
        ch = []
        for a, b in pair(rows_of(va), rows_of(vb)):
            c = classify(a, b)
            if not c:
                continue
            cat, why = c
            im = intermittent(tc, a, b) if cat in ('값이 바뀜', '판정만 바뀜', '값만 바뀜') else None
            if im:
                cat, why = '간헐적', f'같은 조건에서도 달라지는 행: {im}'
            lab0 = (b or a)['label']
            info = cat == '행 추가·삭제' and (b or a)['mark'] in ('–', '')     # 한쪽에만 있는 정보 행(–): 실행마다 생겼다 없어짐
            if (cat == '값만 바뀜' or lab0.startswith('참고') or info) and not verbose:   # 판정과 무관한 관찰·정보 행, 같은 판정 안의 값 변화는 -v에서만
                cnt['값만 바뀜' if cat == '값만 바뀜' else '참고·정보 행'] += 1; continue
            cnt[cat] += 1
            lab = (b or a)['label']
            ch.append((cat, f"- **[{cat}]** {short(lab, 70)}: "
                            + (f"{a['mark']} {short(a['meas'])}" if a else '(없음)') + ' → '
                            + (f"{b['mark']} {short(b['meas'])}" if b else '(없음)') + (f'  _({why})_' if why else '')))
        res_ch = va.get('result') != vb.get('result')
        if res_ch or ch:
            if res_ch:
                cnt['TC 판정 바뀜'] += 1
            head = f"### {tc} {short(vb.get('item', ''), 50)}: {va.get('result')} → {vb.get('result')}" if res_ch else \
                   f"### {tc} {short(vb.get('item', ''), 50)}: {vb.get('result')} (그대로)"
            if res_ch and ch and all(c == '행 추가·삭제' for c, _ in ch):
                head += '  — 행 문구가 달라 짝을 못 지음: 아래 삭제·추가 행을 나란히 보거나 대시보드에서 직접 볼 것'
            if res_ch and not ch:
                ch.append(('판정만 바뀜', '- **[판정만 바뀜]** 행 차이 없이 TC 판정만 바뀜 → 판정 규칙(스크립트) 변경'))
                cnt['판정만 바뀜'] += 1
            order = ['측정 의심', '값이 바뀜', '판정만 바뀜', '간헐적', '행 추가·삭제', '값만 바뀜']
            if res_ch and ch and all(c == '간헐적' for c, _ in ch):
                head += '  — 간헐적 행만 바뀜: 한 번의 차이로 OAI 탓이라 하지 말 것'
            body.append(head + '\n' + '\n'.join(x for _, x in sorted(ch, key=lambda t: order.index(t[0]))) + '\n')
    L.append('요약: ' + (', '.join(f'{k} {v}' for k, v in cnt.items()) or '바뀐 것 없음') + '\n')
    L += body
    return '\n'.join(L), cnt


def main(a):
    verbose = '-v' in a
    md = a[a.index('--md') + 1] if '--md' in a else None
    a = [x for i, x in enumerate(a) if x not in ('-v', '--md') and not (i and a[i - 1] == '--md')]
    out = []
    if a[:1] == ['--set'] and len(a) == 2:
        root = a[1]
        tags = sorted((t for t in os.listdir(root) if os.path.isdir(os.path.join(root, t))),
                      key=lambda t: [int(x) if x.isdigit() else x for x in re.split(r'(\d+)', t)])
        groups = sorted({g for t in tags for g in os.listdir(os.path.join(root, t))})
        tot = collections.Counter()
        for g in groups:
            seq = [os.path.join(root, t, g) for t in tags if os.path.isdir(os.path.join(root, t, g))]
            out.append(f'# {g}\n')
            for x, y in zip(seq, seq[1:]):
                txt, c = compare(load(x), load(y), verbose); out.append(txt); tot.update(c)
        out.insert(0, '# 전체 요약: ' + (', '.join(f'{k} {v}' for k, v in tot.items()) or '바뀐 것 없음') + '\n')
    elif len(a) == 2:
        txt, _ = compare(load(a[0]), load(a[1]), verbose); out.append(txt)
    else:
        print(open(__file__).read().split('import collections')[0]); return 2
    s = '\n'.join(out)
    print(s)
    if md:
        open(md, 'w', encoding='utf-8').write(s)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except BrokenPipeError:
        sys.exit(0)
