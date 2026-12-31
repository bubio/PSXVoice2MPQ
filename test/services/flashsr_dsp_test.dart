import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:psxvoice2mpq/services/super_resolution/flashsr_dsp.dart';

// Expected values come from tools/flashsr_onnx/noise.py and resample.py (the
// Colab notebook uses those), so both sides draw the same noise and resample
// identically.
void main() {
  group('flashSrNoise', () {
    test('matches noise.py', () {
      final z = flashSrNoise(0, -8, 2); // [16, 2, 32]
      expect(z.length, 16 * 2 * 32);
      expect(z.sublist(0, 3), [
        -0.02622225135564804,
        -1.3893333673477173,
        0.2979963421821594,
      ]);
      expect(z[(15 * 2 + 1) * 32 + 31], -0.48150888085365295);
      expect(flashSrNoise(3, 1000, 1)[7 * 32 + 5], closeTo(-1.9536664, 1e-7));
    });

    test('depends only on the absolute position', () {
      final all = flashSrNoise(0, -8, 100);
      final part = flashSrNoise(0, 50, 42);
      for (var c = 0; c < 16; c++) {
        for (var t = 0; t < 42; t++) {
          for (var f = 0; f < 32; f++) {
            expect(
              part[(c * 42 + t) * 32 + f],
              all[(c * 100 + t + 58) * 32 + f],
            );
          }
        }
      }
    });

    test('is standard normal', () {
      final z = flashSrNoise(0, 0, 2000);
      final mean = z.reduce((a, b) => a + b) / z.length;
      final variance =
          z.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
          z.length;
      expect(mean, closeTo(0, 0.01));
      expect(variance, closeTo(1, 0.01));
    });
  });

  group('KaiserResampler', () {
    final x = Float32List.fromList([
      for (var i = 0; i < 300; i++)
        math.sin(0.37 * i) + 0.5 * math.sin(0.051 * i),
    ]);

    test('11025 -> 48000 matches resample.py', () {
      final y = KaiserResampler(11025, 48000)(x);
      expect(y.length, 1306);
      expect(y[0], 0.004356294870376587);
      expect(y[1], 0.0627729520201683);
      expect(y[100], 1.2601630687713623);
      expect(y[653], -0.37978148460388184);
      expect(y[1305], -0.1174202486872673);
    });

    test('48000 -> 44100 matches resample.py', () {
      final y = KaiserResampler(48000, 44100)(x);
      expect(y.length, 276);
      expect(y[0], 0.012272579595446587);
      expect(y[1], 0.4138469696044922);
      expect(y[100], 0.20420779287815094);
      expect(y[138], -0.33600494265556335);
      expect(y[275], -0.2966083288192749);
    });

    test('keeps a 1 kHz tone and removes images above 5.5 kHz', () {
      const fin = 11025, fout = 48000;
      final tone = Float32List.fromList([
        for (var i = 0; i < fin; i++) math.sin(2 * math.pi * 1000 * i / fin),
      ]);
      final y = KaiserResampler(fin, fout)(tone);
      // Compare with the ideal 1 kHz sine at 48 kHz away from the edges.
      var err = 0.0, sig = 0.0;
      for (var j = 4800; j < y.length - 4800; j++) {
        final ideal = math.sin(2 * math.pi * 1000 * j / fout);
        err += (y[j] - ideal) * (y[j] - ideal);
        sig += ideal * ideal;
      }
      expect(10 * math.log(sig / err) / math.ln10, greaterThan(90));
    });
  });
}
