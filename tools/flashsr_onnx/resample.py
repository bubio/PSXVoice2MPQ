"""Rational polyphase resampler with a Kaiser-windowed sinc, meant to be ported to Dart as is.

resample(x, fin, fout): output length round(len(x) * fout / fin) (as soxr); output sample j sits at input
time j * fin / fout (same alignment as soxr). The filter is designed at the higher rate:
  cutoff (-6 dB) halfway between pass_end and 1.0 of the lower Nyquist, Kaiser window for
  `atten` dB stopband attenuation (Kaiser's formulas).
"""
import math
from fractions import Fraction

import numpy as np


def design(fin, fout, atten=100.0, pass_end=0.913):
    r = Fraction(fout, fin)
    L, M = r.numerator, r.denominator
    nyq = min(fin, fout) / 2
    fc = nyq * (pass_end + 1.0) / 2                 # -6 dB point, Hz
    tw = nyq * (1.0 - pass_end)                     # transition width, Hz
    beta = 0.1102 * (atten - 8.7) if atten > 50 else 0.5842 * (atten - 21) ** 0.4 + 0.07886 * (atten - 21)
    # taps at the upsampled rate fin*L
    fs_up = fin * L
    n = math.ceil((atten - 7.95) / (2.285 * 2 * math.pi * tw / fs_up))
    half = math.ceil(n / (2 * L))                   # half length in input samples
    n = 2 * half * L + 1
    t = (np.arange(n) - (n - 1) / 2)                # in up-rate samples
    h = 2 * fc / fs_up * np.sinc(2 * fc / fs_up * t) * np.i0(beta * np.sqrt(1 - (2 * t / (n - 1)) ** 2)) / np.i0(beta)
    h *= L                                          # unity gain after zero stuffing
    return L, M, half, h


def resample(x, fin, fout, atten=100.0, pass_end=0.913):
    L, M, half, h = design(fin, fout, atten, pass_end)
    x = np.asarray(x, np.float64)
    nout = (len(x) * L + M // 2) // M
    centre = half * L                               # index of h's centre
    xp = np.concatenate([np.zeros(2 * half + 1), x, np.zeros(2 * half + 1)])
    # output j at up-rate time j*M; input sample k at up-rate k*L
    j = np.arange(nout)
    up = j * M
    k0 = up // L                                    # last input sample at or before
    ph = up - k0 * L                                # 0..L-1
    # taps: input k0 - i (i = -half+1..half) with h[centre + ph + i*L]
    acc = np.zeros(nout)
    for i in range(-half + 1, half + 1):
        idx = centre + ph + i * L
        ok = (idx >= 0) & (idx < len(h))
        acc += np.where(ok, h[np.clip(idx, 0, len(h) - 1)], 0) * xp[k0 - i + 2 * half + 1]
    return acc


if __name__ == '__main__':
    for fin, fout in [(11025, 48000), (48000, 44100)]:
        L, M, half, h = design(fin, fout)
        print(fin, fout, 'L', L, 'M', M, 'taps/output', 2 * half, 'filter', len(h))
