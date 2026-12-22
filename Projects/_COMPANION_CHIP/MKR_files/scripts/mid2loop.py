#!/usr/bin/env python3
"""mid2loop.py - convert a Standard MIDI File into a SID register-write stream (SIDLoop format).

A .mid holds notes only, so this tool decides how the SID plays them:
  * each of the 3 SID voices gets an ordered list of MIDI tracks (--voice); per frame the voice
    plays the most recently started note of the first track in its list that has a note sounding
    (hi = highest note of that track, lo = lowest);
  * each voice has an instrument: waveform, attack/decay, sustain/release, pulse width (--inst);
  * drum notes (MIDI channel 10) are played as short noise/pulse sequences on one voice (--drums),
    which interrupt that voice's notes for a few frames (the classic C64 trick);
  * a new note retriggers the gate (gate off, then on in the same frame if needed).

Stream format (same as sid2loop.py):
  0x00-0x18 reg,value | 0x80+n end of frame, wait n more | 0x7E jump to loop | 0x7F end

Usage example (the defaults fit a 5-track lead/harmony/chords/bass/drums file):
  python -I mid2loop.py song.mid out.h --name smb_theme
        --voice 0:0:hi --voice 1:1,2:hi --voice 2:3:lo --drums 2 --hz 50 --loop
"""
import argparse, math, os, struct

PAL_HZ = 985248

# instruments: control waveform byte (without gate), AD, SR, pulse width (12 bit)
INSTRUMENTS = {
    'square':   (0x40, 0x08, 0xA6, 0x800),   # NES-like 50 % pulse lead
    'pulse25':  (0x40, 0x08, 0x96, 0x400),
    'pulse12':  (0x40, 0x08, 0x96, 0x200),
    'triangle': (0x10, 0x08, 0xC6, 0x800),
    'saw':      (0x20, 0x08, 0x96, 0x800),
    'bass':     (0x10, 0x06, 0xC4, 0x800),
}
# drum sequences: per frame (control incl. gate, freq high byte); AD, SR
DRUMKITS = {
    # first version: long noise tails (300 ms decay), bright noise
    'hard': {
        'kick':  ([(0x41, 0x12), (0x41, 0x0A), (0x41, 0x06), (0x40, 0x04)], 0x08, 0x00),
        'snare': ([(0x81, 0x30), (0x41, 0x0C), (0x81, 0x22), (0x81, 0x1C), (0x80, 0x1C)], 0x08, 0x00),
        'hat':   ([(0x81, 0x60), (0x80, 0x60)], 0x02, 0x00),
    },
    # soft: triangle kick with a pitch drop, one frame of dark noise in the snare, short decays
    'soft': {
        'kick':  ([(0x11, 0x0E), (0x11, 0x08), (0x11, 0x05), (0x10, 0x04)], 0x04, 0x00),
        'snare': ([(0x81, 0x12), (0x41, 0x09), (0x40, 0x09)], 0x03, 0x00),
        'hat':   ([(0x81, 0x38), (0x80, 0x38)], 0x01, 0x00),
    },
}
DRUMS = DRUMKITS['soft']
DRUM_MAP = {35: 'kick', 36: 'kick', 37: 'snare', 38: 'snare', 39: 'snare', 40: 'snare',
            42: 'hat', 44: 'hat', 46: 'hat', 49: 'hat', 51: 'hat'}


# --------------------------------------------------------------------------- MIDI file
def vlq(b, i):
    v = 0
    while True:
        c = b[i]
        i += 1
        v = (v << 7) | (c & 0x7F)
        if c < 0x80:
            return v, i


def read_midi(path):
    d = open(path, 'rb').read()
    if d[:4] != b'MThd':
        raise SystemExit('not a MIDI file')
    hl = struct.unpack('>I', d[4:8])[0]
    fmt, ntr, div = struct.unpack('>HHH', d[8:14])
    if div & 0x8000:
        raise SystemExit('SMPTE time division is not supported')
    p = 8 + hl
    tracks, tempos = [], []
    while p < len(d) and len(tracks) < ntr:
        cid, ln = d[p:p + 4], struct.unpack('>I', d[p + 4:p + 8])[0]
        tr = d[p + 8:p + 8 + ln]
        p += 8 + ln
        if cid != b'MTrk':
            continue
        i, tick, rs, name, ev = 0, 0, 0, '', []
        while i < len(tr):
            dt, i = vlq(tr, i)
            tick += dt
            st = tr[i]
            if st == 0xFF:
                ty = tr[i + 1]
                l, i = vlq(tr, i + 2)
                if ty == 0x03:
                    name = tr[i:i + l].decode('latin-1')
                elif ty == 0x51:
                    tempos.append((tick, int.from_bytes(tr[i:i + 3], 'big')))
                elif ty == 0x2F:
                    break
                i += l
                continue
            if st in (0xF0, 0xF7):
                l, i = vlq(tr, i + 1)
                i += l
                continue
            if st & 0x80:
                rs = st
                i += 1
            hi, ch = rs & 0xF0, rs & 0x0F
            n = 1 if hi in (0xC0, 0xD0) else 2
            a = tr[i:i + n]
            i += n
            if hi == 0x90 and a[1] > 0:
                ev.append((tick, 'on', ch, a[0], a[1]))
            elif hi == 0x80 or (hi == 0x90 and a[1] == 0):
                ev.append((tick, 'off', ch, a[0], 0))
            elif hi == 0xE0:
                ev.append((tick, 'bend', ch, (a[0] | (a[1] << 7)) - 8192, 0))
        tracks.append(dict(name=name, events=ev, end=tick))
    tempos.sort()
    if not tempos or tempos[0][0] != 0:
        tempos.insert(0, (0, 500000))

    def t2s(tick):
        s, last_t, last_us = 0.0, 0, tempos[0][1]
        for tt, us in tempos[1:]:
            if tt >= tick:
                break
            s += (tt - last_t) * last_us / div / 1e6
            last_t, last_us = tt, us
        return s + (tick - last_t) * last_us / div / 1e6

    for t in tracks:
        notes, open_ = [], {}
        drum = False
        for tick, kind, ch, n, vel in t['events']:
            drum = drum or ch == 9
            if kind == 'on':
                if (ch, n) in open_:                       # same note again: close the old one
                    s0, v0 = open_.pop((ch, n))
                    notes.append((s0, t2s(tick), n, v0))
                open_[(ch, n)] = (t2s(tick), vel)
            elif kind == 'off' and (ch, n) in open_:
                s0, v0 = open_.pop((ch, n))
                notes.append((s0, t2s(tick), n, v0))
        for (ch, n), (s0, v0) in open_.items():
            notes.append((s0, t2s(t['end']), n, v0))
        notes.sort()
        t['notes'] = notes
        t['drum'] = drum
        t['seconds'] = t2s(t['end'])
    return tracks, tempos, div


# --------------------------------------------------------------------------- stream
class Stream:
    def __init__(self):
        self.out = bytearray()
        self.state = [None] * 25
        self.wait = None
        self.writes = 0

    def w(self, r, v, force=False):
        if self.state[r] == v and not force:
            return
        if self.wait is not None:
            self.out.append(0x80 | self.wait)
            self.wait = None
        self.state[r] = v
        self.out += bytes((r, v))
        self.writes += 1

    def frame(self):
        if self.wait is None:
            self.wait = 0
        elif self.wait < 0x7F:
            self.wait += 1
        else:
            self.out.append(0x80 | self.wait)
            self.wait = 0

    def flush(self):
        if self.wait is not None:
            self.out.append(0x80 | self.wait)
            self.wait = None


def note_freq(n, bend_semi=0.0):
    hz = 440.0 * 2 ** ((n + bend_semi - 69) / 12)
    return min(0xFFFF, int(hz * 16777216 / PAL_HZ + 0.5))


def convert(tracks, voices, insts, drum_voice, hz, loop, tail_s, transpose):
    end_s = max(t['seconds'] for t in tracks)
    nframes = int(math.ceil(end_s * hz))
    drum_hits = []
    for t in tracks:
        if t['drum']:
            drum_hits += [(s, n) for s, e, n, v in t['notes'] if n in DRUM_MAP]
    drum_hits.sort()

    st = Stream()
    st.w(0x18, 0x0F)                      # volume 15, no filter
    for v in range(3):
        wf, ad, sr, pw = insts[v]
        st.w(7 * v + 2, pw & 0xFF)
        st.w(7 * v + 3, pw >> 8)
        st.w(7 * v + 5, ad)
        st.w(7 * v + 6, sr)
        st.w(7 * v + 4, wf)               # gate off
    loop_off = len(st.out)

    cur = [None] * 3                      # (track, start, note) playing per voice
    drum_pos = None                       # (sequence, index)
    di = 0
    stats = dict(notes=0, drums=0, dropped=0)
    for f in range(nframes + int(tail_s * hz)):
        t = f / hz
        t1 = (f + 1) / hz
        # drums: a hit that starts in this frame
        while di < len(drum_hits) and drum_hits[di][0] < t1:
            if drum_hits[di][0] >= t - 1e-9:
                drum_pos = [DRUMS[DRUM_MAP[drum_hits[di][1]]], 0]
                stats['drums'] += 1
            di += 1
        for v in range(3):
            wf, ad, sr, pw = insts[v]
            base = 7 * v
            if v == drum_voice and drum_pos is not None:
                seq, dad, dsr = drum_pos[0]
                ctrl, fh = seq[drum_pos[1]]
                if drum_pos[1] == 0:
                    st.w(base + 4, st.state[base + 4] & 0xFE if st.state[base + 4] else 0)
                    st.w(base + 5, dad)
                    st.w(base + 6, dsr)
                    st.w(base + 2, 0x00)
                    st.w(base + 3, 0x08)
                st.w(base + 0, 0x00)
                st.w(base + 1, fh)
                st.w(base + 4, ctrl)
                drum_pos[1] += 1
                if drum_pos[1] >= len(seq):
                    drum_pos = None
                cur[v] = ('drum',)
                continue
            # melodic: pick the note for this voice
            pick = None
            for ti, mode in voices[v]:
                # notes sounding at some point inside this frame
                cand = [(s, n) for s, e, n, vel in tracks[ti]['notes'] if s < t1 - 1e-9 and e > t + 1e-9]
                if cand:
                    newest = max(s for s, n in cand)
                    group = [x for x in cand if abs(x[0] - newest) < 1e-6]
                    s, n = max(group, key=lambda x: x[1]) if mode == 'hi' else min(group, key=lambda x: x[1])
                    pick = (ti, s, n)
                    break
            if pick is None:
                if cur[v] is not None:
                    if cur[v] == ('drum',):
                        st.w(base + 5, ad)
                        st.w(base + 6, sr)
                        st.w(base + 2, pw & 0xFF)
                        st.w(base + 3, pw >> 8)
                    st.w(base + 4, wf)                       # gate off: release
                    cur[v] = None
                continue
            if pick != cur[v]:
                ctrl = st.state[base + 4]
                if ctrl is not None and ctrl & 1:
                    st.w(base + 4, ctrl & 0xFE)              # retrigger
                if cur[v] == ('drum',) or cur[v] is None:
                    st.w(base + 5, ad)
                    st.w(base + 6, sr)
                    st.w(base + 2, pw & 0xFF)
                    st.w(base + 3, pw >> 8)
                fq = note_freq(pick[2] + transpose[v])
                st.w(base + 0, fq & 0xFF)
                st.w(base + 1, fq >> 8)
                st.w(base + 4, wf | 1)
                cur[v] = pick
                stats['notes'] += 1
        st.frame()
    for v in range(3):
        st.w(7 * v + 4, insts[v][0])
    st.frame()
    st.flush()
    st.out.append(0x7E if loop else 0x7F)
    stats.update(frames=nframes, seconds=end_s, writes=st.writes)
    return bytes(st.out), (loop_off if loop else None), stats


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('mid')
    ap.add_argument('out_h')
    ap.add_argument('--name', default='')
    ap.add_argument('--title', default='')
    ap.add_argument('--voice', action='append', default=[],
                    help='v:track[,track..]:hi|lo[:semitones]  (v = 0..2, tracks by index, empty = none)')
    ap.add_argument('--inst', action='append', default=[], help='v:instrument (%s)' % ','.join(INSTRUMENTS))
    ap.add_argument('--drums', type=int, default=2, help='voice for drums, -1 = none')
    ap.add_argument('--hz', type=float, default=50.0)
    ap.add_argument('--drumkit', default='soft', choices=sorted(DRUMKITS))
    ap.add_argument('--loop', action='store_true')
    ap.add_argument('--tail', type=float, default=0.5, help='seconds after the last note')
    ap.add_argument('--transpose', type=int, default=0)
    ap.add_argument('--bin', default='')
    a = ap.parse_args()

    global DRUMS
    DRUMS = DRUMKITS[a.drumkit]
    tracks, tempos, div = read_midi(a.mid)
    for i, t in enumerate(tracks):
        ns = [n for s, e, n, v in t['notes']]
        print('track %d %-20s %4d notes %s %6.1f s%s' % (
            i, repr(t['name']), len(ns), ('%d-%d' % (min(ns), max(ns))) if ns else '-', t['seconds'],
            ' (drums)' if t['drum'] else ''))
    print('tempo', ', '.join('%.1f BPM @%d' % (60e6 / us, tk) for tk, us in tempos), 'division', div)

    voices = [[], [], []]
    vtr = [0, 0, 0]
    if a.voice:
        for spec in a.voice:
            parts = spec.split(':')            # v:tracks:hi|lo[:semitones]
            v, trs, mode = int(parts[0]), parts[1], parts[2]
            voices[v] = [(int(x), mode) for x in trs.split(',') if x != '']
            if len(parts) > 3:
                vtr[v] = int(parts[3])
    else:                                  # default: first three melodic tracks
        mel = [i for i, t in enumerate(tracks) if t['notes'] and not t['drum']]
        for v in range(3):
            if v < len(mel):
                voices[v] = [(mel[v], 'hi' if v < 2 else 'lo')]
    insts = [INSTRUMENTS['square'], INSTRUMENTS['pulse25'], INSTRUMENTS['bass']]
    for spec in a.inst:
        v, nm = spec.split(':')
        insts[int(v)] = INSTRUMENTS[nm]

    st, loop, stats = convert(tracks, voices, insts, a.drums, a.hz, a.loop, a.tail,
                              [a.transpose + t for t in vtr])
    print('voices', voices, 'transpose', vtr, 'drums on voice', a.drums)
    print('%.1f s, %d frames at %.2f Hz, %d notes, %d drum hits, %d writes, %d bytes%s' % (
        stats['seconds'], stats['frames'], a.hz, stats['notes'], stats['drums'], stats['writes'], len(st),
        ', loops' if loop is not None else ''))
    if a.bin:
        open(a.bin, 'wb').write(st)

    ident = a.name or ''.join(c if c.isalnum() else '_' for c in os.path.splitext(os.path.basename(a.mid))[0])
    title = a.title or os.path.splitext(os.path.basename(a.mid))[0]
    with open(a.out_h, 'w', newline='\r\n') as f:
        f.write('// Generated by mid2loop.py from %s - do not edit\n' % os.path.basename(a.mid))
        f.write('// Third-party arrangement: internal test use only.\n')
        f.write('// Voices %s, drums on voice %d, %.2f Hz frames.\n' % (voices, a.drums, a.hz))
        f.write('// Stream: 00-18 reg,val | 80+n end frame, wait n more | 7E loop | 7F end\n')
        f.write('#pragma once\n#include <stdint.h>\n\n')
        f.write('#ifndef SIDSONG_DEFINED\n#define SIDSONG_DEFINED\n')
        f.write('struct SidSong { const uint8_t *data; uint16_t len; int16_t loop; uint16_t hz_x100; uint8_t number; };\n')
        f.write('#endif\n\n')
        f.write('static const uint8_t %s_1[%d] = {' % (ident, len(st)))
        for i, b in enumerate(st):
            f.write(('\n  ' if i % 24 == 0 else '') + '0x%02X,' % b)
        f.write('\n};\n')
        f.write('\nstatic const char %s_NAME[] = "%s";\nstatic const char %s_AUTHOR[] = "MIDI";\n' % (
            ident, title.replace('"', "'")[:40], ident))
        f.write('static const SidSong %s_SONGS[1] = {\n  { %s_1, %d, %d, %d, 1 },\n};\n' % (
            ident, ident, len(st), -1 if loop is None else loop, int(round(a.hz * 100))))
        f.write('static const uint8_t %s_COUNT = 1;\nstatic const uint8_t %s_START = 1;\n' % (ident, ident))
    print('wrote', a.out_h)


if __name__ == '__main__':
    main()
