"""Convert sim/sid_samples.txt (one signed 16-bit sample per line, sample_o at 48 kHz) to a .wav
file and print simple per-segment checks for the tb_sid6581 audio segments."""
import math
import struct
import sys
import wave

FS = 48000.0


def main():
    src = sys.argv[1]
    dst = sys.argv[2]
    with open(src) as fh:
        s = [int(x) for x in fh if x.strip()]
    with wave.open(dst, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(int(round(FS)))
        w.writeframes(b''.join(struct.pack('<h', v) for v in s))
    print('samples', len(s), 'seconds %.3f' % (len(s) / FS), 'min', min(s), 'max', max(s), '->', dst)

    # segment boundaries: the audio part ends 0.02 s before the end and is 0.30+0.15+0.15+0.30+0.30 s
    end = len(s) - int(0.02 * FS)
    start = end - int(1.20 * FS)

    def seg(t0, t1):
        return s[start + int(t0 * FS):start + int(t1 * FS)]

    def rms(x):
        m = sum(x) / len(x)
        return math.sqrt(sum((v - m) ** 2 for v in x) / len(x))

    def freq(x):
        m = sum(x) / len(x)
        zc = [i for i in range(1, len(x)) if x[i - 1] < m <= x[i]]
        return (len(zc) - 1) * FS / (zc[-1] - zc[0]) if len(zc) > 2 else 0.0

    a = seg(0.05, 0.28)
    b1 = seg(0.35, 0.44)
    b2 = seg(0.50, 0.59)
    print('A  saw 440 Hz : f = %.1f Hz, rms %.0f' % (freq(a), rms(a)))
    print('B1 pulse 1 kHz unfiltered : f = %.1f Hz, rms %.0f' % (freq(b1), rms(b1)))
    print('B2 pulse 1 kHz LP 230 Hz  : rms %.0f, ratio %.3f' % (rms(b2), rms(b2) / rms(b1)))
    ok = abs(freq(a) - 440) < 3 and abs(freq(b1) - 1000) < 5 and rms(b2) / rms(b1) < 0.3
    print('PASS: audio segments' if ok else 'FAIL: audio segments')


if __name__ == '__main__':
    main()
