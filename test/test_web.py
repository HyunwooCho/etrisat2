#!/usr/bin/env python3
# =============================================================================
# test_web.py — OAI L2/L3 기능 시험 웹 화면 (각자 PC에서, 이 PC의 브라우저로만)
#
#   sudo python3 test_web.py [--port 8765] [--bl <baseline_test.sh>] [--rc <redcap_test.sh>] [--nt <ntn_test.sh>] [--rn <rc_ntn_test.sh>]
#   → 브라우저에서 http://127.0.0.1:8765
#
# 그룹: TC 엑셀의 접두사 (BL·RC·NT·RN·IT·OH·AR·SF·FS). 시험 스크립트가 있는 그룹(BL·RC·NT)은 점검·실행·결과까지,
#   나머지는 시험 항목(엑셀 TC_List·Study_List에서 만든 tc_catalog.json)만 보여 줌. 엑셀이 바뀌면 화면에서 올려 갱신
#
# 하는 일
#   설정    그룹마다 OAI 소스·결과 디렉터리 → 스크립트 옆 env 파일(baseline.env·redcap.env·ntn.env)에 저장. 비우면 스크립트 기본값
#   OAI    현재 커밋·브랜치·수정 파일, 커밋 히스토리, 커밋별·작업 트리 diff
#   점검    <스크립트> check를 작업으로 실행 (색 그대로), 실행 파일·Tracer·입력 파일 상태
#   회차    <스크립트> info --json의 회차 구조 → 구성도(gNB·UE)·순서·보는 것·대상 TC, 훅이 없어 생략되는 회차
#   결과    결과 디렉터리의 실행 목록 → 대시보드(test_dashboard.html)로 바로 열기, 결과표
#   실행    <스크립트> run [회차…] (회차 선택, 회차 수 등 설정). 회차가 끝날 때마다 스크립트가 그 회차를 변환·판정해 두므로
#           진행 중에도 progress.json·CSV·중간 대시보드를 볼 수 있음 (시험 트래픽이 도는 동안에는 무거운 분석을 하지 않음)
#
# 작업 (check·run 등): 서버와 분리된 세션에서 돈다. 브라우저를 닫거나 서버를 다시 띄워도 계속되고, 다시 열면 로그를 이어 본다.
#   한 번에 한 작업만 (잠금). 상태·로그는 이 파일 옆 .test_web/jobs/에 남는다. 중지 = 작업 프로세스 그룹에 SIGINT (스크립트 정리 루틴이 돎)
#
# 보안: 127.0.0.1에서만 받음. root로 돌므로 (1) Host 머리말이 127.0.0.1·localhost가 아니면 거부(DNS rebinding),
#   (2) 바꾸는 요청(POST)은 서버를 띄울 때마다 새로 만드는 토큰이 있어야 함(다른 웹사이트가 이 서버로 명령을 보내는 것 차단)
# 표준 라이브러리만 씀 (pip 설치 없음)
# =============================================================================
import argparse, glob, json, os, re, secrets, shlex, signal, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs, unquote

HERE = os.path.dirname(os.path.abspath(__file__))
STATE = os.path.join(HERE, '.test_web')
JOBS = os.path.join(STATE, 'jobs')
CONF = os.path.join(HERE, 'test_web.json')
TOKEN = secrets.token_hex(16)
REAL_USER = os.environ.get('SUDO_USER') or os.environ.get('USER') or ''
IS_ROOT = os.geteuid() == 0
GROUPS = {'BL': 'baseline_test.sh', 'RC': 'redcap_test.sh', 'NT': 'ntn_test.sh', 'RN': 'rc_ntn_test.sh'}   # 시험 스크립트가 있는 그룹
ALL_GROUPS = ['BL', 'RC', 'NT', 'RN', 'IT', 'OH', 'AR', 'SF', 'FS']                   # 엑셀 순서
TITLES = dict(BL='베이스라인', RC='RedCap', NT='NTN', RN='RedCap × NTN', IT='IoT 트래픽', OH='오버헤드', AR='아키텍처·E2E',
              SF='Store-and-Forward', FS='Future Study')
CATALOG = os.path.join(HERE, 'tc_catalog.json')
LOCK = threading.Lock()
INFO_CACHE = {}


def chown_user(p):   # sudo로 돌아도 만든 파일은 원래 사용자 소유로
    if IS_ROOT and os.environ.get('SUDO_UID'):
        try:
            os.chown(p, int(os.environ['SUDO_UID']), int(os.environ['SUDO_GID']))
        except OSError:
            pass


def mkdirs(p):
    if not os.path.isdir(p):
        os.makedirs(p, exist_ok=True)
        chown_user(p)


# ---------------------------------------------------------------- 설정 (스크립트 경로)
def load_conf():
    try:
        return json.load(open(CONF))
    except Exception:
        return {}


def save_conf(c):
    with open(CONF, 'w') as f:
        json.dump(c, f, ensure_ascii=False, indent=1)
    chown_user(CONF)


def script_of(group):
    c = load_conf().get('scripts', {})
    p = c.get(group)
    if p:
        return p
    # 찾는 순서: 서버 옆 → 서버의 형제 디렉터리(../ntn/, ../redcap/ …) → 홈 아래 1·2단계
    for cand in (os.path.join(HERE, GROUPS[group]), *sorted(glob.glob(os.path.join(os.path.dirname(HERE), '*', GROUPS[group]))),
                 *glob.glob(os.path.expanduser(f'~{REAL_USER}/*/{GROUPS[group]}')),
                 *glob.glob(os.path.expanduser(f'~{REAL_USER}/*/*/{GROUPS[group]}'))):
        if os.path.isfile(cand):
            return cand
    return ''


def info(group, refresh=False):
    """<스크립트> info --json (스크립트가 실제로 쓰는 경로·파일·회차 구조). 5초 캐시. 스크립트가 없는 그룹은 시험 항목만"""
    if group not in GROUPS:
        return dict(group=group, title=TITLES.get(group, group) + ' 시험', catalog_only=True)
    sc = script_of(group)
    now = time.time()
    c = INFO_CACHE.get(group)
    if c and not refresh and c[0] == sc and now - c[1] < 5:
        return c[2]
    if not sc or not os.path.isfile(sc):
        r = dict(group=group, error=f'{GROUPS[group]}를 찾지 못함 — 환경 탭에서 스크립트 경로 지정 필요', script=sc)
    else:
        p = None
        try:
            p = subprocess.run(['bash', sc, 'info', '--json'], capture_output=True, text=True, timeout=30, cwd=os.path.dirname(sc))
            r = json.loads(p.stdout)
            r['script'] = sc
        except subprocess.TimeoutExpired:
            r = dict(group=group, error='info --json 시간 초과', script=sc)
        except Exception:
            r = dict(group=group, script=sc, error=f'{os.path.basename(sc)} info --json 실패 — info 명령이 있는 버전인지 확인 '
                                                   f'({((p.stderr or p.stdout) if p else "").strip()[-300:]})')
    INFO_CACHE[group] = (sc, now, r)
    return r


ENV_KEYS = ('OAI_DIR', 'OUT_ROOT')


def env_read(path):
    out = {}
    if path and os.path.exists(path):
        for l in open(path, errors='replace'):
            m = re.match(r'\s*(?:export\s+)?([A-Za-z_]\w*)=(.*)', l)
            if m:
                out[m.group(1)] = m.group(2).split('#', 1)[0].strip().strip('"\'')
    return out


def env_write(path, vals):
    """env 파일에서 OAI_DIR·OUT_ROOT 줄만 바꾸거나 더함 (다른 줄·주석은 그대로). 빈 값이면 그 줄을 지움 → 스크립트 기본값"""
    lines = open(path, errors='replace').read().splitlines() if os.path.exists(path) else []
    done = set()
    out = []
    for l in lines:
        m = re.match(r'\s*(?:export\s+)?([A-Za-z_]\w*)=', l)
        k = m.group(1) if m else None
        if k in vals:
            done.add(k)
            if vals[k]:
                out.append(f'{k}={shlex.quote(vals[k])}')
            continue
        out.append(l)
    for k, v in vals.items():
        if k not in done and v:
            out.append(f'{k}={shlex.quote(v)}')
    with open(path, 'w') as f:
        f.write('\n'.join(out) + '\n')
    chown_user(path)


# ---------------------------------------------------------------- TC 카탈로그 (엑셀 → JSON, 표준 라이브러리만)
KEYS = {'TC ID': 'id', '항목 ID': 'id', 'Phase': 'phase', 'Group': 'sub', 'Layer / Module': 'layer', '시험 항목': 'item', '검토 항목': 'item',
        'Rel': 'rel', 'Spec 참조': 'spec', '참조': 'spec', '검증 목적': 'purpose', '검토 목적': 'purpose', '배경 및 필요성': 'background',
        '사전조건': 'pre', '시험 절차': 'proc', '수행 절차': 'proc', '합격 기준': 'criteria', '완료 기준': 'criteria', '측정 지점': 'point', '산출물': 'point',
        '구현 상태': 'impl', '표준 현황': 'impl', '시험 결과': 'result', '진행 상태': 'result', '코드 액션': 'action', '우선순위': 'prio', '비고': 'note',
        '근거 (file:line / commit)': 'evidence', '검증일': 'date', '완료일': 'date'}


def xlsx_catalog(data, name=''):
    """xlsx 바이트 → 카탈로그 dict (TC_List·Study_List 시트). openpyxl 없이 zip·XML로 읽음"""
    import io, zipfile, xml.etree.ElementTree as ET
    z = zipfile.ZipFile(io.BytesIO(data))
    N = '{http://schemas.openxmlformats.org/spreadsheetml/2006/main}'
    RN = '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}id'
    ss = []
    if 'xl/sharedStrings.xml' in z.namelist():
        for si in ET.fromstring(z.read('xl/sharedStrings.xml')).iter(N + 'si'):
            ss.append(''.join(t.text or '' for t in si.iter(N + 't')))
    rels = {r.get('Id'): r.get('Target') for r in ET.fromstring(z.read('xl/_rels/workbook.xml.rels'))}
    sheets = {}
    for sh in ET.fromstring(z.read('xl/workbook.xml')).iter(N + 'sheet'):
        t = rels.get(sh.get(RN), '')
        sheets[sh.get('name')] = 'xl/' + t.lstrip('/').replace('xl/', '', 1) if not t.startswith('/xl/') else t.lstrip('/')

    def col(ref):
        c = 0
        for ch in re.match(r'[A-Z]+', ref).group(0):
            c = c * 26 + ord(ch) - 64
        return c - 1

    def table(sheet):
        out = []
        for row in ET.fromstring(z.read(sheets[sheet])).iter(N + 'row'):
            r = {}
            for c in row.iter(N + 'c'):
                t, v = c.get('t'), c.find(N + 'v')
                if t == 's' and v is not None:
                    val = ss[int(v.text)]
                elif t == 'inlineStr':
                    val = ''.join(x.text or '' for x in c.iter(N + 't'))
                else:
                    val = v.text if v is not None else ''
                r[col(c.get('r'))] = (val or '').strip()
            out.append([r.get(i, '') for i in range(max(r) + 1)] if r else [])
        return out

    items = []
    for sheet in ('TC_List', 'Study_List'):
        if sheet not in sheets:
            continue
        T = table(sheet)
        head = [KEYS.get(h.strip(), '') for h in T[0]] if T else []
        for r in T[1:]:
            d = {k: r[i] for i, k in enumerate(head) if k and i < len(r) and r[i]}
            if d.get('id') and re.match(r'^[A-Z]{2}-\d', d['id']):
                d['group'] = d['id'].split('-')[0]
                d['sheet'] = sheet
                items.append(d)
    if not items:
        raise ValueError('TC_List·Study_List 시트에서 항목을 찾지 못함')
    m = re.search(r'v(\d+)[._](\d+)', name)
    return dict(source=name, version=f'v{m.group(1)}.{m.group(2)}' if m else '', generated=time.strftime('%Y-%m-%d %H:%M'),
                items=items, groups=[g for g in ALL_GROUPS if any(i['group'] == g for i in items)])


def catalog():
    try:
        return json.load(open(CATALOG))
    except Exception:
        return dict(items=[], groups=[], error='tc_catalog.json 없음 — 시험 항목 탭에서 TC 엑셀을 올리면 만듦')


# ---------------------------------------------------------------- 준비 상태 (소스·실행 파일·도구·코어망·훅)
_PREP = {}


_HOOKC = {}   # (도구, OAI_DIR, BUILD_DIR) → (지문, 결과): 훅 상태는 그룹 탭과 무관 → 한 번 본 것을 모든 탭이 씀


def _hook_fp(t, P2):
    """훅 상태를 바꿀 수 있는 것들의 (경로, 크기, 시각): 패치 파일, 패치가 고치는 OAI 소스, 실행 파일, 도구, git HEAD.
    하나라도 바뀌면 다시 봄 (터미널에서 훅을 넣고 빼도 소스 시각이 바뀌므로 반영됨)"""
    oai, bd = P2.get('OAI_DIR', ''), P2.get('BUILD_DIR', '')
    root = os.path.dirname(os.path.dirname(os.path.realpath(t['tool'])))
    st = lambda f: (f, *((lambda x: (x.st_size, x.st_mtime_ns))(os.stat(f)) if os.path.exists(f) else ()))
    pats = sorted(glob.glob(os.path.join(root, '*', '*_*.patch')))
    srcs = set()
    for pf in pats:
        try:
            for l in open(pf, errors='replace'):
                if l.startswith('+++ b/'):
                    srcs.add(os.path.join(oai, l[6:].strip()))
        except OSError:
            pass
    head = git(oai, 'rev-parse', 'HEAD')[1].strip() if oai else ''
    return (head, *map(st, pats), *map(st, sorted(srcs)), *(st(os.path.join(bd, b)) for b in ('nr-softmodem', 'nr-uesoftmodem')),
            st(os.path.realpath(t['tool'])), st(os.path.join(root, 'common', 'oai_hooks.sh')))


def _hook_status(t, P2, refresh=False):
    k = (os.path.realpath(t['tool']), P2.get('OAI_DIR', ''), P2.get('BUILD_DIR', ''))
    fp = _hook_fp(t, P2)
    c = _HOOKC.get(k)
    if c and c[0] == fp and not refresh:
        return dict(t, **{x: c[1][x] for x in ('rows', 'rc', 'err')}, cached=True)
    r = _hook_status_run(t, P2)
    if r['rows'] and r['rc'] in (0, 1, 2, 3):   # 정상 판정(0 모두 넣음·1 모두 뺌·2 섞임·3 판단 불가)만 기억
        _HOOKC[k] = (fp, r)
    return r


def _hook_status_run(t, P2):
    try:
        r = subprocess.run(['bash', t['tool'], 'status', '-q'], capture_output=True, text=True, timeout=30,
                           env=dict(os.environ, OAI_DIR=P2.get('OAI_DIR', ''), BUILD_DIR=P2.get('BUILD_DIR', '')))
        rows = []
        for l in r.stdout.splitlines():
            m = re.match(r'^(\S+)\s+(.*)$', l.strip())
            if m and 'src=' in l:
                rows.append(dict(name=m.group(1), **dict(kv.split('=', 1) for kv in m.group(2).split() if '=' in kv)))
        return dict(t, rows=rows, rc=r.returncode, err=(r.stderr or '').strip().splitlines()[-1:] if not rows else [])
    except Exception as e:
        return dict(t, rows=[], rc=-1, err=[str(e)])


def _docker_cn():
    cn, cn_ip = {}, {}
    try:
        r = subprocess.run(['docker', 'inspect', '-f', '{{.Name}}|{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}|'
                            '{{range $k, $v := .NetworkSettings.Networks}}{{$v.IPAddress}} {{end}}', *CN_CONTAINERS],
                           capture_output=True, text=True, timeout=8)
        for l in r.stdout.splitlines():
            p_ = l.split('|')
            if len(p_) >= 2:
                n_ = p_[0].strip().lstrip('/')
                cn[n_] = p_[1].strip()
                cn_ip[n_] = ' '.join(x for x in (p_[2] if len(p_) > 2 else '').split() if x)
    except Exception:
        pass
    return cn, cn_ip


def prep_state(group, refresh=False, part='full'):
    """환경 탭 준비 카드. part='base': 금방 끝나는 것만 (소스 경로·버전, 빌드, 도구, 코어망) → 화면을 먼저 그림.
    'full': 여기에 오래 걸리는 것(고친 파일 git status, 작업 폴더·다른 소스, 태그 목록, 모든 그룹 훅 상태)을 병렬로 더함"""
    key = (group, part)
    T0, TM = time.time(), {}
    def timed(name, fn, *a):
        t = time.time()
        try:
            return fn(*a)
        finally:
            TM[name] = round(time.time() - t, 2)
    c = _PREP.get(key)
    if c and not refresh and time.time() - c[0] < 5:
        return c[1]
    I = info(group, refresh)
    P = I.get('paths') or {}
    oai = P.get('OAI_DIR', '')
    o = dict(dir=oai, exists=os.path.isdir(oai), git=os.path.exists(os.path.join(oai, '.git')),   # worktree는 .git이 파일
             src=os.path.isdir(os.path.join(oai, 'cmake_targets')))
    import shutil
    tools = {t: bool(shutil.which(t)) for t in TOOLS}
    full = part != 'base'
    with ThreadPoolExecutor(max_workers=12) as ex:
        def g1(*a):
            rc_, out_, _ = git(oai, *a)
            return out_.strip() if rc_ == 0 else ''
        fu = {}
        if o['git']:
            fu.update(head=ex.submit(g1, 'log', '-1', '--format=%h %s'), describe=ex.submit(g1, 'describe', '--tags', '--always'),
                      remote=ex.submit(g1, 'remote', 'get-url', 'origin'))
        cn_f = ex.submit(_docker_cn) if tools['docker'] else None
        if full:
            timed('info', lambda: list(ex.map(info, list(GROUPS))))   # 훅 도구 경로를 얻으려 다른 그룹 info도 씀 → 미리 병렬로 (5초 캐시)
            if o['git']:
                fu.update(dirty=ex.submit(timed, 'git status', oai_dirty, oai), worktrees=ex.submit(timed, 'worktrees', worktrees, oai),
                          tags=ex.submit(lambda: git(oai, 'tag', '--sort=-creatordate', '--list', '20*')[1].split()[:40]))
            ht = hook_tools(group)   # 이 그룹이 쓰는 OAI 소스·빌드에서 모든 그룹 훅의 상태를 봄
            hk_f = [ex.submit(timed, 'hook ' + t['group'], _hook_status, t, P, refresh) for t in ht]   # 실행 파일 문자열은 oai_hooks.sh가 기억해 두므로 (빌드 직후 한 번만 읽음) 도구끼리도 동시에
        for k_, f_ in fu.items():
            o[k_] = f_.result()
        if full and o.get('dirty'):   # 고친 파일이 있을 때만: 훅·수정 패치(표지 줄)와 직접 고친 것을 나눔 → 태그 바꾸기 안내
            o['dirty_direct'] = timed('dirty kinds', oai_dirty_kinds, oai)['direct']
        if full:
            o['others'] = timed('others', other_sources, oai, o.get('worktrees') or [])   # 소스가 없어도 (받는 사람 PC에서 다른 곳에 받아 둔 소스로 전환)
            hooks = [f_.result() for f_ in hk_f]
        cn, cn_ip = cn_f.result() if cn_f else ({}, {})
    sd = I.get('script_dir') or ''
    home = os.path.expanduser(f'~{REAL_USER}') if REAL_USER else os.path.expanduser('~')
    cands = [os.path.join(sd, 'cn5g/docker-compose.yaml'), os.path.join(os.path.dirname(sd), 'cn5g/docker-compose.yaml'),
             os.path.join(home, 'oai-cn5g-fed/docker-compose/docker-compose-basic-nrf.yaml')]
    compose = next((c for c in cands if os.path.isfile(c)), '')
    shared = os.path.join(os.path.dirname(sd), 'cn5g')
    st = dict(oai=o, bins=I.get('bins') or {}, tracer=I.get('tracer'), tools=tools, tool_info=TOOL_INFO, cn5g=cn, cn_ip=cn_ip, cn_list=CN_CONTAINERS, cn_role=CN_ROLE,
              hooks=hooks if full else [], partial=not full,
              compose=compose, shared_cn5g=shared, shared_exists=os.path.isdir(shared),
              cmake_cache=os.path.isfile(os.path.join(P.get('BUILD_DIR', ''), 'CMakeCache.txt')),
              cmake_gen=cmake_gen(P.get('BUILD_DIR', '')), ninja=bool(shutil.which('ninja')),
              build_rev=rev_state(oai, P.get('BUILD_DIR', '')) if o['git'] else {},
              sources=SOURCES, apt_ok=sorted(APT_OK), user=REAL_USER, stale=stale_oai())
    st['timing'] = dict(total=round(time.time() - T0, 2), **TM)   # 느릴 때 어디서인지 (응답에는 늘 담김)
    if full and os.environ.get('PREP_TIMING'):   # 서버 터미널 출력은 PREP_TIMING=1 일 때만
        print(f'[prep] {group} ' + ' '.join(f'{k}={v}s' for k, v in st['timing'].items()), file=sys.stderr, flush=True)
    _PREP[key] = (time.time(), st)
    return st


# ---------------------------------------------------------------- git
def git(d, *a, limit=400000):
    try:
        p = subprocess.run(['git', '-c', 'safe.directory=*', '-C', d, *a], capture_output=True, text=True, timeout=30, errors='replace')
        return p.returncode, p.stdout[:limit] + ('\n… (잘림)' if len(p.stdout) > limit else ''), p.stderr.strip()
    except Exception as e:
        return 1, '', str(e)


# 빌드한 커밋 기록: 전체 빌드가 끝나면 빌드 디렉터리에 그때의 HEAD를 적어 둠.
# 태그를 바꾼 뒤 증분 빌드를 하면 빌드 중에 만들어지는 파일(T_messages에서 만든 헤더 등)이 예전 태그 것으로 남아
# 실행 파일에 두 태그가 섞일 수 있음 (2026-12 w49→w35: record가 'local and remote T_messages.txt not identical'로 멈춤).
# 그래서 커밋이 바뀌면 부분 빌드는 막고, 전체 빌드는 깨끗이(-c)로, 시험 시작도 막음.
BUILT_REV = '.etrisat_built_rev'


def rev_state(oai, bld):
    """빌드한 커밋과 지금 소스 커밋. same: True 같음 / False 다름 / None 알 수 없음 (기록 없음 등)"""
    try:
        built = (open(os.path.join(bld, BUILT_REV)).read().split() or [''])[0]
    except OSError:
        built = ''
    head = ''
    if oai and os.path.isdir(oai):
        rc, h, _ = git(oai, 'rev-parse', 'HEAD')
        head = h.strip() if rc == 0 else ''
    def desc(r):
        if not r:
            return ''
        rc, d, _ = git(oai, 'describe', '--tags', '--always', r)
        return (d.strip() if rc == 0 and d.strip() else r[:10])
    return dict(built=built, head=head, same=(built == head) if built and head else None,
                built_desc=desc(built), head_desc=desc(head), cache=os.path.isfile(os.path.join(bld, 'CMakeCache.txt')))


def rev_mark_cmd(oai, bld):
    """전체 빌드가 끝난 뒤 실행: 빌드한 커밋을 기록"""
    q = shlex.quote
    return (f'git -c safe.directory=\\* -C {q(oai)} rev-parse HEAD > {q(os.path.join(bld, BUILT_REV))}; '
            f'echo "빌드한 커밋 기록: $(git -c safe.directory=\\* -C {q(oai)} describe --tags --always) → {os.path.join(bld, BUILT_REV)}"; ')


MARK_RE = re.compile(r'\b[A-Z][A-Z0-9]*-DIAG\b')   # 시험용 훅 표지 (NTN-DIAG, REDCAP-DIAG, RN-DIAG …)
DIFF_OPTS = ('diff', '--no-color', '--no-ext-diff', '--src-prefix=a/', '--dst-prefix=b/')   # 사용자 git 설정과 무관한 diff 모양


def oai_dirty(d):
    """고친(추적 중인) 파일 목록 — 훅이 들어가 있으면 여기에 나옴"""
    _, st, _ = git(d, 'status', '--porcelain', '--untracked-files=no')
    return [l[3:] for l in st.splitlines() if l.strip()]


def oai_dirty_kinds(d):
    """고친 파일을 둘로 나눔. hook: 모든 hunk에 표지(…-DIAG) 줄이 있는 파일 (훅·수정 패치 → 도구로 뺌),
    direct: 표지 없는 hunk가 하나라도 있는 파일 (직접 고친 것 → 도구로 못 뺌). 참고용: 태그 바꾸기는 빼고 난 뒤 git status로 다시 확인"""
    files = oai_dirty(d)
    rc, out, _ = git(d, *DIFF_OPTS, '-U0', 'HEAD')
    if rc:
        return dict(hook=[], direct=files)
    hook, direct, f, cur = set(), set(), None, None
    def close():
        if f and cur is not None:
            (hook if cur else direct).add(f)
    for l in out.splitlines():
        if l.startswith('diff --git '):
            close(); f, cur = None, None
        elif l.startswith('--- a/') or l.startswith('+++ b/'):
            f = l[6:].strip()
        elif l.startswith('@@'):
            close(); cur = False
        elif cur is False and l.startswith('+') and not l.startswith('+++') and MARK_RE.search(l):
            cur = True
    close()
    seen = hook | direct
    direct |= {x for x in files if x not in seen}   # hunk 없이 바뀐 것 (모드·바이너리) → 직접
    return dict(hook=sorted(hook - direct), direct=sorted(direct))


def revert_all_cmd(group, ids, I):
    """태그 바꾸기 전 '모두 빼기': ids = ['NT/t430', 'RC/fix_mimolayer', …]. 하나가 실패해도 나머지는 계속 (패치마다 따로)"""
    q = shlex.quote
    P = I.get('paths') or {}
    env = f'OAI_DIR={q(P.get("OAI_DIR", ""))} BUILD_DIR={q(P.get("BUILD_DIR", ""))}'
    TL = {t['group']: t for t in hook_tools(group)}
    parts = []
    for x in ids:
        g_, _, n_ = str(x).partition('/')
        if g_ in TL and re.match(r'^[\w-]+$', n_):
            parts.append(f'{env} bash {q(TL[g_]["tool"])} revert {q(n_)} || rc=1')
    if not parts:
        return ''
    return 'rc=0; echo "== 훅·수정 패치 모두 빼기 (' + str(len(parts)) + '개)"; ' + '; '.join(parts) + '; '


def worktrees(d):
    """같은 저장소의 작업 폴더들 (git worktree): [{path, head, describe, main, bins}]"""
    rc, out, _ = git(d, 'worktree', 'list', '--porcelain')
    if rc:
        return []
    W, cur = [], {}
    for l in out.splitlines() + ['']:
        if not l.strip():
            if cur:
                W.append(cur)
            cur = {}
        elif l.startswith('worktree '):
            cur = dict(path=l[9:])
        elif l.startswith('HEAD '):
            cur['head'] = l[5:12]
        elif l.startswith('branch '):
            cur['branch'] = l[7:].replace('refs/heads/', '')
    for i, w in enumerate(W):
        w['main'] = i == 0
        w['exists'] = os.path.isdir(w['path'])
        if w['exists']:
            _, ds, _ = git(w['path'], 'describe', '--tags', '--always')
            w['describe'] = ds.strip()
            b = os.path.join(w['path'], 'cmake_targets/ran_build/build')
            w['built'] = all(os.path.isfile(os.path.join(b, x)) for x in ('nr-softmodem', 'nr-uesoftmodem'))
            w['dirty'] = len(oai_dirty(w['path']))
    return W


def other_sources(oai, W):
    """같은 저장소의 작업 폴더가 아닌, 따로 받아 둔 OAI 소스 (지금 소스 옆·홈 바로 아래에서 .git + cmake_targets가 있는 폴더)"""
    home = os.path.expanduser(f'~{REAL_USER}') if REAL_USER else os.path.expanduser('~')
    seen = {os.path.realpath(w['path']) for w in W} | {os.path.realpath(oai)}
    out = []
    for base in dict.fromkeys((os.path.dirname(oai.rstrip('/')), home)):
        try:
            names = sorted(os.listdir(base))
        except OSError:
            continue
        for n in names:
            p = os.path.join(base, n)
            rp = os.path.realpath(p)
            if rp in seen or not os.path.isdir(os.path.join(p, 'cmake_targets')) or not os.path.exists(os.path.join(p, '.git')):
                continue
            seen.add(rp)
            _, ds, _ = git(p, 'describe', '--tags', '--always')
            _, hd, _ = git(p, 'log', '-1', '--format=%h')
            b = os.path.join(p, 'cmake_targets/ran_build/build')
            out.append(dict(path=p, head=hd.strip(), describe=ds.strip(), exists=True, clone=True, dirty=len(oai_dirty(p)),
                            built=all(os.path.isfile(os.path.join(b, x)) for x in ('nr-softmodem', 'nr-uesoftmodem'))))
    return out


def git_info(group):
    i = info(group)
    d = (i.get('paths') or {}).get('OAI_DIR', '')
    if not d or not os.path.isdir(d):
        return dict(error=f'OAI 소스 디렉터리 없음: {d or "(미설정)"}', oai_dir=d)
    rc, head, err = git(d, 'log', '-1', '--format=%h%x09%H%x09%ad%x09%an%x09%s', '--date=format:%Y-%m-%d %H:%M')
    if rc:
        return dict(error=f'git 저장소가 아님: {d} ({err[:200]})', oai_dir=d)
    _, br, _ = git(d, 'rev-parse', '--abbrev-ref', 'HEAD')
    _, st, _ = git(d, 'status', '--porcelain', '--untracked-files=no')
    _, lg, _ = git(d, 'log', '-n', '60', '--format=%h%x09%ad%x09%an%x09%D%x09%s', '--date=format:%Y-%m-%d %H:%M')
    # 훅 줄: 커밋하지 않은 변경(git diff HEAD)에서 더해진 표지 줄만 (NT 훅 NTN-DIAG, RC 훅 REDCAP-DIAG). 커밋에 이미 들어 있는 줄은 따로 셈 (훅 도구로 빼지 못함)
    # 접두사 a/·b/를 명시: 사용자 git 설정(diff.noprefix, diff.mnemonicPrefix 등)에 따라 '+++ b/'가 아닐 수 있음
    _, df, _ = git(d, *DIFF_OPTS, 'HEAD', '-U0', '--', '*.c', '*.h', limit=50_000_000)
    pf = hook_patch_files()
    # 직접 수정 줄: 표지가 없고 어느 훅 패치에도 없는 +·- 줄 (훅이 바꾼 원래 줄의 '-'는 훅 몫). 한 파일에 훅과 직접 수정이 함께 있을 수 있음
    plus, per, cur, direct = [], {}, None, {}   # per: 파일 → {표지: 줄 수}, direct: 파일 → 직접 수정 줄 수
    old_path = None
    for l in df.splitlines():
        if l.startswith('--- '):
            old_path = l[6:] if l.startswith('--- a/') else None
        elif l.startswith('+++ '):
            cur = l[6:] if l.startswith('+++ b/') else old_path
        elif l.startswith('+') or l.startswith('-'):
            body = ' '.join(l[1:].split())
            if l[0] == '+':
                plus.append(l)
                ms = set(MARK_RE.findall(l))
                for m_ in ms:
                    if cur:
                        per.setdefault(cur, {}).setdefault(m_, 0); per[cur][m_] += 1
                if ms or body in HOOK_LINES.get((cur, '+'), ()):
                    continue
            elif body in HOOK_LINES.get((cur, '-'), ()):
                continue
            if cur and body:
                direct[cur] = direct.get(cur, 0) + 1
    by = {}
    for l in plus:
        for m_ in set(MARK_RE.findall(l)):
            by[m_] = by.get(m_, 0) + 1
    added = sum(1 for l in plus if MARK_RE.search(l))
    _, ns, _ = git(d, 'grep', '-c', '-E', r'\b[A-Z][A-Z0-9]*-DIAG\b', 'HEAD', '--', '*.c', '*.h')
    committed = [(x.rsplit(':', 1)[0].split(':', 1)[-1], int(x.rsplit(':', 1)[1])) for x in ns.splitlines() if x.count(':') >= 2]
    h = head.strip().split('\t')
    return dict(oai_dir=d, branch=br.strip(), head=dict(zip(('short', 'full', 'date', 'author', 'subject'), h)),
                dirty=[dict(st=l[:2].strip(), path=l[3:], marks=per.get(l[3:], {}), patches=pf.get(l[3:], []), direct=direct.get(l[3:], 0))
                       for l in st.splitlines() if l.strip()],
                hooks_lines=added, hooks_by=by, committed_lines=sum(n for _, n in committed), committed_files=[f for f, _ in committed][:8],
                log=[dict(zip(('short', 'date', 'author', 'refs', 'subject'), l.split('\t'))) for l in lg.splitlines()])


# ---------------------------------------------------------------- 작업 (분리 세션, 잠금, 로그)
JOB_KINDS = {   # root가 필요한 것은 표시
    'check': dict(args=['check'], root=True, title='점검 (check)'),
    'scan': dict(args=['scan'], root=False, title='정적 점검 (scan)'),
    'run': dict(args=['run'], root=True, title='시험 실행 (run)'),
    # 준비 작업 (3단계): 명령은 prep_cmd가 만듦
    'clone': dict(root=True, title='OAI 소스 받기'), 'build': dict(root=True, title='OAI 빌드'), 'tracer': dict(root=True, title='T-tracer 빌드'),
    'checkout': dict(root=True, title='OAI 태그 바꾸기'), 'worktree': dict(root=True, title='태그 작업 폴더 만들기'),
    'logcheck': dict(root=True, title='로그 문구 확인'),
    'apt': dict(root=True, title='도구 설치'), 'cn5g': dict(root=True, title='코어망'), 'hooks': dict(root=True, title='시험용 훅'),
    'kill_stale': dict(root=True, title='남은 OAI 프로세스 정리'),
}
STALE_RE = r'nr-(soft|uesoft)modem'


def _ns_inode(pid):
    try:
        return os.stat(f'/proc/{pid}/ns/net').st_ino
    except OSError:
        return None


def _arg(cmd, *names):
    for n in names:
        m = re.search(r'(?:^|\s)' + re.escape(n) + r'[\s=]+(\S+)', cmd)
        if m:
            return m.group(1)
    return ''


ABNORMAL = re.compile(r'Assertion .*failed|_Assert_Exit_|Segmentation fault|core dumped|\bAborted\b|terminate called|double free|stack smashing')


def proc_exits(d, phase):
    """이번 회차의 gNB·UE 로그(gnb_<회차>*.log, ue_<회차>*.log) 끝을 보고 꺼진 프로세스가 정상 종료인지 비정상 종료인지.
    스크립트가 SIGINT로 끝낸 것은 정상, assertion·segfault 등으로 스스로 죽은 것은 비정상.
    → [{kind: gnb|ue, conf, log, abnormal, reason}] (로그 맨 앞 CMDLINE의 -O로 conf를 알아냄)"""
    out = []
    if not d or not os.path.isdir(d):
        return out
    for kind in ('gnb', 'ue'):
        L = [f for f in glob.glob(os.path.join(d, f'{kind}_*.log')) if '.stuck' not in f and not f.endswith(('_stats.log', '.mac.log', '.mac_udp.log', '.raw.log', '.replay.log'))]
        cur = [f for f in L if phase and os.path.basename(f).startswith(f'{kind}_{phase}')]
        for f in sorted(cur or [], key=os.path.getmtime):
            try:
                with open(f, 'rb') as fh:
                    head = fh.read(4096).decode('utf-8', 'replace')
                    fh.seek(max(0, os.path.getsize(f) - 16384)); tail = fh.read().decode('utf-8', 'replace')
            except OSError:
                continue
            m = re.search(r'"-O"\s+"([^"]+)"', head) or re.search(r'(?:^|\s)-O\s+(\S+)', head)
            a = ABNORMAL.search(tail)
            reason = ''
            if a:
                ln = tail[max(0, tail.rfind('\n', 0, a.start()) + 1):].split('\n', 1)[0].strip()
                nx = tail[a.end():].split('\n', 2)[1:2]   # OAI assertion은 다음 줄에 'In 함수() 파일:줄'
                reason = re.sub(r'^\d+\.\d+\s+', '', ln) + (' ' + nx[0].strip() if nx and nx[0].strip().startswith('In ') else '')
                reason = reason[:200]
            mu = re.search(r'--uecap_file"?\s+"?([^"\s]+)', head)   # 같은 UE conf를 capability로만 가르는 변형 (p3a·b·d 등)
            out.append(dict(kind=kind, conf=os.path.basename(m.group(1)) if m else '', uecap=os.path.basename(mu.group(1)) if mu else '',
                            log=os.path.basename(f), abnormal=bool(a), reason=reason))
    return out


def _ppid(pid):
    try:
        return int(open(f'/proc/{pid}/stat').read().rsplit(')', 1)[1].split()[1])
    except (OSError, ValueError, IndexError):
        return 0


def _oai_top(lines):
    """pgrep -af 줄 중 OAI가 fork한 자식(T tracer 등, 부모와 명령줄이 같음)은 제외. 부모가 같은 목록에 있으면 자식으로 판단"""
    pids = {l.strip().partition(' ')[0] for l in lines}
    return [l for l in lines if str(_ppid(l.strip().partition(' ')[0])) not in pids]


def live_net():
    """돌고 있는 gNB·UE의 실행 상태와 IP·포트 (구성도 표시용). root 서버에서만 netns 안의 주소를 읽음
    gnb: [{pid, conf, rfsim_port, t_port, ng, ngu, amf}], ue: [{pid, conf, uecap, ns, ns_ip, rfsim, tun, t_port, iperf}]"""
    try:
        ps = _oai_top(subprocess.run(['pgrep', '-af', STALE_RE + '|iperf3'], capture_output=True, text=True, timeout=5).stdout.splitlines())
    except Exception:
        return {}
    G, U, IP = [], [], []
    ns_names = {}
    try:   # netns 이름 ↔ inode (ip netns 목록)
        for n in os.listdir('/run/netns'):
            try: ns_names[os.stat(f'/run/netns/{n}').st_ino] = n
            except OSError: pass
    except OSError:
        pass
    for l in ps:
        pid, _, cmd = l.strip().partition(' ')
        if not pid.isdigit():
            continue
        exe = os.path.basename(cmd.split(' ')[0])
        if exe == 'iperf3':
            IP.append(dict(pid=int(pid), ns=_ns_inode(pid), port=_arg(cmd, '-p', '--port') or '5201', server=bool(re.search(r'(?:^|\s)-s\b', cmd)),
                           dst=_arg(cmd, '-c', '--client')))
            continue
        if exe not in ('nr-softmodem', 'nr-uesoftmodem'):
            continue
        conf = _arg(cmd, '-O')
        d = dict(pid=int(pid), conf=os.path.basename(conf), t_port=_arg(cmd, '--T_port'))
        if exe == 'nr-softmodem':
            d['rfsim_port'] = _arg(cmd, '--rfsimulator.serverport') or '4043'
            try:
                c = open(conf, errors='replace').read()
                for k, key in (('ng', 'GNB_IPV4_ADDRESS_FOR_NG_AMF'), ('ngu', 'GNB_IPV4_ADDRESS_FOR_NGU')):
                    m = re.search(key + r'\s*=\s*"([\d.]+)', c); d[k] = m.group(1) if m else ''
                m = re.search(r'amf_ip_address\s*=\s*\(\s*\{[^}]*?ipv4\s*=\s*"([\d.]+)"', c, re.S) or re.search(r'amf_ip_address\s*=\s*"([\d.]+)"', c)
                d['amf'] = m.group(1) if m else ''
            except OSError:
                pass
            G.append(d)
        else:
            ino = _ns_inode(pid); d['ns_ino'] = ino; d['ns'] = ns_names.get(ino, '')
            d['uecap'] = os.path.basename(_arg(cmd, '--uecap_file') or '')
            d['rfsim'] = (_arg(cmd, '--rfsimulator.serveraddr') or '127.0.0.1') + ':' + (_arg(cmd, '--rfsimulator.serverport') or '4043')
            try:   # 그 UE의 namespace 안 주소: veth(10.x)·TUN(oaitun_ue*)
                out = subprocess.run(['nsenter', '-t', pid, '-n', 'ip', '-4', '-o', 'addr'], capture_output=True, text=True, timeout=3).stdout
                for x in out.splitlines():
                    m = re.match(r'\d+:\s+(\S+)\s+inet\s+([\d.]+)', x)
                    if not m or m.group(1) == 'lo':
                        continue
                    d['tun' if m.group(1).startswith('oaitun') else 'ns_ip'] = m.group(2)
            except Exception:
                pass
            U.append(d)
    for d in U:   # 그 UE namespace에서 도는 iperf3 클라이언트 → 포트
        c = [x for x in IP if not x['server'] and d.get('ns_ino') and x['ns'] == d['ns_ino']]
        if c:
            d['iperf'] = f"{c[0]['dst']}:{c[0]['port']}"
        d.pop('ns_ino', None)
    return dict(gnb=G, ue=U, iperf_srv=sorted({x['port'] for x in IP if x['server']}))

def stale_oai():
    """시험이 돌고 있지 않은데 남아 있는 nr-softmodem·nr-uesoftmodem (다른 시험이 정리하지 못하고 남긴 것).
    작업이 돌고 있으면 그 시험의 프로세스이므로 빈 목록"""
    if current_job():
        return []
    try:
        r = subprocess.run(['pgrep', '-af', STALE_RE], capture_output=True, text=True, timeout=5)
    except Exception:
        return []
    out = []
    for l in _oai_top(r.stdout.splitlines()):
        pid, _, cmd = l.strip().partition(' ')
        if not pid.isdigit() or 'pgrep' in cmd or not re.search(r'/nr-(soft|uesoft)modem\b', cmd.split(' ')[0]):
            continue
        m = re.search(r'(?:^|\s)-O\s+(\S+)', cmd)
        try:
            age = time.time() - os.stat(f'/proc/{pid}').st_mtime
        except OSError:
            age = None
        out.append(dict(pid=int(pid), bin=os.path.basename(cmd.split(' ')[0]), conf=m.group(1) if m else '', age=age, cmd=cmd[:300]))
    return out
SOURCES = [   # 소스 받기 기본 선택지 (화면에서 다른 주소·태그를 넣을 수도 있음)
    dict(id='oai', label='OAI develop · 2026.w37 태그', url='https://gitlab.eurecom.fr/oai/openairinterface5g.git', ref='2026.w37'),
    dict(id='etri', label='ETRISat2_L2L3 (GitHub)', url='https://github.com/Jongyeon-Park/ETRISat2_L2L3.git', ref=''),
]
APT_OK = {'tshark', 'tcpdump', 'iperf3', 'git', 'python3', 'build-essential', 'cmake', 'ninja-build'}
TOOLS = ['git', 'python3', 'tshark', 'tcpdump', 'iperf3', 'docker', 'cmake', 'ninja']
TOOL_INFO = {   # 명령 → (apt 패키지 또는 '', 쓰는 곳, 꼭 필요한지)
    'git': ('git', '소스 받기·태그 바꾸기, 기록의 커밋·태그', True),
    'python3': ('python3', '판정·결과표·대시보드, 이 웹 서버', True),
    'tshark': ('tshark', 'pcap의 RRC·NAS 디코딩', True),
    'tcpdump': ('tcpdump', '코어망 쪽 패킷 캡처', False),
    'iperf3': ('iperf3', '데이터 회차 처리량 측정', True),
    'docker': ('', '코어망 컨테이너', True),
    'cmake': ('cmake', 'OAI 빌드 (-I로도 설치됨)', False),
    'ninja': ('ninja-build', '빠른 빌드 (--ninja 고를 때)', False),
}
CN_CONTAINERS = ['mysql', 'oai-nrf', 'oai-amf', 'oai-smf', 'oai-upf', 'oai-ext-dn']
CN_ROLE = {'mysql': '가입자 DB', 'oai-nrf': 'NF 등록·조회', 'oai-amf': 'N2·NAS (gNB 접속)',
           'oai-smf': 'PDU 세션', 'oai-upf': 'N3 사용자 데이터', 'oai-ext-dn': 'ping·iperf3 상대'}
URL_OK = re.compile(r'^(https?://|git@)[\w.@:/~+-]+$')
REF_OK = re.compile(r'^[\w./+-]{0,100}$')


CHECK_LOGS = os.path.join(os.path.dirname(HERE), 'common', 'check_logs.py')


def logcheck_cmd(oai, base, new):
    """로그 문구 대조 (common/check_logs.py git): 시험 스크립트가 읽는 OAI 로그 문구가 새 커밋에서 사라졌는지.
    base·new는 셸에 그대로 들어가는 말 ("$old", HEAD, 따옴표 친 태그). ⚠가 있어도 작업은 성공으로 (안내만)"""
    if not os.path.isfile(CHECK_LOGS):
        return 'echo; echo "(common/check_logs.py 없음: 로그 문구 대조 건너뜀)"; '
    q = shlex.quote
    return ('echo; echo "== 로그 문구 대조: 시험 스크립트가 읽는 OAI 로그 문구가 새 소스에도 있는지 (common/check_logs.py)"; lc=0; '
            + as_user(f'python3 {q(CHECK_LOGS)} git {q(oai)} {base} {new}') + ' || lc=$?; '
            'if [ $lc = 0 ]; then echo "→ 바뀐 문구 없음"; '
            'elif [ $lc = 1 ]; then echo; echo "→ ⚠ 위 문구를 읽는 시험 스크립트가 새 소스에서 그 사건을 못 알아볼 수 있음 (예: w49의 TUN·궤도·TA 로그)."; '
            'echo "  시험 전에 그 줄의 정규식을 예전|새 문구 둘 다 받게 고칠 것. 확실히 하려면 짧은 시험 뒤: python3 common/check_logs.py run <기준 실행> <새 실행>"; '
            'else echo "→ (대조 못 함: 위 메시지 확인)"; fi; ')


def as_user(cmd):
    """원래 사용자로 실행 (sudo로 띄운 서버가 만든 파일이 root 소유가 되지 않도록)"""
    return f'sudo -u {shlex.quote(REAL_USER)} -H {cmd}' if IS_ROOT and REAL_USER and REAL_USER != 'root' else cmd


HOOK_LINES = {}


def hook_patch_files():
    """훅 패치(그룹 도구 옆의 *_*.patch, 첫 줄 '# <그룹>-hook')가 고치는 파일 → [패치 이름].
    함께 HOOK_LINES['+'|'-']에 패치가 더하고 빼는 줄(공백 정리)을 모음 → git_info가 훅 줄과 직접 수정 줄을 가름"""
    out = {}
    HOOK_LINES.clear()   # (파일, '+'|'-') → 그 파일에서 훅 패치가 더하고 빼는 줄 (파일별로 대조해야 '}' 같은 흔한 줄을 잘못 훅으로 보지 않음)
    for g in GROUPS:
        t = (info(g) or {}).get('hook_tool') or ''
        if not t or not os.path.isfile(t):
            continue
        for pth in sorted(glob.glob(os.path.join(os.path.dirname(t), '*_*.patch'))):
            try:
                with open(pth, errors='replace') as f:
                    L = f.read().splitlines()
            except OSError:
                continue
            if not L or not re.match(r'^# [a-z0-9]+-hook', L[0]):
                continue
            nm = os.path.basename(pth)[:-6]
            pf_ = None
            for l in L:
                if l.startswith('+++ b/'):
                    pf_ = l[6:].split('\t')[0].strip()
                elif l[:1] in '+-' and not l.startswith(('+++', '---')) and l[1:].strip() and pf_:
                    HOOK_LINES.setdefault((pf_, l[0]), set()).add(' '.join(l[1:].split()))
                if l.startswith('+++ b/'):
                    out.setdefault(l[6:].split('\t')[0].strip(), [])
                    if nm not in out[l[6:].split('\t')[0].strip()]:
                        out[l[6:].split('\t')[0].strip()].append(nm)
    return out


def hook_tools(group):
    """시험용 훅 도구들 (그룹마다 <그룹>_hooks.sh): 어느 그룹 화면이든 모든 그룹의 훅을 보여 줌 — 자기 그룹 먼저(own=True).
    다른 그룹의 훅은 이 시험에는 필요 없으므로 빼 둘 수 있게 (예: NTN만 시험할 때 RedCap 훅 빼기). BL은 모두 빼는 것이 기준"""
    out = []
    need = set((info(group) or {}).get('hook_groups') or [])   # 자기 훅은 없고 다른 그룹 훅이 필요한 시험 (RN → RC의 redcap)
    for g in sorted(GROUPS, key=lambda g: (g != group, g not in need)):
        t = (info(g) or {}).get('hook_tool') or ''
        if t and os.path.isfile(t):
            hn = ((info(group) or {}).get('hook_need') or {}).get(g) if g != group else None   # 그 그룹 훅 중 이 시험에 필요한 것만 (없으면 전부)
            out.append(dict(group=g, tool=t, name=os.path.basename(t), own=(g == group or g in need), **({'need': hn} if hn else {})))
    return out


def prep_cmd(group, kind, body, I):
    """준비 작업 명령 → (bash 스크립트, 제목) 또는 (None, 오류)"""
    P = I.get('paths') or {}
    oai, bld = P.get('OAI_DIR', ''), P.get('BUILD_DIR', '')
    q = shlex.quote
    if kind == 'clone':
        url, ref, dest = (body.get('url') or '').strip(), (body.get('ref') or '').strip(), (body.get('dest') or oai).strip()
        if not URL_OK.match(url) or not REF_OK.match(ref):
            return None, '저장소 주소·태그(브랜치) 형식 확인'
        if not dest.startswith('/') or '..' in dest:
            return None, '받을 디렉터리는 절대 경로'
        if os.path.exists(dest) and os.listdir(dest):
            return None, f'이미 있는 디렉터리 (비어 있지 않음): {dest} — 다른 경로를 쓰거나 지운 뒤'
        br = f'--branch {q(ref)} ' if ref else ''
        sc = (f'set -e; echo "받는 중: {url} {ref or "(기본 브랜치)"} → {dest}"; mkdir -p {q(os.path.dirname(dest))}; '
              + as_user(f'git clone --progress {br}{q(url)} {q(dest)}') + f'; git -C {q(dest)} log -1 --oneline; echo "완료: {dest}"')
        if body.get('use') and dest.rstrip('/') != oai.rstrip('/'):   # 다 받은 뒤 전환: 스크립트가 있는 모든 그룹 env의 OAI_DIR (받기가 실패하면 set -e로 여기까지 안 옴)
            envs = [e for e in (info(g).get('env_file') for g in GROUPS if script_of(g)) if e]
            if envs:
                sc += (f'; echo "== 이 소스로 바꾸기: OAI_DIR → {dest} ({len(envs)}개 그룹)"; '
                       f'python3 {q(os.path.abspath(__file__))} --set-oai {q(dest)} ' + ' '.join(q(e) for e in envs)
                       + '; echo "소스가 바뀜 → 전체 빌드 필요. 필요한 훅은 빌드 전에 다시 넣기"')
        return sc, f'OAI 소스 받기 ({ref or url.rsplit("/", 1)[-1]})'
    if kind in ('checkout', 'worktree', 'logcheck'):   # git 저장소만 있으면 됨 (cmake_targets가 없는 커밋도)
        if not os.path.exists(os.path.join(oai, '.git')):
            return None, f'OAI git 저장소 없음: {oai}'
        ref = (body.get('ref') or '').strip()
        if not ref or not REF_OK.match(ref) or ref.startswith('-'):
            return None, '태그·브랜치 형식 확인'
        fetch = (as_user(f'git -C {q(oai)} fetch --tags origin') +
                 ' || echo "(fetch 실패 — 인터넷·원격 확인. 이미 받아 둔 태그로 계속)"; ')
        have = as_user(f'git -C {q(oai)} rev-parse -q --verify {q(ref + "^{commit}")}') + f' >/dev/null || {{ echo "없는 태그·브랜치: {ref}"; exit 1; }}; '
        if kind == 'logcheck':   # 바꾸지 않고 확인만: 지금 소스(HEAD) → 그 태그
            return (f'set -e; echo "== 로그 문구 미리 확인: {oai} 지금 $(git -c safe.directory=\\* -C {q(oai)} describe --tags --always) → {ref} (소스·빌드는 그대로)"; '
                    + fetch + have + logcheck_cmd(oai, 'HEAD', q(ref))), f'로그 문구 확인 (→ {ref})'
        if kind == 'checkout':
            dirty = oai_dirty(oai)
            rv = revert_all_cmd(group, body.get('revert') or [], I) if dirty else ''   # [모두 빼고 태그 바꾸기]: 먼저 빼고, 그래도 남으면 멈춤
            if dirty and not rv:
                return None, (f'고친 파일이 있어 태그를 바꾸지 않음 ({len(dirty)}개: {", ".join(dirty[:5])}{" …" if len(dirty) > 5 else ""}) '
                              '— 시험용 훅·수정 패치면 [모두 빼고 이 폴더를 그 태그로 바꾸기], 직접 고친 것이면 extract로 패치로 저장하거나 되돌린 뒤')
            clean = ''
            if rv:
                gs = f'git -c safe.directory=\\* -C {q(oai)}'
                clean = (rv + f'left=$({gs} status --porcelain --untracked-files=no); '
                         'if [ -n "$left" ]; then echo; echo "== 아직 고친 파일이 남아 태그를 바꾸지 않음:"; echo "$left" | sed "s/^/  /"; '
                         'echo "→ 표지 없는 직접 수정이면: common/oai_hooks.sh extract로 수정 패치로 저장한 뒤 빼거나, git checkout -- <파일>로 되돌리기"; '
                         'echo "→ 패치와 다른 표지 줄(foreign)이면: 그 패치를 [포팅]/[맞추기]한 뒤 다시 빼거나 직접 지우기"; '
                         'echo "(빠진 훅·수정 패치는 빠진 그대로. 남은 것만 정리한 뒤 다시 [태그 바꾸기])"; exit 1; fi; '
                         'echo "== 모두 빠짐 → 태그 바꾸기"; ')
            sc = (f'set -e; echo "== 태그 바꾸기: {oai} → {ref}"; echo "지금: $(git -c safe.directory=\\* -C {q(oai)} describe --tags --always)"; ' + clean + fetch + have
                  + f'old=$(git -c safe.directory=\\* -C {q(oai)} rev-parse HEAD); '   # 바꾸기 전 커밋 → 로그 문구 대조의 기준
                  + as_user(f'git -C {q(oai)} -c advice.detachedHead=false checkout {q(ref)}')
                  + f'; echo "바뀐 버전: $(git -c safe.directory=\\* -C {q(oai)} describe --tags --always)  $(git -c safe.directory=\\* -C {q(oai)} log -1 --format=\'%h %s\')"'
                  + '; echo "소스가 바뀜 → 전체 빌드 필요 (부분 빌드로는 안 됨). 필요한 훅은 빌드 전에 다시 넣기"; '
                  + logcheck_cmd(oai, '"$old"', 'HEAD'))
            return sc, f'OAI 태그 바꾸기 → {ref}'
        dest = (body.get('dest') or '').strip() or os.path.join(os.path.dirname(oai.rstrip('/')), 'oai_' + re.sub(r'[^\w.-]', '_', ref))
        if not dest.startswith('/') or '..' in dest:
            return None, '작업 폴더는 절대 경로'
        if os.path.exists(dest) and (not os.path.isdir(dest) or os.listdir(dest)):
            return None, f'이미 있는 디렉터리 (비어 있지 않음): {dest}'
        sc = (f'set -e; echo "== 작업 폴더 만들기: {ref} → {dest} (저장소 {oai} 공유)"; ' + fetch + have
              + as_user(f'git -C {q(oai)} worktree add --detach {q(dest)} {q(ref)}')
              + f'; echo "만든 폴더: {dest}  $(git -c safe.directory=\\* -C {q(dest)} describe --tags --always)"'
              + '; echo "다음: 화면에서 이 폴더를 OAI 소스로 쓰기 → 전체 빌드 (빌드 결과는 이 폴더 안에 따로 생김)"; '
              + logcheck_cmd(oai, 'HEAD', q(ref)))   # 지금 소스(이 저장소의 HEAD) → 새 작업 폴더의 태그
        return sc, f'태그 작업 폴더 만들기 ({ref})'
    if not os.path.isdir(os.path.join(oai, 'cmake_targets')):
        return None, f'OAI 소스 없음: {oai} (먼저 소스 받기)'
    if kind == 'build' and body.get('quick'):   # 부분 빌드: 바뀐 소스만 다시 컴파일 (cmake 재구성 없이)
        if not os.path.isfile(os.path.join(bld, 'CMakeCache.txt')):
            return None, f'부분 빌드는 전체 빌드를 한 번 한 뒤에 (없음: {bld}/CMakeCache.txt)'
        return quick_build(bld, oai), '부분 빌드 (바뀐 파일만)'
    if kind == 'build':
        ct = os.path.join(oai, 'cmake_targets')
        sc = f'set -e; cd {q(ct)}; '
        if body.get('deps'):
            sc += 'echo "== 의존 패키지 설치 (./build_oai -I)"; ./build_oai -I; '
        rs, force = rev_state(oai, bld), ''
        if rs['cache'] and not body.get('clean'):   # 이미 빌드한 디렉터리: 커밋이 바뀌었거나 기록이 없으면 깨끗이
            if rs['same'] is False:
                force = f'태그(커밋)가 바뀜 — 빌드 {rs["built_desc"]} → 소스 {rs["head_desc"]}'
            elif not rs['built']:
                force = '이 빌드를 어느 커밋으로 했는지 기록이 없음'
        clean = bool(body.get('clean') or force)
        gen = cmake_gen(bld)
        if gen and bool(body.get('ninja')) != (gen == 'Ninja') and not clean:
            return None, f'지금 빌드 디렉터리는 {gen}로 구성됨 — 바꾸려면 "깨끗이(-c)"도 체크 (cmake는 생성기를 바꿀 수 없음)'
        opt = ('-c ' if clean else '') + ('--ninja ' if body.get('ninja') else '')
        if force:
            sc += f'echo "== 깨끗이(-c)로 빌드: {force} (예전 빌드의 중간 파일이 섞이지 않게)"; '
        sc += (f'echo "== 빌드 (./build_oai {opt}--gNB --nrUE -w SIMU)"; ./build_oai {opt}--gNB --nrUE -w SIMU; '
               + rev_mark_cmd(oai, bld) +
               f'chown -R {q(REAL_USER)}: {q(os.path.join(ct, "ran_build"))} 2>/dev/null || true; ls -la {q(bld)}/nr-softmodem {q(bld)}/nr-uesoftmodem')
        return sc, 'OAI 빌드' + (' (의존 패키지 포함)' if body.get('deps') else '') + (' (깨끗이)' if clean else '')
    if kind == 'tracer':
        td = os.path.join(oai, 'common/utils/T/tracer')
        sc = f'set -e; ' + as_user(f'make -C {q(td)} record replay textlog macpdu2wireshark') + f'; ls -la {q(td)}/record {q(td)}/replay {q(td)}/textlog {q(td)}/macpdu2wireshark'
        return sc, 'T-tracer 빌드'
    raise ValueError(kind)


def cmake_gen(bld):
    """빌드 디렉터리의 cmake 생성기 (Ninja / Unix Makefiles / '' 없음)"""
    try:
        m = re.search(r'^CMAKE_GENERATOR:INTERNAL=(.*)$', open(os.path.join(bld, 'CMakeCache.txt'), errors='replace').read(), re.M)
        return m.group(1).strip() if m else ''
    except OSError:
        return ''


def quick_build(bld, oai):
    """nr-softmodem·nr-uesoftmodem·rfsimulator(librfsimulator.so)만 다시 링크 (바뀐 .c만 컴파일). 훅을 넣거나 뺀 뒤에 씀.
    빌드한 커밋(BUILT_REV)과 지금 소스 커밋이 다르면 하지 않음 (태그를 바꾼 뒤에는 전체 빌드를 깨끗이).
    기록이 없으면 경고만 하고 진행하며, 기록은 새로 만들지 않음 (어느 커밋의 빌드인지 모르므로).
    cmake --build는 그 디렉터리를 구성한 도구(ninja 또는 make)를 그대로 부름.
    ninja면 먼저 '다시 컴파일할 파일 수'와 원인이 된 헤더를 보여 줌: 헤더(.h)를 고친 훅은 그 헤더를 쓰는 .c가 모두 다시 컴파일되어 전체 빌드처럼 길어짐"""
    q = shlex.quote
    gen = cmake_gen(bld)
    pre = ''
    if gen == 'Ninja':
        # 왜 다시 컴파일하는지(ninja -d explain)를 원인별로 묶어 보여 줌: 바뀐 입력 파일 / 컴파일 명령이 바뀜 / 결과 파일 없음
        pre = (f'n=$(ninja -C {q(bld)} -n nr-softmodem nr-uesoftmodem rfsimulator 2>/dev/null | grep -cE "Building (C|CXX) object" || true); '
               'echo "   다시 컴파일할 파일: ${n:-?}개 (전체 빌드는 수천 개)"; '
               'if [ "${n:-0}" = 0 ]; then echo "   → 바뀐 소스 없음: 실행 파일이 이미 최신 (넣거나 뺀 훅·수정 패치가 이미 빌드에 들어 있음)"; else '
               f'ninja -C {q(bld)} -n -d explain nr-softmodem nr-uesoftmodem rfsimulator 2>&1 | sed -n "s/^ninja explain: //p" '
               '| sed -E "s/^output .* older than most recent input ([^ ]+).*/바뀐 입력 \\1/; s/^command line changed for .*/컴파일 명령이 바뀜 (설정·옵션이 달라짐)/; '
               's/^output .* doesn.t exist/결과 파일 없음 (처음 빌드하거나 지워짐)/; s/^.* is dirty$/(앞 원인에 딸려 다시 만듦)/; s/^stored deps info out of date.*/(앞 원인에 딸려 다시 만듦)/" '
               '| grep -v "^(앞 원인" | grep -v "VCD\\|phony" | sort | uniq -c | sort -rn | head -6 | sed "s/^ */     원인 /" || true; fi; '
               f'if ninja -C {q(bld)} -n -d explain build.ninja 2>&1 | grep -q "older than most recent input"; then '
               'echo "   → CMake를 다시 구성함 (CMakeLists·*.cmake가 바뀜): 컴파일 옵션이 달라지면 다시 컴파일할 파일이 위 숫자보다 훨씬 많아짐"; fi; '
               'if [ "${n:-0}" -gt 1000 ]; then echo "   → 전체 빌드에 가까움: 위 원인 확인 (컴파일 명령이 바뀜 = 다른 옵션으로 빌드한 적이 있음, '
               '결과 파일 없음 = 빌드 디렉터리가 비었거나 다른 곳)"; '
               'elif [ "${n:-0}" -gt 200 ]; then echo "   → 많음: 헤더(.h)를 고친 훅이면 그 헤더를 include하는 .c가 모두 다시 컴파일됨"; fi; ')
    gs = f'git -c safe.directory=\\* -C {q(oai)}'
    guard = (f'h=$({gs} rev-parse HEAD); b=$(cat {q(os.path.join(bld, BUILT_REV))} 2>/dev/null | head -1 || true); '
             'if [ -n "$b" ] && [ "$b" != "$h" ]; then '
             f'echo "✗ 부분 빌드 안 함: 빌드는 $({gs} describe --tags --always $b 2>/dev/null || echo ${{b:0:10}}), 소스는 $({gs} describe --tags --always)"; '
             'echo "  태그를 바꾼 뒤 부분 빌드를 하면 빌드 중에 만들어지는 파일(T_messages 등)이 예전 태그 것으로 남아 실행 파일에 섞임"; '
             'echo "  → [OAI 빌드]로 전체 빌드 (깨끗이(-c)가 자동으로 붙음)"; exit 1; fi; '
             'if [ -z "$b" ]; then echo "⚠ 빌드한 커밋 기록 없음 (이 기능 전에 빌드함): 태그를 바꾼 적이 있으면 [OAI 빌드]로 한 번 깨끗이 빌드"; fi; ')
    return (f'set -e; echo "== 부분 빌드 ({gen or "?"}): cmake --build {bld} --target nr-softmodem nr-uesoftmodem rfsimulator"; ' + guard + pre +
            f'cmake --build {q(bld)} --target nr-softmodem nr-uesoftmodem rfsimulator --parallel "$(nproc)"; '
            f'chown -R {q(REAL_USER)}: {q(bld)} 2>/dev/null || true; ls -la {q(bld)}/nr-softmodem {q(bld)}/nr-uesoftmodem')


def prep_cmd2(group, kind, body, I):
    """oai가 없어도 되는 준비 작업 (apt·cn5g·hooks·kill_stale)"""
    q = shlex.quote
    if kind == 'kill_stale':   # 남은 OAI 프로세스: SIGINT → 3 s 뒤 남으면 KILL (작업이 돌 때는 잠금 때문에 여기까지 오지 않음)
        r = STALE_RE
        return (f'echo "== 정리 전"; pgrep -af {q(r)} || true; pkill -INT -f {q(r)} || true; sleep 3; '
                f'pgrep -f {q(r)} >/dev/null && {{ echo "SIGINT로 끝나지 않음 → KILL"; pkill -KILL -f {q(r)} || true; sleep 1; }}; '
                f'echo "== 정리 뒤"; pgrep -af {q(r)} || echo "남은 OAI 프로세스 없음"'), '남은 OAI 프로세스 정리'
    if kind == 'apt':
        pk = [x for x in (body.get('pkgs') or []) if x in APT_OK]
        if not pk:
            return None, '설치할 패키지 없음'
        return (f'set -e; export DEBIAN_FRONTEND=noninteractive; apt-get update; apt-get install -y {" ".join(pk)}; '
                f'for t in {" ".join(pk)}; do command -v $t >/dev/null && echo "OK  $t" || echo "설치됨 (명령 이름이 다름): $t"; done'), '도구 설치: ' + ' '.join(pk)
    if kind == 'cn5g':
        act = body.get('act')
        if act not in ('up', 'down', 'status', 'init'):
            return None, 'cn5g 동작은 up·down·status·init'
        return f'bash {q(script_of(group))} cn5g {act}', {'up': '코어망 올리기', 'down': '코어망 내리기', 'status': '코어망 상태', 'init': '코어망 compose 가져오기'}[act]
    if kind == 'hooks' and body.get('act') == 'port' and body.get('tool') == '*':   # 여러 그룹의 수정 패치를 한 번에 포팅 (이름: <그룹>/<패치>)
        P = I.get('paths') or {}
        env = f'OAI_DIR={q(P.get("OAI_DIR", ""))} BUILD_DIR={q(P.get("BUILD_DIR", ""))}'
        by = {}
        for x in body.get('names') or []:
            g_, _, n_ = str(x).partition('/')
            if re.match(r'^[A-Z]+$', g_) and re.match(r'^[\w-]+$', n_):
                by.setdefault(g_, []).append(n_)
        TL = {t['group']: t for t in hook_tools(group)}
        parts = [f'{env} bash {q(TL[g_]["tool"])} port {" ".join(ns)} --write || rc=1' for g_, ns in by.items() if g_ in TL]
        if not parts:
            return None, '포팅할 패치 없음'
        return ('rc=0; ' + '; '.join(parts) + '; if [ $rc -ne 0 ]; then echo; echo "충돌·오류가 있는 패치는 바뀌지 않음: 위 .port_work/ 파일을 고친 뒤 다시 포팅 (또는 그 파일을 Claude에게 보여 주기)"; fi; '
                + ' '.join(f'chown -R {q(REAL_USER)}: {q(os.path.dirname(TL[g_]["tool"]))} 2>/dev/null;' for g_ in by if g_ in TL) + ' exit $rc'), \
            ('현재 버전으로 포팅 (' + ', '.join(g_ + ' ' + ' '.join(ns) for g_, ns in by.items()) + ')')
    if kind == 'hooks' and body.get('act') == 'revert' and body.get('tool') == '*':   # 여러 그룹의 훅·수정 패치를 한 번에 빼기 (태그 바꾸기 전, 이름: <그룹>/<패치>)
        rv = revert_all_cmd(group, body.get('names') or [], I)
        if not rv:
            return None, '뺄 훅·수정 패치 없음'
        oai = (I.get('paths') or {}).get('OAI_DIR', '')
        return (rv + f'echo; echo "== 남은 고친 파일"; git -c safe.directory=\\* -C {q(oai)} status --porcelain --untracked-files=no | sed "s/^/  /"; '
                f'[ -z "$(git -c safe.directory=\\* -C {q(oai)} status --porcelain --untracked-files=no)" ] && echo "  없음 → 이 폴더를 다른 태그로 바꿀 수 있음"; '
                'echo "(실행 파일에는 아직 들어 있음: 이 폴더에서 계속 시험하려면 다시 빌드)"; exit $rc'), \
            f'훅·수정 패치 모두 빼기 ({rv.count(" revert ")}개)'
    if kind == 'hooks':
        act, names = body.get('act'),[n for n in (body.get('names') or ['all']) if re.match(r'^[\w-]+$', n)]
        tl = next((t for t in hook_tools(group) if t['group'] == body.get('tool')), None)
        if act not in ('apply', 'revert', 'port') or not tl or not names:
            return None, '훅 동작·도구 확인'
        P = I.get('paths') or {}   # 이 그룹이 쓰는 OAI 소스 (다른 그룹 훅도 여기서 넣고 뺌)
        env = f'OAI_DIR={q(P.get("OAI_DIR", ""))} BUILD_DIR={q(P.get("BUILD_DIR", ""))}'
        if act == 'port':   # 다른 OAI 버전에서 만든 수정 패치를 지금 소스에 맞게 다시 씀 (세 갈래 병합, 충돌이면 .port_work/에 남기고 실패)
            return (f'{env} bash {q(tl["tool"])} port {" ".join(names)} --write; rc=$?; '
                    f'if [ $rc -ne 0 ]; then echo; echo "충돌·오류가 있는 패치는 바뀌지 않음: 위 .port_work/ 파일을 고친 뒤 다시 포팅 (또는 그 파일을 Claude에게 보여 주기)"; fi; '
                    f'chown -R {q(REAL_USER)}: {q(os.path.dirname(tl["tool"]))} 2>/dev/null || true; exit $rc'), \
                f'현재 버전으로 포팅 ({tl["name"]} {" ".join(names)})'
        sc = f'set -e; {env} bash {q(tl["tool"])} {act} {" ".join(names)}'
        bld = P.get('BUILD_DIR', '')
        if body.get('build') and os.path.isfile(os.path.join(bld, 'CMakeCache.txt')):
            sc += '; ' + quick_build(bld, P.get('OAI_DIR', ''))
        return sc, f'{"수정 패치" if all(n.startswith("fix_") for n in names) else "시험용 훅"} {"넣기" if act == "apply" else "빼기"} ({tl["name"]} {" ".join(names)})' + (' + 부분 빌드' if body.get('build') else '')
    raise ValueError(kind)
ENV_OK = re.compile(r'^[A-Z][A-Z0-9_]{1,40}$')


def job_path(jid, ext):
    return os.path.join(JOBS, f'{jid}.{ext}')


def pid_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def job_save(jid, j):
    """작업 기록을 통째로 바꿔 씀 (임시 파일 → rename). 읽는 쪽이 쓰다 만 파일을 보지 않도록"""
    t = job_path(jid, 'json') + '.tmp'
    with open(t, 'w') as f:
        json.dump(j, f, ensure_ascii=False)
    os.replace(t, job_path(jid, 'json'))


def job_load(jid):
    try:
        j = json.load(open(job_path(jid, 'json')))
    except Exception:
        return None
    rcf = job_path(jid, 'rc')
    if os.path.exists(rcf):
        j['state'] = 'done'
        try:
            j['rc'] = int(open(rcf).read().strip() or -1)
        except ValueError:
            j['rc'] = -1
        j['end'] = j.get('end') or os.path.getmtime(rcf)
    elif pid_alive(j['pid']):
        j['state'] = 'running'
    else:
        j['state'] = 'lost'   # 전원이 꺼졌거나 강제 종료되어 끝 표시가 없음
    j['log_size'] = os.path.getsize(job_path(jid, 'log')) if os.path.exists(job_path(jid, 'log')) else 0
    if j.get('kind') == 'check' and j['state'] == 'done' and 'check_file' not in j:
        # check가 결과 디렉터리에 남긴 파일 (runs/check_<시각>.txt). 지워지면 이 check도 목록·실행 카드에서 뺌
        try:
            with open(job_path(jid, 'log'), 'rb') as f:
                f.seek(max(0, j['log_size'] - 8192)); t = re.sub(r'\x1b\[[0-9;]*m', '', f.read().decode('utf-8', 'replace'))
            m = re.findall(r'저장: (\S*check_\d+_\d+\.txt)', t)
            j['check_file'] = m[-1] if m else ''
            d = json.load(open(job_path(jid, 'json'))); d['check_file'] = j['check_file']; job_save(jid, d)
        except Exception:
            pass
    if j.get('kind') == 'check' and j['state'] == 'done' and 'fix' not in j:
        # 점검 요약 줄 → 고칠 것·확인할 것 건수 (환경 탭의 실행 카드가 씀). 한 번 읽어 작업 기록에 넣어 둠
        try:
            with open(job_path(jid, 'log'), 'rb') as f:
                f.seek(max(0, j['log_size'] - 65536)); t = re.sub(r'\x1b\[[0-9;]*m', '', f.read().decode('utf-8', 'replace'))
            m = re.search(r'== 점검 요약: 고칠 것 (\d+)건, 확인할 것 (\d+)건', t)
            j['fix'], j['warn'] = (int(m.group(1)), int(m.group(2))) if m else ((0, 0) if '== 점검 요약: 문제 없음' in t else (None, None))
            j['fix_lines'] = [l.strip() for l in t[t.rfind('== 점검 요약'):].splitlines()[1:] if l.strip() and not l.startswith('저장:')][:20] if '== 점검 요약' in t else []
            d = json.load(open(job_path(jid, 'json'))); d.update(fix=j['fix'], warn=j['warn'], fix_lines=j['fix_lines'])
            job_save(jid, d)
        except Exception:
            pass
    return j


def jobs_list(n=20):
    """작업 목록 (최근 n개). 결과 디렉터리(run)나 check 결과 파일(runs/check_*.txt)이 지워졌으면 목록에서 뺌 (손으로 runs/를 정리한 경우)"""
    ids = sorted((os.path.basename(p)[:-5] for p in glob.glob(os.path.join(JOBS, '*.json'))), reverse=True)
    out = []
    for i in ids:
        j = job_load(i)
        if not j:
            continue
        if j.get('kind') == 'check' and j['state'] != 'running' and not (j.get('check_file') and os.path.isfile(j['check_file'])):
            continue   # check 결과 파일이 지워졌거나 남기지 못한 check (실패·중지)
        if j.get('kind') == 'run' and j['state'] != 'running':
            d = j.get('run_dir') or (job_progress(i) or {}).get('run') and os.path.join(j.get('out_root', ''), job_progress(i)['run'])
            if not d or not os.path.isdir(d):
                continue
        out.append(j)
        if len(out) >= n:
            break
    return out


def current_job():
    """잠금: 돌고 있는 작업 (없으면 None). 잠금 파일의 작업이 끝났거나 프로세스가 없으면 잠금 해제"""
    lk = os.path.join(STATE, 'lock')
    if not os.path.exists(lk):
        return None
    jid = open(lk).read().strip()
    j = job_load(jid)
    if j is None and os.path.exists(job_path(jid, 'json')):
        time.sleep(0.05); j = job_load(jid)          # 기록을 바꿔 쓰는 순간이면 한 번 더
    if j is None and os.path.exists(job_path(jid, 'json')):
        return dict(id=jid, state='running', title='작업', group='', kind='')   # 읽지 못해도 잠금은 유지
    if j and j['state'] == 'running':
        return j
    os.remove(lk)
    return None


def job_start(group, kind, phases=None, envs=None, body=None):
    with LOCK:
        cur = current_job()
        if cur:
            return None, f"다른 작업이 돌고 있음: {cur['title']} ({cur['group']}, {cur['id']}) — 종료 또는 중지 후 실행 가능"
        K = JOB_KINDS.get(kind)
        if not K:
            return None, f'알 수 없는 작업: {kind}'
        if K['root'] and not IS_ROOT:
            return None, 'root가 필요한 작업 — 서버를 sudo로 띄우세요 (sudo python3 test_web.py)'
        if group not in GROUPS:
            return None, f'{group}: 시험 스크립트가 없는 그룹'
        sc = script_of(group)
        if not sc or not os.path.isfile(sc):
            return None, f'{GROUPS[group]} 경로 없음'
        I = info(group, True)
        extra, title = [], K['title']
        if 'args' not in K:   # 준비 작업
            sc_, t_ = (prep_cmd if kind in ('clone', 'build', 'tracer', 'checkout', 'worktree', 'logcheck') else prep_cmd2)(group, kind, body or {}, I)
            if sc_ is None:
                return None, t_
            return job_spawn(group, kind, ['bash', '-c', sc_], t_, sc, {}, I)
        if kind == 'run':
            P_ = I.get('paths') or {}
            rs = rev_state(P_.get('OAI_DIR', ''), P_.get('BUILD_DIR', ''))
            if rs['same'] is False:   # 실행 파일이 지금 소스와 다른 커밋: 결과가 어느 태그의 것인지 알 수 없음
                return None, (f'실행 파일은 {rs["built_desc"]}로 빌드했는데 소스는 {rs["head_desc"]} — '
                              '환경 탭에서 [OAI 빌드]로 다시 빌드한 뒤 시작 (깨끗이(-c)가 자동으로 붙음)')
            ids = [p['id'] for p in I.get('phases', [])]
            phases = [p for p in (phases or []) if p]
            bad = [p for p in phases if p not in ids]
            if bad:
                return None, f'알 수 없는 회차: {" ".join(bad)}'
            if I.get('phase_select') is not False:
                extra = phases
            if phases:
                title += ' ' + ' '.join(phases)
        add = {}
        for k, v in (envs or {}).items():
            v = str(v)
            if not ENV_OK.match(k) or '\n' in v or len(v) > 500:
                return None, f'설정 이름·값 확인: {k}'
            add[k] = v
        return job_spawn(group, kind, ['bash', sc, *K['args'], *extra], title, sc, add, I)


def job_spawn(group, kind, cmd, title, sc, add, I):
    """작업 프로세스 띄우기 (분리 세션, 로그·종료 코드 파일, 잠금). LOCK 안에서 부름"""
    if True:
        jid = time.strftime('%Y%m%d-%H%M%S') + f'-{group.lower()}-{kind}'
        log = job_path(jid, 'log')
        env = dict(os.environ, CHECK_COLOR='always', TERM=os.environ.get('TERM') or 'xterm', **add)
        wrap = f'{shlex.join(cmd)} >{shlex.quote(log)} 2>&1; echo $? >{shlex.quote(job_path(jid, "rc"))}'
        # 서버를 nohup·& 로 띄우면 SIGINT가 무시(SIG_IGN) 상태로 물려져 스크립트가 중지 신호를 못 받으므로 되돌림
        p = subprocess.Popen(['bash', '-c', wrap], cwd=os.path.dirname(sc), env=env, start_new_session=True,
                             preexec_fn=lambda: [signal.signal(x, signal.SIG_DFL) for x in (signal.SIGINT, signal.SIGQUIT, signal.SIGTERM)],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        j = dict(id=jid, group=group, kind=kind, title=title, cmd=' '.join(f'{k}={shlex.quote(v)}' for k, v in add.items()).strip() + (' ' if add else '') + ' '.join(cmd),
                 start=time.time(), pid=p.pid, pgid=p.pid, script=sc, env=add,
                 out_root=(I.get('paths') or {}).get('OUT_ROOT', ''), run_prefix=I.get('run_prefix') or group.lower() + '_')
        job_save(jid, j)
        with open(os.path.join(STATE, 'lock'), 'w') as f:
            f.write(jid)
        threading.Thread(target=p.wait, daemon=True).start()   # 서버가 살아 있는 동안 좀비 회수
        return job_load(jid), ''


def job_stop(jid, hard=False):
    j = job_load(jid)
    if not j or j['state'] != 'running':
        return '돌고 있지 않음'
    try:
        os.killpg(j['pgid'], signal.SIGKILL if hard else signal.SIGINT)
    except ProcessLookupError:
        pass
    j2 = json.load(open(job_path(jid, 'json')))
    j2['stop_requested'] = time.time()
    job_save(jid, j2)
    return ''


def _prog_segments(d):
    """실행 폴더의 progress.log → [(키 '상태:회차', 시작 시각)] (스크립트의 progress가 단계가 바뀔 때마다 남김)"""
    out = []
    try:
        for l in open(os.path.join(d, 'progress.log'), errors='replace'):
            f = l.rstrip('\n').split('\t')
            if len(f) >= 2 and re.match(r'^\d+(\.\d+)?$', f[0]):
                k = f'{f[1]}:{f[2] if len(f) > 2 else ""}'
                if not out or out[-1][0] != k:
                    out.append((k, float(f[0])))
    except OSError:
        pass
    return out


def run_eta(d, root, pre, pr, now=None, keep=8):
    """예상 종료: 같은 그룹의 지난 실행(끝까지 간 것, 최근 keep개)에서 단계별 소요 시간 중앙값 → 남은 단계의 합
    회차 안의 진행(메모 'n/N회차')이 있으면 그 회차는 지금까지의 속도로 남은 회차를 셈 (BL b2·b3)
    → dict(eta 종료 예상 시각, left 남은 초, base 기준 실행 수, missing 기록이 없는 단계) 또는 None"""
    now = now or time.time()
    hist = {}
    past = sorted((x for x in glob.glob(os.path.join(root, pre + '*')) if os.path.isdir(x) and os.path.realpath(x) != os.path.realpath(d)),
                  key=os.path.getmtime, reverse=True)
    base = 0
    for x in past:
        seg = _prog_segments(x)
        if not seg or seg[-1][0] != 'done:':
            continue
        for (k, t0), (_, t1) in zip(seg, seg[1:]):
            hist.setdefault(k, []).append(t1 - t0)
        base += 1
        if base >= keep:
            break
    if not base:
        return None
    med = lambda v: sorted(v)[len(v) // 2]
    H = {k: med(v) for k, v in hist.items()}
    seg = _prog_segments(d)
    st, ph = pr.get('state', ''), pr.get('phase', '')
    if st in ('done', 'failed', 'stopped') or not seg:
        return None
    cur_k, cur_t0 = seg[-1]
    el = now - cur_t0
    m = re.search(r'(\d+)/(\d+)회차', pr.get('note') or '')
    if m and int(m.group(1)) > 1:   # 회차 진행: 지금까지 회차 평균 × 남은 회차
        n, N = int(m.group(1)), int(m.group(2))
        left = el / (n - 1) * (N - n + 1)
    else:
        left = max(0, H.get(cur_k, 0) - el) if cur_k in H else None
    missing = [] if left is not None else [cur_k]
    left = left or 0
    phases = (pr.get('phases') or '').split()
    done = set((pr.get('done') or '').split())
    todo = []
    if st == 'running' and ph:
        todo.append(f'analyzing:{ph}')
    for p_ in phases:
        if p_ not in done and p_ != ph:
            todo += [f'running:{p_}', f'analyzing:{p_}']
    if st != 'post':
        todo.append('post:')
    for k in todo:
        if k in H:
            left += H[k]
        elif not k.startswith('analyzing:'):   # 중간 분석은 끈 실행도 있어 없으면 0으로 봄
            missing.append(k)
    return dict(eta=int(now + left), left=int(left), base=base, missing=missing)


def job_progress(jid):
    """run 작업의 결과 디렉터리 (작업 시작 뒤 만들어진 <prefix>*) → progress.json, CSV 끝부분, 중간 대시보드 유무"""
    j = job_load(jid)
    if not j or j.get('kind') != 'run':
        return dict(job=j)
    root, pre = j.get('out_root', ''), j.get('run_prefix', '')
    d = j.get('run_dir')
    if not d and root and os.path.isdir(root):
        c = [x for x in glob.glob(os.path.join(root, pre + '*')) if os.path.isdir(x) and os.path.getctime(x) >= j['start'] - 2]
        if c:
            d = max(c, key=os.path.getctime)
            j2 = json.load(open(job_path(jid, 'json'))); j2['run_dir'] = d
            job_save(jid, j2)
    if not d:
        return dict(job=j, run=None)
    pr = {}
    try:
        pr = json.load(open(os.path.join(d, 'progress.json')))
    except Exception:
        pass
    csvs = []
    for f in sorted(glob.glob(os.path.join(d, '*.csv'))):
        if os.path.getsize(f) > 2_000_000:
            continue
        L = open(f, errors='replace').read().splitlines()
        if L:
            csvs.append(dict(name=os.path.basename(f), header=L[0].split(','), rows=[x.split(',') for x in L[1:][-40:]], total=len(L) - 1))
    try:
        eta = run_eta(d, root, pre, pr)
    except Exception:
        eta = None
    return dict(job=j, run=os.path.basename(d), run_dir=d, progress=pr, csv=csvs, dash=bool(glob.glob(os.path.join(d, '*_dash.json'))), eta=eta)


def job_log(jid, off, maxb=262144):
    p = job_path(jid, 'log')
    if not os.path.exists(p):
        return b'', off
    with open(p, 'rb') as f:
        f.seek(off)
        b = f.read(maxb)
    return b, off + len(b)


# ---------------------------------------------------------------- 결과 목록
SAFE = re.compile(r'^[A-Za-z0-9._-]+$')


def run_dir(group, name):
    i = info(group)
    root = (i.get('paths') or {}).get('OUT_ROOT', '')
    if not root or not SAFE.match(name or ''):
        return None
    d = os.path.realpath(os.path.join(root, name))
    return d if d.startswith(os.path.realpath(root) + os.sep) and os.path.isdir(d) else None


def _ts(name):
    m = re.search(r'(\d{8}_\d{6})', name)
    return m.group(1) if m else ''


def run_checks(root, pre):
    """실행마다 그 실행 전에 한 check (실행 전에는 늘 check를 하므로, 앞 실행 시각 < check 시각 ≤ 이 실행 시각).
    아직 실행에 쓰이지 않은 최근 check는 어느 실행에도 속하지 않아 지워지지 않음"""
    runs = sorted((_ts(os.path.basename(d)), os.path.basename(d)) for d in glob.glob(os.path.join(root, pre + '*')) if os.path.isdir(d) and _ts(d))
    checks = sorted((_ts(os.path.basename(f)), os.path.basename(f)) for f in glob.glob(os.path.join(root, 'check_*.txt')) if _ts(f))
    out, prev = {}, ''
    for t, n in runs:
        out[n] = [c for ct, c in checks if prev < ct <= t]
        prev = t
    return out


def run_delete(group, name):
    """결과 디렉터리와 그 실행 전에 한 check 파일 삭제. 돌고 있는 실행은 거부"""
    d = run_dir(group, name)
    if not d:
        return None, '없는 실행'
    i = info(group)
    root, pre = (i.get('paths') or {}).get('OUT_ROOT', ''), i.get('run_prefix') or (group.lower() + '_')
    cur = current_job()
    if cur and cur.get('kind') == 'run':
        lr = cur.get('run_dir') or os.path.join(root, (job_progress(cur['id']) or {}).get('run') or '-')
        if os.path.realpath(lr) == d:
            return None, '돌고 있는 실행 — 먼저 중지'
    import shutil
    gone = []
    for c in run_checks(root, pre).get(name, []):
        try:
            os.remove(os.path.join(root, c)); gone.append(c)
        except OSError:
            pass
    shutil.rmtree(d)
    gone.insert(0, name + '/')
    return gone, ''


def runs_list(group):
    i = info(group)
    root = (i.get('paths') or {}).get('OUT_ROOT', '')
    pre = i.get('run_prefix') or (group.lower() + '_')
    if not root or not os.path.isdir(root):
        return dict(out_root=root, runs=[], error=f'결과 디렉터리 없음: {root or "(미설정)"}')
    out = []
    cur = current_job()
    live = (cur or {}).get('run_dir') or ''
    if cur and not live and cur.get('kind') == 'run':
        live = (job_progress(cur['id']) or {}).get('run') or ''
        live = os.path.join(root, live) if live else ''
    owned = run_checks(root, pre)
    for d in sorted(glob.glob(os.path.join(root, pre + '*')), reverse=True):
        if not os.path.isdir(d):
            continue
        n = os.path.basename(d)
        env = {}
        for l in (open(os.path.join(d, 'run.env'), errors='replace') if os.path.exists(os.path.join(d, 'run.env')) else []):
            if '=' in l:
                k, v = l.rstrip('\n').split('=', 1)
                env[k] = v.strip("'\"")
        dash = (glob.glob(os.path.join(d, '*_dash.json')) or [None])[0]
        pr = {}
        try:
            pr = json.load(open(os.path.join(d, 'progress.json')))
        except Exception:
            pass
        cnt = {}
        if dash:
            try:
                for r in json.load(open(dash)).get('verdict', []):
                    cnt[r.get('result')] = cnt.get(r.get('result'), 0) + 1
            except Exception:
                pass
        if pr.get('state') in ('running', 'analyzing', 'post') and os.path.realpath(d) != os.path.realpath(live or '/nonexistent'):
            pr['state'] = 'lost'   # 돌던 작업이 없음 (강제 종료·전원 꺼짐)
        out.append(dict(name=n, mtime=os.path.getmtime(d), date=env.get('date', ''), phases=(env.get('phases') or '').split(),
                        oai=env.get('oai', ''), oai_desc=env.get('oai_desc', ''), oai_tag=env.get('oai_tag', ''), oai_dirty=env.get('oai_dirty', ''), dash=bool(dash), counts=cnt, state=pr.get('state', ''),
                        summary=bool(glob.glob(os.path.join(d, '*_summary.txt'))), checks=owned.get(n, []), live=os.path.realpath(d) == os.path.realpath(live or '/nonexistent'),
                        bundle=os.path.basename((glob.glob(os.path.join(d, '*_upload.tar.gz')) or [''])[0])))
    return dict(out_root=root, runs=out)


# ---------------------------------------------------------------- HTTP
class H(BaseHTTPRequestHandler):
    server_version = 'test_web/1'

    def log_message(self, fmt, *a):   # 조용히 (작업 로그 폴링이 많음)
        pass

    def host_ok(self):
        h = (self.headers.get('Host') or '').rsplit(':', 1)[0].strip('[]')
        return h in ('127.0.0.1', 'localhost', '::1')

    def send(self, code, body, ctype='application/json; charset=utf-8', extra=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False, default=str)
        if isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def page(self, name, token=False):
        p = os.path.join(HERE, name)
        if not os.path.exists(p):
            return self.send(404, f'{name} 없음 (test_web.py 옆에 두세요)', 'text/plain; charset=utf-8')
        t = open(p, encoding='utf-8').read()
        if token:
            t = t.replace('__TOKEN__', TOKEN)
        self.send(200, t, 'text/html; charset=utf-8')

    ART_TYPES = {'.svg': 'image/svg+xml; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
                 '.png': 'image/png', '.jpg': 'image/jpeg', '.webp': 'image/webp', '.gif': 'image/gif'}

    def art(self, name):
        ext = os.path.splitext(name)[1].lower()
        if not re.fullmatch(r'[\w-][\w.-]*', name) or ext not in self.ART_TYPES:
            return self.send(404, 'art 파일 이름', 'text/plain; charset=utf-8')
        p = os.path.join(HERE, 'art', name)
        if not os.path.isfile(p):
            return self.send(404, f'art/{name} 없음', 'text/plain; charset=utf-8')
        with open(p, 'rb') as f:
            data = f.read()
        self.send_response(200)
        self.send_header('Content-Type', self.ART_TYPES[ext]); self.send_header('Content-Length', str(len(data)))
        self.send_header('Cache-Control', 'no-cache'); self.send_header('X-Content-Type-Options', 'nosniff')
        self.end_headers(); self.wfile.write(data)

    def do_GET(self):
        if not self.host_ok():
            return self.send(403, {'error': 'Host 거부'})
        u = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        g = q.get('group', '')
        try:
            if u.path in ('/', '/index.html'):
                return self.page('test_web.html', token=True)
            if u.path.startswith('/art/'):   # 그림 파일 (ETRI 마크, 시험 구성 그림 등: webserver/art/ 안의 파일만, 하위 폴더·숨은 파일 없음)
                return self.art(u.path[5:])
            if u.path == '/dashboard':
                return self.page('test_dashboard.html')
            if u.path == '/api/state':
                rf = q.get('refresh') == '1'
                with ThreadPoolExecutor(max_workers=8) as ex:   # 그룹마다 <스크립트> info --json → 병렬
                    list(ex.map(lambda k: info(k, rf), ALL_GROUPS))
                return self.send(200, dict(root=IS_ROOT, user=REAL_USER, here=HERE, job=current_job(), jobs=jobs_list(8),
                                           groups={k: info(k) for k in ALL_GROUPS},
                                           envs={k: env_read(info(k).get('env_file', '')) for k in GROUPS}))
            if g and g not in ALL_GROUPS:
                return self.send(400, {'error': 'group'})
            if u.path == '/api/catalog':
                return self.send(200, catalog())
            if u.path == '/api/prep':
                if g not in GROUPS:
                    return self.send(400, {'error': 'group'})
                return self.send(200, prep_state(g, q.get('refresh') == '1', q.get('part') or 'full'))
            if u.path == '/api/git':
                return self.send(200, git_info(g))
            if u.path == '/api/git/show':
                d = (info(g).get('paths') or {}).get('OAI_DIR', '')
                h = q.get('hash', '')
                if not re.fullmatch(r'[0-9a-f]{4,40}', h):
                    return self.send(400, {'error': 'hash'})
                _, s, e = git(d, 'show', '--stat', '--patch', '--format=%H%n%an <%ae>%n%ad%n%n%B', h)
                return self.send(200, dict(text=s or e))
            if u.path == '/api/git/diff':
                d = (info(g).get('paths') or {}).get('OAI_DIR', '')
                path = q.get('path', '')
                _, s, e = git(d, *DIFF_OPTS, 'HEAD', '--', *([path] if path else []))
                return self.send(200, dict(text=s or e or '(차이 없음)'))
            if u.path == '/api/runs':
                return self.send(200, runs_list(g))
            m = re.fullmatch(r'/api/runs/(BL|RC|NT|RN)/([^/]+)/(dash\.json|summary)', u.path)
            if m:
                d = run_dir(m.group(1), unquote(m.group(2)))
                if not d:
                    return self.send(404, {'error': '결과 디렉터리 없음'})
                f = (glob.glob(os.path.join(d, '*_dash.json' if m.group(3) == 'dash.json' else '*_summary.txt')) or [None])[0]
                if not f:
                    return self.send(404, {'error': '파일 없음'})
                return self.send(200, open(f, 'rb').read(), 'application/json; charset=utf-8' if f.endswith('.json') else 'text/plain; charset=utf-8')
            m = re.fullmatch(r'/api/jobs/([\w.-]+)/log', u.path)
            if m:
                j = job_load(m.group(1))
                if not j:
                    return self.send(404, {'error': '작업 없음'})
                b, off = job_log(j['id'], int(q.get('offset', 0) or 0))
                return self.send(200, dict(job=j, data=b.decode('utf-8', 'replace'), offset=off))
            m = re.fullmatch(r'/api/jobs/([\w.-]+)/progress', u.path)
            if m:
                pr = job_progress(m.group(1))
                if ((pr or {}).get('job') or {}).get('state') == 'running':
                    pr['net'] = live_net()   # 지금 회차 구성도의 IP·포트·실행 상태 (3초마다, 가벼운 /proc·ip 조회)
                    pr['net']['exits'] = proc_exits(pr.get('run_dir'), (pr.get('progress') or {}).get('phase'))   # 꺼진 것: 정상 종료 / 비정상 종료
                pr.pop('run_dir', None)
                return self.send(200, pr)
            if u.path == '/api/jobs':
                return self.send(200, dict(job=current_job(), jobs=jobs_list(30)))
            return self.send(404, {'error': '없음'})
        except Exception as e:
            return self.send(500, {'error': f'{type(e).__name__}: {e}'})

    def do_POST(self):
        if not self.host_ok():
            return self.send(403, {'error': 'Host 거부'})
        if self.headers.get('X-Token') != TOKEN:
            return self.send(403, {'error': '토큰 없음 — 페이지를 새로 고치세요 (서버를 다시 띄우면 토큰이 바뀜)'})
        u = urlparse(self.path)
        if u.path == '/api/catalog':   # TC 엑셀(xlsx 바이트) → tc_catalog.json
            n = int(self.headers.get('Content-Length') or 0)
            if not 0 < n <= 30_000_000:
                return self.send(400, {'error': '파일 크기'})
            try:
                c = xlsx_catalog(self.rfile.read(n), unquote(self.headers.get('X-Name', '')))
            except Exception as e:
                return self.send(400, {'error': f'엑셀을 읽지 못함: {type(e).__name__}: {e}'})
            with open(CATALOG, 'w') as f:
                json.dump(c, f, ensure_ascii=False, indent=1)
            chown_user(CATALOG)
            return self.send(200, dict(ok=True, n=len(c['items']), version=c['version']))
        try:
            n = int(self.headers.get('Content-Length') or 0)
            body = json.loads(self.rfile.read(n) or b'{}') if n else {}
        except Exception:
            return self.send(400, {'error': 'JSON'})
        g = body.get('group', '')
        if g and g not in GROUPS:
            return self.send(400, {'error': 'group'})
        try:
            m = re.fullmatch(r'/api/runs/(BL|RC|NT|RN)/([^/]+)/delete', u.path)
            if m:
                gone, err = run_delete(m.group(1), unquote(m.group(2)))
                return self.send(400 if err else 200, {'error': err} if err else {'ok': True, 'deleted': gone})
            if u.path == '/api/config':
                if 'script' in body:   # 스크립트 경로
                    p = os.path.expanduser(body['script'].strip())
                    if p and not os.path.isfile(p):
                        return self.send(400, {'error': f'파일 없음: {p}'})
                    c = load_conf()
                    c.setdefault('scripts', {})[g] = p
                    save_conf(c)
                if 'env' in body:      # OAI_DIR·OUT_ROOT → 스크립트 옆 env 파일
                    i = info(g, True)
                    if i.get('error'):
                        return self.send(400, {'error': i['error']})
                    vals = {k: os.path.expanduser(str(body['env'].get(k, '')).strip()) for k in ENV_KEYS if k in body['env']}
                    if vals.get('OAI_DIR') and not os.path.isdir(vals['OAI_DIR']):
                        return self.send(400, {'error': f"디렉터리 없음: {vals['OAI_DIR']}"})
                    if vals.get('OUT_ROOT'):
                        mkdirs(vals['OUT_ROOT'])
                    env_write(i['env_file'], vals)
                INFO_CACHE.pop(g, None)
                return self.send(200, dict(ok=True, info=info(g, True)))
            if u.path == '/api/jobs':
                j, err = job_start(g, body.get('kind', ''), body.get('phases'), body.get('env'), body)
                return self.send(200 if j else 409, dict(job=j) if j else {'error': err})
            m = re.fullmatch(r'/api/jobs/([\w.-]+)/stop', u.path)
            if m:
                err = job_stop(m.group(1), bool(body.get('hard')))
                return self.send(200 if not err else 409, {'ok': not err, 'error': err})
            return self.send(404, {'error': '없음'})
        except Exception as e:
            return self.send(500, {'error': f'{type(e).__name__}: {e}'})


def main():
    ap = argparse.ArgumentParser(description="OAI L2/L3 기능 시험 웹 화면 (127.0.0.1 전용)")
    ap.add_argument('--port', type=int, default=8765)
    ap.add_argument('--bl', help='baseline_test.sh 경로 (기억됨)')
    ap.add_argument('--nt', help='ntn_test.sh 경로 (기억됨)')
    ap.add_argument('--rc', help='redcap_test.sh 경로 (기억됨)')
    ap.add_argument('--rn', help='rc_ntn_test.sh 경로 (기억됨)')
    ap.add_argument('--keep-jobs', action='store_true', help='서버를 끝내도 돌고 있는 작업은 그대로 둠 (묻지 않음)')
    ap.add_argument('--set-oai', nargs='+', metavar='DIR ENV', help=argparse.SUPPRESS)   # 소스 받기 작업이 끝날 때: <DIR> <env 파일...>의 OAI_DIR을 DIR로
    a = ap.parse_args()
    if a.set_oai:
        d, envs = a.set_oai[0], a.set_oai[1:]
        if not os.path.isdir(d):
            sys.exit(f'디렉터리 없음: {d}')
        for e in envs:
            env_write(e, {'OAI_DIR': d})
            fixed = env_read(e).get('BUILD_DIR', '')
            print(f'  {e}: OAI_DIR={d}' + (f'  [주의] BUILD_DIR={fixed} 고정 — 새 소스의 빌드를 쓰려면 그 줄을 지우기' if fixed and not fixed.startswith(d.rstrip('/') + '/') else ''))
        return
    mkdirs(STATE); mkdirs(JOBS)
    c = load_conf()
    for g, p in (('BL', a.bl), ('NT', a.nt), ('RC', a.rc), ('RN', a.rn)):
        if p:
            c.setdefault('scripts', {})[g] = os.path.abspath(os.path.expanduser(p))
    if a.bl or a.nt or a.rc or a.rn:
        save_conf(c)
    if not IS_ROOT:
        print('[참고] root가 아님: 보기만 됩니다. check·run 등은 sudo로 띄우세요 (sudo python3 test_web.py)', file=sys.stderr)
    for g in GROUPS:
        print(f'  {g}: {script_of(g) or "(스크립트 못 찾음 — 화면의 설정에서 지정)"}')
    cur = current_job()
    if cur:
        print(f"  돌고 있는 작업: {cur['title']} ({cur['id']}) — 화면에서 이어 봄")
    srv = ThreadingHTTPServer(('127.0.0.1', a.port), H)
    print(f'test_web: http://127.0.0.1:{a.port}  (끝낼 때 Ctrl-C' + (', 돌고 있는 작업은 계속됨)' if a.keep_jobs else ', 돌고 있는 작업이 있으면 중지 여부 물음)'))
    signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))   # kill도 Ctrl-C와 같게
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    srv.server_close()
    shutdown_jobs(a.keep_jobs)


def shutdown_jobs(keep):
    """서버 종료 시 돌고 있는 작업 처리. 터미널이면 묻고(기본: 중지), 터미널이 없으면 중지. --keep-jobs면 그대로 둠"""
    cur = current_job()
    if not cur or cur.get('state') != 'running':
        return
    name = f"{cur.get('title', '작업')} ({cur.get('group', '')}, {cur['id']})"
    if keep:
        print(f'\n돌고 있는 작업 그대로 둠: {name} — 서버를 다시 띄우면 이어 봄'); return
    stop = True
    if sys.stdin.isatty():
        try:
            ans = input(f'\n돌고 있는 작업: {name}\n  [Enter] 중지하고 끝냄 · k 작업은 계속 두고 서버만 끝냄 > ').strip().lower()
            stop = ans not in ('k', 'keep', '계속')
        except (KeyboardInterrupt, EOFError):
            stop = True
    if not stop:
        print('작업 계속 둠 — 서버를 다시 띄우면 이어 봄'); return
    print('작업 중지 중 (정리 대기, Ctrl-C 한 번 더 누르면 강제 종료) …', flush=True)
    job_stop(cur['id'])
    t0, hard = time.time(), False
    try:
        while (c := current_job()) and c['id'] == cur['id']:
            if not hard and time.time() - t0 > 60:
                print('60초 동안 안 끝나 강제 종료', flush=True); job_stop(cur['id'], True); hard = True
            time.sleep(0.5)
    except KeyboardInterrupt:
        job_stop(cur['id'], True); print('강제 종료함')
        return
    print(f'작업 중지됨 ({time.time() - t0:.0f}초)')


if __name__ == '__main__':
    main()
