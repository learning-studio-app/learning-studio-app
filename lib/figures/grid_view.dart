/// A grid of cells with some picked out (R33.2, UX §7.13): a matrix, a table,
/// the shapes of tensors.
library;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';
import 'figure_scroll.dart';
import '../src/rust/api/types.dart' show GridCell, GridFigure;

class GridFigureView extends StatefulWidget {
  const GridFigureView(this.figure, {super.key, required this.label});

  final GridFigure figure;
  final String label;

  @override
  State<GridFigureView> createState() => _GridFigureViewState();
}

class _GridFigureViewState extends State<GridFigureView> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final figure = widget.figure;
    final header = figure.columns.isNotEmpty;
    final count = [
      figure.columns.length,
      for (final row in figure.rows) row.length,
    ].fold(0, (a, b) => a > b ? a : b);

    Widget cell(String text, {int? row, required int column}) {
      final head = row == null;
      final picked =
          !head && figure.highlight.contains(GridCell(row: row, col: column));
      final style = head
          ? weighted(context.text.small, FontWeight.w600)
          : context.text.small.copyWith(
              color: c.ink,
              fontWeight: picked ? FontWeight.w700 : null,
              fontVariations: picked
                  ? const [FontVariation('wght', 700)]
                  : null,
            );
      final name = [
        if (!head && header && column < figure.columns.length)
          '${spokenLabel(context, figure.columns[column])}:',
        spokenLabel(context, text),
        if (picked) 'highlighted',
      ].join(' ');
      return Semantics(
        container: true,
        header: head || column == 0,
        label: name,
        excludeSemantics: true,
        // A border and a tint, never the tint alone.
        child: Container(
          key: picked ? ValueKey(('picked', row, column)) : null,
          margin: const EdgeInsets.all(2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          constraints: const BoxConstraints(minWidth: 44, maxWidth: 220),
          alignment: Alignment.center,
          decoration: picked
              ? BoxDecoration(
                  color: c.accentTint,
                  border: Border.all(color: c.accent, width: 2),
                  borderRadius: BorderRadius.circular(4),
                )
              : null,
          child: InlineText(text, style: style),
        ),
      );
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: widget.label,
      child: LayoutBuilder(
        builder: (context, room) => FigureScrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: room.maxWidth),
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
                defaultVerticalAlignment:
                    TableCellVerticalAlignment.intrinsicHeight,
                border: TableBorder(
                  top: BorderSide(color: c.ruleStrong),
                  bottom: BorderSide(color: c.ruleStrong),
                  horizontalInside: BorderSide(color: c.rule),
                  verticalInside: BorderSide(color: c.rule),
                ),
                children: [
                  if (header)
                    TableRow(
                      decoration: BoxDecoration(color: c.sunken),
                      children: [
                        for (var i = 0; i < count; i++)
                          cell(
                            i < figure.columns.length ? figure.columns[i] : '',
                            column: i,
                          ),
                      ],
                    ),
                  for (final (r, row) in figure.rows.indexed)
                    TableRow(
                      children: [
                        for (var i = 0; i < count; i++)
                          cell(i < row.length ? row[i] : '', row: r, column: i),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
