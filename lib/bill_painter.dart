// Draws the bill overlay: qty/amount boxes, column zones, "= 32" labels and
// the totals panel. Used on the live camera view and on saved images.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'bill_parser.dart';

const qtyColor = Color(0xFFFF8C00); // orange
const amountColor = Color(0xFF00A050); // green
const editedColor = Color(0xFF1E6FFF); // blue: corrected by hand
const noteColor = Color(0xFFD01E1E); // red

/// Paint [rows] (in image pixel coordinates) onto a canvas of [canvasSize].
/// [cover] = the image fills the canvas like a camera preview (cropped at the
/// edges if aspect ratios differ); otherwise it is simply scaled.
void paintBill(
  Canvas canvas,
  Size canvasSize,
  Size imageSize,
  List<BillRow> rows, {
  bool cover = false,
  bool panel = true,
  String? panelTitle,
  List<OcrWord> words = const [],
}) {
  final sx = canvasSize.width / imageSize.width;
  final sy = canvasSize.height / imageSize.height;
  final s = cover ? math.max(sx, sy) : sx;
  final sY = cover ? s : sy;
  final dx = cover ? (canvasSize.width - imageSize.width * s) / 2 : 0.0;
  final dy = cover ? (canvasSize.height - imageSize.height * sY) / 2 : 0.0;
  Rect map(Rect r) => Rect.fromLTRB(
      r.left * s + dx, r.top * sY + dy, r.right * s + dx, r.bottom * sY + dy);

  final u = canvasSize.shortestSide / 360; // size unit
  canvas.save();
  canvas.clipRect(Offset.zero & canvasSize);

  void box(Rect r, Color c) {
    if (r == Rect.zero) return;
    final m = map(r).inflate(2 * u);
    canvas.drawRect(m, Paint()..color = c.withValues(alpha: 0.22));
    canvas.drawRect(
        m,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6 * u);
  }

  // column zones
  void zone(Iterable<Rect> rects, Color c, String label) {
    final z = unionOf(rects.where((r) => r != Rect.zero).map(map));
    if (z == null) return;
    final zz = z.inflate(6 * u);
    canvas.drawRect(
        zz,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 * u);
    _text(canvas, label, Offset(zz.left, zz.top - 15 * u), 11 * u, c);
  }

  // every word OCR found: thin white boxes (shows that reading works)
  final wordPaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.8)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.8 * u;
  for (final w in words) {
    canvas.drawRect(map(w.box), wordPaint);
  }

  zone(rows.map((r) => r.qtyBox), qtyColor, 'QTY');
  zone(rows.map((r) => r.amountBox), amountColor, 'AMOUNT');

  for (final r in rows) {
    box(r.qtyBox, r.edited ? editedColor : qtyColor);
    box(r.amountBox, r.edited ? editedColor : amountColor);
    if ((r.isExpression || r.edited) && r.amountBox != Rect.zero) {
      final m = map(r.amountBox);
      _text(canvas, '= ${r.amount.short}', Offset(m.right + 4 * u, m.top),
          10 * u, r.edited ? editedColor : noteColor);
    }
  }

  if (panel) {
    final t = totalsOf(rows);
    final lines = <(String, Color)>[
      if (panelTitle != null) (panelTitle, Colors.black87),
      ('Items: ${t.count}', Colors.black87),
      ('Qty: ${t.qtyLabel}', qtyColor),
      ('Total: Rs. ${t.amount.format(2)}', amountColor),
    ];
    final fs = 13 * u;
    final painters = [
      for (final l in lines)
        TextPainter(
          text: TextSpan(
              text: l.$1,
              style: TextStyle(
                  fontSize: fs, fontWeight: FontWeight.bold, color: l.$2)),
          textDirection: TextDirection.ltr,
        )..layout()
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
  }
  canvas.restore();
}

/// Bold text with a white outline so it reads on any background.
void _text(Canvas canvas, String s, Offset at, double size, Color color) {
  TextPainter mk(Paint? fg, Color? c) => TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.bold,
            color: fg == null ? c : null,
            foreground: fg,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
  mk(
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = size / 5
            ..color = Colors.white,
          null)
      .paint(canvas, at);
  mk(null, color).paint(canvas, at);
}

class BillOverlayPainter extends CustomPainter {
  BillOverlayPainter(this.rows, this.imageSize,
      {this.cover = false, this.words = const []});
  final List<BillRow> rows;
  final Size imageSize;
  final bool cover;
  final List<OcrWord> words;

  @override
  void paint(Canvas canvas, Size size) {
    if (imageSize.isEmpty) return;
    paintBill(canvas, size, imageSize, rows, cover: cover, words: words);
  }

  @override
  bool shouldRepaint(covariant BillOverlayPainter old) =>
      old.rows != rows || old.imageSize != imageSize || old.words != words;
}
