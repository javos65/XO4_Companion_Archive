"""idle_tone.py - compare audio_o after note release: sigma-delta (d0) and PWM (d1).

Reads idle_d0.txt / idle_d1.txt (ones per 64 clocks of audio_o at 27 MHz -> 421875 Hz) and
idle_s.txt (the 16-bit sample driving the dithered loop) written by sim/tb_sid_idle.v.
Reports, for 50 ms windows after the release, the strongest audio-band (200 Hz - 16 kHz) line
above the window's median spectrum, and writes idle_d0.wav / idle_d1.wav for listening.
usage: python -I idle_tone.py <sim folder>
"""
import sys
import os
import wave
import numpy as np

FS = 27_000_000 / 64
REL = 0.040 + 0.0005                         # release time after recording starts (s)


def load(p):
    return np.loadtxt(p)


def analyse(name, x):
    y = (x - 32.0) / 32.0                    # -1..1, 0 = 50 % duty
    print(f"{name}:")
    worst = 0.0
    for w in range(int((len(y) / FS - REL - 0.010) / 0.045)):
        t0 = REL + 0.010 + 0.045 * w
        a = int(t0 * FS)
        b = a + int(0.045 * FS)
        seg = y[a:b] - np.mean(y[a:b])
        win = np.hanning(len(seg))
        sp = np.abs(np.fft.rfft(seg * win)) / np.sum(win)
        f = np.fft.rfftfreq(len(seg), 1 / FS)
        band = (f >= 200) & (f <= 16000)
        spb = sp[band]
        fb = f[band]
        k = int(np.argmax(spb))
        peak_db = 20 * np.log10(spb[k] + 1e-12)
        med_db = 20 * np.log10(np.median(spb) + 1e-12)
        rms_db = 20 * np.log10(np.sqrt(np.sum(spb ** 2)) + 1e-12)
        worst = max(worst, peak_db - med_db)
        print(f"  {t0*1000:6.1f} ms: band rms {rms_db:6.1f} dBFS, peak {peak_db:6.1f} dBFS at "
              f"{fb[k]:7.0f} Hz, {peak_db - med_db:5.1f} dB above median")
    return worst


def to_wav(p, x):
    y = (x - 32.0) / 32.0
    n = len(y) // 8
    z = y[:n * 8].reshape(n, 8).mean(axis=1)  # 52734 Hz
    z = z - np.mean(z[int(0.01 * FS / 8):])
    pcm = np.clip(z * 8 * 32767, -32768, 32767).astype('<i2')   # +18 dB to hear the tail
    with wave.open(p, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(int(FS / 8))
        w.writeframes(pcm.tobytes())


def main():
    d = sys.argv[1]
    x0 = load(os.path.join(d, 'idle_d0.txt'))
    x1 = load(os.path.join(d, 'idle_d1.txt'))
    s = load(os.path.join(d, 'idle_s.txt'))
    a = int((REL + 0.010) * FS)
    print(f"sample after release: from {int(s[a])} to {int(s[-1])} (16-bit)")
    w0 = analyse("sigma-delta", x0)
    w1 = analyse("PWM", x1)
    to_wav(os.path.join(d, 'idle_d0.wav'), x0)
    to_wav(os.path.join(d, 'idle_d1.wav'), x1)
    print(f"worst line above median: sigma-delta {w0:.1f} dB, PWM {w1:.1f} dB")


if __name__ == '__main__':
    main()
