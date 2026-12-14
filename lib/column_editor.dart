// Finger controls for the column boxes, laid over the picture:
//   drag inside a box  -> move it
//   drag a corner      -> resize it
//   long-press a box   -> delete it
//   tap (optional)     -> reported as an image point (to fix a number)
// Boxes are kept in IMAGE pixel coordinates; ViewMap converts.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'bill_painter.dart';

class ColumnEditor extends StatefulWidget {
  const ColumnEditor({
    super.key,
    required this.imageSize,
    required this.boxes,
    required this.onChanged,
    this.cover = false,
    this.onTapImage,
    this.onChangeEnd,
  });

  final Size imageSize;
  final List<Rect> boxes;
  final ValueChanged<List<Rect>> onChanged;
  final bool cover;
  final ValueChanged<Offset>? onTapImage;

  /// A drag (move or resize) has finished: a good time to read the box again.
  final VoidCallback? onChangeEnd;

  @override
  State<ColumnEditor> createState() => _ColumnEditorState();
}

class _ColumnEditorState extends State<ColumnEditor> {
  late List<Rect> _boxes = [...widget.boxes];

  @override
  void didUpdateWidget(covariant ColumnEditor old) {
    super.didUpdateWidget(old);
    _boxes = [...widget.boxes];
  }

  void _set(int i, Rect r) {
    // keep a sensible size and order of edges
    final minSide = widget.imageSize.shortestSide * 0.03;
    var n = Rect.fromLTRB(math.min(r.left, r.right), math.min(r.top, r.bottom),
        math.max(r.left, r.right), math.max(r.top, r.bottom));
    if (n.width < minSide) n = Rect.fromLTWH(n.left, n.top, minSide, n.height);
    if (n.height < minSide) n = Rect.fromLTWH(n.left, n.top, n.width, minSide);
    _boxes[i] = n;
    widget.onChanged(List.of(_boxes));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      final view = cons.biggest;
      final m = ViewMap.fit(view, widget.imageSize, cover: widget.cover);
      final tap = widget.onTapImage;
      const h = 22.0; // half size of a corner's touch area

      final children = <Widget>[
        if (tap != null)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapUp: (d) => tap(m.toImage(d.localPosition)),
            ),
          ),
      ];

      for (var i = 0; i < _boxes.length; i++) {
        final v = m.toView(_boxes[i]);
        // body: move
        children.add(Positioned.fromRect(
          rect: v,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: tap == null ? null : (d) => tap(m.toImage(d.localPosition + v.topLeft)),
            onLongPress: () {
              _boxes.removeAt(i);
              widget.onChanged(List.of(_boxes));
            },
            onPanUpdate: (d) => _set(i, _boxes[i].shift(d.delta / m.s)),
            onPanEnd: (_) => widget.onChangeEnd?.call(),
          ),
        ));
        // corners: resize
        for (var corner = 0; corner < 4; corner++) {
          final p = [v.topLeft, v.topRight, v.bottomLeft, v.bottomRight][corner];
          children.add(Positioned(
            left: p.dx - h,
            top: p.dy - h,
            width: 2 * h,
            height: 2 * h,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanEnd: (_) => widget.onChangeEnd?.call(),
              onPanUpdate: (d) {
                final dd = d.delta / m.s;
                final b = _boxes[i];
                _set(
                  i,
                  switch (corner) {
                    0 => Rect.fromLTRB(b.left + dd.dx, b.top + dd.dy, b.right, b.bottom),
                    1 => Rect.fromLTRB(b.left, b.top + dd.dy, b.right + dd.dx, b.bottom),
                    2 => Rect.fromLTRB(b.left + dd.dx, b.top, b.right, b.bottom + dd.dy),
                    _ => Rect.fromLTRB(b.left, b.top, b.right + dd.dx, b.bottom + dd.dy),
                  },
                );
              },
            ),
          ));
        }
      }
      return Stack(clipBehavior: Clip.none, children: children);
    });
  }
}

/// A new box in the middle of the image (for the + button).
Rect newBoxFor(Size image) => Rect.fromCenter(
    center: image.center(Offset.zero),
    width: image.width * 0.25,
    height: image.height * 0.4);
