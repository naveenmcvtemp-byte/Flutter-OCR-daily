// Loads the handwritten-digit model shipped inside the app
// (assets/models/digits.bin, trained on GitHub by tools/train_digits.py).

import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'digit_model.dart';

Future<Float32List>? _weights;

/// The model's weights (loaded once). Throws if the file is missing or wrong.
Future<Float32List> loadDigitWeights() {
  return _weights ??= () async {
    try {
      final data = await rootBundle.load('assets/models/digits.bin');
      final w = weightsFromBytes(data);
      DigitModel(w); // checks the size
      return w;
    } catch (e) {
      _weights = null; // try again next time
      rethrow;
    }
  }();
}
