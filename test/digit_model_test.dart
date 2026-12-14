// The Dart network must give the same answers as the Python trainer.
// Uses files made by tools/train_digits.py on GitHub (copied by the workflow):
//   assets/models/digits.bin, test/fixtures/digit_samples.json

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ocr_daily/digit_model.dart';

void main() {
  final weightsFile = File('assets/models/digits.bin');
  final samplesFile = File('test/fixtures/digit_samples.json');
  final have = weightsFile.existsSync() && samplesFile.existsSync();
  final onCi = Platform.environment['CI'] != null;

  test('model files are there on GitHub', () {
    if (onCi) expect(have, isTrue, reason: 'model files were not copied');
  });

  test('same input and same answers as the Python trainer', () {
    if (!have) return; // laptop without the trained model
    final bytes = weightsFile.readAsBytesSync();
    final model = DigitModel(weightsFromBytes(ByteData.sublistView(bytes)));
    final json = jsonDecode(samplesFile.readAsStringSync()) as Map<String, dynamic>;
    expect(json['labels'], digitLabels);
    final samples = (json['samples'] as List).cast<Map<String, dynamic>>();
    expect(samples, isNotEmpty);

    var inputSame = 0, answerSame = 0, correct = 0;
    for (final s in samples) {
      final rows = (s['mask'] as List).cast<String>();
      final h = rows.length, w = rows.first.length;
      final mask = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          mask[y * w + x] = rows[y].codeUnitAt(x) == 0x31 ? 1 : 0;
        }
      }
      final input = toMnist(mask, w, h);
      final want = (s['input'] as List).cast<num>();
      var maxDiff = 0.0;
      for (var i = 0; i < 784; i++) {
        final d = (input[i] - want[i]).abs();
        if (d > maxDiff) maxDiff = d;
      }
      if (maxDiff < 1e-4) inputSame++;

      final probs = (s['probs'] as List).cast<num>();
      var pyBest = 0;
      for (var i = 1; i < probs.length; i++) {
        if (probs[i] > probs[pyBest]) pyBest = i;
      }
      final (label, _) = model.classify(mask, w, h);
      if (label == digitLabels[pyBest]) answerSame++;
      if (label == digitLabels[s['label'] as int]) correct++;
    }
    final n = samples.length;
    expect(inputSame, greaterThanOrEqualTo((n * 0.9).ceil()), reason: 'input differs');
    expect(answerSame, greaterThanOrEqualTo((n * 0.95).floor()), reason: 'answers differ');
    expect(correct, greaterThanOrEqualTo((n * 0.8).floor()), reason: 'too many wrong');
  });

  test('wrong weight count is refused', () {
    expect(() => DigitModel(Float32List(10)), throwsArgumentError);
  });
}
