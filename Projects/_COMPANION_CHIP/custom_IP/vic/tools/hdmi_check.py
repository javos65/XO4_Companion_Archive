"""hdmi_check.py - independent decoder for the TMDS symbols dumped by sim/tb_hdmi.v.

Classifies every symbol (control token, video guard, data island guard, TERC4, video data),
then checks:
  - line / frame timing: 858 clocks per line, 525 lines, 720 active pixels on 480 lines,
    HSYNC 62 clocks, VSYNC 6 lines (CEA-861 720x480p)
  - every video period: 8-clock video preamble and 2-clock video guard band before it
  - every data island: 8-clock island preamble, leading and trailing guard bands, whole packets,
    channel 0 bit 3 only 0 on the first island clock, hsync/vsync bits match the control period
  - packets: BCH parity of header and subpackets by polynomial division (G = 1 + x^6 + x^7 + x^8),
    ACR N/CTS, InfoFrame checksums and contents, audio sample packet layout and parity
  - audio: the decoded left/right samples are exactly the samples sent in, without gaps
usage: python -I hdmi_check.py <sim folder>
"""
import os
import sys

CTRL = {0b1101010100: 0, 0b0010101011: 1, 0b0101010100: 2, 0b1010101011: 3}
TERC4 = [0b1010011100, 0b1001100011, 0b1011100100, 0b1011100010, 0b0101110001, 0b0100011110,
         0b0110001110, 0b0100111100, 0b1011001100, 0b0100111001, 0b0110011100, 0b1011000110,
         0b1010001110, 0b1001110001, 0b0101100011, 0b1011000011]
T4 = {v: i for i, v in enumerate(TERC4)}
GD_VID02 = 0b1011001100
GD_ONE = 0b0100110011

errors = []


def err(msg):
    if len(errors) < 30:
        print('ERROR:', msg)
    errors.append(msg)


def tmds_decode(q):
    """DVI 8b/10b decode of a video data symbol (bit 0 first)."""
    d = q & 0x3FF
    if d & 0x200:
        d = (d & 0x300) | (~d & 0xFF)
    b = [(d >> i) & 1 for i in range(10)]
    out = [b[0]]
    for i in range(1, 8):
        out.append(b[i] ^ b[i - 1] if b[8] else 1 - (b[i] ^ b[i - 1]))
    return sum(v << i for i, v in enumerate(out))


def bch_ok(bits):
    """bits[0] sent first. Codeword polynomial c(x) = sum bits[i] x^(n-1-i) and also the
    reversed convention; returns which conventions give remainder 0 for G = x^8+x^7+x^6+1."""
    g = (1 << 8) | (1 << 7) | (1 << 6) | 1
    res = []
    for rev in (False, True):
        seq = bits[::-1] if rev else bits
        r = 0
        for b in seq:
            r = (r << 1) | b
            if r & 0x100:
                r ^= g
        res.append(r == 0)
    return res


def main():
    d = sys.argv[1]
    sym = []
    with open(os.path.join(d, 'hdmi_sym.txt')) as fh:
        for line in fh:
            p = line.split()
            if len(p) == 3 and all(c in '0123456789abcdef' for c in ''.join(p)):
                sym.append(tuple(int(x, 16) for x in p))
    with open(os.path.join(d, 'hdmi_aud_in.txt')) as fh:
        aud_in = [int(x) for x in fh if x.strip()]
    n = len(sym)
    print('symbols', n, 'audio samples in', len(aud_in))

    # ---------------- classify
    # kind: 'C' control, 'V' video data, 'VG' video guard, 'IG' island guard, 'I' island data
    kind = [None] * n
    for i, (a, b, c) in enumerate(sym):
        if a in CTRL and b in CTRL and c in CTRL:
            kind[i] = 'C'
        elif a == GD_VID02 and b == GD_ONE and c == GD_VID02:
            kind[i] = 'VG'
        elif b == GD_ONE and c == GD_ONE and a in T4 and (T4[a] >> 2) == 3:
            kind[i] = 'IG'
        elif a in T4 and b in T4 and c in T4:
            kind[i] = 'I'
        else:
            kind[i] = 'V'
    # island data symbols that look like video guard (ch0 TERC4 8 = 1011001100 etc.) are resolved
    # by position below; video data symbols that happen to be TERC4 codes too: resolved by runs.

    # ---------------- sync from control periods
    hs = [None] * n
    vs = [None] * n
    for i, (a, b, c) in enumerate(sym):
        if kind[i] == 'C':
            hs[i] = CTRL[a] & 1
            vs[i] = (CTRL[a] >> 1) & 1
        elif kind[i] in ('I', 'IG'):
            hs[i] = T4[a] & 1
            vs[i] = (T4[a] >> 1) & 1

    # line starts = falling edges of hsync (active low)
    hfall = [i for i in range(1, n) if hs[i] == 0 and hs[i - 1] == 1]
    lens = sorted(set(hfall[j + 1] - hfall[j] for j in range(len(hfall) - 1)))
    print('line lengths', lens)
    if lens != [858]:
        err('line length not 858: %s' % lens)
    hlen = []
    for s in hfall[:-1]:
        k = s
        while hs[k] == 0:
            k += 1
        hlen.append(k - s)
    if set(hlen) != {62}:
        err('HSYNC length %s' % sorted(set(hlen)))

    # active runs: video guard (2) then video data
    runs = []
    i = 0
    while i < n:
        if kind[i] == 'VG' and i + 2 < n and kind[i + 1] == 'VG' and kind[i + 2] not in ('VG',):
            s = i + 2
            k = s
            while k < n and k - s < 720 and not (kind[k] == 'C' and kind[min(k + 1, n - 1)] == 'C'
                                                  and kind[min(k + 2, n - 1)] == 'C'):
                k += 1
            runs.append((s, k - s))
            # preamble: 8 control clocks with ch1 = token 1, ch2 = token 0
            for p in range(i - 8, i):
                if p < 0:
                    continue
                if not (kind[p] == 'C' and CTRL[sym[p][1]] == 1 and CTRL[sym[p][2]] == 0):
                    err('video preamble wrong at %d' % p)
                    break
            i = k
        else:
            i += 1
    full = [r for r in runs if r[0] + 720 <= n]
    widths = sorted(set(w for _, w in full))
    print('active runs', len(runs), 'widths', widths)
    if widths != [720]:
        err('active width %s' % widths)
    # active video position relative to the HSYNC fall: 818 - 696 = 122
    offs = sorted(set((s - h) % 858 for s, _ in full for h in hfall if 0 <= s - h < 858))
    print('active start after HSYNC fall', offs)
    if offs != [122]:
        err('active start offset %s' % offs)

    # frame: vsync falls
    vfall = [i for i in range(1, n) if vs[i] == 0 and vs[i - 1] == 1]
    print('VSYNC falls', len(vfall))
    for f in vfall:
        if f not in hfall:
            err('VSYNC edge not at HSYNC edge (%d)' % f)
    if len(vfall) >= 2:
        fl = vfall[1] - vfall[0]
        if fl != 858 * 525:
            err('frame length %d' % fl)
        act_lines = sum(1 for s, _ in full if vfall[0] <= s < vfall[1])
        print('active lines per frame', act_lines)
        if act_lines != 480:
            err('active lines %d' % act_lines)
        k = vfall[0]
        while vs[k] == 0:
            k += 1
        if k - vfall[0] != 6 * 858:
            err('VSYNC length %d clocks' % (k - vfall[0]))
        # first active line: VSYNC 6 + back porch 30 lines after the VSYNC start
        first = min(s for s, _ in full if s > vfall[0])
        lines_after = (first - vfall[0] - 122) / 858.0
        print('first active line %.3f lines after the VSYNC start (expect 36)' % lines_after)
        if abs(lines_after - 36) > 0.01:
            err('back porch')

    # ---------------- data islands
    packets = []
    i = 0
    islands = 0
    while i < n - 1:
        if kind[i] == 'IG' and kind[i + 1] == 'IG' and i + 2 < n and kind[i + 2] == 'I':
            islands += 1
            for p in range(i - 8, i):
                if p >= 0 and not (kind[p] == 'C' and CTRL[sym[p][1]] == 1 and CTRL[sym[p][2]] == 1):
                    err('island preamble wrong at %d' % p)
                    break
            s = i + 2
            k = s
            while k < n and kind[k] != 'IG':
                k += 1
            if k + 1 < n and kind[k + 1] != 'IG':
                err('trailing guard at %d' % k)
            ln = k - s
            if ln % 32 or ln == 0:
                err('island length %d at %d' % (ln, s))
            for q in range(s, k):
                b3 = (T4[sym[q][0]] >> 3) & 1
                if b3 != (0 if q == s else 1):
                    err('ch0 bit 3 at island clock %d' % (q - s))
                    break
            for pk in range(ln // 32):
                c = [T4[sym[s + pk * 32 + j][1]] for j in range(32)]
                e = [T4[sym[s + pk * 32 + j][2]] for j in range(32)]
                h = [(T4[sym[s + pk * 32 + j][0]] >> 2) & 1 for j in range(32)]
                subs = []
                for sp in range(4):
                    bits = []
                    for j in range(32):
                        bits.append((c[j] >> sp) & 1)
                        bits.append((e[j] >> sp) & 1)
                    subs.append(bits)
                packets.append((s + pk * 32, h, subs))
            i = k + 2
        else:
            i += 1
    print('islands', islands, 'packets', len(packets))

    conv = None
    for pos, h, subs in packets:
        for bits in [h] + subs:
            ok = bch_ok(bits)
            if conv is None:
                conv = 0 if ok[0] else 1 if ok[1] else None
                print('BCH convention:', {0: 'first bit = highest power', 1: 'first bit = x^0', None: 'none'}[conv])
            if conv is None or not ok[conv]:
                err('BCH parity at %d' % pos)
                break

    def byts(bits, nb):
        return [sum(bits[8 * b + i] << i for i in range(8)) for b in range(nb)]

    types = {}
    aud_out = []
    fcount = 0
    for pos, h, subs in packets:
        hb = byts(h, 3)
        sb = [byts(s, 7) for s in subs]
        t = hb[0]
        types[t] = types.get(t, 0) + 1
        if t == 0x01:
            for s in sb:
                cts = (s[1] & 0xF) << 16 | s[2] << 8 | s[3]
                nn = (s[4] & 0xF) << 16 | s[5] << 8 | s[6]
                if cts != 27000 or nn != 6144:
                    err('ACR N %d CTS %d' % (nn, cts))
        elif t in (0x82, 0x84):
            pb = sb[0] + sb[1] + sb[2] + sb[3]
            ln = hb[2]
            tot = (sum(hb) + sum(pb[:ln + 1])) & 0xFF
            if tot != 0:
                err('InfoFrame %02x checksum' % t)
            if t == 0x82 and (pb[4] != 2 or pb[2] != 0x18 or pb[1] != 0x00):
                err('AVI contents %s' % pb[:6])
            if t == 0x84 and pb[1] != 0x01:
                err('audio InfoFrame contents %s' % pb[:6])
        elif t == 0x02:
            pres = hb[1] & 0xF
            if hb[1] & 0x10:
                err('layout 1')
            for j in range(4):
                if not (pres >> j) & 1:
                    if any(sb[j]):
                        err('absent subpacket not zero')
                    continue
                s = sb[j]
                left = s[0] | s[1] << 8 | s[2] << 16
                right = s[3] | s[4] << 8 | s[5] << 16
                if left != right:
                    err('left != right')
                for word, nib in ((left, s[6] & 0xF), (right, s[6] >> 4)):
                    v, u, cbit, p = nib & 1, (nib >> 1) & 1, (nib >> 2) & 1, (nib >> 3) & 1
                    par = (bin(word).count('1') + v + u + cbit) & 1
                    if par != p:
                        err('sample parity')
                bflag = (hb[2] >> (4 + j)) & 1
                if bflag:
                    fcount += 1
                val = left >> 8
                if val >= 0x8000:
                    val -= 0x10000
                aud_out.append(val)
        elif t == 0x00:
            if any(h) or any(any(s) for s in subs):
                err('null packet not zero')
        else:
            err('unknown packet type %02x' % t)
    print('packet types', {('%02x' % k): v for k, v in types.items()})

    # audio: the output must be a contiguous run of the input
    print('audio samples out', len(aud_out), 'block starts', fcount)
    if len(aud_out) < 1000:
        err('too few audio samples')
    else:
        try:
            st = next(j for j in range(len(aud_in) - 10) if aud_in[j:j + 10] == aud_out[:10])
        except StopIteration:
            st = None
            err('decoded audio not found in the input')
        if st is not None:
            ref = aud_in[st:st + len(aud_out)]
            bad = sum(1 for a, b in zip(ref, aud_out) if a != b)
            print('audio: decoded samples match input from input index', st, 'mismatches', bad)
            if bad or len(ref) != len(aud_out):
                err('audio mismatch')
        lines = len(hfall)
        rate = len(aud_out) / (lines * 858 / 27e6)
        print('audio rate %.1f Hz' % rate)

    print('PASS: hdmi_check' if not errors else 'FAIL: hdmi_check (%d errors)' % len(errors))


if __name__ == '__main__':
    main()
