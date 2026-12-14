// Checks the handwriting reader's steps with drawn test pictures: black
// blocks on white. A stand-in classifier: thin block = "1", wide block = "0".

import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:ocr_daily/bill_parser.dart';
import 'package:ocr_daily/columns.dart';
import 'package:ocr_daily/digit_reader.dart';

/// White picture w x h with black blocks [l, r) x [t, b).
GrayImage picture(int w, int h, List<(int, int, int, int)> blocks) {
  final d = Uint8List(w * h)..fillRange(0, w * h, 200);
  for (final (l, t, r, b) in blocks) {
    for (var y = t; y < b; y++) {
      for (var x = l; x < r; x++) {
        d[y * w + x] = 0;
      }
    }
  }
  return GrayImage(d, w, h);
}

(String, double) fake(Uint8List mask, int w, int h) => (w / h < 0.4 ? '1' : '0', 0.99);

const one = (200, 100, 212, 160); // "1" at x 200..212, y 100..160
const zero = (230, 100, 270, 160); // "0"

void main() {
  test('reads "10" written in a box', () {
    final img = picture(600, 400, [one, zero]);
    final words = readBox(img, const Rect.fromLTRB(150, 60, 350, 200), fake);
    expect(words.map((w) => w.text).toList(), ['10']);
    expect(words.single.value!.short, '10');
    expect(words.single.box.left, 200);
    expect(words.single.box.right, 270);
  });

  test('a small low blob is a decimal point', () {
    final img = picture(600, 400, [one, (222, 148, 232, 158), (240, 100, 280, 160)]);
    final words = readBox(img, const Rect.fromLTRB(150, 60, 350, 200), fake);
    expect(words.map((w) => w.text).toList(), ['1.0']);
    expect(words.single.value!.compareTo(Dec.tryParse('1')!), 0);
  });

  test('a dash separates two numbers', () {
    final img = picture(600, 400, [
      one, zero, //
      (290, 125, 320, 133), // dash
      (340, 100, 352, 160), (370, 100, 410, 160),
    ]);
    final words = readBox(img, const Rect.fromLTRB(150, 60, 450, 200), fake);
    expect(words.map((w) => w.text).toList(), ['10', '10']);
  });

  test('a number cut by the box edge is left out', () {
    final img = picture(600, 400, [one, zero]);
    expect(readBox(img, const Rect.fromLTRB(150, 60, 250, 200), fake), isEmpty);
  });

  test('an automatic box grows over the other lines of the column', () {
    final img = picture(400, 800, [
      for (var y = 100; y <= 340; y += 60) (155, y, 195, y + 30),
      (155, 700, 195, 730), // far away: another part of the page
    ]);
    final grown = growBox(img, const Rect.fromLTRB(140, 150, 210, 255));
    expect(grown.left, 140);
    expect(grown.right, 210);
    expect(grown.top, lessThan(100));
    expect(grown.top, greaterThan(60));
    expect(grown.bottom, greaterThan(370));
    expect(grown.bottom, lessThan(700));
  });

  test('sideways camera frames are read upright', () {
    // raw 3 x 2:  0 1 2 / 3 4 5
    final raw = Uint8List.fromList([0, 1, 2, 3, 4, 5]);
    final r90 = GrayImage(raw, 3, 2, rotation: 90);
    expect([r90.width, r90.height], [2, 3]);
    expect([r90.at(0, 0), r90.at(1, 0), r90.at(0, 2), r90.at(1, 2)], [3, 0, 5, 2]);
    final r180 = GrayImage(raw, 3, 2, rotation: 180);
    expect([r180.at(0, 0), r180.at(2, 1)], [5, 0]);
    final r270 = GrayImage(raw, 3, 2, rotation: 270);
    expect([r270.at(0, 0), r270.at(1, 0), r270.at(0, 2)], [2, 5, 0]);
  });

  test('merging: sure readings replace ML Kit, unsure ones are guesses', () {
    NumToken ml(String t, Rect r) => NumToken(t, Dec.tryParse(t)!, r, 0);
    final a = ml('30', const Rect.fromLTRB(300, 100, 350, 140));
    final b = ml('7', const Rect.fromLTRB(300, 170, 350, 210)); // misread 70
    final words = [
      [
        ReadWord('30', const Rect.fromLTRB(301, 101, 349, 139), 0.99),
        ReadWord('70', const Rect.fromLTRB(300, 170, 352, 210), 0.95),
        ReadWord('40', const Rect.fromLTRB(300, 240, 350, 280), 0.99), // ML Kit missed
        ReadWord('60', const Rect.fromLTRB(300, 310, 350, 350), 0.40), // unsure
      ]
    ];
    final out = mergeReadings([a, b], words, const []);
    final box = const Rect.fromLTRB(280, 80, 380, 380);
    final s = sumInside(box, out);
    expect(s.sum.short, '140'); // 30 + 70 + 40; the unsure 60 is not counted
    expect(out.where((t) => t.unsure).map((t) => t.text).toList(), ['60']);
    expect(questionsInside(box, const [], out), 1);
  });

  test('merging: what the user fixed is kept', () {
    final fixed = NumToken('25', Dec.tryParse('25')!, const Rect.fromLTRB(300, 100, 350, 140), 0)
      ..edited = true;
    final out = mergeReadings([
      fixed
    ], [
      [ReadWord('20', const Rect.fromLTRB(300, 100, 350, 140), 0.99)]
    ], const []);
    expect(out.map((t) => t.text).toList(), ['25']);
  });

  test('merging: a real word under the reading makes it a guess', () {
    final out = mergeReadings(const [], [
      [ReadWord('101', const Rect.fromLTRB(300, 100, 380, 140), 0.99)]
    ], [OcrWord('Total', const Rect.fromLTRB(300, 100, 380, 140))]);
    expect(out.single.unsure, isTrue);
  });
}
