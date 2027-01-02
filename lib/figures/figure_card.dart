/// The card a figure sits in: title, drawing, **Show the numbers** and **Ask
/// about this** (UX §7.13).
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../cards/card_frame.dart';
import '../src/rust/api/types.dart'
    show DiagramFigure, FigureTable, GridFigure, PlotFigure, PlotSeries;
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/maths.dart';
import 'diagram_view.dart';
import 'grid_view.dart';
import 'plot_view.dart';
import 'scale.dart';

const showNumbers = 'Show the numbers';
const hideNumbers = 'Hide the numbers';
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

/// What **Show the numbers** shows, as markdown so that its maths is typeset.
String numbersOf(Object figure) {
  switch (figure) {
    case PlotFigure():
      final table = figure.table;
      return [
        _markdownTable(table.columns, table.rows),
        if (figure.marks.isNotEmpty)
          [for (final m in figure.marks) '- ${m.label}: x ${_plain(m.x)}']
              .join('\n'),
      ].join('\n\n');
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

class FigureCard extends StatefulWidget {
  /// [figure] is a [PlotFigure], a [DiagramFigure] or a [GridFigure].
  const FigureCard(this.figure, {super.key, this.onAsk, this.live});

  final Object figure;

  /// Null where there is no model to ask.
  final VoidCallback? onAsk;

  /// A plot's lines as something moves them.
  final ValueListenable<List<PlotSeries>>? live;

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
    final figure = widget.figure;
    String opening(String alt, String summary) {
      final said = spokenLabel(context, alt).trim();
      final stop = said.endsWith('.') ? '' : '.';
      return '$said$stop $summary.';
    }

    final (name, title, drawing) = switch (figure) {
      PlotFigure() => (
        'Chart',
        figure.title,
        PlotView(
          figure,
          live: widget.live,
          label: opening(figure.alt, figure.summary),
        ) as Widget,
      ),
      DiagramFigure() => (
        'Diagram',
        figure.title,
        DiagramView(
          figure,
          label: [
            opening(figure.alt, figure.summary),
            for (final sentence in figure.sentences) '$sentence.',
          ].join(' '),
        ),
      ),
      GridFigure() => (
        'Grid',
        figure.title,
        GridFigureView(figure, label: opening(figure.alt, figure.summary)),
      ),
      _ => throw ArgumentError.value(figure, 'figure'),
    };
    return CardFrame(
      name: name,
      title: title,
      children: [
        drawing,
        if (figure is PlotFigure && !_numbers)
          Semantics(
            container: true,
            label: _spoken(figure.table),
            child: const SizedBox(height: 1, width: double.infinity),
          ),
        if (_numbers) ...[
          const SizedBox(height: 8),
          MarkdownView(numbersOf(figure), style: context.text.bodySmall),
        ],
        CardActions([
          AppButton(
            _numbers ? hideNumbers : showNumbers,
            onPressed: () => setState(() => _numbers = !_numbers),
          ),
          if (widget.onAsk case final ask?)
            AppButton(askAboutThis, onPressed: ask),
        ]),
      ],
    );
  }
}
