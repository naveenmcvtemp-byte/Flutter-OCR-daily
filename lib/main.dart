import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'live_scan_page.dart';
import 'manual_page.dart';
import 'ocr_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Portrait only: keeps camera, OCR boxes and overlay lined up.
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const OcrDailyApp());
}

class OcrDailyApp extends StatelessWidget {
  const OcrDailyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OCR Daily',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      // Phone: live camera. Windows: no OCR yet, so the typing screen.
      home: ocrSupported ? const LiveScanPage() : const ManualPage(),
    );
  }
}
