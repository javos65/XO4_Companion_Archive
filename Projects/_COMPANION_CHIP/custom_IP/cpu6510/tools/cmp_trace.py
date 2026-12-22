#!/usr/bin/env python3
"""cmp_trace.py - compare the RTL trace (tb_cpu6510.v MODE 0) with the reference (sim6502.py).

Usage: python -I cmp_trace.py ref_trace.txt rtl_trace.txt [listing.lst]
"""
import sys


def load(p):
    t = open(p).read().replace('\r', '').upper()
    tr, rest = t.split('RAM\n', 1)
    ram, apb = rest.split('APB\n', 1)
    return tr.split(), ram.split(), apb.split('\n')


def main(argv):
    ref, rtl = load(argv[1]), load(argv[2])
    lst = {}
    if len(argv) > 3:
        for l in open(argv[3]):
            if len(l) > 20 and l[4] == ' ' and l[18:].strip():
                lst.setdefault(l[:4], l[18:].rstrip())
    rt, tt = [ref[0][i:i + 6] for i in range(0, len(ref[0]), 6)], [rtl[0][i:i + 6] for i in range(0, len(rtl[0]), 6)]
    bad = 0
    for i in range(min(len(rt), len(tt))):
        if rt[i] != tt[i]:
            print('first difference at instruction %d' % i)
            for j in range(max(0, i - 4), min(i + 2, len(rt), len(tt))):
                print('  ref %s   rtl %s   %s' % (' '.join(rt[j]), ' '.join(tt[j]), lst.get(rt[j - 1][0], '') if j else ''))
            bad = 1
            break
    if not bad and len(rt) != len(tt):
        print('length differs: ref %d, rtl %d instructions' % (len(rt), len(tt)))
        bad = 1
    if ref[1] != rtl[1]:
        d = [i for i in range(min(len(ref[1]), len(rtl[1]))) if ref[1][i] != rtl[1][i]]
        print('RAM differs at %d bytes, first $%03X: ref %s rtl %s' % (len(d), d[0], ref[1][d[0]], rtl[1][d[0]]) if d
              else 'RAM size differs')
        bad = 1
    ra, ta = [l for l in ref[2] if l.strip()], [l for l in rtl[2] if l.strip()]
    if ra != ta:
        print('APB writes differ: ref %d, rtl %d entries' % (len(ra), len(ta)))
        bad = 1
    print('%s: %d instructions, %d RAM bytes, %d APB bytes compared' % ('FAIL' if bad else 'PASS', len(rt), len(ref[1]), len(ra)))
    return bad


if __name__ == '__main__':
    sys.exit(main(sys.argv))
