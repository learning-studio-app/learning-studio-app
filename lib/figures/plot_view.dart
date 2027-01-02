/// A line chart (R33.2, UX §7.13). Lines differ by dash and marker as well as
/// colour; the lines repaint alone, so that a demo can move them (12c).
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';
import '../src/rust/api/types.dart'
    show PlotFigure, PlotMark, PlotPoint, PlotSeries;
import 'scale.dart';

/// The colour, dash and marker of line [i]. The colours are the theme's text
/// colours, so each stands out on paper, light or dark.
Color seriesColor(AppColors c, int i) =>
    [c.accent, c.mark, c.stretch, c.sevSevere][i % 4];

const _dashes = <List<double>>[
  [],
  [9, 5],
  [2.5, 4],
  [10, 4, 2.5, 4],
];

enum _Marker { circle, square, triangle, diamond }

/// Where the reading stands: a line and a point on it.
typedef PlotCursor = ({int series, int point});

class PlotView extends StatefulWidget {
  const PlotView(
    this.figure, {
    super.key,
    required this.label,
    this.path = false,
  });

  final PlotFigure figure;

  /// The marks are steps along a way, joined in their order (gradient
  /// descent), not places on the x axis.
  final bool path;

  /// What a screen reader is told the drawing is: alt and summary.
  final String label;

  @override
  State<PlotView> createState() => _PlotViewState();
}

class _PlotViewState extends State<PlotView> {
  final _cursor = ValueNotifier<PlotCursor?>(null);
  final _focus = FocusNode(debugLabel: 'plot');
  bool _focused = false;

  /// Tick labels, kept between frames while a demo moves the chart.
  final _ticks = <String, TextPainter>{};
  (TextStyle, TextScaler)? _tickLook;

  TextPainter _tick(String text, TextStyle style, TextScaler scaler) {
    if (_tickLook != (style, scaler)) {
      _forget();
      _tickLook = (style, scaler);
    }
    return _ticks[text] ??= TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
  }

  void _forget() {
    for (final painter in _ticks.values) {
      painter.dispose();
    }
    _ticks.clear();
  }

  List<PlotSeries> get _series => widget.figure.series;

  @override
  void didUpdateWidget(PlotView old) {
    super.didUpdateWidget(old);
    // The reading stays where it was while the same lines move under it.
    final at = _cursor.value;
    if (at != null &&
        (old.figure.series.length != _series.length ||
            _points(at.series) <= at.point)) {
      _cursor.value = null;
    }
  }

  @override
  void dispose() {
    _forget();
    _cursor.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ reading

  int _points(int series) => _series[series].points.length;

  void _move(int series, int point) {
    final lines = _series;
    final line = series.clamp(0, lines.length - 1);
    if (_points(line) == 0) return;
    _cursor.value = (series: line, point: point.clamp(0, _points(line) - 1));
  }

  /// The point of line [series] nearest to [x].
  int _nearest(int series, double x) {
    final points = _series[series].points;
    var best = 0;
    for (var i = 1; i < points.length; i++) {
      if ((points[i].x - x).abs() < (points[best].x - x).abs()) best = i;
    }
    return best;
  }

  /// One key press along the line, a twentieth of it at a time.
  void _step(int by) {
    final at = _cursor.value;
    if (at == null) {
      _move(0, by > 0 ? 0 : _points(0) - 1);
      return;
    }
    final size = math.max(1, _points(at.series) ~/ 20);
    _move(at.series, at.point + by * size);
  }

  /// To the next line at the same place. False past the last one.
  bool _turn(int by) {
    final at = _cursor.value;
    if (at == null) return false;
    final next = at.series + by;
    if (next < 0 || next >= _series.length) return false;
    _move(next, _nearest(next, _series[at.series].points[at.point].x));
    return true;
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      _step(1);
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
    } else if (key == LogicalKeyboardKey.home) {
      _move(_cursor.value?.series ?? 0, 0);
    } else if (key == LogicalKeyboardKey.end) {
      final line = _cursor.value?.series ?? 0;
      _move(line, _points(line) - 1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _turn(1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _turn(-1);
    } else if (key == LogicalKeyboardKey.tab) {
      // Tab goes line by line, and on past the last one.
      final back = HardwareKeyboard.instance.isShiftPressed;
      return _turn(back ? -1 : 1)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.escape && _cursor.value != null) {
      _cursor.value = null;
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// "x 1.5, tanh 0.91". [written] keeps the line's name as it was written,
  /// to be typeset.
  String _reading(PlotCursor? at, {bool written = false}) {
    if (at == null) return '';
    final line = _series[at.series];
    final p = line.points[at.point];
    return 'x ${formatValue(p.x)}, '
        '${written ? line.label : plainLabel(context, line.label)} '
        '${formatValue(p.y)}';
  }

  String _after(int by) {
    final at = _cursor.value;
    final line = at?.series ?? 0;
    if (_points(line) == 0) return '';
    final size = math.max(1, _points(line) ~/ 20);
    final point = ((at?.point ?? -1) + by * size).clamp(0, _points(line) - 1);
    return _reading((series: line, point: point));
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = context.text;
    final figure = widget.figure;
    final quiet = text.small.copyWith(color: c.ink2);
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      onFocusChange: (v) {
        setState(() => _focused = v);
        if (!v) _cursor.value = null;
      },
      child: LayoutBuilder(
        builder: (context, room) {
          final width = room.maxWidth;
          final compact = width < 480;
          final scaler = MediaQuery.textScalerOf(context);
          Size measure(String label, TextStyle style) {
            final painter = TextPainter(
              text: TextSpan(text: plainLabel(context, label), style: style),
              textDirection: TextDirection.ltr,
              textScaler: scaler,
            )..layout();
            final size = painter.size;
            painter.dispose();
            return size;
          }

          // Names at the ends of the lines where they fit, else a legend.
          final names = [
            for (final s in figure.series) measure(s.label, quiet),
          ];
          final widest = names.fold(0.0, (w, s) => math.max(w, s.width));
          final direct = !compact && widest + 20 <= width * .26;
          final legend = !direct;
          // Text twice the size needs a taller chart to stay apart.
          final grow = math.max(1.0, scaler.scale(10) / 10 * .75);
          final height = (width * .75 * grow).clamp(180.0, 320.0 * grow);

          final plot = _frame(
            context,
            Size(width, height),
            names,
            direct ? widest : null,
          );
          final reading = ValueListenableBuilder(
            valueListenable: _cursor,
            builder: (context, at, _) => Semantics(
              liveRegion: true,
              child: InlineText(
                at == null ? ' ' : _reading(at, written: true),
                style: text.small.copyWith(
                  color: c.ink,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ),
          );
          final drawing = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 4),
              DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: _focused ? c.accent : const Color(0x00000000),
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: plot,
              ),
              if (figure.xLabel.isNotEmpty)
                Center(child: InlineText(figure.xLabel, style: quiet)),
              if (legend) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final (i, s) in figure.series.indexed)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CustomPaint(
                            size: const Size(32, 12),
                            painter: _SwatchPainter(
                              seriesColor(c, i),
                              i,
                              marked: _data(s) || figure.series.length > 1,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(child: InlineText(s.label, style: quiet)),
                        ],
                      ),
                  ],
                ),
              ],
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The y axis's name and the reading share a line that is always
              // there, so nothing moves when a point is chosen.
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                children: [
                  ExcludeSemantics(
                    child: InlineText(figure.yLabel, style: quiet),
                  ),
                  reading,
                ],
              ),
              ValueListenableBuilder(
                valueListenable: _cursor,
                builder: (context, at, drawing) => Semantics(
                  container: true,
                  image: true,
                  label: widget.label,
                  value: at == null ? 'No point chosen' : _reading(at),
                  increasedValue: _after(1),
                  decreasedValue: _after(-1),
                  onIncrease: () => _step(1),
                  onDecrease: () => _step(-1),
                  excludeSemantics: true,
                  child: drawing,
                ),
                child: drawing,
              ),
            ],
          );
        },
      ),
    );
  }

  /// The axes, the lines and the names that sit on the drawing.
  Widget _frame(
    BuildContext context,
    Size size,
    List<Size> names,
    double? endWidth,
  ) {
    final c = context.colors;
    final figure = widget.figure;
    final scaler = MediaQuery.textScalerOf(context);
    final tickStyle = context.text.small.copyWith(
      color: c.ink2,
      fontSize: 12,
      height: 1.2,
    );
    TextPainter tick(double v) => _tick(formatValue(v), tickStyle, scaler);
    final ys = [for (final v in figure.yTicks) (v, tick(v))];
    final left = ys.fold(0.0, (w, t) => math.max(w, t.$2.width)) + 8;
    final lineHeight = tick(0).height;
    final right = endWidth == null
        ? math.max(12.0, tick(figure.xMax).width / 2)
        : endWidth + 14;
    final markStyle = context.text.small.copyWith(color: c.ink2);
    final placed = widget.path
        ? const <_Named>[]
        : _names(context, markStyle, left, size.width - right);
    final markRow = names.fold(
      lineHeight * 1.2,
      (h, s) => math.max(h, s.height),
    );
    final markHeight =
        markRow * placed.fold(0, (r, n) => math.max(r, n.row + 1));
    final plot = Rect.fromLTRB(
      left,
      math.max(lineHeight / 2, markHeight + 2),
      size.width - right,
      size.height - lineHeight - 8,
    );
    // Every other tick where all of them would run into each other.
    List<double> shown = figure.xTicks;
    while (shown.length > 2 &&
        shown.fold(0.0, (w, v) => math.max(w, tick(v).width)) *
                shown.length *
                1.4 >
            plot.width) {
      shown = [for (var i = 0; i < shown.length; i += 2) shown[i]];
    }
    final xs = [for (final v in shown) (v, tick(v))];
    final frame = _Frame(
      plot: plot,
      xMin: figure.xMin,
      xMax: figure.xMax,
      yMin: figure.yMin,
      yMax: figure.yMax,
      xs: xs,
      ys: ys,
      right: right,
    );

    void point(Offset at) {
      final x = frame.xAt(at.dx);
      var best = 0;
      var distance = double.infinity;
      for (var i = 0; i < _series.length; i++) {
        if (_points(i) == 0) continue;
        final p = _series[i].points[_nearest(i, x)];
        final d = (frame.place(p).dy - at.dy).abs();
        if (d < distance) (best, distance) = (i, d);
      }
      if (distance.isFinite) _move(best, _nearest(best, x));
    }

    return SizedBox(
      width: size.width,
      height: size.height,
      child: MouseRegion(
        onHover: (e) => point(e.localPosition),
        onExit: (_) {
          if (!_focused) _cursor.value = null;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => point(d.localPosition),
          // Sideways only: the page still scrolls under a finger.
          onHorizontalDragStart: (d) => point(d.localPosition),
          onHorizontalDragUpdate: (d) => point(d.localPosition),
          child: Builder(
            builder: (context) {
              final series = _series;
              final ends = endWidth == null
                  ? const <_End>[]
                  : _ends(frame, series, names);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _PlotPainter(
                          frame: frame,
                          series: series,
                          cursor: _cursor,
                          marks: figure.marks,
                          path: widget.path,
                          // The dashed line reaches up to its name.
                          tops: {
                            for (final name in placed)
                              name.mark: plot.top - markRow * name.row,
                          },
                          colors: c,
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: CustomPaint(painter: _LeaderPainter(ends, frame, c)),
                  ),
                  for (final end in ends)
                    Positioned(
                      left: plot.right + 12,
                      top: end.top,
                      width: endWidth! + 2,
                      child: InlineText(
                        series[end.series].label,
                        style: context.text.small.copyWith(
                          color: seriesColor(c, end.series),
                          fontWeight: FontWeight.w600,
                          fontVariations: const [ui.FontVariation('wght', 600)],
                        ),
                      ),
                    ),
                  if (widget.path)
                    ..._stepLabels(context, frame)
                  else
                    for (final name in placed)
                      Positioned(
                        left: name.left,
                        // The first row is the one next to the chart.
                        top: markHeight - markRow * (name.row + 1),
                        width: name.width,
                        height: markRow,
                        child: InlineText(name.mark.label, style: markStyle),
                      ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Names level with where their lines end, pushed apart where they would
  /// lie on each other.
  List<_End> _ends(_Frame frame, List<PlotSeries> series, List<Size> names) {
    final ends = [
      for (var i = 0; i < series.length; i++)
        if (series[i].points.isNotEmpty)
          _End(
            i,
            frame.place(series[i].points.last),
            names[math.min(i, names.length - 1)].height,
          ),
    ]..sort((a, b) => a.at.dy.compareTo(b.at.dy));
    var floor = frame.plot.top - 8;
    for (final end in ends) {
      end.top = math.max(floor, end.at.dy - end.height / 2);
      floor = end.top + end.height;
    }
    var ceiling = frame.plot.bottom + 4;
    for (final end in ends.reversed) {
      end.top = math.min(end.top, ceiling - end.height);
      ceiling = end.top;
    }
    return ends;
  }

  /// "start" and "now" beside their own points.
  List<Widget> _stepLabels(BuildContext context, _Frame frame) {
    final style = context.text.small.copyWith(color: context.colors.ink);
    final named = [
      for (final m in widget.figure.marks)
        if (m.label.isNotEmpty && m.y != null) m,
    ];
    return [
      for (final (i, m) in named.indexed)
        if (i == 0 || (frame.x(m.x) - frame.x(named.first.x)).abs() > 48)
          Positioned(
            // On the outer side of the curve, away from the way down.
            left: m.x < 0 ? null : frame.x(m.x) + 9,
            right: m.x < 0
                ? frame.plot.right + frame.right - frame.x(m.x) + 9
                : null,
            top: math.max(0, frame.y(m.y!) - 24),
            child: ExcludeSemantics(child: InlineText(m.label, style: style)),
          ),
    ];
  }

  /// Where each mark's name goes, between [from] and [to]: on a second row
  /// when the first is taken, and left to the numbers when both are.
  List<_Named> _names(
    BuildContext context,
    TextStyle style,
    double from,
    double to,
  ) {
    final figure = widget.figure;
    final scaler = MediaQuery.textScalerOf(context);
    final out = <_Named>[];
    final used = [-double.infinity, -double.infinity];
    final marks = [...figure.marks]..sort((a, b) => a.x.compareTo(b.x));
    for (final mark in marks) {
      final painter = TextPainter(
        text: TextSpan(text: plainLabel(context, mark.label), style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout(maxWidth: (to - from) / 2);
      final width = painter.width + 2;
      painter.dispose();
      final at =
          from +
          (mark.x - figure.xMin) / (figure.xMax - figure.xMin) * (to - from);
      final left = (at - width / 2).clamp(
        from,
        math.max<double>(from, to - width),
      );
      final row = used.indexWhere((end) => left >= end + 6);
      if (row < 0) continue;
      used[row] = left + width;
      out.add(_Named(mark, left, width, row));
    }
    return out;
  }
}

class _Named {
  const _Named(this.mark, this.left, this.width, this.row);
  final PlotMark mark;
  final double left, width;
  final int row;
}

class _End {
  _End(this.series, this.at, this.height);
  final int series;
  final Offset at;
  final double height;
  double top = 0;
}

class _Frame {
  const _Frame({
    required this.plot,
    required this.xMin,
    required this.xMax,
    required this.yMin,
    required this.yMax,
    required this.xs,
    required this.ys,
    this.right = 0,
  });

  /// The room past the plot.
  final double right;

  final Rect plot;
  final double xMin, xMax, yMin, yMax;
  final List<(double, TextPainter)> xs, ys;

  double x(double v) => plot.left + (v - xMin) / (xMax - xMin) * plot.width;
  double y(double v) => plot.bottom - (v - yMin) / (yMax - yMin) * plot.height;
  double xAt(double dx) => xMin + (dx - plot.left) / plot.width * (xMax - xMin);
  Offset place(PlotPoint p) => Offset(x(p.x), y(p.y));
}

/// [path] cut into [dashes].
Path _dashed(Path path, List<double> dashes) {
  if (dashes.isEmpty) return path;
  final out = Path();
  for (final metric in path.computeMetrics()) {
    var at = 0.0;
    var i = 0;
    while (at < metric.length) {
      final length = dashes[i % dashes.length];
      if (i.isEven) {
        out.addPath(metric.extractPath(at, at + length), Offset.zero);
      }
      at += length;
      i++;
    }
  }
  return out;
}

/// Points that were given, not sampled from a formula, and few enough to show.
bool _data(PlotSeries series) =>
    series.expr == null && series.points.length <= 40;

void _marker(
  Canvas canvas,
  Offset at,
  int series,
  Color color,
  Color paper,
  double r,
) {
  final path = Path();
  switch (_Marker.values[series % 4]) {
    case _Marker.circle:
      path.addOval(Rect.fromCircle(center: at, radius: r));
    case _Marker.square:
      path.addRect(Rect.fromCircle(center: at, radius: r * .9));
    case _Marker.triangle:
      path
        ..moveTo(at.dx, at.dy - r * 1.2)
        ..lineTo(at.dx + r * 1.1, at.dy + r * .8)
        ..lineTo(at.dx - r * 1.1, at.dy + r * .8)
        ..close();
    case _Marker.diamond:
      path
        ..moveTo(at.dx, at.dy - r * 1.3)
        ..lineTo(at.dx + r * 1.3, at.dy)
        ..lineTo(at.dx, at.dy + r * 1.3)
        ..lineTo(at.dx - r * 1.3, at.dy)
        ..close();
  }
  // Filled and hollow by turns, one more way apart.
  canvas
    ..drawPath(path, Paint()..color = series.isEven ? color : paper)
    ..drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
}

class _PlotPainter extends CustomPainter {
  _PlotPainter({
    required this.frame,
    required this.series,
    required this.cursor,
    required this.marks,
    required this.path,
    required this.tops,
    required this.colors,
  }) : super(repaint: cursor);

  /// How high the dashed line of each named mark goes.
  final Map<PlotMark, double> tops;

  final bool path;

  final _Frame frame;
  final List<PlotSeries> series;
  final ValueListenable<PlotCursor?> cursor;
  final List<PlotMark> marks;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = frame.plot;
    final grid = Paint()
      ..color = colors.rule
      ..strokeWidth = 1;
    final axis = Paint()
      ..color = colors.ruleStrong
      ..strokeWidth = 1;
    for (final (v, label) in frame.ys) {
      final y = frame.y(v);
      canvas.drawLine(
        Offset(plot.left, y),
        Offset(plot.right, y),
        v == 0 ? axis : grid,
      );
      label.paint(
        canvas,
        Offset(plot.left - 8 - label.width, y - label.height / 2),
      );
    }
    for (final (v, label) in frame.xs) {
      final x = frame.x(v);
      canvas.drawLine(Offset(x, plot.bottom), Offset(x, plot.bottom + 4), axis);
      label.paint(
        canvas,
        Offset(
          (x - label.width / 2).clamp(0.0, size.width - label.width),
          plot.bottom + 6,
        ),
      );
    }
    canvas
      ..drawLine(plot.bottomLeft, plot.bottomRight, axis)
      ..drawLine(plot.topLeft, plot.bottomLeft, axis);

    final lines = series;
    canvas.save();
    canvas.clipRect(plot.inflate(2));
    for (var i = 0; i < lines.length; i++) {
      final points = lines[i].points;
      if (points.isEmpty) continue;
      final color = seriesColor(colors, i);
      final drawn = Path();
      for (final (n, p) in points.indexed) {
        final at = frame.place(p);
        n == 0 ? drawn.moveTo(at.dx, at.dy) : drawn.lineTo(at.dx, at.dy);
      }
      canvas.drawPath(
        _dashed(drawn, _dashes[i % 4]),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.25
          ..strokeCap = StrokeCap.butt
          ..strokeJoin = StrokeJoin.round,
      );
      if (path) continue;
      if (_data(lines[i])) {
        // Data: a dot where each point is.
        for (final p in points) {
          _marker(canvas, frame.place(p), i, color, colors.paper, 3.5);
        }
      } else if (lines.length > 1) {
        // A formula has no points of its own: a few small marks, only to
        // tell its line from the others.
        const apart = 150.0;
        for (final metric in drawn.computeMetrics()) {
          for (
            var at = 24.0 + i * apart / lines.length;
            at < metric.length;
            at += apart
          ) {
            final spot = metric.getTangentForOffset(at)!.position;
            _marker(canvas, spot, i, color, colors.paper, 3);
          }
        }
      }
    }
    canvas.restore();

    if (path) _way(canvas);
    for (final mark in path ? const <PlotMark>[] : marks) {
      if (mark.x < frame.xMin || mark.x > frame.xMax) continue;
      final x = frame.x(mark.x);
      canvas.drawPath(
        _dashed(
          Path()
            ..moveTo(x, tops[mark] ?? plot.top)
            ..lineTo(x, plot.bottom),
          const [3, 3],
        ),
        Paint()
          ..color = colors.ruleStrong
          ..style = PaintingStyle.stroke,
      );
      final y = mark.y;
      canvas.drawCircle(
        Offset(x, y == null ? plot.bottom : frame.y(y)),
        4,
        Paint()..color = colors.ink,
      );
    }

    final at = cursor.value;
    if (at != null && at.series < lines.length) {
      final points = lines[at.series].points;
      if (at.point >= points.length) return;
      final spot = frame.place(points[at.point]);
      canvas
        ..drawLine(
          Offset(spot.dx, plot.top),
          Offset(spot.dx, plot.bottom),
          Paint()..color = colors.ink3,
        )
        ..drawCircle(spot, 7, Paint()..color = colors.paper)
        ..drawCircle(
          spot,
          6,
          Paint()
            ..color = seriesColor(colors, at.series)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        )
        ..drawCircle(spot, 2, Paint()..color = colors.ink);
    }
  }

  /// The steps joined by straight hops, each with its dot; where it stands
  /// now is ringed.
  void _way(Canvas canvas) {
    final at = [
      for (final m in marks)
        if (m.y != null) Offset(frame.x(m.x), frame.y(m.y!)),
    ];
    if (at.isEmpty) return;
    canvas
      ..save()
      ..clipRect(frame.plot.inflate(6));
    final hop = Paint()
      ..color = colors.mark
      ..strokeWidth = 1.5;
    for (var i = 1; i < at.length; i++) {
      canvas.drawLine(at[i - 1], at[i], hop);
    }
    for (final spot in at) {
      canvas.drawCircle(spot, 3, Paint()..color = colors.mark);
    }
    canvas
      ..drawCircle(at.last, 5, Paint()..color = colors.mark)
      ..drawCircle(
        at.last,
        8,
        Paint()
          ..color = colors.mark
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_PlotPainter old) =>
      old.frame != frame ||
      old.series != series ||
      old.marks != marks ||
      old.path != path ||
      old.colors != colors;
}

/// A line's dash and marker, for the legend.
class _SwatchPainter extends CustomPainter {
  const _SwatchPainter(this.color, this.series, {required this.marked});
  final bool marked;
  final Color color;
  final int series;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    canvas.drawPath(
      _dashed(
        Path()
          ..moveTo(0, y)
          ..lineTo(size.width, y),
        _dashes[series % 4],
      ),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.25,
    );
    if (!marked) return;
    _marker(
      canvas,
      Offset(size.width / 2, y),
      series,
      color,
      const Color(0x00000000),
      3.5,
    );
  }

  @override
  bool shouldRepaint(_SwatchPainter old) =>
      old.color != color || old.series != series || old.marked != marked;
}

/// A short line from the end of a line to a name that had to move.
class _LeaderPainter extends CustomPainter {
  const _LeaderPainter(this.ends, this.frame, this.colors);
  final List<_End> ends;
  final _Frame frame;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final end in ends) {
      canvas.drawLine(
        end.at + const Offset(2, 0),
        Offset(frame.plot.right + 10, end.top + end.height / 2),
        Paint()
          ..color = seriesColor(colors, end.series)
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(_LeaderPainter old) => true;
}
