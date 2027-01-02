import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/marks.dart';
import '../widgets/markdown/maths.dart';

const _most = 6;

/// The concept with its direct neighbours (UX §7.4): vertical below 1024,
/// horizontal from there. Edges are drawn from the laid-out nodes.
class NeighbourDiagram extends StatefulWidget {
  const NeighbourDiagram({
    super.key,
    required this.detail,
    required this.onOpen,
    required this.onMore,
    required this.horizontal,
  });

  final ConceptDetail detail;
  final ValueChanged<String> onOpen;
  final VoidCallback onMore;
  final bool horizontal;

  @override
  State<NeighbourDiagram> createState() => _NeighbourDiagramState();
}

class _NeighbourDiagramState extends State<NeighbourDiagram> {
  final _stack = GlobalKey();
  final _centre = GlobalKey();
  final _keys = <String, GlobalKey>{};
  List<(Offset, Offset, bool)> _edges = const [];

  GlobalKey _key(String id) => _keys.putIfAbsent(id, GlobalKey.new);

  List<ConceptRow> _shown(List<ConceptRow> rows) =>
      rows.length > _most ? rows.sublist(0, _most - 1) : rows;

  void _measure() {
    if (!mounted) return;
    final root = _stack.currentContext?.findRenderObject() as RenderBox?;
    final centre = _centre.currentContext?.findRenderObject() as RenderBox?;
    if (root == null || centre == null) return;
    Rect rect(RenderBox box) =>
        box.localToGlobal(Offset.zero, ancestor: root) & box.size;
    final middle = rect(centre);
    final edges = <(Offset, Offset, bool)>[];
    void connect(List<ConceptRow> rows, {required bool before}) {
      for (final row in _shown(rows)) {
        final box =
            _keys[row.conceptId]?.currentContext?.findRenderObject()
                as RenderBox?;
        if (box == null) continue;
        final node = rect(box);
        edges.add(
          widget.horizontal
              ? before
                    ? (node.centerRight, middle.centerLeft, false)
                    : (middle.centerRight, node.centerLeft, true)
              : before
              ? (node.bottomCenter, middle.topCenter, false)
              : (middle.bottomCenter, node.topCenter, true),
        );
      }
    }

    connect(widget.detail.prerequisites, before: true);
    connect(widget.detail.dependents, before: false);
    if (edges.toString() != _edges.toString()) setState(() => _edges = edges);
  }

  Widget _node(ConceptRow row) => ConstrainedBox(
    key: _key(row.conceptId),
    constraints: const BoxConstraints(maxWidth: 200),
    child: Tappable(
      onTap: () => widget.onOpen(row.conceptId),
      label: '${row.title}, ${conceptStatusWord(row.status)}',
      radius: 24,
      background: context.colors.surface,
      alignment: Alignment.center,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: context.colors.ruleStrong),
          borderRadius: BorderRadius.circular(24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StatusMark(row),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                plainLabel(context, row.title),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.text.small.copyWith(color: context.colors.ink),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  List<Widget> _side(List<ConceptRow> rows) => [
    for (final row in _shown(rows)) _node(row),
    if (rows.length > _most)
      AppButton(
        '+${rows.length - _most + 1} more',
        kind: ButtonKind.outlined,
        onPressed: widget.onMore,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final c = context.colors;
    final detail = widget.detail;
    final centre = Container(
      key: _centre,
      constraints: const BoxConstraints(minHeight: 48, maxWidth: 220),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: c.accentTint,
        border: Border.all(color: c.accent, width: 2),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Text(
        plainLabel(context, detail.row.title),
        textAlign: TextAlign.center,
        style: context.text.button,
      ),
    );
    Widget column(List<ConceptRow> rows) => Expanded(
      flex: 3,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final node in _side(rows))
            Padding(padding: const EdgeInsets.only(bottom: 8), child: node),
        ],
      ),
    );
    Widget row(List<ConceptRow> rows) => Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: _side(rows),
    );
    final body = widget.horizontal
        ? Row(
            children: [
              column(detail.prerequisites),
              const SizedBox(width: 40),
              Flexible(flex: 3, child: centre),
              const SizedBox(width: 40),
              column(detail.dependents),
            ],
          )
        : Column(
            children: [
              row(detail.prerequisites),
              const SizedBox(height: 40),
              centre,
              const SizedBox(height: 40),
              row(detail.dependents),
            ],
          );
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowRight): NextFocusIntent(),
        SingleActivator(LogicalKeyboardKey.arrowDown): NextFocusIntent(),
        SingleActivator(LogicalKeyboardKey.arrowLeft): PreviousFocusIntent(),
        SingleActivator(LogicalKeyboardKey.arrowUp): PreviousFocusIntent(),
      },
      child: FocusTraversalGroup(
        child: CustomPaint(
          key: _stack,
          painter: _Edges(_edges, c.ruleStrong),
          child: SizedBox(width: double.infinity, child: body),
        ),
      ),
    );
  }
}

class _StatusMark extends StatelessWidget {
  const _StatusMark(this.row);
  final ConceptRow row;

  @override
  Widget build(BuildContext context) => row.openGapSeverity != null
      ? SeverityMark(row.openGapSeverity!)
      : Ladder.mastery(row.status);
}

class _Edges extends CustomPainter {
  _Edges(this.edges, this.color);
  final List<(Offset, Offset, bool)> edges;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (final (from, to, dashed) in edges) {
      if (!dashed) {
        canvas.drawLine(from, to, paint);
        continue;
      }
      final length = (to - from).distance;
      for (var at = 0.0; at < length; at += 8) {
        canvas.drawLine(
          Offset.lerp(from, to, at / length)!,
          Offset.lerp(from, to, ((at + 4) / length).clamp(0, 1))!,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Edges old) => old.edges != edges || old.color != color;
}
