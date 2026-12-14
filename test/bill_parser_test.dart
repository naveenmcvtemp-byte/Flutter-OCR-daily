// Checks the bill logic with OCR-like words (text + boxes), modelled on the
// handwritten pages in img/. Runs on GitHub before every build.

import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ocr_daily/bill_parser.dart';

/// Words on one line at height [y]. Each entry is (text, x); width ~ 25/char.
List<OcrWord> line(double y, List<(String, double)> words) => [
      for (final (t, x) in words)
        OcrWord(t, Rect.fromLTWH(x, y, 25.0 * t.length, 40)),
    ];

void main() {
  group('Dec', () {
    test('exact sums', () {
      final a = Dec.tryParse('0.1')!;
      final b = Dec.tryParse('0.2')!;
      expect((a + b).format(2), '0.30');
      expect(Dec.tryParse('.420')!.short, '0.42');
      expect(Dec.tryParse('19.90')!.format(2), '19.90');
    });
    test('rounding', () {
      expect(Dec.tryParse('2.345')!.format(2), '2.35');
    });
  });

  group('evaluate', () {
    test('plain and sums', () {
      expect(evaluate('24')!.short, '24');
      expect(evaluate('16+16')!.short, '32');
      expect(evaluate('22+22+22')!.short, '66');
      expect(evaluate('2x10')!.short, '20');
      expect(evaluate('42x2')!.short, '84');
      expect(evaluate('19.90')!.format(2), '19.90');
    });
  });

  group('cleanNumeric', () {
    test('look-alike letters in short fields', () {
      expect(cleanNumeric('/'), '1');
      expect(cleanNumeric('l'), '1');
      expect(cleanNumeric('2O'), '20');
      expect(cleanNumeric('16+16'), '16+16');
      expect(cleanNumeric('2X10'), '2x10');
      expect(cleanNumeric('- 30'), '30');
    });
    test('words are not numbers', () {
      expect(cleanNumeric('onion'), isNull);
      expect(cleanNumeric('TOTAL'), isNull);
      expect(cleanNumeric('Battery'), isNull);
    });
  });

  group('parseBill', () {
    test('handwritten bill rows', () {
      final words = [
        // ZP250 - 1 - 24
        ...line(100, [('ZP250', 50), ('-', 220), ('1', 300), ('-', 380), ('24', 450)]),
        // 8904083303039 -1 -39  (dashes stuck to numbers)
        ...line(170, [('8904083303039', 50), ('-1', 400), ('-39', 470)]),
        // orang - .420 - 46.20  (kg)
        ...line(240, [('orang', 50), ('-', 200), ('.420', 270), ('-', 390), ('46.20', 440)]),
        // SPC50 - 2 -16+16
        ...line(310, [('SPC50', 50), ('-', 250), ('2', 300), ('-16+16', 400)]),
        // RE68 = 10 -2x10
        ...line(380, [('RE68', 50), ('=', 250), ('10', 300), ('-2x10', 400)]),
        // PLAS2 - l - 14  ("1" read as "l")
        ...line(450, [('PLAS2', 50), ('-', 250), ('l', 300), ('-', 350), ('14', 420)]),
        // Nippo Battery - 2 - 40
        ...line(520, [('Nippo', 50), ('Battery', 190), ('-', 400), ('2', 450), ('-', 490), ('40', 540)]),
        // headings and the written total are not items
        ...line(600, [('RATE', 50), ('PARTICULARS', 200), ('QTY', 520), ('AMOUNT', 620)]),
        ...line(680, [('1176.91', 420)]),
      ];

      final rows = parseBill(words);
      expect(rows.map((r) => r.name).toList(),
          ['ZP250', '8904083303039', 'orang', 'SPC50', 'RE68', 'PLAS2', 'Nippo Battery']);
      expect(rows.map((r) => r.amount.short).toList(),
          ['24', '39', '46.2', '32', '20', '14', '40']);
      expect(rows[2].unit, QtyUnit.kg);
      expect(rows[0].unit, QtyUnit.pcs);
      expect(rows[3].isExpression, isTrue);
      expect(rows[5].qty.short, '1');

      final t = totalsOf(rows);
      expect(t.pcs.short, '17'); // 1+1+2+10+1+2 (orang is kg)
      expect(t.kg.format(3), '0.420');
      expect(t.amount.format(2), '215.20');
      expect(t.qtyLabel, '17 pcs + 0.420 kg');
    });

    test('words slightly out of line still form one row', () {
      final words = [
        OcrWord('onion', const Rect.fromLTWH(50, 100, 125, 40)),
        OcrWord('-', const Rect.fromLTWH(220, 108, 20, 10)),
        OcrWord('1.150', const Rect.fromLTWH(280, 112, 125, 40)),
        OcrWord('-', const Rect.fromLTWH(430, 118, 20, 10)),
        OcrWord('56.35', const Rect.fromLTWH(480, 120, 125, 40)),
      ];
      final rows = parseBill(words);
      expect(rows.length, 1);
      expect(rows.first.qty.format(3), '1.150');
      expect(rows.first.unit, QtyUnit.kg);
      expect(rows.first.amount.format(2), '56.35');
    });

    test('a column of plain numbers is added up (20 / 30 / 40)', () {
      final words = [
        ...line(100, [('20', 300)]),
        ...line(170, [('30', 300)]),
        ...line(240, [('4o', 300)]), // handwritten 0 read as "o"
      ];
      final rows = parseBill(words);
      expect(rows.length, 3);
      final t = totalsOf(rows);
      expect(t.amount.format(2), '90.00');
      expect(t.qtyLabel, '-');
      expect(rows.first.qtyBox, Rect.zero);
    });

    test('plain numbers are ignored when real item lines exist', () {
      final words = [
        ...line(100, [('ZP30', 50), ('-', 200), ('3', 260), ('-', 320), ('30', 380)]),
        ...line(300, [('1176.91', 380)]),
      ];
      final rows = parseBill(words);
      expect(rows.length, 1);
      expect(rows.single.name, 'ZP30');
    });

    test('qty and amount boxes sit over their text', () {
      final rows = parseBill(
          line(100, [('ZP30', 50), ('-', 200), ('3', 260), ('-', 320), ('30', 380)]));
      expect(rows.single.qtyBox.left, 260);
      expect(rows.single.amountBox.left, 380);
    });
  });
}
