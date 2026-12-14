import 'package:flutter/material.dart';

import 'calc.dart';
import 'ocr_service.dart';

void main() => runApp(const OcrDailyApp());

class OcrDailyApp extends StatelessWidget {
  const OcrDailyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OCR Daily',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _textController = TextEditingController();
  List<NumberItem> _items = [];
  bool _busy = false;

  // Re-read the numbers from the text box.
  void _parse() {
    setState(() {
      _items = extractNumbers(_textController.text)
          .map((t) => NumberItem(t))
          .toList();
    });
  }

  Future<void> _scan(bool fromCamera) async {
    setState(() => _busy = true);
    try {
      final text = await scanText(fromCamera: fromCamera);
      if (text != null) {
        _textController.text = text;
        _parse();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('OCR failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = sumNumbers(_items);

    return Scaffold(
      appBar: AppBar(title: const Text('OCR Daily')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (ocrSupported)
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _scan(true),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Camera'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => _scan(false),
                    icon: const Icon(Icons.photo),
                    label: const Text('Gallery'),
                  ),
                ),
              ],
            )
          else
            const Text(
                'OCR is not available on this platform yet. Type or paste text below.'),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: 16),
          TextField(
            controller: _textController,
            minLines: 3,
            maxLines: 8,
            onChanged: (_) => _parse(),
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Text (from OCR, or type / paste)',
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              title: const Text('Total'),
              trailing: Text(
                total,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ),
          if (_items.isEmpty)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('No numbers found yet.'),
            ),
          for (final item in _items) _buildRow(item),
        ],
      ),
    );
  }

  // One number: [checkbox] value [+ | −]
  Widget _buildRow(NumberItem item) {
    return Row(
      children: [
        Checkbox(
          value: item.include,
          onChanged: (v) => setState(() => item.include = v ?? true),
        ),
        Expanded(
          child: Text(
            item.text,
            style: TextStyle(
              fontSize: 18,
              decoration: item.include ? null : TextDecoration.lineThrough,
            ),
          ),
        ),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('+')),
            ButtonSegment(value: true, label: Text('−')),
          ],
          selected: {item.subtract},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => item.subtract = s.first),
        ),
      ],
    );
  }
}
