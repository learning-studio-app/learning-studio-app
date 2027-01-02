/// Bars across, one to a row, so that words and numbers fit at any text size
/// (R33.3, softmax).
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart' show BarsFigure;
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';

class BarsView extends StatelessWidget {
  const BarsView(this.figure, {super.key, required this.label});

  final BarsFigure figure;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final style = context.text.small.copyWith(
      color: c.ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final scaler = MediaQuery.textScalerOf(context);
    double wide(Iterable<String> words) {
      var most = 0.0;
      for (final word in words) {
        final painter = TextPainter(
          text: TextSpan(text: plainLabel(context, word), style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout();
        most = math.max(most, painter.width);
        painter.dispose();
      }
      return most.ceilToDouble() + 2;
    }

    // Wide enough for any value, so that the bars' ends do not jump.
    final values = wide([...figure.valueWords, '0.00']);
    final names = wide(figure.labels);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: LayoutBuilder(
        builder: (context, room) => Column(
          children: [
            for (final (i, name) in figure.labels.indexed)
              Semantics(
                container: true,
                label: '${spokenLabel(context, name)}, ${figure.valueWords[i]}',
                excludeSemantics: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: math.min(names, room.maxWidth * .34),
                        child: InlineText(name, style: style),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: CustomPaint(
                          size: const Size(double.infinity, 16),
                          painter: _Bar(
                            figure.yMax <= 0
                                ? 0
                                : figure.values[i] / figure.yMax,
                            c.accent,
                            c.sunken,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: values,
                        child: Text(
                          figure.valueWords[i],
                          textAlign: TextAlign.end,
                          style: style,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Bar extends CustomPainter {
  const _Bar(this.part, this.color, this.track);
  final double part;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const round = Radius.circular(3);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, round),
      Paint()..color = track,
    );
    if (part <= 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & Size(size.width * part.clamp(0, 1), size.height),
        round,
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Bar old) =>
      old.part != part || old.color != color || old.track != track;
}
