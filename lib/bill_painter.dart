// Draws the column boxes, the numbers counted inside them, their sums and a
// totals panel. Same code for the live camera view and for saved images.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'bill_parser.dart';
import 'columns.dart';

const qtyColor = Color(0xFFFF8C00); // orange
const amountColor = Color(0xFF00A050); // green
const otherColor = Color(0xFF7E57C2); // purple
const editedColor = Color(0xFF1E6FFF); // blue: corrected by hand
const noteColor = Color(0xFFD01E1E); // red

Color colorForLabel(String label) => label == 'Qty'
    ? qtyColor
    : (label == 'Amount' || label == 'Total')
        ? amountColor
        : otherColor;

/// Maps image pixels to the view. [cover]: the image fills the view and is
/// cropped (camera preview); otherwise it fits inside (photo).
class ViewMap {
  const ViewMap._(this.s, this.dx, this.dy);

  factory ViewMap.fit(Size view, Size image, {bool cover = false}) {
    final sx = view.width / image.width;
    final sy = view.height / image.height;
    final s = cover ? math.max(sx, sy) : math.min(sx, sy);
    return ViewMap._(
        s, (view.width - image.width * s) / 2, (view.height - image.height * s) / 2);
  }

  final double s, dx, dy;

  Rect toView(Rect r) => Rect.fromLTRB(
      r.left * s + dx, r.top * s + dy, r.right * s + dx, r.bottom * s + dy);

  Offset toImage(Offset p) => Offset((p.dx - dx) / s, (p.dy - dy) / s);
}

void paintColumns(
  Canvas canvas,
  Size view,
  Size image, {
  required List<Rect> boxes,
  required List<NumToken> tokens,
  List<OcrWord> words = const [],
  bool cover = false,
  bool handles = false,
  bool allWords = true, // thin white box on every word (live view)
  String? title,
}) {
  final m = ViewMap.fit(view, image, cover: cover);
  final u = view.shortestSide / 360; // size unit
  canvas.save();
  canvas.clipRect(Offset.zero & view);

  // every word OCR found: thin white boxes (shows that reading works)
  final wordPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.7)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.8 * u;
  if (allWords) {
    for (final w in words) {
      canvas.drawRect(m.toView(w.box), wordPaint);
    }
  }

  final labels = boxLabels(boxes);
  final sums = [for (final b in boxes) sumInside(b, tokens)];
  final unread = [for (final b in boxes) unreadInside(b, words, tokens)];
  final questions = [for (final b in boxes) questionsInside(b, words, tokens)];

  // words inside a box that were NOT read as a number: red "?" (tap to fix)
  for (final list in unread) {
    for (final w in list) {
      final r = m.toView(w.box).inflate(1.5 * u);
      canvas.drawRect(r, Paint()..color = noteColor.withValues(alpha: 0.15));
      canvas.drawRect(
          r,
          Paint()
            ..color = noteColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * u);
      _text(canvas, '?', Offset(r.right + 2 * u, r.top), 11 * u, noteColor);
    }
  }

  // the model's guesses it is not sure about: red "20?" (tap to confirm)
  for (final t in tokens) {
    if (!t.unsure || t.removed || !boxes.any((b) => b.contains(t.box.center))) continue;
    final r = m.toView(t.box).inflate(1.5 * u);
    canvas.drawRect(r, Paint()..color = noteColor.withValues(alpha: 0.12));
    canvas.drawRect(
        r,
        Paint()
          ..color = noteColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 * u);
    _text(canvas, '${t.text}?', Offset(r.right + 3 * u, r.top), 10 * u, noteColor);
  }

  // numbers being counted
  for (var i = 0; i < boxes.length; i++) {
    final c = colorForLabel(labels[i]);
    for (final t in sums[i].tokens) {
      final r = m.toView(t.box).inflate(1.5 * u);
      final col = t.edited ? editedColor : c;
      canvas.drawRect(r, Paint()..color = col.withValues(alpha: 0.25));
      canvas.drawRect(
          r,
          Paint()
            ..color = col
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2 * u);
      if (t.isExpression || t.edited) {
        _text(canvas, '= ${t.value.short}', Offset(r.right + 3 * u, r.top), 9 * u,
            t.edited ? editedColor : noteColor);
      }
    }
  }

  // numbers the user removed: crossed out
  for (final t in tokens.where((t) => t.removed)) {
    final r = m.toView(t.box);
    final p = Paint()
      ..color = noteColor
      ..strokeWidth = 1.5 * u;
    canvas.drawLine(r.topLeft, r.bottomRight, p);
    canvas.drawLine(r.bottomLeft, r.topRight, p);
  }

  // the boxes, with their sum on top
  for (var i = 0; i < boxes.length; i++) {
    final c = colorForLabel(labels[i]);
    final r = m.toView(boxes[i]);
    canvas.drawRect(
        r,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * u);
    final labelY = r.top - 15 * u < 0 ? r.top + 2 * u : r.top - 15 * u;
    _text(canvas, describeBox(labels[i], sums[i], questions[i]),
        Offset(r.left, labelY), 10 * u, c);
    if (handles) {
      for (final p in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
        canvas.drawCircle(p, 6 * u, Paint()..color = Colors.white);
        canvas.drawCircle(
            p,
            6 * u,
            Paint()
              ..color = c
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2 * u);
      }
    }
  }

  // totals panel, top-left
  final order = List.generate(boxes.length, (i) => i)
    ..sort((a, b) => boxes[a].left.compareTo(boxes[b].left));
  final lines = <(String, Color)>[
    if (title != null) (title, Colors.black87),
    for (final i in order)
      (describeBox(labels[i], sums[i], questions[i]), colorForLabel(labels[i])),
    if (boxes.isEmpty) ('No number column yet: tap + to add a box', Colors.black87),
  ];
  final fs = 12 * u;
  final painters = [
    for (final l in lines)
      TextPainter(
        text: TextSpan(
            text: l.$1,
            style: TextStyle(fontSize: fs, fontWeight: FontWeight.bold, color: l.$2)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: view.width - 32 * u)
  ];
  final w = painters.map((p) => p.width).reduce(math.max) + 16 * u;
  final h = painters.fold<double>(0, (a, p) => a + p.height) + 12 * u;
  final origin = Offset(8 * u, 8 * u);
  canvas.drawRRect(
      RRect.fromRectAndRadius(origin & Size(w, h), Radius.circular(8 * u)),
      Paint()..color = Colors.white.withValues(alpha: 0.9));
  var y = origin.dy + 6 * u;
  for (final p in painters) {
    p.paint(canvas, Offset(origin.dx + 8 * u, y));
    y += p.height;
  }
  canvas.restore();
}

/// Bold text with a white outline so it reads on any background.
void _text(Canvas canvas, String s, Offset at, double size, Color color) {
  TextPainter mk(TextStyle style) =>
      TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)
        ..layout();
  mk(TextStyle(
    fontSize: size,
    fontWeight: FontWeight.bold,
    foreground: Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size / 5
      ..color = Colors.white,
  )).paint(canvas, at);
  mk(TextStyle(fontSize: size, fontWeight: FontWeight.bold, color: color)).paint(canvas, at);
}

class ColumnsPainter extends CustomPainter {
  ColumnsPainter({
    required this.imageSize,
    required this.boxes,
    required this.tokens,
    this.words = const [],
    this.cover = false,
    this.handles = true,
  });

  final Size imageSize;
  final List<Rect> boxes;
  final List<NumToken> tokens;
  final List<OcrWord> words;
  final bool cover;
  final bool handles;

  @override
  void paint(Canvas canvas, Size size) {
    if (imageSize.isEmpty) return;
    paintColumns(canvas, size, imageSize,
        boxes: boxes, tokens: tokens, words: words, cover: cover, handles: handles);
  }

  @override
  bool shouldRepaint(covariant ColumnsPainter old) => true; // cheap; data changes often
}
