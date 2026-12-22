#!/usr/bin/env python3
"""sidplayer_ref.py - reference model of the sidplayer engine for tb_sidplayer.v.

Runs the same loop RAM image and command schedule as the testbench and writes the
expected SID write log ("frame reg value", frames relative to the first command).
With --check it compares that log with the simulation's sim/sid_writes.txt.

Usage: python -I sidplayer_ref.py ../data/mario_sfx.mem [--check ../sim/sid_writes.txt]
"""
import argparse, sys


class Player:
    def __init__(self, mem):
        self.mem = mem
        self.act = [0] * 8
        self.pc = [0] * 8
        self.wt = [0] * 8
        self.ent = [0] * 8
        self.voice = [0] * 8
        self.start_req = [None] * 8
        self.stop_req = [0] * 8
        self.end = 0
        self.lock = False
        self.drop = False
        self.log = []

    def rd16(self, a):
        return self.mem[a] | (self.mem[a + 1] << 8)

    def remap(self, r, v):
        if v == 0 or r >= 21:
            return r
        return (r % 7) + 7 * (v - 1)

    def emit(self, frame, r, v):
        self.log.append((frame, r, v))

    def start(self, s, val):
        self.start_req[s] = val
        self.stop_req[s] = 0

    def stop(self, mask):
        for s in range(8):
            if mask >> s & 1 and self.act[s]:
                self.stop_req[s] = 1

    def mkr_write(self, frame, r, v):
        sv = 0 if r < 7 else 1 if r < 14 else 2 if r < 21 else 3
        if self.lock and sv < 3 and any(self.act[s] and self.voice[s] == sv + 1 for s in range(8)):
            return
        self.emit(frame, r, v)

    def frame(self, f):
        m = self.mem
        for s in range(8):
            if self.stop_req[s]:
                self.stop_req[s] = 0
                self.act[s] = 0
                if self.voice[s]:
                    self.emit(f, 4 + 7 * (self.voice[s] - 1), 0)
                continue
            if self.start_req[s] is not None:
                val = self.start_req[s]
                self.start_req[s] = None
                self.ent[s], self.voice[s] = val & 15, (val >> 4) & 3
                st = self.rd16(4 * self.ent[s]) & 0xFFF
                if st == 0:
                    self.act[s] = 0
                    self.end |= 1 << s
                    continue
                self.act[s], self.pc[s], self.wt[s] = 1, st, 0
            elif not self.act[s]:
                continue
            elif self.wt[s]:
                self.wt[s] -= 1
                continue
            pc, cnt = self.pc[s], 0
            while True:
                b = m[pc]
                pc = (pc + 1) & 0xFFF
                if cnt == 0xFF:
                    self.act[s] = 0
                    self.end |= 1 << s
                    break
                cnt += 1
                if b < 0x19:
                    v = m[pc]
                    pc = (pc + 1) & 0xFFF
                    if self.drop and b >= 21:
                        continue
                    self.emit(f, self.remap(b, self.voice[s]), v)
                elif b & 0x80:
                    self.wt[s] = b & 0x7F
                    break
                elif b == 0x7E:
                    lp = self.rd16(4 * self.ent[s] + 2)
                    if lp == 0xFFFF:
                        self.act[s] = 0
                        self.end |= 1 << s
                        break
                    pc = lp & 0xFFF
                else:
                    self.act[s] = 0
                    self.end |= 1 << s
                    break
            self.pc[s] = pc


def schedule(p, last=392):
    """The tb_sidplayer.v schedule: commands given after frame r is processed."""
    cmds = {
        0:   [('start', 0, 0x06), ('start', 1, 0x24)],
        20:  [('start', 2, 0x30)],
        30:  [('stop', 0x01)],
        360: [('endclr',), ('lock',), ('start', 3, 0x21)],
        371: [('w', 0x08, 0xAA), ('w', 0x0E, 0xBB), ('w', 0x18, 0x0F)],
        381: [('stop', 0x08)],
        390: [('w', 0x08, 0xCC)],
    }
    for r in range(0, last + 1):
        if r > 0:
            p.frame(r)
        for c in cmds.get(r, []):
            if c[0] == 'start':
                p.start(c[1], c[2])
            elif c[0] == 'stop':
                p.stop(c[1])
            elif c[0] == 'endclr':
                p.end = 0
            elif c[0] == 'lock':
                p.lock = True
            elif c[0] == 'w':
                p.mkr_write(r, c[1], c[2])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('mem')
    ap.add_argument('--check', default='')
    ap.add_argument('--out', default='')
    a = ap.parse_args()
    mem = [int(x, 16) for x in open(a.mem).read().split()]
    mem += [0] * (4096 - len(mem))
    p = Player(mem)
    schedule(p)
    exp = ['%d %02X %02X' % e for e in p.log]
    if a.out:
        open(a.out, 'w').write('\n'.join(exp) + '\n')
    print('reference: %d SID writes, END after frame 360 run = 0x%02X' % (len(exp), p.end))
    if a.check:
        got = [l.strip().upper() for l in open(a.check) if l.strip()]
        got = [l for l in got if not l.startswith('-')]
        bad = 0
        for i in range(max(len(exp), len(got))):
            e = exp[i] if i < len(exp) else '<none>'
            g = got[i] if i < len(got) else '<none>'
            if e != g:
                if bad < 10:
                    print('mismatch at write %d: expected %s, got %s' % (i, e, g))
                bad += 1
        print('compared %d / %d writes: %s' % (len(exp), len(got), 'PASS' if bad == 0 else 'FAIL (%d)' % bad))
        sys.exit(0 if bad == 0 else 1)


if __name__ == '__main__':
    main()
