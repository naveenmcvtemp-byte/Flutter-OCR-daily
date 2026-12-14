// Type or paste text: every number is listed with + / − and added up.
// Used on Windows (no OCR there yet) and from the keyboard button on Android.

import 'package:flutter/material.dart';

import 'calc.dart';

class ManualPage extends StatefulWidget {
  const ManualPage({super.key});

  @override
  State<ManualPage> createState() => _ManualPageState();
}

class _ManualPageState extends State<ManualPage> {
  final _textController = TextEditingController();
  List<NumberItem> _items = [];

  // Re-read the numbers from the text box.
  void _parse() {
    setState(() {
      _items = extractNumbers(_textController.text)
          .map((t) => NumberItem(t))
          .toList();
    });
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
      appBar: AppBar(title: const Text('Add up numbers')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Type or paste text. Every number is listed; choose + or − for each.'),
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
