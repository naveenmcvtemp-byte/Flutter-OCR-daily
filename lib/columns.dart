// Number columns: find numbers in OCR words, propose a box around each
// vertical column of numbers, and add up whatever lies inside a box.
// Pure Dart (no widgets), unit-tested on GitHub.
//
// How columns are found:
//   1. Words at the same height form a row; a row is split at dashes/gaps.
//   2. In each row the numbers are counted FROM THE RIGHT: last number = 0,
//      the one before = 1, ... (bills: 0 = amount, 1 = quantity).
//      In rows of 3+ fields the first field is the item name/code: skipped.
//   3. All numbers with the same position-from-right form one column;
//      numbers far off the column's usual x position are dropped.
//   4. A column needs at least 2 numbers; its box is drawn around them.
// The user can then move/resize/add/delete boxes: a number belongs to a box
// when its centre is inside the box.

import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'bill_parser.dart';

class NumToken {
  NumToken(this.text, this.value, this.box, this.fromRight);

  String text; // as understood, e.g. "16+16", ".420"
  Dec value; // e.g. 32, 0.42
  final Rect box; // where it is in the image
  final int fromRight; // position in its row counted from the right
  bool removed = false; // user said: not a number to count
  bool edited = false; // user corrected it
  bool fromReader = false; // read by the app's own handwriting model
  bool unsure = false; // a guess: shown with "?", not counted until confirmed

  bool get isExpression => text.contains(RegExp(r'[+x]'));
  bool get hasDecimal => text.contains('.');
}

final _digit = RegExp(r'\d');
final _spaces = RegExp(r'\s+');

int _digitCount(String s) => _digit.allMatches(s).length;

/// Split "1   24" (one field, all numbers) into separate fields.
/// Not a barcode printed in groups ("890 8000 4334"): more than 7 digits
/// together stay one field (and are then skipped).
List<Field> _splitSpaced(Field f) {
  final parts = f.text.trim().split(_spaces);
  if (parts.length < 2 ||
      _digitCount(f.text) > 7 ||
      !parts.every((p) => cleanNumeric(p) != null)) {
    return [f];
  }
  final out = <Field>[];
  final total = f.text.length;
  var pos = 0;
  for (final p in parts) {
    final start = f.text.indexOf(p, pos);
    final end = start + p.length;
    pos = end;
    out.add(Field(
      p,
      Rect.fromLTRB(f.box.left + f.box.width * start / total, f.box.top,
          f.box.left + f.box.width * end / total, f.box.bottom),
    ));
  }
  return out;
}

/// Every number worth counting, with its box.
List<NumToken> findNumbers(List<OcrWord> words) {
  final out = <NumToken>[];
  for (final row in groupRows(words)) {
    final fields = <Field>[];
    for (final f in splitFields(row)) {
      fields.addAll(_splitSpaced(f));
    }
    // a row with a barcode: its other long whole numbers are barcode pieces
    final barcodeRow = fields.any((f) => _digitCount(f.text) > 7);
    final found = <(String, Dec, Rect)>[];
    for (var i = 0; i < fields.length; i++) {
      if (fields.length >= 3 && i == 0) continue; // item name / code
      final clean = cleanNumeric(fields[i].text);
      if (clean == null) continue;
      final digits = _digitCount(clean);
      if (digits > 7) continue; // barcode, phone
      if (barcodeRow && digits >= 4 && !clean.contains(RegExp(r'[.+x]'))) continue;
      final value = evaluate(clean);
      if (value == null) continue;
      found.add((clean, value, fields[i].box));
    }
    for (var j = 0; j < found.length; j++) {
      final (text, value, box) = found[j];
      out.add(NumToken(text, value, box, found.length - 1 - j));
    }
  }
  return out;
}

double _median(List<double> v) {
  final s = [...v]..sort();
  return s[s.length ~/ 2];
}

double _area(Rect r) => r.width * r.height;

/// Proposed boxes, one per vertical column of numbers, left to right.
List<Rect> detectColumns(List<NumToken> tokens) {
  final groups = <int, List<NumToken>>{};
  for (final t in tokens) {
    groups.putIfAbsent(t.fromRight, () => []).add(t);
  }
  final boxes = <Rect>[];
  for (final g in groups.values) {
    if (g.length < 2) continue;
    final medX = _median(g.map((t) => t.box.center.dx).toList());
    final medW = _median(g.map((t) => t.box.width).toList());
    final medH = _median(g.map((t) => t.box.height).toList());
    final reach = math.max(1.5 * medW, 2 * medH);
    final keep = g.where((t) => (t.box.center.dx - medX).abs() <= reach).toList();
    if (keep.length < 2) continue;
    boxes.add(unionOf(keep.map((t) => t.box))!.inflate(medH * 0.35));
  }
  boxes.sort((a, b) => a.left.compareTo(b.left));

  // two proposals covering mostly the same place become one
  final merged = <Rect>[];
  for (final b in boxes) {
    if (merged.isNotEmpty) {
      final last = merged.last;
      final inter = last.intersect(b);
      if (inter.width > 0 &&
          inter.height > 0 &&
          _area(inter) > 0.5 * math.min(_area(last), _area(b))) {
        merged[merged.length - 1] = last.expandToInclude(b);
        continue;
      }
    }
    merged.add(b);
  }
  return merged;
}

/// What is inside one box.
class BoxSum {
  BoxSum(this.tokens, this.sum, this.pcs, this.kg);
  final List<NumToken> tokens;
  final Dec sum;
  final Dec pcs; // whole numbers
  final Dec kg; // numbers with a decimal point (weights)
  int get count => tokens.length;
}

BoxSum sumInside(Rect box, List<NumToken> tokens) {
  final inside = tokens
      .where((t) => !t.removed && !t.unsure && box.contains(t.box.center))
      .toList()
        ..sort((a, b) => a.box.top.compareTo(b.box.top));
  var sum = Dec.zero, pcs = Dec.zero, kg = Dec.zero;
  for (final t in inside) {
    sum = sum + t.value;
    if (t.hasDecimal) {
      kg = kg + t.value;
    } else {
      pcs = pcs + t.value;
    }
  }
  return BoxSum(inside, sum, pcs, kg);
}

/// Names for boxes (same order as [boxes]): one box = "Total"; otherwise the
/// rightmost is "Amount", the one left of it "Qty", others "Column N".
List<String> boxLabels(List<Rect> boxes) {
  final order = List.generate(boxes.length, (i) => i)
    ..sort((a, b) => boxes[a].center.dx.compareTo(boxes[b].center.dx));
  final labels = List.filled(boxes.length, '');
  for (var k = 0; k < order.length; k++) {
    final fromRight = order.length - 1 - k;
    labels[order[k]] = order.length == 1
        ? 'Total'
        : fromRight == 0
            ? 'Amount'
            : fromRight == 1
                ? 'Qty'
                : 'Column ${k + 1}';
  }
  return labels;
}

final _onlyPunctuation = RegExp(r'^[\-–—=~_.,:;|/\\()*+]+$');

/// OCR words inside [box] that did not become a number: possible misses
/// (e.g. a handwritten "20" read as letters). Shown as red "?" boxes.
List<OcrWord> unreadInside(Rect box, List<OcrWord> words, List<NumToken> tokens) => [
      for (final w in words)
        if (box.contains(w.box.center) &&
            !_onlyPunctuation.hasMatch(w.text.trim()) &&
            !tokens.any((t) => t.box.overlaps(w.box)))
          w
    ];

/// Number of question marks for a box: words not read as numbers plus
/// guesses the user has not confirmed yet.
int questionsInside(Rect box, List<OcrWord> words, List<NumToken> tokens) =>
    unreadInside(box, words, tokens).length +
    tokens.where((t) => t.unsure && !t.removed && box.contains(t.box.center)).length;

/// One line describing a box, e.g. "Amount: Rs. 676.91 (22)".
/// [unread] > 0 adds "· 2 ?" (words in the box not read as numbers).
String describeBox(String label, BoxSum s, [int unread = 0]) {
  final base = _describe(label, s);
  return unread > 0 ? '$base · $unread ?' : base;
}

String _describe(String label, BoxSum s) {
  if (label == 'Qty') {
    final parts = <String>[];
    if (s.pcs.compareTo(Dec.zero) > 0 || s.kg.compareTo(Dec.zero) == 0) {
      parts.add('${s.pcs.short} pcs');
    }
    if (s.kg.compareTo(Dec.zero) > 0) parts.add('${s.kg.format(3)} kg');
    return 'Qty: ${parts.join(' + ')} (${s.count})';
  }
  if (label == 'Amount' || label == 'Total') {
    return '$label: Rs. ${s.sum.format(2)} (${s.count})';
  }
  return '$label: ${s.sum.short} (${s.count})';
}
