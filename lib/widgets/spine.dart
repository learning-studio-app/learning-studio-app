import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';

class SpineBar {
  const SpineBar(this.kind, this.minutes, this.done);
  final StepKind kind;
  final double minutes;
  final bool done;
}

/// A review stop's diamond: under the boundary after `after` steps.
class SpineDiamond {
  const SpineDiamond(this.after, this.active);
  final int after;
  final bool active;
}

/// Left and width of each step's bar: widths follow planned minutes.
List<(double, double)> spineSlots(
  List<SpineBar> bars,
  double width,
  double gap,
) {
  if (bars.isEmpty) return const [];
  const minWidth = 3.0;
  final usable = width - gap * (bars.length - 1);
  final total = bars.fold(0.0, (a, b) => a + b.minutes);
  final raw = [
    for (final b in bars)
      total <= 0 ? usable / bars.length : usable * b.minutes / total,
  ];
  var deficit = 0.0;
  var spare = 0.0;
  for (final w in raw) {
    if (w < minWidth) {
      deficit += minWidth - w;
    } else {
      spare += w - minWidth;
    }
  }
  final scale = spare <= 0 ? 0.0 : (1 - deficit / spare).clamp(0.0, 1.0);
  var x = 0.0;
  return [
    for (final w in raw)
      () {
        final fitted = w < minWidth
            ? minWidth
            : minWidth + (w - minWidth) * scale;
        final slot = (x, fitted);
        x += fitted + gap;
        return slot;
      }(),
  ];
}

class Spine extends StatelessWidget {
  const Spine({
    super.key,
    required this.bars,
    this.current,
    this.diamonds = const [],
    this.height = 20,
    this.gap = 1,
    this.mini = false,
  });

  final List<SpineBar> bars;
  final int? current;
  final List<SpineDiamond> diamonds;
  final double height;
  final double gap;
  final bool mini;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(double.infinity, height),
    painter: _SpinePainter(bars, current, diamonds, context.colors, gap, mini),
    child: SizedBox(width: double.infinity, height: height),
  );
}

class _SpinePainter extends CustomPainter {
  _SpinePainter(
    this.bars,
    this.current,
    this.diamonds,
    this.c,
    this.gap,
    this.mini,
  );

  final List<SpineBar> bars;
  final int? current;
  final List<SpineDiamond> diamonds;
  final AppColors c;
  final double gap;
  final bool mini;

  @override
  void paint(Canvas canvas, Size size) {
    final slots = spineSlots(bars, size.width, gap);
    final mid = mini ? size.height / 2 : 7.0;
    for (var i = 0; i < slots.length; i++) {
      final (x, w) = slots[i];
      final isCurrent = i == current;
      if (bars[i].kind == StepKind.break_ && !isCurrent) {
        canvas.drawCircle(
          Offset(x + w / 2, mid),
          2,
          Paint()..color = bars[i].done ? c.ink2 : c.ruleStrong,
        );
        continue;
      }
      final h = isCurrent ? 10.0 : 6.0;
      final rect = Rect.fromLTWH(x, mid - h / 2, w, h);
      if (isCurrent || bars[i].done) {
        canvas.drawRect(rect, Paint()..color = isCurrent ? c.accent : c.ink2);
      } else {
        canvas.drawRect(
          rect.deflate(0.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = c.ruleStrong,
        );
      }
    }
    for (final d in diamonds) {
      if (slots.isEmpty) break;
      final at = d.after <= 0
          ? 3.0
          : slots[(d.after - 1).clamp(0, slots.length - 1)].$1 +
                slots[(d.after - 1).clamp(0, slots.length - 1)].$2;
      final centre = Offset(at.clamp(3.0, size.width - 3), mid + 9);
      final path = Path()
        ..moveTo(centre.dx, centre.dy - 3)
        ..lineTo(centre.dx + 3, centre.dy)
        ..lineTo(centre.dx, centre.dy + 3)
        ..lineTo(centre.dx - 3, centre.dy)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = c.mark
          ..style = d.active ? PaintingStyle.fill : PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_SpinePainter old) => true;
}
