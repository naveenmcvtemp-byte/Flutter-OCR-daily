// Pure logic, no Flutter UI: find numbers in text and add/subtract them.
// Math is done with whole numbers (BigInt), so 0.1 + 0.2 gives exactly 0.3.

class NumberItem {
  NumberItem(this.text, {this.include = true, this.subtract = false});

  /// The number as found in the text, commas removed. e.g. "1250.50", "-20".
  final String text;

  /// Use this number in the total?
  bool include;

  /// true = subtract it, false = add it.
  bool subtract;
}

// A "-" counts as a minus sign only when it is not right after a letter or
// digit, so "2026-12-14" gives 2026, 12, 14 (not -12, -14).
final RegExp _numberPattern =
    RegExp(r'(?:(?<![\w.])-)?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?');

/// All numbers found in [text], in order.
List<String> extractNumbers(String text) {
  return _numberPattern
      .allMatches(text)
      .map((m) => m.group(0)!.replaceAll(',', ''))
      .toList();
}

/// Total of the included items (each added or subtracted), as text.
String sumNumbers(List<NumberItem> items) {
  final used = items.where((i) => i.include).toList();

  var decimals = 0;
  for (final item in used) {
    final d = _decimalsOf(item.text);
    if (d > decimals) decimals = d;
  }

  var total = BigInt.zero;
  for (final item in used) {
    final value = _toScaled(item.text, decimals);
    total = item.subtract ? total - value : total + value;
  }
  return _formatScaled(total, decimals);
}

int _decimalsOf(String s) {
  final dot = s.indexOf('.');
  return dot < 0 ? 0 : s.length - dot - 1;
}

// "12.5" with 2 decimals -> 1250
BigInt _toScaled(String s, int decimals) {
  final negative = s.startsWith('-');
  final body = negative ? s.substring(1) : s;
  final parts = body.split('.');
  final fraction = (parts.length > 1 ? parts[1] : '').padRight(decimals, '0');
  final value = BigInt.parse(parts[0] + fraction);
  return negative ? -value : value;
}

// 1250 with 2 decimals -> "12.50"
String _formatScaled(BigInt value, int decimals) {
  final negative = value.isNegative;
  var digits = value.abs().toString();
  if (decimals > 0) {
    digits = digits.padLeft(decimals + 1, '0');
    final cut = digits.length - decimals;
    digits = '${digits.substring(0, cut)}.${digits.substring(cut)}';
  }
  return negative ? '-$digits' : digits;
}
