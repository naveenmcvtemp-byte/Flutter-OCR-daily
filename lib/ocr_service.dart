// OCR: take a photo (or pick one) and read the text in it.
// Uses Google ML Kit, which works on Android and iOS only.
// On Windows the app still runs; you type or paste the text instead.

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

bool get ocrSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Returns the text found in the image, or null if the user cancelled.
Future<String?> scanText({required bool fromCamera}) async {
  final file = await ImagePicker().pickImage(
    source: fromCamera ? ImageSource.camera : ImageSource.gallery,
  );
  if (file == null) return null;

  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final result =
        await recognizer.processImage(InputImage.fromFilePath(file.path));
    return result.text;
  } finally {
    await recognizer.close();
  }
}
