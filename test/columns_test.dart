// Checks column detection and box sums with OCR-like words (text + boxes).

import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ocr_daily/bill_parser.dart';
import 'package:ocr_daily/columns.dart';

/// Words on one line at height [y]. Each entry is (text, x); width = 25/char.
List<OcrWord> line(double y, List<(String, double)> words) => [
      for (final (t, x) in words)
        OcrWord(t, Rect.fromLTWH(x, y, 25.0 * t.length, 40)),
    ];

/// A small handwritten-style bill: name - qty - amount, plus the written
/// total under the amount column.
List<OcrWord> billWords() => [
      ...line(100, [('ZP250', 50), ('-', 200), ('1', 420), ('-', 470), ('24', 520)]),
      ...line(170, [('8904083303039', 50), ('-1', 395), ('-39', 495)]),
      ...line(240, [('orang', 50), ('-', 200), ('.420', 400), ('-', 505), ('46.20', 540)]),
      ...line(310, [('SPC50', 50), ('-', 200), ('2', 420), ('-16+16', 495)]),
      ...line(380, [('Fhd100', 50), ('-', 200), ('1', 420), ('-', 470), ('7', 520)]),
      ...line(600, [('1176.91', 520)]),
    ];

void main() {
  test('finds a Qty column and an Amount column', () {
    final tokens = findNumbers(billWords());
    final boxes = detectColumns(tokens);
    expect(boxes.length, 2);
    expect(boxLabels(boxes), ['Qty', 'Amount']);

    final qty = sumInside(boxes[0], tokens);
    expect(qty.count, 5);
    expect(describeBox('Qty', qty), 'Qty: 5 pcs + 0.420 kg (5)');

    // the auto Amount box also takes the written total under the column...
    final amount = sumInside(boxes[1], tokens);
    expect(amount.count, 6);
    expect(amount.sum.format(2), '1325.11');

    // ...until the user drags its bottom edge up above it
    final shrunk = Rect.fromLTRB(boxes[1].left, boxes[1].top, boxes[1].right, 500);
    final fixed = sumInside(shrunk, tokens);
    expect(fixed.count, 5);
    expect(fixed.sum.format(2), '148.20'); // 24 + 39 + 46.20 + 32 + 7
    expect(describeBox('Amount', fixed), 'Amount: Rs. 148.20 (5)');
  });

  test('item names and barcodes are not counted', () {
    final tokens = findNumbers(billWords());
    final texts = tokens.map((t) => t.text).toList();
    expect(texts.contains('8904083303039'), isFalse);
    expect(texts.contains('250'), isFalse);
    expect(findNumbers(line(100, [('9739357488', 50)])), isEmpty); // phone
  });

  test('a barcode printed in groups is not counted (seen on the phone)', () {
    // one word with spaces, as ML Kit gives it
    expect(findNumbers(line(100, [('890 8000 4334', 50)])), isEmpty);
    // separate pieces: the long one marks the row as a barcode row
    final tokens = findNumbers(line(100, [('13303039', 50), ('4334', 500), ('2', 800)]));
    expect(tokens.map((t) => t.text).toList(), ['2']);
  });

  test('guesses are not counted until confirmed', () {
    final tokens = findNumbers([...line(100, [('20', 300)]), ...line(170, [('30', 300)])]);
    final box = detectColumns(tokens).single;
    tokens[1].unsure = true;
    expect(sumInside(box, tokens).sum.short, '20');
    expect(questionsInside(box, const [], tokens), 1);
    tokens[1].unsure = false;
    expect(sumInside(box, tokens).sum.short, '50');
  });

  test('a plain list of numbers gets one Total box', () {
    final words = [
      ...line(100, [('20', 300)]),
      ...line(170, [('30', 300)]),
      ...line(240, [('4o', 300)]), // handwritten 0 read as "o"
    ];
    final tokens = findNumbers(words);
    final boxes = detectColumns(tokens);
    expect(boxes.length, 1);
    expect(boxLabels(boxes), ['Total']);
    expect(describeBox('Total', sumInside(boxes.single, tokens)), 'Total: Rs. 90.00 (3)');
  });

  test('removed numbers are not counted; fixed ones use the new value', () {
    final words = [
      ...line(100, [('20', 300)]),
      ...line(170, [('30', 300)]),
      ...line(240, [('40', 300)]),
    ];
    final tokens = findNumbers(words);
    final box = detectColumns(tokens).single;
    tokens[0].removed = true;
    tokens[1]
      ..text = '35'
      ..value = Dec.tryParse('35')!;
    expect(sumInside(box, tokens).sum.short, '75');
  });

  test('words in a box that were not read as numbers are flagged', () {
    final words = [
      ...line(100, [('ao', 300)]), // a handwritten 20 read as letters
      ...line(170, [('30', 300)]),
      ...line(240, [('40', 300)]),
      ...line(310, [('-', 300)]), // a stray dash is not flagged
    ];
    final tokens = findNumbers(words);
    expect(tokens.length, 2);
    final box = const Rect.fromLTRB(280, 80, 380, 360);
    final unread = unreadInside(box, words, tokens);
    expect(unread.map((w) => w.text).toList(), ['ao']);
    expect(describeBox('Total', sumInside(box, tokens), unread.length),
        'Total: Rs. 70.00 (2) · 1 ?');
  });

  test('labels for three boxes, left to right', () {
    final boxes = [
      const Rect.fromLTWH(500, 0, 50, 100),
      const Rect.fromLTWH(100, 0, 50, 100),
      const Rect.fromLTWH(300, 0, 50, 100),
    ];
    expect(boxLabels(boxes), ['Amount', 'Column 1', 'Qty']);
  });
}
