"""FlashSR reference pipeline on the ONNX graphs: the specification the Dart port
(lib/services/super_resolution/flash_sr.dart) and the Colab notebook follow.

    restore(wav11k) -> wav44k (float, 4 * len(wav11k) samples, peak <= 0.97)

1. 11025 Hz -> 48000 Hz (resample.py), normalized with the file-wide mean / peak.
2. Encoder -> UNet -> decoder per 512-frame window (5.12 s), windows stepping by KEEP=384 frames
   (64 frames of context each side, latent aligned); only the centre KEEP frames of each
   window's mel are kept. The mel is spliced, never the wave.
   UNet noise x_T is noise.py at the window's absolute latent position.
3. Vocoder over the spliced mel in 512-frame windows stepping by VOC_KEEP=480 (16 frames of
   context: identical to a whole-file run); the centre is kept and the pieces concatenated.
4. Denormalize, replace <= 4.8 kHz with the resampled source (lowsplice), 48000 -> 44100 Hz,
   per-file high shelf from the source noise floor (shelf / floor_db / cut_db), and scale the
   file to peak 0.97 if it is above.
One ONNX session is alive at a time, unless `sessions` (stage name -> loaded session) is given,
as the Colab notebook does on the GPU.

usage: python -I pipeline.py <onnx_dir> <in 11025 Hz wav> <out 44100 Hz wav>
"""
import gc
import os
import sys

import numpy as np
import onnxruntime as ort
from scipy.signal import firwin, firwin2, oaconvolve

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from noise import noise  # noqa: E402
from resample import resample  # noqa: E402

SEG, HOP, FR = 245760, 480, 512          # window: samples, hop, mel frames
LAT = FR // 8                            # latent frames per window
KEEP, VOC_KEEP = 384, 480
SEED = 0
LIMIT = 0.97
LOWSPLICE_HZ = 4800
SHELF_F0, SHELF_F1 = 6000, 8000
TAPS = 1023                              # linear phase FIRs, delay 511 (compensated)


def session(onnx_dir, name, providers=None):
    so = ort.SessionOptions()
    so.enable_cpu_mem_arena = False
    return ort.InferenceSession(f'{onnx_dir}/fsr_{name}.onnx', so,
                                providers=providers or ['CPUExecutionProvider'])


def windows(n_frames, keep):
    """(start, lo, hi): window start in frames (may be negative) and the kept [lo, hi) in it."""
    ctx = (FR - keep) // 2
    out, pos = [], 0
    while pos < n_frames:
        out.append((pos - ctx, ctx, ctx + min(keep, n_frames - pos)))
        pos += keep
    return out


def take(x, start, length):
    """x[..., start:start+length] along the last axis with zero padding outside."""
    out = np.zeros(x.shape[:-1] + (length,), x.dtype)
    a, b = max(start, 0), min(start + length, x.shape[-1])
    if b > a:
        out[..., a - start:b - start] = x[..., a:b]
    return out


def fir(x, h):
    """Zero-phase application of an odd-length linear-phase FIR (same length as x)."""
    d = len(h) // 2
    return oaconvolve(x, h)[d:d + len(x)]


def shelf_taps(db, fs=44100):
    g = 10 ** (db / 20)
    return firwin2(TAPS, [0, SHELF_F0, SHELF_F1, fs / 2], [1, 1, g, g], fs=fs)


def floor_db(x, n=220):
    """Source noise floor: median 3-5.4 kHz level of the quietest 20 % of 20 ms frames,
    relative to the 95th percentile frame level (11025 Hz input)."""
    k = len(x) // n
    P = np.abs(np.fft.rfft(x[:k * n].astype(np.float64).reshape(k, n) * np.hanning(n), axis=1)) ** 2
    f = np.fft.rfftfreq(n, 1 / 11025)
    db = 10 * np.log10(P.sum(1) + 1e-12)
    hdb = 10 * np.log10(P[:, (f >= 3000) & (f < 5400)].sum(1) + 1e-12)
    return float(np.median(hdb[db < np.percentile(db, 20)]) - np.percentile(db, 95))


def cut_db(fl):
    """0 dB at floor <= -72 dB, -6 dB at floor >= -60 dB, linear in between."""
    return float(np.clip((fl + 72) / 12, 0, 1) * -6)


def postprocess(wav11k, y48):
    orig48 = resample(wav11k, 11025, 48000)
    y = y48 - fir(y48 - orig48, firwin(TAPS, LOWSPLICE_HZ, fs=48000))     # lowsplice
    y = resample(y, 48000, 44100)
    c = cut_db(floor_db(wav11k))
    if c < 0:
        y = fir(y, shelf_taps(c))
    y = np.pad(y, (0, max(0, 4 * len(wav11k) - len(y))))[:4 * len(wav11k)]   # exactly 4x, as VoiceFixer
    pk = np.abs(y).max()
    return y * (LIMIT / pk) if pk > LIMIT else y


def generate(onnx_dir, wav11k, log=print, trace=None, sessions=None):
    """Steps 1-3 and denormalization: FlashSR at 48 kHz, len = round(len(wav11k) * 48000 / 11025).
    `trace` (dict) receives the per-window stage inputs/outputs and the spliced mel."""
    def stage(name):
        return sessions[name] if sessions else session(onnx_dir, name)

    def release(s):
        if not sessions:
            del s
            gc.collect()

    y = resample(wav11k, 11025, 48000).astype(np.float32)
    n = len(y)
    mean = np.float32(y.mean(dtype=np.float64))
    peak = np.float32(np.abs(y - mean).max())
    norm = ((y - mean) / (peak + np.float32(1e-8)) * np.float32(0.5)).astype(np.float32)
    n_frames = -(-n // HOP)
    wins = windows(n_frames, KEEP)
    assert all(s % 8 == 0 for s, _, _ in wins), 'window starts must be latent aligned'

    s = stage('encoder')
    zs = [s.run(None, {'wav': take(norm[None], st * HOP, SEG)})[0] for st, _, _ in wins]
    release(s)
    s = stage('unet')
    nz = [noise(SEED, st // 8, LAT) for st, _, _ in wins]
    x0s = [s.run(None, {'z': z, 'noise': e})[0] for z, e in zip(zs, nz)]
    release(s)
    s = stage('decoder')
    mel = np.zeros((1, 256, n_frames), np.float32)
    for (st, lo, hi), x0 in zip(wins, x0s):
        mel[..., st + lo:st + hi] = s.run(None, {'x0': x0})[0][..., lo:hi]
    release(s)

    s = stage('vocoder')
    out = np.zeros(n_frames * HOP, np.float32)
    for st, lo, hi in windows(n_frames, VOC_KEEP):
        o = s.run(None, {'mel': take(mel, st, FR), 'wav': take(norm[None], st * HOP, SEG)})[0]
        out[(st + lo) * HOP:(st + hi) * HOP] = o[0, lo * HOP:hi * HOP]
    release(s)
    if trace is not None:
        trace.update(norm=norm, z=zs, noise=nz, x0=x0s, mel=mel, voc=out, mean=mean, peak=peak)
    log(f'{n / 48000:.1f}s audio: {len(wins)} windows')
    return out[:n] * (np.float32(2.0) * (peak + np.float32(1e-8))) + mean


def restore(onnx_dir, wav11k, log=print, sessions=None):
    return postprocess(wav11k, generate(onnx_dir, wav11k, log, sessions=sessions))


if __name__ == '__main__':
    import soundfile as sf
    x, sr = sf.read(sys.argv[2], dtype='float32')
    assert sr == 11025
    sf.write(sys.argv[3], restore(sys.argv[1], x), 44100, subtype='FLOAT')
