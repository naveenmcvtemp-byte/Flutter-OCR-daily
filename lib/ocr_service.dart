// OCR with Google ML Kit: runs on the phone, no internet needed.
// Android and iOS only; on Windows the app falls back to typing text.

import 'dart:ui' show Size;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'bill_parser.dart';
import 'columns.dart';
import 'digit_reader.dart';

bool get ocrSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Every word ML Kit found, with its box.
List<OcrWord> wordsOf(RecognizedText text) => [
      for (final block in text.blocks)
        for (final line in block.lines)
          for (final e in line.elements) OcrWord(e.text, e.boundingBox),
    ];

/// Result of reading one image.
class OcrResult {
  OcrResult(this.words, this.tokens, this.imageSize, {this.gray});
  final List<OcrWord> words;

  /// Numbers found (with boxes), ready to be counted inside column boxes.
  final List<NumToken> tokens;

  /// Size of the upright image the boxes refer to.
  final Size imageSize;

  /// Grey camera frame for the handwriting model (Android frames only).
  final GrayImage? gray;
}

class BillReader {
  final _recognizer = TextRecognizer(script: TextRecognitionScript.latin);

  Future<OcrResult> readFile(String path, Size imageSize) async {
    final text = await _recognizer.processImage(InputImage.fromFilePath(path));
    final words = wordsOf(text);
    return OcrResult(words, findNumbers(words), imageSize);
  }

  /// Read one live camera frame (Android: NV21, iOS: BGRA).
  Future<OcrResult?> readFrame(
      CameraImage image, CameraDescription camera, DeviceOrientation device) async {
    final degrees = _rotationDegrees(camera, device);
    final rotation =
        degrees == null ? null : InputImageRotationValue.fromRawValue(degrees);
    if (degrees == null || rotation == null || image.planes.length != 1) return null;
    final format = defaultTargetPlatform == TargetPlatform.android
        ? InputImageFormat.nv21
        : InputImageFormat.bgra8888;
    final plane = image.planes.first;
    final input = InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
    final text = await _recognizer.processImage(input);
    final words = wordsOf(text);
    final sideways = rotation == InputImageRotation.rotation90deg ||
        rotation == InputImageRotation.rotation270deg;
    final upright = sideways
        ? Size(image.height.toDouble(), image.width.toDouble())
        : Size(image.width.toDouble(), image.height.toDouble());
    // NV21 starts with the brightness (Y) rows: that is a grey picture
    GrayImage? gray;
    final stride = plane.bytesPerRow;
    if (format == InputImageFormat.nv21 &&
        stride >= image.width &&
        plane.bytes.length >= stride * image.height) {
      gray = GrayImage(plane.bytes.sublist(0, stride * image.height), image.width,
          image.height,
          rotation: degrees, rowStride: stride);
    }
    return OcrResult(words, findNumbers(words), upright, gray: gray);
  }

  Future<void> close() => _recognizer.close();
}

const _deviceDegrees = {
  DeviceOrientation.portraitUp: 0,
  DeviceOrientation.landscapeLeft: 90,
  DeviceOrientation.portraitDown: 180,
  DeviceOrientation.landscapeRight: 270,
};

/// Degrees the camera frame must be turned to be upright.
int? _rotationDegrees(CameraDescription camera, DeviceOrientation device) {
  final sensor = camera.sensorOrientation;
  if (defaultTargetPlatform == TargetPlatform.iOS) return sensor;
  final d = _deviceDegrees[device];
  if (d == null) return null;
  return camera.lensDirection == CameraLensDirection.front
      ? (sensor + d) % 360
      : (sensor - d + 360) % 360;
}
