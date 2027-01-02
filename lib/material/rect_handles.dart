/// A rectangle being drawn or cropped: four corner handles, and it moves when
/// dragged.
library;

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/types.dart';
import 'picture_geometry.dart';

/// Colours that read on any picture, as on the paper reader's white page.
const markGreen = Color(0xFF1F6F5B);
const markHalo = Color(0xFFFFFFFF);

/// A two-tone border, seen against light and dark alike.
class MarkBorder extends StatelessWidget {
  const MarkBorder({super.key, this.width = 2, this.fill});
  final double width;
  final Color? fill;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: fill,
      border: Border.all(color: markHalo, width: width * 2),
    ),
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: markGreen, width: width),
      ),
    ),
  );
}

/// Lies over a picture of [size] and edits [rect]. [scale] is the zoom, so that
/// handles and the smallest size are the same on screen at any zoom.
class RectHandles extends StatefulWidget {
  const RectHandles({
    super.key,
    required this.size,
    required this.rect,
    required this.onChanged,
    this.scale = 1,
    this.shade = false,
  });

  final Size size;
  final PageRect rect;
  final ValueChanged<PageRect> onChanged;
  final double scale;

  /// Darkens what lies outside, as for a crop.
  final bool shade;

  @override
  State<RectHandles> createState() => _RectHandlesState();
}

class _RectHandlesState extends State<RectHandles> {
  /// The corner held fixed and the one that follows the pointer.
  (double, double)? _fixed;
  (double, double) _moving = (0, 0);

  (double, double) get _least => (
    24 / widget.scale / widget.size.width,
    24 / widget.scale / widget.size.height,
  );

  void _drag(DragUpdateDetails d) {
    final dx = d.delta.dx / widget.size.width;
    final dy = d.delta.dy / widget.size.height;
    final fixed = _fixed;
    if (fixed == null) {
      widget.onChanged(nudged(widget.rect, dx: dx, dy: dy));
    } else {
      _moving = (_moving.$1 + dx, _moving.$2 + dy);
      widget.onChanged(
        between(fixed, _moving, minWidth: _least.$1, minHeight: _least.$2),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.rect;
    final box = Rect.fromLTWH(
      r.left * widget.size.width,
      r.top * widget.size.height,
      r.width * widget.size.width,
      r.height * widget.size.height,
    );
    // A 44-point target with a 14-point dot.
    final target = 44 / widget.scale;
    Widget handle(bool right, bool bottom) => Positioned(
      key: ValueKey(
        'handle ${bottom ? 'bottom' : 'top'} ${right ? 'right' : 'left'}',
      ),
      left: (right ? box.right : box.left) - target / 2,
      top: (bottom ? box.bottom : box.top) - target / 2,
      width: target,
      height: target,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onPanStart: (_) {
          final now = widget.rect;
          _fixed = (
            right ? now.left : now.left + now.width,
            bottom ? now.top : now.top + now.height,
          );
          _moving = (
            right ? now.left + now.width : now.left,
            bottom ? now.top + now.height : now.top,
          );
        },
        onPanUpdate: _drag,
        onPanEnd: (_) => _fixed = null,
        child: Center(
          child: Container(
            width: 14 / widget.scale,
            height: 14 / widget.scale,
            decoration: BoxDecoration(
              color: markGreen,
              shape: BoxShape.circle,
              border: Border.all(color: markHalo, width: 2 / widget.scale),
            ),
          ),
        ),
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (widget.shade)
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _Outside(box))),
          ),
        Positioned.fromRect(
          rect: box,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onPanStart: (_) => _fixed = null,
            onPanUpdate: _drag,
            child: MarkBorder(width: 2 / widget.scale),
          ),
        ),
        handle(false, false),
        handle(true, false),
        handle(false, true),
        handle(true, true),
      ],
    );
  }
}

class _Outside extends CustomPainter {
  const _Outside(this.inside);
  final Rect inside;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(inside),
    Paint()..color = const Color(0x99000000),
  );

  @override
  bool shouldRepaint(_Outside old) => old.inside != inside;
}
