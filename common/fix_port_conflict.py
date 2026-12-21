#!/usr/bin/env python3
# fix_port_conflict.py — oai_hooks port 충돌 정리: 충돌마다 새 태그(HEAD) 쪽을 그대로 두고, 패치 쪽에서는 표지(…-DIAG) 줄만 그 뒤에 붙임
#   python3 fix_port_conflict.py [-n] <표지> <파일>...   예: python3 fix_port_conflict.py -n REDCAP-DIAG nr-ue.c nr-uesoftmodem.h  (-n: 미리 보기)
#   쓰면 안 되는 경우: 새 태그가 우리 줄과 같은 기능을 이미 넣었거나, 우리 표지 줄이 지워진 줄에 기대는 경우 → 손으로 고칠 것
import sys
args = [a for a in sys.argv[1:] if a != '-n']; dry = '-n' in sys.argv
mark, files = args[0], args[1:]
for f in files:
    L = open(f, encoding='utf-8').read().split('\n'); out = []; i = 0; n = 0
    while i < len(L):
        if L[i].startswith('<<<<<<<'):
            j = L.index('=======', i); k = next(x for x in range(j, len(L)) if L[x].startswith('>>>>>>>'))
            head, mine = L[i + 1:j], [l for l in L[j + 1:k] if mark in l]
            out += head + mine; n += 1
            print(f'{f}:{i + 1}: w49 {len(head)}줄 유지 + 표지 줄 {len(mine)}개' + ''.join(f'\n    + {l.strip()[:110]}' for l in mine))
            i = k + 1
        else:
            out.append(L[i]); i += 1
    left = sum(1 for l in out if l.startswith(('<<<<<<<', '=======', '>>>>>>>')))
    print(f'== {f}: 충돌 {n}곳 정리, 남은 충돌 표시 {left}개' + ('' if not dry else ' (미리 보기: 파일 안 바꿈)'))
    if not dry and not left:
        open(f, 'w', encoding='utf-8').write('\n'.join(out))
