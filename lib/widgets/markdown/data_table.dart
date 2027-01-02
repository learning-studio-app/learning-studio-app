import 'dart:math' as math_;

import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import '../../src/rust/api/types.dart';
import '../../theme/theme.dart';
import '../controls.dart';
import 'code_block.dart';
import 'inline.dart';
import 'maths.dart';
import 'parser.dart';
import 'viewer.dart';

const _padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

TextSpan _cell(
  BuildContext context,
  String cell,
  bool header,
  List<MathSpan> math,
) => inlineSpan(
  context,
  cell,
  header
      ? weighted(context.text.label, FontWeight.w600)
      : context.text.bodySmall,
  math: math,
  inCell: true,
);

List<MathWidgetSpan> _formulas(InlineSpan span) {
  final found = <MathWidgetSpan>[];
  span.visitChildren((child) {
    if (child is MathWidgetSpan) found.add(child);
    return true;
  });
  return found;
}

/// Hands the sizes of the table's formulas to [builder].
Widget _sized(
  BuildContext context,
  MdTable table,
  List<MathSpan> math,
  Widget Function(
    BuildContext context,
    PlaceholderDimensions Function(MathWidgetSpan span) sizeOf,
  )
  builder,
) => MathSizes(
  formulas: {
    if (math.isNotEmpty)
      for (final (r, row) in [table.header, ...table.rows].indexed)
        for (final cell in row)
          for (final span in _formulas(_cell(context, cell, r == 0, math)))
            span.formula,
  },
  builder: builder,
);

/// Column widths and row heights, so that a pinned column lines up.
(List<double>, List<double>) _measure(
  BuildContext context,
  MdTable table,
  List<MathSpan> math,
  PlaceholderDimensions Function(MathWidgetSpan span) sizeOf,
) {
  final scaler = MediaQuery.textScalerOf(context);
  final scale = scaler.scale(10) / 10;
  final all = [table.header, ...table.rows];
  TextPainter painter(String cell, bool header, double max) {
    final span = _cell(context, cell, header, math);
    final painter = TextPainter(
      text: span,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    );
    final formulas = _formulas(span);
    if (formulas.isNotEmpty) {
      painter.setPlaceholderDimensions([
        for (final formula in formulas)
          () {
            final size = sizeOf(formula);
            // A formula wider than its cell scrolls in it.
            return size.size.width <= max
                ? size
                : PlaceholderDimensions(
                    size: Size(max, size.size.height),
                    alignment: size.alignment,
                    baseline: size.baseline,
                    baselineOffset: size.baselineOffset,
                  );
          }(),
      ]);
    }
    return painter..layout(maxWidth: max);
  }

  final widths = <double>[
    for (var c = 0; c < table.header.length; c++)
      [
        for (var r = 0; r < all.length; r++)
          () {
            final p = painter(all[r][c], r == 0, double.infinity);
            final w = p.maxIntrinsicWidth.ceilToDouble() + 25;
            p.dispose();
            return w;
          }(),
      ].reduce(math_.max).clamp(88.0, 240.0 * math_.max(1, scale * .75)),
  ];
  final heights = <double>[
    for (var r = 0; r < all.length; r++)
      [
        for (var c = 0; c < widths.length; c++)
          () {
            final p = painter(all[r][c], r == 0, widths[c] - 24);
            final h = p.height.ceilToDouble() + 17;
            p.dispose();
            return h;
          }(),
      ].reduce(math_.max),
  ];
  return (widths, heights);
}

class TableCells extends StatelessWidget {
  const TableCells({
    super.key,
    required this.table,
    required this.widths,
    required this.heights,
    required this.from,
    required this.to,
    this.rows,
    this.pinnedEdge = false,
    this.math = const [],
  });

  final MdTable table;

  /// The formulas the table's marks stand for.
  final List<MathSpan> math;
  final List<double> widths;
  final List<double> heights;
  final int from;
  final int to;

  /// Row indexes to draw; the header is row 0.
  final List<int>? rows;
  final bool pinnedEdge;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final all = [table.header, ...table.rows];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final r in rows ?? List.generate(all.length, (i) => i))
          Container(
            height: heights[r],
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.rule)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var col = from; col < to; col++)
                  Container(
                    width: widths[col],
                    height: heights[r],
                    padding: _padding,
                    decoration: pinnedEdge && col == to - 1
                        ? BoxDecoration(
                            border: Border(
                              right: BorderSide(color: c.ruleStrong),
                            ),
                          )
                        : null,
                    child: Semantics(
                      header: r == 0 || col == 0,
                      label: r == 0 || col == 0
                          ? null
                          : unmarkMaths(
                              '${table.header[col]}: ${all[r][col]}',
                              math,
                              (f) => f.spoken,
                            ),
                      excludeSemantics: r != 0 && col != 0,
                      child: Text.rich(
                        _cell(context, all[r][col], r == 0, math),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class MdTableView extends StatelessWidget {
  const MdTableView({
    super.key,
    required this.table,
    this.math = const [],
    this.bleed = false,
  });
  final MdTable table;
  final List<MathSpan> math;
  final bool bleed;

  @override
  Widget build(BuildContext context) => _sized(context, table, math, _table);

  Widget _table(
    BuildContext context,
    PlaceholderDimensions Function(MathWidgetSpan span) sizeOf,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final (widths, heights) = _measure(context, table, math, sizeOf);
      final total = widths.fold(0.0, (a, b) => a + b);
      final columns = widths.length;
      if (total <= constraints.maxWidth) {
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: bleed ? 16 : 0),
          child: total <= constraints.maxWidth - (bleed ? 32 : 0)
              ? TableCells(
                  math: math,
                  table: table,
                  widths: widths,
                  heights: heights,
                  from: 0,
                  to: columns,
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: TableCells(
                    math: math,
                    table: table,
                    widths: widths,
                    heights: heights,
                    from: 0,
                    to: columns,
                  ),
                ),
        );
      }
      final pin = widths.first <= constraints.maxWidth * .6;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: AppIconButton(
              Icons.open_in_full,
              label: 'Open table viewer',
              onPressed: () =>
                  openViewer(context, title: 'Table', table: table, math: math),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pin)
                TableCells(
                  math: math,
                  table: table,
                  widths: widths,
                  heights: heights,
                  from: 0,
                  to: 1,
                  pinnedEdge: true,
                ),
              Expanded(
                child: Stack(
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: TableCells(
                        math: math,
                        table: table,
                        widths: widths,
                        heights: heights,
                        from: pin ? 1 : 0,
                        to: columns,
                      ),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: 24,
                      child: EdgeFade(color: context.colors.paper),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

/// Both-axis pan with the header row pinned.
class TableViewerBody extends StatelessWidget {
  const TableViewerBody({super.key, required this.table, this.math = const []});
  final MdTable table;
  final List<MathSpan> math;

  @override
  Widget build(BuildContext context) => _sized(context, table, math, _body);

  Widget _body(
    BuildContext context,
    PlaceholderDimensions Function(MathWidgetSpan span) sizeOf,
  ) {
    final (widths, heights) = _measure(context, table, math, sizeOf);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        width: widths.fold<double>(0, (a, b) => a + b),
        child: Column(
          children: [
            TableCells(
              math: math,
              table: table,
              widths: widths,
              heights: heights,
              from: 0,
              to: widths.length,
              rows: const [0],
            ),
            Expanded(
              child: SingleChildScrollView(
                child: TableCells(
                  math: math,
                  table: table,
                  widths: widths,
                  heights: heights,
                  from: 0,
                  to: widths.length,
                  rows: [for (var i = 1; i <= table.rows.length; i++) i],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
