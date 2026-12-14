// One photo, read at full quality: boxes + totals drawn on it.
// Tap a box (or a row in the list) to fix a misread number, then save.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:gal/gal.dart';

import 'bill_painter.dart';
import 'bill_parser.dart';
import 'ocr_service.dart';

class ResultPage extends StatefulWidget {
  const ResultPage({super.key, required this.imagePath, this.autoSave = false});

  final String imagePath;

  /// Save to the gallery as soon as it has been read (camera button).
  final bool autoSave;

  @override
  State<ResultPage> createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage> {
  final _reader = BillReader();
  ui.Image? _image;
  List<BillRow> _rows = [];
  String? _error;
  bool _saving = false;

  Size get _imageSize =>
      Size(_image!.width.toDouble(), _image!.height.toDouble());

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

  Future<void> _load() async {
    try {
      final bytes = await File(widget.imagePath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      final size = Size(image.width.toDouble(), image.height.toDouble());
      final result = await _reader.readFile(widget.imagePath, size);
      if (!mounted) return;
      setState(() {
        _image = image;
        _rows = result.rows;
      });
      if (widget.autoSave) await _save();
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not read the image: $e');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Photo + boxes + totals, as PNG bytes (longest side up to 2400 px).
  Future<Uint8List> _render() async {
    final img = _image!;
    final scale = math.min(1.0, 2400 / math.max(img.width, img.height));
    final w = (img.width * scale).round();
    final h = (img.height * scale).round();
    final out = Size(w.toDouble(), h.toDouble());

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      img,
      Offset.zero & _imageSize,
      Offset.zero & out,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    paintBill(canvas, out, _imageSize, _rows,
        panelTitle:
            'OCR Daily  ${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}');
    final picture = recorder.endRecording();
    final rendered = await picture.toImage(w, h);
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

  /// Fix a row ([index]) or add a missing one (null).
  Future<void> _edit(int? index) async {
    final row = index == null ? null : _rows[index];
    final name = TextEditingController(text: row?.name ?? '');
    final qty = TextEditingController(text: row?.qtyText ?? '1');
    final amount = TextEditingController(text: row?.amountText ?? '');

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(row == null ? 'Add item' : 'Fix item'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Item'),
              ),
              TextField(
                controller: qty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Quantity', helperText: 'Decimal = kg, e.g. .420'),
              ),
              TextField(
                controller: amount,
                decoration: const InputDecoration(
                    labelText: 'Amount (Rs.)', helperText: 'Sums allowed: 16+16, 2x10'),
              ),
            ],
          ),
        ),
        actions: [
          if (row != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'delete'),
              child: const Text('Delete', style: TextStyle(color: noteColor)),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'ok'),
            child: const Text('OK'),
          ),
        ],
      ),
    );

    if (action == 'delete' && index != null) {
      setState(() => _rows = [..._rows]..removeAt(index));
      return;
    }
    if (action != 'ok') return;

    // an empty quantity is allowed (a plain number line)
    final qClean = qty.text.trim().isEmpty ? '' : cleanNumeric(qty.text);
    final aClean = cleanNumeric(amount.text);
    final q = qClean == null ? null : (qClean.isEmpty ? Dec.zero : Dec.tryParse(qClean));
    final a = aClean == null ? null : evaluate(aClean);
    if (q == null || a == null) {
      _toast('Could not understand the quantity or amount');
      return;
    }
    final qc = qClean!;
    final ac = aClean!;
    final unit = qc.contains('.') ? QtyUnit.kg : QtyUnit.pcs;

    setState(() {
      if (row == null) {
        _rows = [
          ..._rows,
          BillRow(
            name: name.text.trim().isEmpty ? 'Item' : name.text.trim(),
            qtyText: qc,
            qty: q,
            unit: unit,
            qtyBox: Rect.zero,
            amountText: ac,
            amount: a,
            amountBox: Rect.zero,
            rowBox: Rect.zero,
          )..edited = true,
        ];
      } else {
        row
          ..name = name.text.trim()
          ..qtyText = qc
          ..qty = q
          ..unit = unit
          ..amountText = ac
          ..amount = a
          ..edited = true;
        _rows = [..._rows];
      }
    });
  }

  void _onImageTap(Offset local, Size shown) {
    final p = Offset(local.dx * _imageSize.width / shown.width,
        local.dy * _imageSize.height / shown.height);
    final pad = _imageSize.shortestSide / 60;
    final i = _rows.indexWhere((r) =>
        (r.qtyBox != Rect.zero && r.qtyBox.inflate(pad).contains(p)) ||
        (r.amountBox != Rect.zero && r.amountBox.inflate(pad).contains(p)) ||
        (r.rowBox != Rect.zero && r.rowBox.contains(p)));
    if (i >= 0) _edit(i);
  }

  Widget _imageView() {
    final img = _image!;
    return LayoutBuilder(builder: (context, cons) {
      final shown = applyBoxFit(BoxFit.contain, _imageSize, cons.biggest).destination;
      return InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: SizedBox(
            width: shown.width,
            height: shown.height,
            child: GestureDetector(
              onTapUp: (d) => _onImageTap(d.localPosition, shown),
              child: CustomPaint(
                painter: _ImagePainter(img),
                foregroundPainter: BillOverlayPainter(_rows, _imageSize),
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _summary() {
    final t = totalsOf(_rows);
    return Material(
      elevation: 6,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text('Qty: ${t.qtyLabel}',
                      style: const TextStyle(
                          color: qtyColor, fontWeight: FontWeight.bold, fontSize: 16)),
                ),
                Text('Rs. ${t.amount.format(2)}',
                    style: const TextStyle(
                        color: amountColor, fontWeight: FontWeight.bold, fontSize: 22)),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text('Tap a box or a row to fix it.',
                style: TextStyle(color: Colors.grey, fontSize: 12)),
          ),
          SizedBox(
            height: 170,
            child: ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (context, i) {
                final r = _rows[i];
                return ListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  leading: SizedBox(
                    width: 64,
                    child: Text(
                      r.qtyText.isEmpty
                          ? ''
                          : r.unit == QtyUnit.kg
                              ? '${r.qtyText} kg'
                              : '× ${r.qtyText}',
                      style: const TextStyle(color: qtyColor, fontWeight: FontWeight.bold),
                    ),
                  ),
                  title: Text(r.name.isEmpty ? 'Number' : r.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: r.isExpression ? Text(r.amountText) : null,
                  trailing: Text(
                    r.amount.format(2),
                    style: TextStyle(
                      color: r.edited ? editedColor : amountColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  onTap: () => _edit(i),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _image != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Check & fix'),
        actions: [
          if (ready)
            IconButton(
              tooltip: 'Add a missed item',
              icon: const Icon(Icons.add),
              onPressed: () => _edit(null),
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
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : !ready
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(child: _imageView()),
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
