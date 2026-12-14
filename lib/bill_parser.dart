// Turns OCR words (text + box) into bill rows: name - qty - amount.
// Pure Dart (no Flutter UI), so it is unit-tested on GitHub.
//
// How a row is understood (handwritten "ZP250 - 1 - 24" style):
//   1. Words whose centres are at about the same height form one row.
//   2. The row is split into fields at dashes ("-", "–", "=", "~").
//   3. From the right: last field = amount, field before it = quantity,
//      everything before that = item name.
//   4. Amount may be a small sum: "16+16" -> 32, "2x10" -> 20.
//   5. Quantity with a decimal point (".420", "1.150") is kg, else pieces.

import 'dart:math' as math;
import 'dart:ui' show Rect;

/// Exact decimal number (value / 10^scale), so 0.1 + 0.2 == 0.3.
class Dec implements Comparable<Dec> {
  const Dec(this.units, this.scale);
  final BigInt units;
  final int scale;

  static final Dec zero = Dec(BigInt.zero, 0);

  /// "12", "12.5", ".420" -> Dec. Returns null if not a plain number.
  static Dec? tryParse(String s) {
    final m = RegExp(r'^(\d*)(?:\.(\d+))?$').firstMatch(s);
    if (m == null || (m.group(1)!.isEmpty && m.group(2) == null)) return null;
    final whole = m.group(1)!.isEmpty ? '0' : m.group(1)!;
    final frac = m.group(2) ?? '';
    return Dec(BigInt.parse(whole + frac), frac.length);
  }

  Dec _at(int s) => Dec(units * BigInt.from(10).pow(s - scale), s);

  Dec operator +(Dec o) {
    final s = math.max(scale, o.scale);
    return Dec(_at(s).units + o._at(s).units, s);
  }

  Dec operator *(Dec o) => Dec(units * o.units, scale + o.scale);

  bool get isWhole => units % BigInt.from(10).pow(scale) == BigInt.zero;

  double toDouble() => units.toDouble() / math.pow(10, scale);

  @override
  int compareTo(Dec o) {
    final s = math.max(scale, o.scale);
    return _at(s).units.compareTo(o._at(s).units);
  }

  /// Fixed number of decimals, e.g. format(2) -> "676.91".
  String format(int decimals) {
    final v = decimals >= scale
        ? _at(decimals).units
        : (units + BigInt.from(5) * BigInt.from(10).pow(scale - decimals - 1)) ~/
            BigInt.from(10).pow(scale - decimals);
    final neg = v.isNegative;
    var digits = v.abs().toString();
    if (decimals > 0) {
      digits = digits.padLeft(decimals + 1, '0');
      final cut = digits.length - decimals;
      digits = '${digits.substring(0, cut)}.${digits.substring(cut)}';
    }
    return neg ? '-$digits' : digits;
  }

  /// Short form: "32", "19.9", "0.42".
  String get short {
    if (isWhole) return format(0);
    var s = format(scale);
    while (s.endsWith('0')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  @override
  String toString() => short;
}

/// One OCR word with its box (in image pixels).
class OcrWord {
  const OcrWord(this.text, this.box);
  final String text;
  final Rect box;
}

/// A piece of a row between dashes, with a box covering it.
class Field {
  Field(this.text, this.box);
  String text;
  Rect box;
}

enum QtyUnit { pcs, kg }

class BillRow {
  BillRow({
    required this.name,
    required this.qtyText,
    required this.qty,
    required this.unit,
    required this.qtyBox,
    required this.amountText,
    required this.amount,
    required this.amountBox,
    required this.rowBox,
  });

  String name;
  String qtyText;
  Dec qty;
  QtyUnit unit;
  Rect qtyBox;
  String amountText; // as read, e.g. "16+16"
  Dec amount; // value used, e.g. 32
  Rect amountBox;
  Rect rowBox;
  bool edited = false;

  /// Amount text differs from its value (a sum like 16+16).
  bool get isExpression => amountText.contains(RegExp(r'[+x]'));
}

class BillTotals {
  BillTotals(this.pcs, this.kg, this.amount, this.count);
  final Dec pcs;
  final Dec kg;
  final Dec amount;
  final int count;

  String get qtyLabel {
    if (pcs.compareTo(Dec.zero) == 0 && kg.compareTo(Dec.zero) == 0) return '-';
    final parts = <String>[];
    if (pcs.compareTo(Dec.zero) > 0 || kg.compareTo(Dec.zero) == 0) {
      parts.add('${pcs.short} pcs');
    }
    if (kg.compareTo(Dec.zero) > 0) parts.add('${kg.format(3)} kg');
    return parts.join(' + ');
  }
}

BillTotals totalsOf(List<BillRow> rows) {
  var pcs = Dec.zero, kg = Dec.zero, amt = Dec.zero;
  for (final r in rows) {
    if (r.unit == QtyUnit.kg) {
      kg = kg + r.qty;
    } else {
      pcs = pcs + r.qty;
    }
    amt = amt + r.amount;
  }
  return BillTotals(pcs, kg, amt, rows.length);
}

// ---------------------------------------------------------------- cleaning

// Letters OCR often reads instead of digits in handwriting.
const _digitLookalikes = {
  'O': '0', 'o': '0', 'D': '0', 'Q': '0',
  'l': '1', 'I': '1', 'i': '1', '|': '1', '/': '1', '!': '1', 'L': '1',
  'Z': '2', 'z': '2',
  'S': '5', 's': '5',
  'b': '6', 'G': '6',
  'T': '7',
  'B': '8',
  'g': '9', 'q': '9',
  ',': '.',
  'X': 'x', '×': 'x', '*': 'x',
};

/// Normalise a field that should be a number or small sum.
/// Returns null if it does not look numeric enough.
String? cleanNumeric(String raw) {
  var s = raw.replaceAll(RegExp(r'\s+'), '');
  // drop leading/trailing punctuation left over from dashes
  s = s.replaceAll(RegExp(r'^[\-–—=~_:]+|[\-–—=~_:]+$'), '');
  if (s.isEmpty) return null;
  // Longer fields must be mostly real digits already, otherwise they are a
  // word (item name, "TOTAL"). 1-2 character fields may be all look-alikes
  // (a handwritten "1" is often read as "/" or "l").
  if (s.length > 2) {
    final digits = RegExp(r'\d').allMatches(s).length;
    if (digits == 0 || digits * 2 < s.replaceAll(RegExp(r'[.+]'), '').length) {
      return null;
    }
  }
  final b = StringBuffer();
  for (final ch in s.split('')) {
    b.write(_digitLookalikes[ch] ?? ch);
  }
  final out = b.toString();
  if (!RegExp(r'^[\d.]+([+x][\d.]+)*$').hasMatch(out)) return null;
  return out;
}

/// "16+16" -> 32, "2x10" -> 20, "22+22+22" -> 66, "19.90" -> 19.90.
Dec? evaluate(String expr) {
  var total = Dec.zero;
  for (final term in expr.split('+')) {
    Dec? product;
    for (final f in term.split('x')) {
      final d = Dec.tryParse(f);
      if (d == null) return null;
      product = product == null ? d : product * d;
    }
    if (product == null) return null;
    total = total + product;
  }
  return total;
}

// ---------------------------------------------------------------- grouping

/// Group words into rows by vertical position.
List<List<OcrWord>> groupRows(List<OcrWord> words) {
  if (words.isEmpty) return [];
  final heights = words.map((w) => w.box.height).toList()..sort();
  final medianH = heights[heights.length ~/ 2];
  final sorted = [...words]..sort((a, b) => a.box.center.dy.compareTo(b.box.center.dy));

  final rows = <List<OcrWord>>[];
  final rowY = <double>[];
  for (final w in sorted) {
    final y = w.box.center.dy;
    if (rows.isNotEmpty && (y - rowY.last).abs() < medianH * 0.6) {
      rows.last.add(w);
      // running average of the row's centre
      rowY[rowY.length - 1] = (rowY.last * (rows.last.length - 1) + y) / rows.last.length;
    } else {
      rows.add([w]);
      rowY.add(y);
    }
  }
  for (final r in rows) {
    r.sort((a, b) => a.box.left.compareTo(b.box.left));
  }
  return rows;
}

final _dash = RegExp(r'[\-–—=~_]+');

/// Split a row into fields at dashes. A word like "1-24" is cut in two; its
/// box is divided by character position.
List<Field> splitFields(List<OcrWord> row) {
  final fields = <Field>[];
  Field? current;
  void close() {
    if (current != null && current!.text.trim().isNotEmpty) fields.add(current!);
    current = null;
  }

  for (final w in row) {
    final t = w.text;
    final charW = t.isEmpty ? 0.0 : w.box.width / t.length;
    var pos = 0;
    for (final m in _dash.allMatches(t)) {
      if (m.start > pos) {
        _append(current ??= Field('', Rect.zero), t.substring(pos, m.start),
            _slice(w.box, pos, m.start, charW));
      }
      close();
      pos = m.end;
    }
    if (pos < t.length) {
      // a separate word after a gap: start a new field if the gap is large
      if (pos == 0 && current != null) {
        final gap = w.box.left - current!.box.right;
        if (gap > w.box.height * 1.2) close();
      }
      _append(current ??= Field('', Rect.zero), t.substring(pos),
          _slice(w.box, pos, t.length, charW));
    }
  }
  close();
  return fields;
}

Rect _slice(Rect r, int from, int to, double charW) =>
    Rect.fromLTRB(r.left + from * charW, r.top, r.left + to * charW, r.bottom);

void _append(Field f, String text, Rect box) {
  if (f.text.isEmpty) {
    f.text = text;
    f.box = box;
  } else {
    f.text = '${f.text} $text';
    f.box = f.box.expandToInclude(box);
  }
}

// ---------------------------------------------------------------- parsing

/// A quantity is a short number: "1", "10", ".420", "1.150".
bool _looksLikeQty(String clean) =>
    RegExp(r'^(\d{1,3}|\d{0,2}\.\d{1,3})$').hasMatch(clean);

/// An amount: a number up to 6 digits, or a small sum.
bool _looksLikeAmount(String clean) {
  final digits = RegExp(r'\d').allMatches(clean).length;
  return digits <= 9 && RegExp(r'^\d{0,6}(\.\d{1,2})?([+x]\d{1,6}(\.\d{1,2})?)*$').hasMatch(clean);
}

BillRow? parseRow(List<OcrWord> row) {
  final fields = splitFields(row);
  if (fields.length < 2) return null;

  // If the last two fields were written without a dash ("1 24") they may
  // have been joined into one field; split on the space.
  final work = [...fields];
  if (work.length >= 2) {
    final last = work.last;
    final parts = last.text.trim().split(RegExp(r'\s+'));
    if (parts.length == 2 && cleanNumeric(parts[0]) != null && cleanNumeric(parts[1]) != null) {
      final cut = last.box.left + last.box.width * parts[0].length / last.text.length;
      work.removeLast();
      work.add(Field(parts[0], Rect.fromLTRB(last.box.left, last.box.top, cut, last.box.bottom)));
      work.add(Field(parts[1], Rect.fromLTRB(cut, last.box.top, last.box.right, last.box.bottom)));
    }
  }
  if (work.length < 3) return null; // need name, qty, amount

  final amountField = work[work.length - 1];
  final qtyField = work[work.length - 2];
  final amountClean = cleanNumeric(amountField.text);
  final qtyClean = cleanNumeric(qtyField.text);
  if (amountClean == null || qtyClean == null) return null;
  if (!_looksLikeAmount(amountClean) || !_looksLikeQty(qtyClean)) return null;

  final amount = evaluate(amountClean);
  final qty = Dec.tryParse(qtyClean);
  if (amount == null || qty == null) return null;

  final nameFields = work.sublist(0, work.length - 2);
  final name = nameFields.map((f) => f.text.trim()).join(' ').trim();
  // a row with no item name is probably a total line or noise
  if (nameFields.isEmpty || name.isEmpty) return null;

  var rowBox = row.first.box;
  for (final w in row) {
    rowBox = rowBox.expandToInclude(w.box);
  }

  return BillRow(
    name: name,
    qtyText: qtyClean,
    qty: qty,
    unit: qtyClean.contains('.') ? QtyUnit.kg : QtyUnit.pcs,
    qtyBox: qtyField.box,
    amountText: amountClean,
    amount: amount,
    amountBox: amountField.box,
    rowBox: rowBox,
  );
}

/// All bill rows found in the OCR words, top to bottom.
/// If no "item - qty - amount" lines are found, falls back to plain numbers
/// (e.g. a column "20 / 30 / 40"): each number is an amount with no quantity.
List<BillRow> parseBill(List<OcrWord> words) {
  final grouped = groupRows(words);
  final rows = <BillRow>[];
  for (final r in grouped) {
    final row = parseRow(r);
    if (row != null) rows.add(row);
  }
  if (rows.isNotEmpty) return rows;
  return parseNumbersOnly(grouped);
}

/// One amount per line that holds just a number (or a sum like 16+16).
List<BillRow> parseNumbersOnly(List<List<OcrWord>> grouped) {
  final rows = <BillRow>[];
  for (final r in grouped) {
    final fields = splitFields(r);
    if (fields.length != 1) continue;
    final clean = cleanNumeric(fields.first.text);
    if (clean == null || !_looksLikeAmount(clean)) continue;
    final value = evaluate(clean);
    if (value == null) continue;
    rows.add(BillRow(
      name: '',
      qtyText: '',
      qty: Dec.zero,
      unit: QtyUnit.pcs,
      qtyBox: Rect.zero,
      amountText: clean,
      amount: value,
      amountBox: fields.first.box,
      rowBox: fields.first.box,
    ));
  }
  return rows;
}

/// Box around a set of rects (a column zone), or null if empty.
Rect? unionOf(Iterable<Rect> rects) {
  Rect? out;
  for (final r in rects) {
    out = out == null ? r : out.expandToInclude(r);
  }
  return out;
}
