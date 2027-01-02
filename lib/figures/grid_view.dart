/// A grid of cells with some picked out (R33.2, UX §7.13): a matrix, a table,
/// the shapes of tensors.
library;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';
import 'figure_scroll.dart';
import '../src/rust/api/types.dart' show GridCell, GridFigure;

/// The tint of a cell of heat [shade], pale enough for the text on it.
Color heatColor(AppColors c, double shade) => Color.alphaBlend(
  c.accent.withValues(alpha: .34 * shade.clamp(0, 1)),
  c.paper,
);

class GridFigureView extends StatefulWidget {
  const GridFigureView(
    this.figure, {
    super.key,
    required this.label,
    this.shades,
  });

  final GridFigure figure;
  final String label;

  /// How strongly each cell is tinted, 0 to 1: a heat grid, drawn closely
  /// so that a sentence's worth of columns fits a phone.
  final List<List<double>>? shades;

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
      final shades = widget.shades;
      final heat = !head && shades != null && row < shades.length
          ? (column < shades[row].length ? shades[row][column] : 0.0)
          : 0.0;
      return Semantics(
        container: true,
        header: head || column == 0,
        role: head ? SemanticsRole.columnHeader : null,
        label: name,
        excludeSemantics: true,
        // A border and a tint, never the tint alone.
        child: Container(
          key: picked ? ValueKey(('picked', row, column)) : null,
          margin: const EdgeInsets.all(2),
          padding: EdgeInsets.symmetric(
            horizontal: shades == null ? 10 : 4,
            vertical: 8,
          ),
          constraints: BoxConstraints(
            minWidth: shades == null ? 44 : 36,
            maxWidth: 220,
          ),
          alignment: Alignment.center,
          decoration: picked || heat > 0
              ? BoxDecoration(
                  // The number says it too: the tint is never alone.
                  color: shades == null ? c.accentTint : heatColor(c, heat),
                  border: picked
                      ? Border.all(
                          color: shades == null ? c.accent : c.ink,
                          width: 2,
                        )
                      : null,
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
                // A heat grid is numbers, all of a height: it is spared the
                // second measuring, while a slider moves it.
                defaultVerticalAlignment: widget.shades == null
                    ? TableCellVerticalAlignment.intrinsicHeight
                    : TableCellVerticalAlignment.middle,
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
