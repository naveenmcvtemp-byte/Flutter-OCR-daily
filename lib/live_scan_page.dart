// Live camera. The app proposes a box around each vertical column of numbers
// and adds up what is inside. Drag/resize a box with a finger: from then on
// your boxes stay put on the screen and keep counting what is under them.
// "Auto" goes back to automatic boxes. Inside the boxes the app's own
// handwriting model reads the numbers too (each frame, in the background).
// The round button takes a photo, saves it with boxes + totals, and opens it
// for checking/fixing.

import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'bill_painter.dart';
import 'column_editor.dart';
import 'columns.dart';
import 'digit_reader.dart';
import 'digit_service.dart';
import 'manual_page.dart';
import 'ocr_service.dart';
import 'result_page.dart';

class LiveScanPage extends StatefulWidget {
  const LiveScanPage({super.key});

  @override
  State<LiveScanPage> createState() => _LiveScanPageState();
}

class _LiveScanPageState extends State<LiveScanPage> with WidgetsBindingObserver {
  CameraController? _controller;
  final _reader = BillReader();
  bool _frameBusy = false; // a frame is being read; skip new ones
  bool _capturing = false;
  bool _paused = false; // another screen is open
  String? _error; // camera could not start
  String? _readError; // last OCR failure, shown on screen
  int _frames = 0;
  OcrResult? _result;
  List<NumToken> _tokens = []; // ML Kit + handwriting model
  List<Rect> _autoBoxes = [];
  List<Rect>? _userBoxes; // null = automatic boxes
  Float32List? _weights; // handwriting model
  String? _modelError;

  List<Rect> get _boxes => _userBoxes ?? _autoBoxes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startCamera();
    loadDigitWeights().then((w) {
      if (mounted) setState(() => _weights = w);
    }, onError: (Object e) {
      if (mounted) setState(() => _modelError = 'Handwriting model not available: $e');
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    _reader.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _controller;
    if (state == AppLifecycleState.inactive) {
      _controller = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed && c == null) {
      _startCamera();
    }
  }

  Future<void> _startCamera() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw 'No camera found';
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final c = CameraController(
        back,
        ResolutionPreset.veryHigh, // ~1080p: sharp enough for handwriting
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.android
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await c.initialize();
      await c.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _controller = c;
        _error = null;
      });
      await _startStream();
    } catch (e) {
      if (mounted) setState(() => _error = 'Camera error: $e');
    }
  }

  Future<void> _startStream() async {
    final c = _controller;
    if (c == null || _paused || c.value.isStreamingImages) return;
    await c.startImageStream(_onFrame);
  }

  Future<void> _stopStream() async {
    final c = _controller;
    if (c == null || !c.value.isStreamingImages) return;
    await c.stopImageStream();
  }

  Future<void> _onFrame(CameraImage image) async {
    final c = _controller;
    if (_frameBusy || c == null || !mounted) return;
    _frameBusy = true;
    try {
      final r = await _reader.readFrame(image, c.description, DeviceOrientation.portraitUp);
      var tokens = r?.tokens ?? <NumToken>[];
      var autoBoxes = r == null ? <Rect>[] : detectColumns(r.tokens);
      final gray = r?.gray;
      final weights = _weights;
      final user = _userBoxes;
      final boxes = user ?? autoBoxes;
      if (r != null && gray != null && weights != null && boxes.isNotEmpty) {
        final out = await compute(readColumns,
            ReadJob(gray, 1.0, boxes, List.filled(boxes.length, user == null), weights));
        tokens = mergeReadings(r.tokens, out.words, r.words);
        if (user == null) autoBoxes = out.boxes;
      }
      if (mounted) {
        setState(() {
          _frames++;
          if (r != null) {
            _result = r;
            _tokens = tokens;
            _autoBoxes = autoBoxes;
            _readError = null;
          } else {
            _readError = 'Camera frame format not supported';
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _readError = 'Reading failed: $e');
    } finally {
      _frameBusy = false;
    }
  }

  /// Pause the camera stream while [page] is open.
  Future<void> _open(Widget page) async {
    _paused = true;
    await _stopStream();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _paused = false;
    if (mounted) await _startStream();
  }

  Future<void> _capture() async {
    final c = _controller;
    if (c == null || _capturing) return;
    setState(() => _capturing = true);
    // your boxes go to the photo screen (automatic ones are re-found there)
    final frame = _result?.imageSize;
    final boxes = _userBoxes;
    try {
      _paused = true;
      await _stopStream();
      final file = await c.takePicture();
      if (!mounted) return;
      setState(() => _capturing = false);
      await _open(ResultPage(
        imagePath: file.path,
        autoSave: true,
        liveBoxes: boxes,
        liveFrameSize: frame,
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Capture failed: $e')));
      }
    } finally {
      _paused = false;
      if (mounted) {
        setState(() => _capturing = false);
        await _startStream();
      }
    }
  }

  Future<void> _pickFromGallery() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null || !mounted) return;
    await _open(ResultPage(imagePath: file.path));
  }

  void _addBox() {
    final r = _result;
    if (r == null) return;
    setState(() => _userBoxes = [..._boxes, newBoxFor(r.imageSize)]);
  }

  /// One line under the preview: what the reader sees, or why it fails.
  Widget _statusLine() {
    final r = _result;
    final String text;
    Color color = Colors.white70;
    final err = _readError ?? _modelError;
    if (err != null) {
      text = err;
      color = Colors.redAccent;
    } else if (_frames == 0) {
      text = 'Starting the reader…';
    } else if (r == null || r.words.isEmpty) {
      text = 'No text seen yet: hold the page closer and steady';
    } else {
      final model = _weights == null
          ? 'model loading'
          : r.gray == null
              ? 'model off (frame)'
              : 'model on';
      text = 'Words: ${r.words.length}   Numbers: ${_tokens.where((t) => !t.unsure).length}   '
          'Boxes: ${_boxes.length} (${_userBoxes == null ? 'auto' : 'yours'})   $model';
    }
    return Container(
      width: double.infinity,
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Text(text,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color, fontSize: 13)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    final r = _result;
    final err = _error;
    Widget body;
    if (err != null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(err, style: const TextStyle(color: Colors.white)),
        ),
      );
    } else if (c == null || !c.value.isInitialized) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final boxes = _boxes;
      body = Center(
        child: AspectRatio(
          aspectRatio: 1 / c.value.aspectRatio, // portrait
          child: Stack(
            fit: StackFit.expand,
            children: [
              CameraPreview(c),
              if (r != null)
                CustomPaint(
                  painter: ColumnsPainter(
                    imageSize: r.imageSize,
                    boxes: boxes,
                    tokens: _tokens,
                    words: r.words,
                    cover: true,
                  ),
                ),
              if (r != null)
                ColumnEditor(
                  imageSize: r.imageSize,
                  boxes: boxes,
                  cover: true,
                  onChanged: (b) => setState(() => _userBoxes = b),
                ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('OCR Daily'),
        actions: [
          IconButton(
            tooltip: 'Automatic boxes',
            icon: Icon(Icons.auto_fix_high,
                color: _userBoxes == null ? Colors.teal : null),
            onPressed: () => setState(() => _userBoxes = null),
          ),
          IconButton(
            tooltip: 'Add a box',
            icon: const Icon(Icons.add_box_outlined),
            onPressed: _addBox,
          ),
          IconButton(
            tooltip: 'Type text instead',
            icon: const Icon(Icons.keyboard),
            onPressed: () => _open(const ManualPage()),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(child: body),
          _statusLine(),
          Container(
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  tooltip: 'Open a photo',
                  iconSize: 32,
                  color: Colors.white,
                  icon: const Icon(Icons.photo_library),
                  onPressed: _pickFromGallery,
                ),
                GestureDetector(
                  onTap: _capture,
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 5),
                      color: _capturing ? Colors.grey : Colors.white24,
                    ),
                    child: _capturing
                        ? const Padding(
                            padding: EdgeInsets.all(20),
                            child: CircularProgressIndicator(color: Colors.white),
                          )
                        : const Icon(Icons.camera, color: Colors.white, size: 36),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
