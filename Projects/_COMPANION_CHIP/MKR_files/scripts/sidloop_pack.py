#!/usr/bin/env python3
"""sidloop_pack.py - pack up to 16 songs of a PSID tune into one SIDLoop RAM image.

Each song is converted with sid2loop.py (same folder). Output, for <out>:
  <out>.bin   loop RAM image (directory + streams), to load into the sidplayer loop RAM
  <out>.mem   the same image as hex bytes, one per line (EBR init / simulation)
  <out>.h     C array of the image plus slot names, for the MKR
  <out>.txt   readable index

Image layout (little endian):
  0x00  16 x { u16 start, u16 loop }   sound directory; start = 0 means empty, loop = 0xFFFF means play once
  0x40  stream data (sid2loop format: 00-18 reg,val | 80+n frame + n waits | 7E loop | 7F end)
Every offset is an absolute byte address in the loop RAM.

Usage: python -I sidloop_pack.py tune.sid out_base "3:short jump" "6:hit hard" ... [--size 4096]
"""
import argparse, importlib.util, os, struct

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('sid2loop', os.path.join(here, 'sid2loop.py'))
s2l = importlib.util.module_from_spec(spec)
spec.loader.exec_module(s2l)

DIR = 0x40      # 16 directory entries; the player has 8 play slots that start any entry


def decode(st):
    """Stream -> list of frames (list of (reg, val)) with their wait counts, frame of the loop
    target per byte offset, and the end code."""
    frames, cur, i, start_of = [], [], 0, {0: 0}
    while i < len(st):
        b = st[i]
        if b <= 0x18:
            cur.append((b, st[i + 1]))
            i += 2
        elif b >= 0x80:
            frames.append((cur, b & 0x7F))
            cur = []
            i += 1
            start_of[i] = len(frames)
        else:
            return frames, cur, start_of, b
    return frames, cur, start_of, 0x7F


def normalise(st, loop, keep_globals=False):
    """Keep only the voices that really sound (gate on, frequency and waveform not zero),
    drop writes to $15-$18 unless keep_globals, and move a single sounding voice to voice 1
    so the player's START voice field can put it on any voice."""
    frames, tail, start_of, endc = decode(st)
    regs = [0] * 25
    sound = set()
    for fw, _ in frames + [(tail, 0)]:
        for r, v in fw:
            regs[r] = v
            if r < 21:
                vb = 7 * (r // 7)
                if regs[vb + 4] & 1 and regs[vb + 4] & 0xF0 and (regs[vb] | regs[vb + 1]):
                    sound.add(r // 7)
        for vv in range(3):
            vb = 7 * vv
            if regs[vb + 4] & 1 and regs[vb + 4] & 0xF0 and (regs[vb] | regs[vb + 1]):
                sound.add(vv)
    shift = 7 * min(sound) if len(sound) == 1 else 0

    def keep(r):
        return (r < 21 and r // 7 in sound) or (r >= 21 and keep_globals)

    loop_frame = start_of.get(loop) if loop is not None else None
    out = bytearray()
    new_loop = None
    wait = None
    for fi, (fw, w) in enumerate(frames):
        if fi == loop_frame:
            if wait is not None:
                out.append(0x80 | wait)
                wait = None
            new_loop = len(out)
        for r, v in fw:
            if keep(r):
                if wait is not None:
                    out.append(0x80 | wait)
                    wait = None
                out += bytes((r - shift if r < 21 else r, v))
        n = w + 1                                   # frames this marker stands for
        while n:
            if wait is None:
                wait, n = 0, n - 1
            elif wait < 0x7F:
                wait, n = wait + 1, n - 1
            else:
                out.append(0x80 | wait)
                wait = None
    if wait is not None:
        out.append(0x80 | wait)
    for r, v in tail:
        if keep(r):
            out += bytes((r - shift if r < 21 else r, v))
    out.append(endc if loop is None else 0x7E)
    return bytes(out), new_loop, sorted(sound), len(sound) == 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('sid')
    ap.add_argument('out')
    ap.add_argument('slots', nargs='+', help='song:name, at most 16, in directory order')
    ap.add_argument('--size', type=int, default=4096)
    ap.add_argument('--hz', type=float, default=0, help='frame rate override')
    ap.add_argument('--raw', action='store_true', help='keep the streams as converted (no voice cleanup)')
    ap.add_argument('--keep-globals', action='store_true', help='keep writes to $15-$18')
    a = ap.parse_args()
    if len(a.slots) > 16:
        raise SystemExit('at most 16 entries')
    sid = s2l.parse_sid(open(a.sid, 'rb').read())
    clock_fix = sid['clock'] == 'NTSC'
    img = bytearray(DIR)
    rows = []
    hz_all = set()
    for n, spec_ in enumerate(a.slots):
        song, name = spec_.split(':', 1)
        song = int(song)
        st, loop, stats = s2l.convert_song(sid, song, 300 * 60, clock_fix)
        raw_len = len(st)
        if not a.raw:
            st, loop, sound, single = normalise(st, loop, a.keep_globals)
            stats['voices'] = ('voice 1 (from %d)' % (sound[0] + 1)) if single else \
                'voices %s as stored' % ','.join(str(x + 1) for x in sound)
        else:
            stats['voices'] = 'raw'
        stats['raw'] = raw_len
        start = len(img)
        img += st
        lp = 0xFFFF if loop is None else start + loop
        struct.pack_into('<HH', img, 4 * n, start, lp)
        hz_all.add(round(stats['hz'], 3))
        rows.append((n, song, name, start, len(st), lp, stats))
    if len(img) > a.size:
        raise SystemExit('image %d bytes does not fit in %d' % (len(img), a.size))
    hz = a.hz or max(hz_all)
    base = a.out
    os.makedirs(os.path.dirname(os.path.abspath(base)), exist_ok=True)
    open(base + '.bin', 'wb').write(img)
    with open(base + '.mem', 'w', newline='\r\n') as f:
        f.write(''.join('%02X\n' % b for b in img + bytes(a.size - len(img))))
    ident = ''.join(c if c.isalnum() else '_' for c in os.path.basename(base))
    with open(base + '.txt', 'w', newline='\r\n') as f:
        f.write('SIDLoop set %s - from %s, "%s" / %s / %s\n' % (os.path.basename(base), os.path.basename(a.sid),
                                                               sid['name'], sid['author'], sid['released']))
        f.write('Third-party tune: internal test use only.\n')
        f.write('Clock %s (frequencies corrected to the PAL SID clock: %s), frame rate %.3f Hz\n' % (
            sid['clock'], 'yes' if clock_fix else 'no', hz))
        f.write('Image %d of %d bytes\n\n' % (len(img), a.size))
        f.write('entry song  start   bytes  frames  seconds  mode  voice               name\n')
        for n, song, name, start, ln, lp, stats in rows:
            f.write('%4d %4d  0x%04X %6d %7d %8.2f  %-4s  %-18s  %s\n' % (n, song, start, ln, stats['frames'],
                    stats['seconds'], 'once' if lp == 0xFFFF else 'loop', stats['voices'], name))
    with open(base + '.h', 'w', newline='\r\n') as f:
        f.write('// SIDLoop set %s - generated by sidloop_pack.py, do not edit\n' % os.path.basename(base))
        f.write('// From %s "%s" / %s. Third-party tune: internal test use only.\n' % (
            os.path.basename(a.sid), sid['name'], sid['author']))
        f.write('// Image: 16 x {u16 start, u16 loop (0xFFFF once)} at 0x00, streams from 0x40.\n')
        f.write('#pragma once\n#include <stdint.h>\n\n')
        f.write('static const uint16_t %s_HZ_X100 = %d;\n' % (ident, int(round(hz * 100))))
        f.write('static const char *const %s_NAMES[%d] = {' % (ident, len(rows)))
        names = [r[2] for r in rows]
        f.write(', '.join('"%s"' % x for x in names) + '};\n')
        for n, song, name, start, ln, lp, stats in rows:
            f.write('static const uint8_t %s_SFX_%s = %d;   // song %d\n' % (
                ident, ''.join(c.upper() if c.isalnum() else '_' for c in name), n, song))
        f.write('static const uint8_t %s_IMAGE[%d] = {' % (ident, len(img)))
        for i, b in enumerate(img):
            f.write(('\n  ' if i % 24 == 0 else '') + '0x%02X,' % b)
        f.write('\n};\n')
    print(open(base + '.txt').read())


if __name__ == '__main__':
    main()
