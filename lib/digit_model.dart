// The handwritten-digit network, run in plain Dart (no native code).
// Trained on GitHub by tools/train_digits.py (MNIST handwriting + '+'/'x').
// Pure logic: no widgets. Tested against samples written by the trainer.
//
// Network: conv 3x3 16 -> pool -> conv 3x3 32 -> pool -> dense 64 -> dense 12.

import 'dart:math' as math;
import 'dart:typed_data';

const digitLabels = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9', '+', 'x'];

const _k = 4; // supersampling per axis (same as K in train_digits.py)

/// A character's ink mask (w x h, 1 = ink, cropped to the ink) -> the 28x28
/// network input. MUST stay identical to to_input() in tools/train_digits.py.
Float32List toMnist(Uint8List mask, int w, int h) {
  final s = 20.0 / math.max(h, w);
  final int th = math.min(20, math.max(1, (h * s + 0.5).floor()));
  final int tw = math.min(20, math.max(1, (w * s + 0.5).floor()));
  final small = Float64List(th * tw);
  for (var i = 0; i < th; i++) {
    for (var j = 0; j < tw; j++) {
      var acc = 0;
      for (var a = 0; a < _k; a++) {
        final sy = math.min(((i + (a + 0.5) / _k) * h / th).floor(), h - 1);
        for (var b = 0; b < _k; b++) {
          final sx = math.min(((j + (b + 0.5) / _k) * w / tw).floor(), w - 1);
          acc += mask[sy * w + sx];
        }
      }
      small[i * tw + j] = math.min(1.0, acc / (_k * _k) * 2.0);
    }
  }
  var total = 0.0, sumY = 0.0, sumX = 0.0;
  for (var i = 0; i < th; i++) {
    for (var j = 0; j < tw; j++) {
      final v = small[i * tw + j];
      total += v;
      sumY += v * i;
      sumX += v * j;
    }
  }
  final double cy, cx;
  if (total > 0) {
    cy = sumY / total;
    cx = sumX / total;
  } else {
    cy = (th - 1) / 2.0;
    cx = (tw - 1) / 2.0;
  }
  final top = math.min(math.max((14 - cy + 0.5).floor(), 0), 28 - th);
  final left = math.min(math.max((14 - cx + 0.5).floor(), 0), 28 - tw);
  final out = Float32List(28 * 28);
  for (var i = 0; i < th; i++) {
    for (var j = 0; j < tw; j++) {
      out[(top + i) * 28 + left + j] = small[i * tw + j];
    }
  }
  return out;
}

/// Weights file (float32, little endian) -> numbers.
Float32List weightsFromBytes(ByteData data) {
  final n = data.lengthInBytes ~/ 4;
  final w = Float32List(n);
  for (var i = 0; i < n; i++) {
    w[i] = data.getFloat32(i * 4, Endian.little);
  }
  return w;
}

class DigitModel {
  DigitModel(this._w) {
    if (_w.length != weightCount) {
      throw ArgumentError('Digit model has ${_w.length} weights, expected $weightCount');
    }
  }

  static const _c1 = 16, _c2 = 32, _d1 = 64, _n = 12;
  static const _o1w = 0;
  static const _o1b = _o1w + 9 * _c1;
  static const _o2w = _o1b + _c1;
  static const _o2b = _o2w + 9 * _c1 * _c2;
  static const _o3w = _o2b + _c2;
  static const _o3b = _o3w + 7 * 7 * _c2 * _d1;
  static const _o4w = _o3b + _d1;
  static const _o4b = _o4w + _d1 * _n;
  static const weightCount = _o4b + _n; // 105996

  final Float32List _w;

  /// Probabilities for each of [digitLabels].
  Float64List predict(Float32List input) {
    final x0 = Float64List(28 * 28);
    for (var i = 0; i < x0.length; i++) {
      x0[i] = input[i];
    }
    final a1 = _pool(_conv(x0, 28, 1, _c1, _o1w, _o1b), 28, _c1); // 14x14x16
    final a2 = _pool(_conv(a1, 14, _c1, _c2, _o2w, _o2b), 14, _c2); // 7x7x32
    final d1 = _dense(a2, 7 * 7 * _c2, _d1, _o3w, _o3b, relu: true);
    final d2 = _dense(d1, _d1, _n, _o4w, _o4b, relu: false);
    var mx = d2[0];
    for (final v in d2) {
      if (v > mx) mx = v;
    }
    var sum = 0.0;
    for (var i = 0; i < d2.length; i++) {
      d2[i] = math.exp(d2[i] - mx);
      sum += d2[i];
    }
    for (var i = 0; i < d2.length; i++) {
      d2[i] /= sum;
    }
    return d2;
  }

  /// Best label and its probability for one character mask.
  (String, double) classify(Uint8List mask, int w, int h) {
    final p = predict(toMnist(mask, w, h));
    var best = 0;
    for (var i = 1; i < p.length; i++) {
      if (p[i] > p[best]) best = i;
    }
    return (digitLabels[best], p[best]);
  }

  /// 3x3 convolution, 'same' padding, ReLU. Layout: (y * size + x) * c + ch.
  Float64List _conv(Float64List inp, int size, int cin, int cout, int wOff, int bOff) {
    final out = Float64List(size * size * cout);
    final acc = Float64List(cout);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        for (var o = 0; o < cout; o++) {
          acc[o] = _w[bOff + o];
        }
        for (var ky = 0; ky < 3; ky++) {
          final iy = y + ky - 1;
          if (iy < 0 || iy >= size) continue;
          for (var kx = 0; kx < 3; kx++) {
            final ix = x + kx - 1;
            if (ix < 0 || ix >= size) continue;
            final inBase = (iy * size + ix) * cin;
            final wBase = wOff + (ky * 3 + kx) * cin * cout;
            for (var i = 0; i < cin; i++) {
              final v = inp[inBase + i];
              if (v == 0) continue;
              final wRow = wBase + i * cout;
              for (var o = 0; o < cout; o++) {
                acc[o] += v * _w[wRow + o];
              }
            }
          }
        }
        final outBase = (y * size + x) * cout;
        for (var o = 0; o < cout; o++) {
          out[outBase + o] = acc[o] > 0 ? acc[o] : 0.0;
        }
      }
    }
    return out;
  }

  static Float64List _pool(Float64List inp, int size, int c) {
    final s2 = size ~/ 2;
    final out = Float64List(s2 * s2 * c);
    for (var y = 0; y < s2; y++) {
      for (var x = 0; x < s2; x++) {
        for (var ch = 0; ch < c; ch++) {
          var m = inp[((2 * y) * size + 2 * x) * c + ch];
          for (var dy = 0; dy < 2; dy++) {
            for (var dx = 0; dx < 2; dx++) {
              final v = inp[((2 * y + dy) * size + 2 * x + dx) * c + ch];
              if (v > m) m = v;
            }
          }
          out[(y * s2 + x) * c + ch] = m;
        }
      }
    }
    return out;
  }

  Float64List _dense(Float64List inp, int nIn, int nOut, int wOff, int bOff,
      {required bool relu}) {
    final out = Float64List(nOut);
    for (var o = 0; o < nOut; o++) {
      out[o] = _w[bOff + o];
    }
    for (var i = 0; i < nIn; i++) {
      final v = inp[i];
      if (v == 0) continue;
      final row = wOff + i * nOut;
      for (var o = 0; o < nOut; o++) {
        out[o] += v * _w[row + o];
      }
    }
    if (relu) {
      for (var o = 0; o < nOut; o++) {
        if (out[o] < 0) out[o] = 0;
      }
    }
    return out;
  }
}
