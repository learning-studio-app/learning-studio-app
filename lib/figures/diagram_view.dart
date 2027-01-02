/// Boxes and arrows, laid out by the app (R33.2, UX §7.13): left to right
/// where there is room, else top to bottom, scrolling when it is long.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import 'figure_scroll.dart';
import '../src/rust/api/types.dart' show DiagramFigure, DiagramLayout;

/// The nodes of each layer, in the core's order.
List<List<int>> diagramRanks(DiagramFigure figure) {
  final nodes = figure.nodes;
  final layers = {for (final n in nodes) n.layer}.toList()..sort();
  return [
    for (final layer in layers)
      [
        for (var i = 0; i < nodes.length; i++)
          if (nodes[i].layer == layer) i,
      ]..sort((a, b) => nodes[a].order.compareTo(nodes[b].order)),
  ];
}

class DiagramView extends StatelessWidget {
  const DiagramView(this.figure, {super.key, required this.label});

  final DiagramFigure figure;

  /// What a screen reader is told the drawing is.
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final style = context.text.small.copyWith(color: c.ink, height: 1.3);
    final tallest = math.max(240.0, MediaQuery.sizeOf(context).height * .6);
    return Semantics(
      container: true,
      image: true,
      label: label,
      excludeSemantics: true,
      child: LayoutBuilder(
        builder: (context, room) => _Scrolls(
          maxHeight: tallest,
          child: _Diagram(
            figure: figure,
            room: room.maxWidth,
            scale: scale,
            colors: c,
            children: [
              for (final node in figure.nodes)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: c.surface,
                    border: Border.all(color: c.ruleStrong),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: _Centred(node.label, style),
                ),
              for (final edge in figure.edges)
                ColoredBox(
                  color: c.paper,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: _Centred(
                      edge.label ?? '',
                      style.copyWith(color: c.ink2),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Centred extends StatelessWidget {
  const _Centred(this.text, this.style);
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => DefaultTextStyle.merge(
    textAlign: TextAlign.center,
    child: InlineText(text, style: style),
  );
}

/// Both ways, and no taller than [maxHeight] on the page.
class _Scrolls extends StatefulWidget {
  const _Scrolls({required this.maxHeight, required this.child});
  final double maxHeight;
  final Widget child;

  @override
  State<_Scrolls> createState() => _ScrollsState();
}

class _ScrollsState extends State<_Scrolls> {
  final _down = ScrollController();
  final _across = ScrollController();

  /// Whether there is more above, and below.
  final _more = ValueNotifier((false, false));

  @override
  void dispose() {
    _down.dispose();
    _across.dispose();
    _more.dispose();
    super.dispose();
  }

  bool _measure(ScrollMetrics metrics) {
    if (metrics.axis == Axis.vertical) {
      _more.value = (metrics.extentBefore > 1, metrics.extentAfter > 1);
    }
    return false;
  }

  /// A fade over the edge that hides more of the figure.
  Widget _fade({required bool top}) => Positioned(
    left: 0,
    right: 8,
    top: top ? 0 : null,
    bottom: top ? null : 0,
    height: 32,
    child: IgnorePointer(
      child: ValueListenableBuilder(
        valueListenable: _more,
        builder: (context, more, _) {
          if (!(top ? more.$1 : more.$2)) return const SizedBox.shrink();
          final paper = context.colors.paper;
          return DecoratedBox(
            key: ValueKey(top ? 'fade above' : 'fade below'),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                end: top ? Alignment.bottomCenter : Alignment.topCenter,
                colors: [paper, paper.withValues(alpha: 0)],
              ),
            ),
          );
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _measure(n.metrics),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _measure(n.metrics),
          child: _Cut(
            maxHeight: widget.maxHeight,
            // Both bars stand at the edges of what is seen, and show while
            // there is more to see.
            child: FigureScrollbar(
              controller: _down,
              child: FigureScrollbar(
                controller: _across,
                notificationPredicate: (n) => n.depth == 1,
                child: SingleChildScrollView(
                  controller: _down,
                  primary: false,
                  child: SingleChildScrollView(
                    controller: _across,
                    scrollDirection: Axis.horizontal,
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      _fade(top: true),
      _fade(top: false),
    ],
  );
}

/// No taller than [maxHeight], and where that is too short for the diagram,
/// cut between two layers rather than through a box.
class _Cut extends SingleChildRenderObjectWidget {
  const _Cut({required this.maxHeight, required super.child});
  final double maxHeight;

  @override
  _RenderCut createRenderObject(BuildContext context) => _RenderCut(maxHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderCut renderObject) {
    renderObject
      ..maxHeight = maxHeight
      ..markNeedsLayout();
  }
}

class _RenderCut extends RenderProxyBox {
  _RenderCut(this.maxHeight);
  double maxHeight;

  @override
  void performLayout() {
    void lay(double height) => child!.layout(
      constraints.copyWith(maxHeight: math.min(height, constraints.maxHeight)),
      parentUsesSize: true,
    );
    lay(maxHeight);
    RenderDiagram? diagram;
    void find(RenderObject object) {
      if (object is RenderDiagram) {
        diagram = object;
      } else {
        object.visitChildren(find);
      }
    }

    find(child!);
    final found = diagram;
    if (found != null && found.drawnHeight > maxHeight) {
      // The lowest gap that still leaves most of the room in use.
      final cut = found.gapLines
          .where((y) => y <= maxHeight && y >= maxHeight * .6)
          .lastOrNull;
      if (cut != null) lay(cut);
    }
    size = child!.size;
  }
}

class _Diagram extends MultiChildRenderObjectWidget {
  const _Diagram({
    required this.figure,
    required this.room,
    required this.scale,
    required this.colors,
    required super.children,
  });

  /// One child for each node, then one for each edge's label.
  final DiagramFigure figure;
  final double room;
  final double scale;
  final AppColors colors;

  @override
  RenderDiagram createRenderObject(BuildContext context) =>
      RenderDiagram(figure, room, scale, colors);

  @override
  void updateRenderObject(BuildContext context, RenderDiagram renderObject) {
    renderObject
      ..figure = figure
      ..room = room
      ..scale = scale
      ..colors = colors
      ..markNeedsLayout();
  }
}

class _Place extends ContainerBoxParentData<RenderBox> {}

/// Sizes the boxes, places them by layer and routes the arrows through the
/// gaps between layers, so that no arrow crosses a box.
class RenderDiagram extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Place>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Place> {
  RenderDiagram(this.figure, this.room, this.scale, this.colors);

  DiagramFigure figure;
  double room;
  double scale;
  AppColors colors;

  /// Where each node and each arrow went, for tests as well as painting.
  final nodeRects = <Rect>[];

  /// The middle of each gap between layers, going down: where a cut halves no
  /// box.
  final gapLines = <double>[];

  /// How tall the drawing came out: what [_RenderCut], not its parent, reads.
  double drawnHeight = 0;
  final routes = <List<Offset>>[];
  final _bands = <Rect>[];

  /// Top to bottom, rather than left to right.
  bool get downwards => _downwards;
  bool _downwards = true;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Place) child.parentData = _Place();
  }

  @override
  void performLayout() {
    final boxes = getChildrenAsList();
    final count = figure.nodes.length;
    final nodes = boxes.take(count).toList();
    final labels = boxes.skip(count).toList();
    final ranks = diagramRanks(figure);
    final at = {for (final (i, n) in figure.nodes.indexed) n.id: i};
    final edges = [
      for (final edge in figure.edges) (at[edge.from], at[edge.to]),
    ];
    final rankOf = List.filled(count, 0);
    for (final (r, row) in ranks.indexed) {
      for (final n in row) {
        rankOf[n] = r;
      }
    }
    final labelled = [for (final e in figure.edges) (e.label ?? '').isNotEmpty];

    final most = ranks.fold(1, (m, r) => math.max(m, r.length));
    // Left to right only for a flow whose layers all fit side by side.
    var across = false;
    if (figure.layout == DiagramLayout.flow) {
      for (final node in nodes) {
        node.layout(
          BoxConstraints(maxWidth: 132 * scale),
          parentUsesSize: true,
        );
      }
      for (var i = 0; i < labels.length; i++) {
        labels[i].layout(
          BoxConstraints(maxWidth: 96 * scale),
          parentUsesSize: true,
        );
      }
      var wide = 0.0;
      for (final (r, row) in ranks.indexed) {
        wide += row.fold(0.0, (w, n) => math.max(w, nodes[n].size.width));
        if (r == ranks.length - 1) break;
        var gap = 32.0;
        for (final (i, (a, b)) in edges.indexed) {
          if (labelled[i] && a != null && rankOf[a] == r && b != null) {
            gap = math.max(gap, labels[i].size.width + 36);
          }
        }
        wide += gap;
      }
      across = wide <= room;
    }
    _downwards = !across;

    // Layers further on, and beside one another: main and cross.
    double mainOf(Size s) => across ? s.width : s.height;
    double crossOf(Size s) => across ? s.height : s.width;
    const apart = 12.0;

    final lanes = <int>[
      for (final (i, (a, b)) in edges.indexed)
        if (a != null && b != null && rankOf[b] != rankOf[a] + 1) i,
    ];
    if (!across) {
      // A side lane takes its label's width too.
      var aside = lanes.isEmpty ? 0.0 : 8.0;
      for (final i in lanes) {
        aside += labelled[i] ? 64 : 12;
      }
      final free =
          room - aside - (figure.layout == DiagramLayout.layers ? 16 : 0);
      final widest = ((free - (most - 1) * apart) / most).clamp(
        76.0 * scale.clamp(1.0, 1.5),
        220.0 * scale,
      );
      for (final node in nodes) {
        // Never so narrow that a word breaks: the card scrolls instead.
        final word = node.getMinIntrinsicWidth(double.infinity);
        node.layout(
          BoxConstraints(
            minWidth: math.min(96, widest),
            maxWidth: math.max(widest, word),
          ),
          parentUsesSize: true,
        );
      }
      for (final label in labels) {
        label.layout(BoxConstraints(maxWidth: widest), parentUsesSize: true);
      }
    }

    final outs = [for (var n = 0; n < count; n++) <int>[]];
    final ins = [for (var n = 0; n < count; n++) <int>[]];
    for (final (i, (a, b)) in edges.indexed) {
      if (a == null || b == null) continue;
      outs[a].add(i);
      ins[b].add(i);
    }
    // A label sits by the end that no other arrow shares.
    bool byTarget(int i) =>
        ins[edges[i].$2!].length == 1 || outs[edges[i].$1!].length > 1;

    // The gap before each layer, and one after the last.
    final gaps = [
      for (var r = 0; r <= ranks.length; r++)
        r == 0 || r == ranks.length ? 0.0 : (across ? 32.0 : 28.0),
    ];
    for (final (i, (a, b)) in edges.indexed) {
      if (a == null || b == null) continue;
      if (rankOf[b] == rankOf[a] + 1) {
        if (labelled[i]) {
          gaps[rankOf[b]] = math.max(
            gaps[rankOf[b]],
            mainOf(labels[i].size) + (across ? 36 : 30),
          );
        }
      } else {
        // Room to leave one layer and to come into another.
        gaps[rankOf[a] + 1] = math.max(gaps[rankOf[a] + 1], 24);
        gaps[rankOf[b]] = math.max(gaps[rankOf[b]], 24);
      }
    }
    final band = figure.layout == DiagramLayout.layers ? 8.0 : 0.0;

    final centres = List.filled(count, 0.0);
    final spans = [
      for (final row in ranks)
        row.fold(0.0, (w, n) => w + crossOf(nodes[n].size)) +
            apart * math.max(0, row.length - 1),
    ];
    final span = spans.fold(0.0, math.max);
    for (final (r, row) in ranks.indexed) {
      var c = (span - spans[r]) / 2;
      for (final n in row) {
        centres[n] = c + crossOf(nodes[n].size) / 2;
        c += crossOf(nodes[n].size) + apart;
      }
    }
    // Pulled towards what they join, without changing places or overlapping.
    void settle(Iterable<int> order, List<int> Function(int n) joined) {
      for (final r in order) {
        final row = ranks[r];
        if (row.isEmpty) continue;
        final wanted = [
          for (final n in row)
            () {
              final others = joined(n);
              return others.isEmpty
                  ? centres[n]
                  : others.fold(0.0, (s, m) => s + centres[m]) / others.length;
            }(),
        ];
        double half(int n) => crossOf(nodes[n].size) / 2;
        var floor = 0.0;
        for (var i = 0; i < row.length; i++) {
          final n = row[i];
          centres[n] = math.max(wanted[i], floor + half(n));
          floor = centres[n] + half(n) + apart;
        }
        var ceiling = span;
        for (var i = row.length - 1; i >= 0; i--) {
          final n = row[i];
          centres[n] = math.min(centres[n], ceiling - half(n));
          ceiling = centres[n] - half(n) - apart;
        }
      }
    }

    List<int> next(int n, int by, List<List<int>> list, bool target) => [
      for (final i in list[n])
        if (rankOf[target ? edges[i].$2! : edges[i].$1!] == rankOf[n] + by)
          target ? edges[i].$2! : edges[i].$1!,
    ];
    settle([
      for (var r = 1; r < ranks.length; r++) r,
    ], (n) => next(n, -1, ins, false));
    settle([
      for (var r = ranks.length - 2; r >= 0; r--) r,
    ], (n) => next(n, 1, outs, true));

    // Where each layer starts and ends.
    final leading = lanes.any((i) => rankOf[edges[i].$2!] == 0) ? 20.0 : band;
    final starts = <double>[];
    final ends = <double>[];
    var main = leading;
    for (final (r, row) in ranks.indexed) {
      main += gaps[r] + (r == 0 ? 0 : band * 2);
      starts.add(main);
      main += row.fold(0.0, (m, n) => math.max(m, mainOf(nodes[n].size)));
      ends.add(main);
    }
    main += lanes.any((i) => rankOf[edges[i].$1!] == ranks.length - 1)
        ? 20
        : band;

    gapLines
      ..clear()
      ..addAll([
        if (!across)
          for (var r = 1; r < ranks.length; r++) (ends[r - 1] + starts[r]) / 2,
      ]);
    final margin = band;
    Offset point(double cross, double m) =>
        across ? Offset(m, cross + margin) : Offset(cross + margin, m);

    nodeRects
      ..clear()
      ..addAll([
        for (var n = 0; n < count; n++)
          () {
            final size = nodes[n].size;
            final r = rankOf[n];
            final middle = (starts[r] + ends[r]) / 2;
            final corner = point(
              centres[n] - crossOf(size) / 2,
              middle - mainOf(size) / 2,
            );
            return corner & size;
          }(),
      ]);

    // A place on the side of [n] for arrow [i], in the order of the far ends.
    double port(int n, int i, List<int> list, bool target) {
      double far(int e) => centres[target ? edges[e].$1! : edges[e].$2!];
      final order = [...list]..sort((a, b) => far(a).compareTo(far(b)));
      final side = crossOf(nodes[n].size);
      return centres[n] -
          side / 2 +
          side * (order.indexOf(i) + 1) / (order.length + 1);
    }

    double entry(int r) =>
        across ? nodeRects[ranks[r].first].left : nodeRects[ranks[r].first].top;

    var lane = span + 14;
    var widest = span;
    routes.clear();
    for (final (i, (a, b)) in edges.indexed) {
      final label = labels[i];
      final data = label.parentData! as _Place;
      if (a == null || b == null) {
        routes.add(const []);
        data.offset = Offset.zero;
        continue;
      }
      final from = port(a, i, outs[a], false);
      final to = port(b, i, ins[b], true);
      final aRect = nodeRects[a], bRect = nodeRects[b];
      final leaves = across ? aRect.right : aRect.bottom;
      final arrives = across ? bRect.left : bRect.top;
      final Offset middle;
      if (rankOf[b] == rankOf[a] + 1) {
        final gapStart = ends[rankOf[a]] + band;
        final gapEnd = entry(rankOf[b]) - band;
        final bend = byTarget(i) ? gapStart + 10 : gapEnd - 12;
        routes.add([
          point(from, leaves),
          point(from, bend),
          point(to, bend),
          point(to, arrives),
        ]);
        middle = byTarget(i)
            ? point(to, (bend + arrives) / 2 - 3)
            : point(from, (leaves + bend) / 2);
      } else {
        // A labelled lane keeps its words clear of the lane before it.
        final half = labelled[i] ? crossOf(label.size) / 2 : 0.0;
        lane = math.max(lane, widest + half + 4);
        final out = ends[rankOf[a]] + 10;
        final back = starts[rankOf[b]] - 12;
        routes.add([
          point(from, leaves),
          point(from, out),
          point(lane, out),
          point(lane, back),
          point(to, back),
          point(to, arrives),
        ]);
        middle = point(lane, (out + back) / 2);
        widest = lane + half;
        lane += 12;
      }
      data.offset = middle - label.size.center(Offset.zero);
    }
    widest = lanes.isEmpty ? span : widest + 2;

    final content = across
        ? Size(main, widest + margin * 2)
        : Size(widest + margin * 2, main);
    // Centred where there is room to spare.
    final wide = math.max(content.width, room.isFinite ? room : content.width);
    final shift = Offset((wide - content.width) / 2, 0);
    for (var n = 0; n < count; n++) {
      nodeRects[n] = nodeRects[n].shift(shift);
      (nodes[n].parentData! as _Place).offset = nodeRects[n].topLeft;
    }
    for (final route in routes) {
      for (var i = 0; i < route.length; i++) {
        route[i] += shift;
      }
    }
    for (final label in labels) {
      final data = label.parentData! as _Place;
      data.offset = Offset(
        (data.offset.dx + shift.dx).clamp(
          0.0,
          math.max(0.0, wide - label.size.width),
        ),
        data.offset.dy,
      );
    }
    _bands
      ..clear()
      ..addAll([
        if (band > 0)
          for (var r = 0; r < ranks.length; r++)
            Rect.fromLTRB(0, starts[r] - band, wide, ends[r] + band),
      ]);
    size = constraints.constrain(Size(wide, content.height));
    drawnHeight = size.height;
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas
      ..save()
      ..translate(offset.dx, offset.dy);
    for (final band in _bands) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(band, const Radius.circular(8)),
        Paint()..color = colors.sunken,
      );
    }
    final line = Paint()
      ..color = colors.ink3
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    for (final route in routes) {
      if (route.length < 2) continue;
      canvas.drawPath(_rounded(route), line);
      // The head points the way the last piece goes.
      final tip = route.last;
      final way = tip - route[route.length - 2];
      final angle = way.direction;
      canvas.drawPath(
        Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(
            tip.dx - 8 * math.cos(angle - .45),
            tip.dy - 8 * math.sin(angle - .45),
          )
          ..lineTo(
            tip.dx - 8 * math.cos(angle + .45),
            tip.dy - 8 * math.sin(angle + .45),
          )
          ..close(),
        Paint()..color = colors.ink3,
      );
    }
    canvas.restore();
    var child = firstChild;
    var i = 0;
    while (child != null) {
      final data = child.parentData! as _Place;
      final edge = i - figure.nodes.length;
      if (edge < 0 || (figure.edges[edge].label ?? '').isNotEmpty) {
        context.paintChild(child, data.offset + offset);
      }
      child = data.nextSibling;
      i++;
    }
  }

  /// [points] joined with their corners eased.
  Path _rounded(List<Offset> points) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final at = points[i];
      final before = at - points[i - 1], after = points[i + 1] - at;
      final r = math.min(6.0, math.min(before.distance, after.distance) / 2);
      if (r < .5) {
        path.lineTo(at.dx, at.dy);
        continue;
      }
      final from = at - before / before.distance * r;
      final to = at + after / after.distance * r;
      path
        ..lineTo(from.dx, from.dy)
        ..quadraticBezierTo(at.dx, at.dy, to.dx, to.dy);
    }
    return path..lineTo(points.last.dx, points.last.dy);
  }
}
