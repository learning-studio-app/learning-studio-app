/// The card a figure sits in: title, drawing, **Show the numbers** and **Ask
/// about this** (UX §7.13).
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../cards/card_frame.dart';
import '../src/rust/api/types.dart'
    show BarsFigure, DiagramFigure, FigureTable, GridFigure, PlotFigure;
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/maths.dart';
import 'bars_view.dart';
import 'diagram_view.dart';
import 'grid_view.dart';
import 'plot_view.dart';
import 'scale.dart';

const showNumbers = 'Show the numbers';
const hideNumbers = 'Hide the numbers';
const showAsText = 'Show as text';
const hideText = 'Hide the text';
const askAboutThis = 'Ask about this';

String _plain(double v) => formatValue(v);

/// "A → B" for each arrow.
List<(String, String, String?)> _arrows(DiagramFigure figure) {
  final names = {for (final n in figure.nodes) n.id: n.label};
  return [
    for (final e in figure.edges)
      if (names[e.from] != null && names[e.to] != null)
        (names[e.from]!, names[e.to]!, e.label),
  ];
}

String _cell(String s) => s.replaceAll('\n', ' ').replaceAll('|', r'\|');

String _markdownTable(List<String> columns, List<List<String>> rows) => [
  '| ${columns.map(_cell).join(' | ')} |',
  '|${'---|' * columns.length}',
  for (final row in rows) '| ${row.map(_cell).join(' | ')} |',
].join('\n');

/// A chart's numbers under the names as they were written, so that their maths
/// is typeset: the core's own heads are plain words.
FigureTable tableOf(PlotFigure figure) {
  final table = figure.table;
  // A demo's table may have other columns than its lines.
  if (table.columns.length != figure.series.length + 1) return table;
  return FigureTable(
    columns: [
      figure.xLabel.isEmpty ? table.columns.first : figure.xLabel,
      for (final s in figure.series) s.label,
    ],
    rows: table.rows,
  );
}

/// What **Show the numbers** shows, as markdown so that its maths is typeset.
String numbersOf(Object figure) {
  switch (figure) {
    case PlotFigure():
      final table = tableOf(figure);
      return [
        _markdownTable(table.columns, table.rows),
        if (figure.marks.isNotEmpty)
          [
            for (final m in figure.marks)
              if (m.label.isNotEmpty) '- ${m.label}: x ${_plain(m.x)}',
          ].join('\n'),
      ].join('\n\n');
    case BarsFigure():
      return _markdownTable(figure.table.columns, figure.table.rows);
    case DiagramFigure():
      return [
        for (final (from, to, label) in _arrows(figure))
          '- $from → $to${label == null || label.isEmpty ? '' : ' ($label)'}',
      ].join('\n');
    case GridFigure():
      final picked = [
        for (final p in figure.highlight)
          'row ${p.row + 1}, column ${p.col + 1}',
      ];
      return [
        _markdownTable(figure.columns, figure.rows),
        if (picked.isNotEmpty) 'Highlighted: ${picked.join('; ')}.',
      ].join('\n\n');
    default:
      throw ArgumentError.value(figure, 'figure');
  }
}

/// A grid with how strongly to tint each cell.
class ShadedGrid {
  const ShadedGrid(this.figure, this.shades);
  final GridFigure figure;
  final List<List<double>> shades;
}

class FigureCard extends StatefulWidget {
  /// [figure] is a [PlotFigure], a [DiagramFigure] or a [GridFigure].
  const FigureCard(
    this.figure, {
    super.key,
    this.onAsk,
    this.live,
    this.below = const [],
    this.name,
    this.title,
    this.caption,
    this.path = false,
  });

  final Object figure;

  /// Null where there is no model to ask.
  final VoidCallback? onAsk;

  /// The figure as it stands while something moves it: of [figure]'s kind.
  final ValueListenable<Object>? live;

  /// What a demo puts under its drawing, or beside it where there is room.
  final List<Widget> below;

  /// The card's name for a screen reader, when not the kind of figure.
  final String? name;

  /// The card's title, when not the figure's.
  final String? title;

  /// Under the drawing: a demo's sentence.
  final Widget? caption;

  /// [PlotView.path].
  final bool path;

  @override
  State<FigureCard> createState() => _FigureCardState();
}

class _FigureCardState extends State<FigureCard> {
  bool _numbers = false;

  /// A chart's table, for a screen reader while it is not shown.
  String _spoken(FigureTable table) => [
    for (final row in table.rows)
      [
        for (final (i, value) in row.indexed)
          if (i < table.columns.length && value.isNotEmpty)
            '${spokenLabel(context, table.columns[i])} $value',
      ].join(', '),
  ].join('. ');

  @override
  Widget build(BuildContext context) {
    final first = widget.figure;
    final (name, title) = switch (first) {
      PlotFigure() => ('Chart', first.title),
      DiagramFigure() => ('Diagram', first.title),
      GridFigure() => ('Grid', first.title),
      ShadedGrid() => ('Grid', first.figure.title),
      BarsFigure() => ('Chart', ''),
      _ => throw ArgumentError.value(first, 'figure'),
    };
    // Only this part is built again as the figure moves.
    Widget moving(Widget Function(Object figure) build) =>
        switch (widget.live) {
          final live? => ValueListenableBuilder(
            valueListenable: live,
            builder: (context, figure, _) => build(figure),
          ),
          null => build(first),
        };
    final drawing = moving(_drawing);
    final caption = widget.caption ?? const SizedBox.shrink();
    final isGrid = first is GridFigure || first is ShadedGrid;
    final more = moving(_more);
    return CardFrame(
      name: widget.name ?? name,
      title: widget.title ?? title,
      children: [
        if (widget.below.isEmpty) ...[
          drawing,
          caption,
          more,
        ] else
          LayoutBuilder(
            builder: (context, room) {
              final panel = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.below,
              );
              final shown = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [drawing, caption, more],
              );
              return room.maxWidth >= 560
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: shown),
                        const SizedBox(width: 16),
                        Expanded(flex: 2, child: panel),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [shown, const SizedBox(height: 8), panel],
                    );
            },
          ),
        // A grid is text already: there is nothing more to show.
        if (!isGrid || widget.onAsk != null)
          CardActions(spacing: 0, [
            if (!isGrid)
              AppButton(switch (first) {
                DiagramFigure() => _numbers ? hideText : showAsText,
                _ => _numbers ? hideNumbers : showNumbers,
              }, onPressed: () => setState(() => _numbers = !_numbers)),
            if (widget.onAsk case final ask?)
              AppButton(askAboutThis, onPressed: ask),
          ]),
      ],
    );
  }

  Widget _drawing(Object figure) {
    String opening(String alt, String summary) {
      final said = spokenLabel(context, alt).trim();
      final stop = said.endsWith('.') ? '' : '.';
      return '$said$stop $summary.';
    }

    return switch (figure) {
      PlotFigure() => PlotView(
        figure,
        path: widget.path,
        label: opening(figure.alt, figure.summary),
      ),
      BarsFigure() => BarsView(figure, label: '${figure.summary}.'),
      ShadedGrid(figure: final grid, :final shades) => GridFigureView(
        grid,
        shades: shades,
        label: opening(grid.alt, grid.summary),
      ),
      DiagramFigure() => DiagramView(
        figure,
        label: [
          opening(figure.alt, figure.summary),
          for (final sentence in figure.sentences) '$sentence.',
        ].join(' '),
      ),
      GridFigure() => GridFigureView(
        figure,
        label: opening(figure.alt, figure.summary),
      ),
      _ => throw ArgumentError.value(figure, 'figure'),
    };
  }

  /// The numbers or the text, when asked for; else a chart's table for a
  /// screen reader alone.
  Widget _more(Object figure) {
    if (_numbers) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: MarkdownView(numbersOf(figure), style: context.text.bodySmall),
      );
    }
    // Bars and grids are read row by row as they stand.
    if (figure is! PlotFigure) return const SizedBox.shrink();
    return Semantics(
      container: true,
      label: _spoken(tableOf(figure)),
      child: const SizedBox(height: 1, width: double.infinity),
    );
  }
}
