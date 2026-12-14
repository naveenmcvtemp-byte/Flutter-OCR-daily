// One photo, read at full quality. Column boxes (yours from the camera, or
// found automatically) with the sum of what is inside each. Inside the boxes
// the handwriting model reads the numbers too (after ML Kit), and again
// whenever a box is moved.
//   drag / resize / long-press a box, + adds a box, Auto re-finds them,
//   tap a number to fix or remove it, Save writes the picture to the gallery.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';

import 'bill_painter.dart';
import 'bill_parser.dart';
import 'column_editor.dart';
import 'columns.dart';
import 'digit_reader.dart';
import 'digit_service.dart';
import 'ocr_service.dart';

class ResultPage extends StatefulWidget {
  const ResultPage({
    super.key,
    required this.imagePath,
    this.autoSave = false,
    this.liveBoxes,
    this.liveFrameSize,
  });

  final String imagePath;

  /// Save to the gallery as soon as it has been read (camera button).
  final bool autoSave;

  /// Boxes the user set on the live camera, in live-frame pixels.
  final List<Rect>? liveBoxes;
  final Size? liveFrameSize;

  @override
  State<ResultPage> createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage> {
  final _reader = BillReader();
  ui.Image? _image;
  List<NumToken> _tokens = [];
  List<NumToken> _mlTokens = []; // what ML Kit read
  List<OcrWord> _words = [];
  List<Rect> _boxes = [];
  String? _error;
  bool _saving = false;
  GrayImage? _gray; // smaller grey copy for the handwriting model
  double _grayScale = 1;
  Float32List? _weights;
  bool _modelBusy = false;
  bool _modelAgain = false; // boxes changed while the model was reading
  String? _modelNote; // model status / error, shown under the sums

  Size get _imageSize => Size(_image!.width.toDouble(), _image!.height.toDouble());

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reader.close();
    super.dispose();
  }

  /// Live boxes scaled to the photo, if the photo has the same shape as the
  /// live frame (otherwise they would not line up: find boxes again).
  List<Rect>? _boxesFromLive(Size photo) {
    final boxes = widget.liveBoxes;
    final frame = widget.liveFrameSize;
    if (boxes == null || frame == null) return null;
    final sameShape =
        ((photo.width / photo.height) - (frame.width / frame.height)).abs() < 0.03;
    if (!sameShape) return null;
    final sx = photo.width / frame.width;
    final sy = photo.height / frame.height;
    return [
      for (final b in boxes)
        Rect.fromLTRB(b.left * sx, b.top * sy, b.right * sx, b.bottom * sy)
    ];
  }

  Future<void> _load() async {
    try {
      final bytes = await File(widget.imagePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      final size = Size(image.width.toDouble(), image.height.toDouble());
      final result = await _reader.readFile(widget.imagePath, size);
      if (!mounted) return;
      final live = _boxesFromLive(size);
      setState(() {
        _image = image;
        _tokens = result.tokens;
        _mlTokens = result.tokens;
        _words = result.words;
        _boxes = live ?? detectColumns(result.tokens);
      });
      await _prepareModel(image);
      await _readWithModel(grow: live == null);
      if (widget.autoSave) await _save();
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not read the image: $e');
    }
  }

  /// Grey copy of the photo (longest side up to 2000 px) + the model.
  Future<void> _prepareModel(ui.Image image) async {
    try {
      setState(() => _modelNote = 'Reading handwriting…');
      _weights = await loadDigitWeights();
      final scale = math.min(1.0, 2000 / math.max(image.width, image.height));
      final w = math.max(1, (image.width * scale).round());
      final h = math.max(1, (image.height * scale).round());
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(image, Offset.zero & _imageSize,
          Offset.zero & Size(w.toDouble(), h.toDouble()),
          Paint()..filterQuality = FilterQuality.medium);
      final small = await recorder.endRecording().toImage(w, h);
      final rgba = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
      final bytes = rgba!.buffer.asUint8List();
      _gray = GrayImage.fromRgba(bytes, w, h);
      _grayScale = w / image.width;
    } catch (e) {
      if (mounted) setState(() => _modelNote = 'Handwriting model not available: $e');
    }
  }

  /// Read every box with the handwriting model and merge with ML Kit.
  /// [grow]: automatic boxes may get longer to take in more lines.
  Future<void> _readWithModel({bool grow = false}) async {
    final gray = _gray;
    final weights = _weights;
    if (gray == null || weights == null) return;
    if (_modelBusy) {
      _modelAgain = true;
      return;
    }
    _modelBusy = true;
    try {
      final boxes = [..._boxes];
      final out = await compute(readColumns,
          ReadJob(gray, _grayScale, boxes, List.filled(boxes.length, grow), weights));
      if (!mounted) return;
      // numbers the user fixed/removed/added stay; ML Kit numbers under them go
      final kept = _tokens.where((t) => t.edited || t.removed).toList();
      final base = <NumToken>{
        for (final t in _mlTokens)
          if (!kept.any((k) => k.fromReader && k != t && k.box.overlaps(t.box))) t,
        ...kept,
      }.toList();
      final sameBoxes = boxes.length == _boxes.length &&
          List.generate(boxes.length, (i) => boxes[i] == _boxes[i]).every((x) => x);
      setState(() {
        _tokens = mergeReadings(base, out.words, _words);
        if (sameBoxes) _boxes = out.boxes;
        final n = out.words.fold<int>(0, (a, l) => a + l.length);
        _modelNote = 'Handwriting model read $n number(s) in the boxes';
      });
    } catch (e) {
      if (mounted) setState(() => _modelNote = 'Handwriting model failed: $e');
    } finally {
      _modelBusy = false;
      if (_modelAgain && mounted) {
        _modelAgain = false;
        await _readWithModel();
      }
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Photo + boxes + sums, as PNG bytes (longest side up to 2400 px).
  Future<Uint8List> _render() async {
    final img = _image!;
    final scale = math.min(1.0, 2400 / math.max(img.width, img.height));
    final w = (img.width * scale).round();
    final h = (img.height * scale).round();
    final out = Size(w.toDouble(), h.toDouble());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(img, Offset.zero & _imageSize, Offset.zero & out,
        Paint()..filterQuality = FilterQuality.medium);
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    paintColumns(canvas, out, _imageSize,
        boxes: _boxes,
        tokens: _tokens,
        words: _words,
        allWords: false,
        title:
            'OCR Daily  ${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}');
    final rendered = await recorder.endRecording().toImage(w, h);
    final data = await rendered.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  Future<void> _save() async {
    if (_image == null || _saving) return;
    setState(() => _saving = true);
    try {
      if (!await Gal.hasPermission(toAlbum: true)) {
        await Gal.requestPermission(toAlbum: true);
      }
      final bytes = await _render();
      await Gal.putImageBytes(bytes,
          album: 'OCR Daily', name: 'bill_${DateTime.now().millisecondsSinceEpoch}');
      _toast('Saved to Gallery › OCR Daily');
    } catch (e) {
      _toast('Save failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Tap on the picture:
  ///   on a number            -> fix it, or leave it out
  ///   on a red "?" word      -> type what number it is
  ///   on an empty spot in a box -> add a number there (OCR missed it)
  Future<void> _onTapImage(Offset p) async {
    final pad = _imageSize.shortestSide / 50;
    final token = _tokens.where((t) => t.box.inflate(pad).contains(p)).firstOrNull;
    if (token != null) {
      await _fixToken(token);
      return;
    }
    final missed = _words
        .where((w) =>
            w.box.inflate(pad).contains(p) && !_tokens.any((t) => t.box.overlaps(w.box)))
        .firstOrNull;
    final inBox = _boxes.any((b) => b.contains(p));
    if (missed == null && !inBox) return;

    final text = await _askNumber(
        missed == null ? 'Add a number here' : 'What number is this?', '');
    if (text == null) return;
    final clean = cleanNumeric(text);
    final v = clean == null ? null : evaluate(clean);
    if (clean == null || v == null) {
      _toast('Could not understand "$text"');
      return;
    }
    final heights = _tokens.map((t) => t.box.height).toList()..sort();
    final h = heights.isEmpty ? _imageSize.shortestSide / 25 : heights[heights.length ~/ 2];
    final rect = missed?.box ?? Rect.fromCenter(center: p, width: h * 1.6, height: h);
    setState(() => _tokens = [..._tokens, NumToken(clean, v, rect, 0)..edited = true]);
  }

  /// A dialog with one number field. Returns the text, or null if cancelled.
  Future<String?> _askNumber(String title, String initial,
      {List<Widget> extraActions = const []}) {
    final field = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: field,
          autofocus: true,
          keyboardType: TextInputType.text,
          decoration: const InputDecoration(
              labelText: 'Number', helperText: 'Sums allowed: 16+16, 2x10'),
        ),
        actions: [
          ...extraActions,
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, field.text), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _fixToken(NumToken t) async {
    const toggle = '\u0000toggle'; // returned by the "do not count" button
    final text = await _askNumber(
        t.unsure ? 'Is this number right?' : 'Fix number', t.text, extraActions: [
      Builder(
        builder: (ctx) => TextButton(
          onPressed: () => Navigator.pop(ctx, toggle),
          child: Text(t.removed ? 'Count it again' : 'Do not count',
              style: const TextStyle(color: noteColor)),
        ),
      ),
    ]);
    if (text == null) return;
    if (text == toggle) {
      setState(() {
        t.removed = !t.removed;
        t.unsure = false;
      });
      return;
    }
    final clean = cleanNumeric(text);
    final v = clean == null ? null : evaluate(clean);
    if (clean == null || v == null) {
      _toast('Could not understand "$text"');
      return;
    }
    setState(() {
      t
        ..text = clean
        ..value = v
        ..edited = true
        ..unsure = false
        ..removed = false;
    });
  }

  Widget _picture() {
    final img = _image!;
    return LayoutBuilder(builder: (context, cons) {
      final shown = applyBoxFit(BoxFit.contain, _imageSize, cons.biggest).destination;
      return Center(
        child: SizedBox(
          width: shown.width,
          height: shown.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _ImagePainter(img)),
              CustomPaint(
                painter: ColumnsPainter(
                    imageSize: _imageSize, boxes: _boxes, tokens: _tokens, words: _words),
              ),
              ColumnEditor(
                imageSize: _imageSize,
                boxes: _boxes,
                onChanged: (b) => setState(() => _boxes = b),
                onChangeEnd: _readWithModel,
                onTapImage: _onTapImage,
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _summary() {
    final labels = boxLabels(_boxes);
    final order = List.generate(_boxes.length, (i) => i)
      ..sort((a, b) => _boxes[a].left.compareTo(_boxes[b].left));
    return Material(
      elevation: 6,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_boxes.isEmpty)
              const Text('No number column found. Tap + to add a box.'),
            for (final i in order)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  describeBox(labels[i], sumInside(_boxes[i], _tokens),
                      questionsInside(_boxes[i], _words, _tokens)),
                  style: TextStyle(
                      color: colorForLabel(labels[i]),
                      fontWeight: FontWeight.bold,
                      fontSize: 18),
                ),
              ),
            if (_modelNote != null)
              Text(_modelNote!,
                  style: TextStyle(
                      color: _modelNote!.contains('fail') || _modelNote!.contains('not available')
                          ? noteColor
                          : Colors.grey.shade700,
                      fontSize: 12)),
            const SizedBox(height: 4),
            const Text(
              'Drag a box to move it, drag a corner to resize, long-press to delete. '
              'Tap a number to fix it; tap a red guess (20?) to confirm it; '
              'tap a red ? or an empty spot in a box to type a number.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _image != null;
    final err = _error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Check & fix'),
        actions: [
          if (ready)
            IconButton(
              tooltip: 'Find boxes automatically',
              icon: const Icon(Icons.auto_fix_high),
              onPressed: () {
                setState(() => _boxes = detectColumns(_mlTokens));
                _readWithModel(grow: true);
              },
            ),
          if (ready)
            IconButton(
              tooltip: 'Add a box',
              icon: const Icon(Icons.add_box_outlined),
              onPressed: () {
                setState(() => _boxes = [..._boxes, newBoxFor(_imageSize)]);
                _readWithModel();
              },
            ),
          if (ready)
            IconButton(
              tooltip: 'Save image to gallery',
              icon: _saving
                  ? const SizedBox(
                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_alt),
              onPressed: _saving ? null : _save,
            ),
        ],
      ),
      body: err != null
          ? SingleChildScrollView(
              padding: const EdgeInsets.all(24), child: SelectableText(err))
          : !ready
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(child: _picture()),
                    _summary(),
                  ],
                ),
    );
  }
}

class _ImagePainter extends CustomPainter {
  _ImagePainter(this.image);
  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant _ImagePainter old) => old.image != image;
}
