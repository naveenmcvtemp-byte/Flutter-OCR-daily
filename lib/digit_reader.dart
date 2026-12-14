// Reads handwritten numbers inside a column box, with the app's own digit
// model (digit_model.dart) instead of relying only on ML Kit.
// Pure logic: no widgets. Unit-tested on GitHub with drawn test images.
//
// Steps inside one box:
//   1. ink = pixels clearly darker than their surroundings (local mean),
//      long ruled lines / box borders removed
//   2. connected ink blobs; blobs at the same height form a line of text
//   3. in a line: blobs on top of each other form one character;
//      flat ones are dashes (separators), small low ones are decimal dots,
//      the rest goes to the digit model
//   4. characters close together form a word; a word must lie inside the box
// An automatic box is also grown up/down over more lines of writing, so
// numbers ML Kit did not see at all are still counted.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'bill_parser.dart';
import 'columns.dart';
import 'digit_model.dart';

/// Reads one character mask (w x h, 1 = ink): label and how sure (0..1).
typedef CharClassifier = (String, double) Function(Uint8List mask, int w, int h);

/// A grey picture, possibly stored sideways (camera sensor): [at] gives the
/// pixel of the UPRIGHT picture; [rotation] = degrees to turn it upright.
class GrayImage {
  GrayImage(this.data, this.rawWidth, this.rawHeight, {this.rotation = 0, int? rowStride})
      : rowStride = rowStride ?? rawWidth;

  /// From RGBA bytes (an upright photo).
  factory GrayImage.fromRgba(Uint8List rgba, int width, int height) {
    final g = Uint8List(width * height);
    for (var i = 0; i < g.length; i++) {
      final p = i * 4;
      g[i] = (rgba[p] * 299 + rgba[p + 1] * 587 + rgba[p + 2] * 114) ~/ 1000;
    }
    return GrayImage(g, width, height);
  }

  final Uint8List data;
  final int rawWidth, rawHeight, rotation, rowStride;

  bool get _sideways => rotation == 90 || rotation == 270;
  int get width => _sideways ? rawHeight : rawWidth;
  int get height => _sideways ? rawWidth : rawHeight;

  int at(int x, int y) {
    final int rx, ry;
    switch (rotation) {
      case 90:
        rx = y;
        ry = rawHeight - 1 - x;
      case 180:
        rx = rawWidth - 1 - x;
        ry = rawHeight - 1 - y;
      case 270:
        rx = rawWidth - 1 - y;
        ry = x;
      default:
        rx = x;
        ry = y;
    }
    return data[ry * rowStride + rx];
  }
}

/// A word read by the model, e.g. "20", "1.5", "16+16".
class ReadWord {
  ReadWord(this.text, this.box, this.minProb);
  final String text;
  final Rect box;

  /// Lowest certainty of its characters (dots and dashes count as 1).
  final double minProb;

  Dec? get value {
    final c = cleanNumeric(text);
    return c == null ? null : evaluate(c);
  }
}

// ------------------------------------------------------------------ ink

class _Ink {
  _Ink(this.x0, this.y0, this.w, this.h, this.ink);
  final int x0, y0, w, h;
  final Uint8List ink; // 1 = ink
}

/// Ink pixels of the area [x0,x1) x [y0,y1) of [img].
_Ink _binarize(GrayImage img, int x0, int y0, int x1, int y1) {
  final w = x1 - x0, h = y1 - y0;
  final g = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      g[y * w + x] = img.at(x0 + x, y0 + y);
    }
  }
  // integral image for fast local means
  final sat = Float64List((w + 1) * (h + 1));
  for (var y = 0; y < h; y++) {
    var row = 0.0;
    for (var x = 0; x < w; x++) {
      row += g[y * w + x];
      sat[(y + 1) * (w + 1) + x + 1] = sat[y * (w + 1) + x + 1] + row;
    }
  }
  final rad = math.min(150, math.max(15, math.min(w, h) ~/ 3));
  final ink = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final ya = math.max(0, y - rad), yb = math.min(h, y + rad + 1);
    for (var x = 0; x < w; x++) {
      final xa = math.max(0, x - rad), xb = math.min(w, x + rad + 1);
      final sum = sat[yb * (w + 1) + xb] -
          sat[ya * (w + 1) + xb] -
          sat[yb * (w + 1) + xa] +
          sat[ya * (w + 1) + xa];
      final mean = sum / ((yb - ya) * (xb - xa));
      final v = g[y * w + x];
      if (v < 0.85 * mean && mean - v > 12) ink[y * w + x] = 1;
    }
  }
  _eraseLongRuns(ink, w, h);
  return _Ink(x0, y0, w, h, ink);
}

/// Ruled lines and box borders: very long straight ink runs are removed.
void _eraseLongRuns(Uint8List ink, int w, int h) {
  final minH = math.max(60, (0.7 * w).ceil());
  if (w >= minH) {
    for (var y = 0; y < h; y++) {
      var x = 0;
      while (x < w) {
        if (ink[y * w + x] == 0) {
          x++;
          continue;
        }
        final start = x;
        while (x < w && ink[y * w + x] == 1) {
          x++;
        }
        if (x - start >= minH) {
          for (var k = start; k < x; k++) {
            ink[y * w + k] = 0;
          }
        }
      }
    }
  }
  final minV = math.max(250, (0.7 * h).ceil());
  if (h >= minV) {
    for (var x = 0; x < w; x++) {
      var y = 0;
      while (y < h) {
        if (ink[y * w + x] == 0) {
          y++;
          continue;
        }
        final start = y;
        while (y < h && ink[y * w + x] == 1) {
          y++;
        }
        if (y - start >= minV) {
          for (var k = start; k < y; k++) {
            ink[k * w + x] = 0;
          }
        }
      }
    }
  }
}

// ------------------------------------------------------------- blobs

class _Blob {
  _Blob(this.id, this.left, this.top, this.right, this.bottom, this.area);
  final List<int> ids = [];
  final int id;
  int left, top, right, bottom; // inclusive pixel bounds
  int area;

  int get w => right - left + 1;
  int get h => bottom - top + 1;
  double get cy => (top + bottom) / 2;
  int get maxSide => math.max(w, h);

  void absorb(_Blob o) {
    left = math.min(left, o.left);
    top = math.min(top, o.top);
    right = math.max(right, o.right);
    bottom = math.max(bottom, o.bottom);
    area += o.area;
    ids.addAll(o.ids);
  }
}

/// 8-connected blobs. [labels] gets each pixel's blob id + 1 (0 = none).
List<_Blob> _blobs(_Ink a, Int32List labels) {
  final w = a.w, h = a.h;
  final out = <_Blob>[];
  final stack = <int>[];
  for (var start = 0; start < w * h; start++) {
    if (a.ink[start] == 0 || labels[start] != 0) continue;
    final id = out.length;
    final b = _Blob(id, start % w, start ~/ w, start % w, start ~/ w, 0)..ids.add(id);
    labels[start] = id + 1;
    stack.add(start);
    while (stack.isNotEmpty) {
      final p = stack.removeLast();
      final px = p % w, py = p ~/ w;
      b.area++;
      if (px < b.left) b.left = px;
      if (px > b.right) b.right = px;
      if (py < b.top) b.top = py;
      if (py > b.bottom) b.bottom = py;
      for (var dy = -1; dy <= 1; dy++) {
        final ny = py + dy;
        if (ny < 0 || ny >= h) continue;
        for (var dx = -1; dx <= 1; dx++) {
          final nx = px + dx;
          if (nx < 0 || nx >= w) continue;
          final q = ny * w + nx;
          if (a.ink[q] == 1 && labels[q] == 0) {
            labels[q] = id + 1;
            stack.add(q);
          }
        }
      }
    }
    out.add(b);
  }
  return out;
}

class _Line {
  _Line(_Blob b)
      : top = b.top,
        bottom = b.bottom {
    blobs.add(b);
  }
  final List<_Blob> blobs = [];
  int top, bottom;
  int get h => bottom - top + 1;
  double get cy => (top + bottom) / 2;
}

double _medianOf(List<double> v) {
  final s = [...v]..sort();
  return s[s.length ~/ 2];
}

// ------------------------------------------------------------ reading

/// Numbers written inside [box] (picture pixels). Words that stick out of the
/// box on the left/right (part of a neighbouring column) are left out.
List<ReadWord> readBox(GrayImage img, Rect box, CharClassifier classify) {
  final mx = box.width * 0.25;
  final my = box.height * 0.02 + 5;
  final x0 = math.max(0, (box.left - mx).floor());
  final y0 = math.max(0, (box.top - my).floor());
  final x1 = math.min(img.width, (box.right + mx).ceil());
  final y1 = math.min(img.height, (box.bottom + my).ceil());
  if (x1 - x0 < 4 || y1 - y0 < 4) return [];

  final a = _binarize(img, x0, y0, x1, y1);
  final labels = Int32List(a.w * a.h);
  final all = _blobs(a, labels);

  // typical character height
  final hs = [for (final b in all) if (b.area >= 12) b.h.toDouble()]..sort();
  if (hs.isEmpty) return [];
  final charH = hs[(hs.length * 0.6).floor()];
  final blobs = [
    for (final b in all)
      if (b.maxSide >= 0.12 * charH && b.w <= 4 * charH && b.h <= 3 * charH) b
  ];

  // lines from the tall blobs
  final main = blobs.where((b) => b.h >= 0.45 * charH).toList()
    ..sort((p, q) => p.top.compareTo(q.top));
  final lines = <_Line>[];
  for (final b in main) {
    _Line? hit;
    for (final l in lines) {
      final overlap = math.min(l.bottom, b.bottom) - math.max(l.top, b.top) + 1;
      if (overlap >= 0.3 * math.min(l.h, b.h)) {
        hit = l;
        break;
      }
    }
    if (hit == null) {
      lines.add(_Line(b));
    } else {
      hit.blobs.add(b);
      hit.top = math.min(hit.top, b.top);
      hit.bottom = math.max(hit.bottom, b.bottom);
    }
  }
  // small blobs (dots, dashes) join the nearest line around them
  for (final b in blobs.where((b) => b.h < 0.45 * charH)) {
    _Line? best;
    var bestD = double.infinity;
    for (final l in lines) {
      final pad = 0.25 * l.h;
      if (b.cy < l.top - pad || b.cy > l.bottom + pad) continue;
      final d = (b.cy - l.cy).abs();
      if (d < bestD) {
        bestD = d;
        best = l;
      }
    }
    best?.blobs.add(b);
  }

  final words = <ReadWord>[];
  for (final l in lines) {
    words.addAll(_readLine(a, labels, l, classify, charH));
  }

  // back to picture pixels; keep words inside the box
  final out = <ReadWord>[];
  for (final w in words) {
    final r = w.box.shift(Offset(a.x0.toDouble(), a.y0.toDouble()));
    final slack = 0.1 * w.box.height;
    final c = r.center;
    if (!box.contains(c)) continue;
    if (r.left < box.left - slack || r.right > box.right + slack) continue;
    out.add(ReadWord(w.text, r, w.minProb));
  }
  return out;
}

List<ReadWord> _readLine(
    _Ink a, Int32List labels, _Line line, CharClassifier classify, double charH) {
  final lineH = line.h.toDouble();
  bool small(_Blob b) => b.maxSide <= 0.35 * lineH;

  // characters: blobs on top of each other (a broken 5, a two-stroke +)
  final sorted = [...line.blobs]..sort((p, q) => p.left.compareTo(q.left));
  final chars = <_Blob>[];
  for (final b in sorted) {
    if (chars.isNotEmpty && !small(b) && !small(chars.last)) {
      final last = chars.last;
      final ov = math.min(last.right, b.right) - math.max(last.left, b.left) + 1;
      if (ov >= 0.5 * math.min(last.w, b.w)) {
        last.absorb(b);
        continue;
      }
    }
    // copy so absorbing never changes the shared blob
    chars.add(_Blob(b.id, b.left, b.top, b.right, b.bottom, b.area)..ids.addAll(b.ids));
  }

  final words = <ReadWord>[];
  final text = StringBuffer();
  Rect? box;
  var minP = 1.0;
  var lastRight = -1 << 30;
  void close() {
    final b = box;
    if (b != null && text.isNotEmpty) {
      // much smaller than normal writing: probably a mark, not a number
      final p = b.height < 0.6 * charH ? 0.0 : minP;
      words.add(ReadWord(text.toString(), b, p));
    }
    text.clear();
    box = null;
    minP = 1.0;
  }

  for (final c in chars) {
    final String label;
    var p = 1.0;
    if (c.h < 0.35 * lineH && c.w >= 1.5 * c.h && c.w >= 0.3 * lineH) {
      close(); // dash: separator
      lastRight = c.right;
      continue;
    } else if (small(c) && c.cy > line.top + 0.55 * lineH) {
      label = '.';
    } else if (c.maxSide <= 0.3 * lineH) {
      continue; // speck
    } else {
      final (l, prob) = classify(_mask(a, labels, c), c.w, c.h);
      label = l;
      p = prob;
    }
    if (box != null && c.left - lastRight > 0.6 * lineH) close();
    text.write(label);
    final r = Rect.fromLTRB(c.left.toDouble(), c.top.toDouble(), c.right + 1.0, c.bottom + 1.0);
    box = box == null ? r : box!.expandToInclude(r);
    minP = math.min(minP, p);
    lastRight = c.right;
  }
  close();
  return words;
}

Uint8List _mask(_Ink a, Int32List labels, _Blob c) {
  final m = Uint8List(c.w * c.h);
  final ids = c.ids.toSet();
  for (var y = 0; y < c.h; y++) {
    for (var x = 0; x < c.w; x++) {
      final l = labels[(c.top + y) * a.w + c.left + x];
      if (l != 0 && ids.contains(l - 1)) m[y * c.w + x] = 1;
    }
  }
  return m;
}

// ------------------------------------------------------------ growing

/// An automatic box made longer up and down over more lines of writing in the
/// same column (lines spaced like the ones already inside it).
Rect growBox(GrayImage img, Rect box) {
  final x0 = math.max(0, box.left.floor());
  final x1 = math.min(img.width, box.right.ceil());
  if (x1 - x0 < 4 || img.height < 4) return box;
  final a = _binarize(img, x0, 0, x1, img.height);
  final thr = math.max(2, (0.01 * a.w).ceil());
  final rows = List<bool>.generate(a.h, (y) {
    var n = 0;
    for (var x = 0; x < a.w; x++) {
      n += a.ink[y * a.w + x];
    }
    return n >= thr;
  });

  // runs of rows with ink = lines of writing (small breaks closed)
  final runs = <List<int>>[]; // [start, end] inclusive
  for (var y = 0; y < a.h; y++) {
    if (!rows[y]) continue;
    if (runs.isNotEmpty && y - runs.last[1] <= 3) {
      runs.last[1] = y;
    } else {
      runs.add([y, y]);
    }
  }
  runs.removeWhere((r) => r[1] - r[0] + 1 < 3);
  final inside = [
    for (var i = 0; i < runs.length; i++)
      if ((runs[i][0] + runs[i][1]) / 2 >= box.top && (runs[i][0] + runs[i][1]) / 2 <= box.bottom) i
  ];
  if (inside.length < 2) return box;

  double hOf(int i) => (runs[i][1] - runs[i][0] + 1).toDouble();
  final medH = _medianOf([for (final i in inside) hOf(i)]);
  final gaps = [
    for (var k = 1; k < inside.length; k++)
      (runs[inside[k]][0] - runs[inside[k - 1]][1]).toDouble()
  ];
  final medGap = _medianOf(gaps);
  final maxGap = math.max(1.8 * medGap, 1.2 * medH);
  bool likeLine(int i) => hOf(i) >= 0.4 * medH && hOf(i) <= 2.5 * medH;

  var first = inside.first, last = inside.last;
  while (first > 0 && runs[first][0] - runs[first - 1][1] <= maxGap && likeLine(first - 1)) {
    first--;
  }
  while (last < runs.length - 1 &&
      runs[last + 1][0] - runs[last][1] <= maxGap &&
      likeLine(last + 1)) {
    last++;
  }
  final pad = 0.3 * medH;
  return Rect.fromLTRB(
    box.left,
    math.max(0.0, math.min(box.top, runs[first][0] - pad)),
    box.right,
    math.min(img.height.toDouble(), math.max(box.bottom, runs[last][1] + 1 + pad)),
  );
}

// ------------------------------------------------------- background job

/// Everything a background isolate needs to read the boxes of one picture.
class ReadJob {
  ReadJob(this.gray, this.scale, this.boxes, this.grow, this.weights);
  final GrayImage gray;

  /// Grey-picture pixels per picture pixel (photos are read smaller).
  final double scale;
  final List<Rect> boxes; // picture pixels
  final List<bool> grow; // per box: automatic, may be grown
  final Float32List weights;
}

class ReadOutput {
  ReadOutput(this.boxes, this.words);
  final List<Rect> boxes; // grown where allowed, picture pixels
  final List<List<ReadWord>> words; // per box, picture pixels
}

/// Runs in a background isolate (compute): grow + read every box.
ReadOutput readColumns(ReadJob job) {
  final model = DigitModel(job.weights);
  final s = job.scale;
  Rect toGray(Rect r) => Rect.fromLTRB(r.left * s, r.top * s, r.right * s, r.bottom * s);
  Rect toPic(Rect r) => Rect.fromLTRB(r.left / s, r.top / s, r.right / s, r.bottom / s);
  final boxes = <Rect>[];
  final words = <List<ReadWord>>[];
  for (var i = 0; i < job.boxes.length; i++) {
    var g = toGray(job.boxes[i]);
    if (job.grow[i]) g = growBox(job.gray, g);
    boxes.add(job.grow[i] ? toPic(g) : job.boxes[i]);
    words.add([
      for (final w in readBox(job.gray, g, model.classify))
        ReadWord(w.text, toPic(w.box), w.minProb)
    ]);
  }
  return ReadOutput(boxes, words);
}

// ------------------------------------------------------------- merging

final _wordLike = RegExp(r'[A-Za-z]{3,}');

/// Numbers to count = ML Kit's numbers + what the model read in the boxes.
///  - a sure reading replaces ML Kit's numbers at the same place
///  - an unsure reading where ML Kit has nothing becomes a red guess "20?"
///  - numbers the user fixed or removed ([base] tokens edited/removed) stay
///  - where ML Kit read a real word (3+ letters) the reading is only a guess
List<NumToken> mergeReadings(
  List<NumToken> base,
  List<List<ReadWord>> wordsPerBox,
  List<OcrWord> mlWords, {
  double minProb = 0.75,
}) {
  final out = [...base];
  for (final list in wordsPerBox) {
    for (final w in list) {
      final v = w.value;
      if (v == null) continue;
      final over = out.where((t) => t.box.overlaps(w.box)).toList();
      if (over.any((t) => t.edited || t.removed || t.fromReader)) continue;
      final wordy = mlWords.any((m) =>
          m.box.overlaps(w.box) && cleanNumeric(m.text) == null && _wordLike.hasMatch(m.text));
      final sure = w.minProb >= minProb && !wordy;
      final token = NumToken(cleanNumeric(w.text)!, v, w.box, 0)..fromReader = true;
      if (sure) {
        out.removeWhere(over.contains);
        out.add(token);
      } else if (over.isEmpty) {
        out.add(token..unsure = true);
      }
    }
  }
  return out;
}
