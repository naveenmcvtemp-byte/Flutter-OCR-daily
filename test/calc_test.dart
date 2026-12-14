// Checks the add/subtract logic. Runs on GitHub Actions before every build.

import 'package:flutter_test/flutter_test.dart';
import 'package:ocr_daily/calc.dart';

void main() {
  test('finds numbers, including commas, decimals and minus signs', () {
    expect(
      extractNumbers('Rice 1,250.50 Dal 80 date 2026-12-14 refund -20'),
      ['1250.50', '80', '2026', '12', '14', '-20'],
    );
  });

  test('adds and subtracts exactly', () {
    final items = [
      NumberItem('10.5'),
      NumberItem('0.25'),
      NumberItem('3', subtract: true),
    ];
    expect(sumNumbers(items), '7.75');
  });

  test('no floating-point error', () {
    expect(sumNumbers([NumberItem('0.1'), NumberItem('0.2')]), '0.3');
  });

  test('unticked numbers are left out', () {
    final items = [NumberItem('100'), NumberItem('40', include: false)];
    expect(sumNumbers(items), '100');
  });

  test('negative result', () {
    final items = [NumberItem('5'), NumberItem('12.5', subtract: true)];
    expect(sumNumbers(items), '-7.5');
  });
}
