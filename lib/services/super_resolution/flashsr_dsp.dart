// Signal processing shared by the FlashSR backends (ONNX and MLX). Ports of
// tools/flashsr_onnx/resample.py and noise.py; the Colab notebook uses those.
import 'dart:math' as math;
import 'dart:typed_data';

/// Latent frames are 8 mel frames; one latent frame holds 16 channels x 32
/// bins of noise.
const flashSrLatentChannels = 16;
const flashSrLatentBins = 32;

/// Gaussian noise for the UNet's x_T at absolute latent frames
/// [t0], ..., [t0] + [n] - 1, laid out as [1, 16, n, 32].
///
/// Each value depends only on ([seed], frame, channel, bin), so overlapping
/// windows see the same noise at the same place:
/// `counter = ((t + 2^20) * 16 + c) * 32 + f`,
/// `h = splitmix64((seed << 48) | counter)`, Box-Muller on the two halves of h.
Float32List flashSrNoise(int seed, int t0, int n) {
  final out = Float32List(flashSrLatentChannels * n * flashSrLatentBins);
  var o = 0;
  for (var c = 0; c < flashSrLatentChannels; c++) {
    for (var t = t0; t < t0 + n; t++) {
      for (var f = 0; f < flashSrLatentBins; f++) {
        final counter =
            ((t + (1 << 20)) * flashSrLatentChannels + c) * flashSrLatentBins +
            f;
        final h = _splitmix64((seed << 48) | counter);
        final u1 = ((h >>> 32) + 1) / 4294967296.0;
        final u2 = (h & 0xFFFFFFFF) / 4294967296.0;
        out[o++] = math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
      }
    }
  }
  return out;
}

/// SplitMix64 finalizer; Dart ints wrap at 64 bits.
int _splitmix64(int x) {
  var z = x + 0x9E3779B97F4A7C15;
  z = (z ^ (z >>> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >>> 27)) * 0x94D049BB133111EB;
  return z ^ (z >>> 31);
}

/// A rational polyphase resampler with a Kaiser-windowed sinc low-pass.
///
/// The pass band ends at [passEnd] of the lower Nyquist frequency and the
/// stop band starts at that Nyquist frequency, with [atten] dB attenuation
/// (soxr HQ-like; within 60 dB of soxr HQ on speech, images below -120 dB).
/// The output has round(len * fout / fin) samples; output sample j sits at
/// input time j * fin / fout.
final class KaiserResampler {
  final int up, down;

  /// Taps per output sample (in input samples).
  final int taps;

  /// [up] phases x [taps] coefficients; phase p, tap i weights input
  /// sample k0 - (i - taps ~/ 2 + 1) where k0 = floor(j * down / up).
  final Float64List _table;

  KaiserResampler._(this.up, this.down, this.taps, this._table);

  factory KaiserResampler(
    int fin,
    int fout, {
    double atten = 100,
    double passEnd = 0.913,
  }) {
    final g = _gcd(fin, fout);
    final up = fout ~/ g, down = fin ~/ g;
    final nyq = math.min(fin, fout) / 2;
    final fc = nyq * (passEnd + 1) / 2;
    final tw = nyq * (1 - passEnd);
    final beta = atten > 50
        ? 0.1102 * (atten - 8.7)
        : 0.5842 * math.pow(atten - 21, 0.4) + 0.07886 * (atten - 21);
    final fsUp = fin * up.toDouble();
    final n0 = ((atten - 7.95) / (2.285 * 2 * math.pi * tw / fsUp)).ceil();
    final half = (n0 / (2 * up)).ceil();
    final n = 2 * half * up + 1;
    final centre = half * up;
    final i0Beta = _besselI0(beta);
    double h(int idx) {
      if (idx < 0 || idx >= n) return 0;
      final t = (idx - (n - 1) / 2).toDouble();
      final r = 2 * t / (n - 1);
      final x = 2 * fc / fsUp * t;
      final sinc = x == 0 ? 1.0 : math.sin(math.pi * x) / (math.pi * x);
      return 2 *
          fc /
          fsUp *
          sinc *
          _besselI0(beta * math.sqrt(1 - r * r)) /
          i0Beta *
          up;
    }

    final taps = 2 * half;
    final table = Float64List(up * taps);
    for (var p = 0; p < up; p++) {
      for (var i = 0; i < taps; i++) {
        table[p * taps + i] = h(centre + p + (i - half + 1) * up);
      }
    }
    return KaiserResampler._(up, down, taps, table);
  }

  Float32List call(Float32List x) {
    final nOut = (x.length * up + down ~/ 2) ~/ down;
    final out = Float32List(nOut);
    final half = taps ~/ 2;
    for (var j = 0; j < nOut; j++) {
      final pos = j * down;
      final k0 = pos ~/ up;
      final base = (pos - k0 * up) * taps;
      var acc = 0.0;
      // tap i reads x[k0 - (i - half + 1)]
      final iLo = math.max(0, k0 + half - x.length);
      final iHi = math.min(taps - 1, k0 + half - 1);
      for (var i = iLo; i <= iHi; i++) {
        acc += _table[base + i] * x[k0 - i + half - 1];
      }
      out[j] = acc;
    }
    return out;
  }
}

int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);

/// Modified Bessel function of the first kind, order 0 (power series).
double _besselI0(double x) {
  var sum = 1.0, term = 1.0;
  final q = x * x / 4;
  for (var k = 1; k < 200; k++) {
    term *= q / (k * k);
    sum += term;
    if (term < sum * 1e-17) break;
  }
  return sum;
}

/// Symmetric Hamming window (scipy `get_window('hamming', n, fftbins=False)`).
double _hamming(int i, int n) =>
    0.54 - 0.46 * math.cos(2 * math.pi * i / (n - 1));

/// Low-pass FIR like scipy `firwin(numtaps, cutoff, fs=fs)`: Hamming-windowed
/// sinc scaled to unity gain at DC. [numtaps] must be odd.
Float64List firwinLowpass(int numtaps, double cutoff, double fs) {
  final fc = cutoff / (fs / 2);
  final alpha = (numtaps - 1) / 2;
  final h = Float64List(numtaps);
  var sum = 0.0;
  for (var i = 0; i < numtaps; i++) {
    final m = i - alpha;
    final x = fc * m;
    final sinc = x == 0 ? 1.0 : math.sin(math.pi * x) / (math.pi * x);
    h[i] = fc * sinc * _hamming(i, numtaps);
    sum += h[i];
  }
  for (var i = 0; i < numtaps; i++) {
    h[i] /= sum;
  }
  return h;
}

/// FIR like scipy `firwin2(numtaps, freq, gain, fs=fs)` for an odd [numtaps]
/// (type I) and [freq] without repeated points: frequency sampling on
/// 1 + 2^ceil(log2(numtaps)) points, inverse real DFT, Hamming window.
Float64List firwin2(
  int numtaps,
  List<double> freq,
  List<double> gain,
  double fs,
) {
  assert(numtaps.isOdd && freq.length == gain.length);
  final nyq = fs / 2;
  final nfreqs = 1 + (1 << (math.log(numtaps) / math.ln2).ceil());
  final nfft = 2 * (nfreqs - 1);
  // fx: gain linearly interpolated at nfreqs points (numpy interp).
  final fx = Float64List(nfreqs);
  for (var k = 0; k < nfreqs; k++) {
    final x = nyq * k / (nfreqs - 1);
    var j = 0;
    while (j < freq.length - 2 && x > freq[j + 1]) {
      j++;
    }
    final t = (x - freq[j]) / (freq[j + 1] - freq[j]);
    fx[k] = gain[j] + (gain[j + 1] - gain[j]) * t.clamp(0.0, 1.0);
  }
  // irfft of fx * exp(-i*pi*k/(nfreqs-1) * (numtaps-1)/2), first numtaps
  // samples. The imaginary parts at DC and Nyquist are dropped (as pocketfft).
  final delay = (numtaps - 1) / 2;
  final h = Float64List(numtaps);
  for (var t = 0; t < numtaps; t++) {
    var acc =
        fx[0] +
        fx[nfreqs - 1] * math.cos(math.pi * delay) * (t.isEven ? 1 : -1);
    for (var k = 1; k < nfreqs - 1; k++) {
      final phase = math.pi * k / (nfreqs - 1) * (t - delay);
      acc += 2 * fx[k] * math.cos(phase);
    }
    h[t] = acc / nfft * _hamming(t, numtaps);
  }
  return h;
}

/// Applies the odd-length linear-phase FIR [h] without delay (output aligned
/// with [x], zero padding outside), by FFT overlap-add.
Float64List firZeroPhase(List<double> x, Float64List h) {
  final d = h.length ~/ 2;
  final n = x.length;
  var size = 1;
  while (size < 4 * h.length) {
    size <<= 1;
  }
  final block = size - h.length + 1;
  final hre = Float64List(size)..setRange(0, h.length, h);
  final him = Float64List(size);
  _fft(hre, him, false);
  final full = Float64List(n + h.length - 1);
  final re = Float64List(size), im = Float64List(size);
  for (var start = 0; start < n; start += block) {
    final len = math.min(block, n - start);
    re.fillRange(0, size, 0);
    im.fillRange(0, size, 0);
    for (var i = 0; i < len; i++) {
      re[i] = x[start + i];
    }
    _fft(re, im, false);
    for (var k = 0; k < size; k++) {
      final r = re[k] * hre[k] - im[k] * him[k];
      im[k] = re[k] * him[k] + im[k] * hre[k];
      re[k] = r;
    }
    _fft(re, im, true);
    final end = math.min(size, full.length - start);
    for (var i = 0; i < end; i++) {
      full[start + i] += re[i];
    }
  }
  return full.sublist(d, d + n);
}

/// In-place radix-2 complex FFT; [inverse] includes the 1/n scaling.
void _fft(Float64List re, Float64List im, bool inverse) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; (j & bit) != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      var t = re[i];
      re[i] = re[j];
      re[j] = t;
      t = im[i];
      im[i] = im[j];
      im[j] = t;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = 2 * math.pi / len * (inverse ? 1 : -1);
    final wr = math.cos(ang), wi = math.sin(ang);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var j = 0; j < len ~/ 2; j++) {
        final a = i + j, b = a + len ~/ 2;
        final tr = re[b] * cr - im[b] * ci;
        final ti = re[b] * ci + im[b] * cr;
        re[b] = re[a] - tr;
        im[b] = im[a] - ti;
        re[a] += tr;
        im[a] += ti;
        final ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
  if (inverse) {
    for (var i = 0; i < n; i++) {
      re[i] /= n;
      im[i] /= n;
    }
  }
}

/// numpy `percentile` with linear interpolation.
double _percentile(List<double> values, double q) {
  final s = List<double>.of(values)..sort();
  final pos = (s.length - 1) * q / 100;
  final lo = pos.floor(), hi = pos.ceil();
  return s[lo] + (s[hi] - s[lo]) * (pos - lo);
}

/// Noise floor of an 11025 Hz source: the median 3-5.4 kHz level of the
/// quietest 20 % of 20 ms frames, relative to the 95th percentile frame level
/// (dB). Port of `floor_db` in tools/flashsr_onnx/pipeline.py.
double flashSrFloorDb(Float32List x) {
  const n = 220;
  final frames = x.length ~/ n;
  if (frames == 0) return double.negativeInfinity; // no shelf
  final win = Float64List(n);
  for (var i = 0; i < n; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1)); // np.hanning
  }
  // rfft bins k with 3000 <= k * 11025 / n < 5400
  final kLo = (3000 * n / 11025).ceil(), kHi = (5400 * n / 11025).ceil();
  final cosT = Float64List(n), sinT = Float64List(n);
  for (var i = 0; i < n; i++) {
    cosT[i] = math.cos(2 * math.pi * i / n);
    sinT[i] = math.sin(2 * math.pi * i / n);
  }
  final total = List<double>.filled(frames, 0);
  final band = List<double>.filled(frames, 0);
  final v = Float64List(n);
  for (var f = 0; f < frames; f++) {
    var energy = 0.0, dc = 0.0, nyquist = 0.0;
    for (var i = 0; i < n; i++) {
      v[i] = x[f * n + i] * win[i];
      energy += v[i] * v[i];
      dc += v[i];
      nyquist += i.isEven ? v[i] : -v[i];
    }
    // sum of |X_k|^2 over the one-sided spectrum (Parseval).
    final p = (n * energy + dc * dc + nyquist * nyquist) / 2;
    var b = 0.0;
    for (var k = kLo; k < kHi; k++) {
      var re = 0.0, im = 0.0;
      for (var i = 0; i < n; i++) {
        final idx = (k * i) % n;
        re += v[i] * cosT[idx];
        im -= v[i] * sinT[idx];
      }
      b += re * re + im * im;
    }
    total[f] = 10 * math.log(p + 1e-12) / math.ln10;
    band[f] = 10 * math.log(b + 1e-12) / math.ln10;
  }
  final p20 = _percentile(total, 20);
  final quiet = [
    for (var f = 0; f < frames; f++)
      if (total[f] < p20) band[f],
  ];
  // numpy gives NaN here and the shelf is skipped; -inf does the same.
  if (quiet.isEmpty) return double.negativeInfinity;
  return _percentile(quiet, 50) - _percentile(total, 95);
}

/// Shelf depth (dB, <= 0) from [flashSrFloorDb]: 0 at -72 dB or below, -6 at
/// -60 dB or above, linear in between.
double flashSrShelfCutDb(double floorDb) =>
    ((floorDb + 72) / 12).clamp(0.0, 1.0) * -6;
