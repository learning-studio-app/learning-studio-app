import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import '../../theme/theme.dart';
import '../controls.dart';
import 'code_block.dart';
import 'inline.dart';
import 'parser.dart';
import 'viewer.dart';

const _padding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);

/// Column widths and row heights, so that a pinned column lines up.
(List<double>, List<double>) _measure(BuildContext context, MdTable table) {
  final text = context.text;
  final scaler = MediaQuery.textScalerOf(context);
  final scale = scaler.scale(10) / 10;
  final all = [table.header, ...table.rows];
  TextPainter painter(String cell, bool header, double max) => TextPainter(
    text: inlineSpan(
      context,
      cell,
      header ? weighted(text.label, FontWeight.w600) : text.bodySmall,
    ),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout(maxWidth: max);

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
      ].reduce(math.max).clamp(88.0, 240.0 * math.max(1, scale * .75)),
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
      ].reduce(math.max),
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
  });

  final MdTable table;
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
                          : '${table.header[col]}: ${all[r][col]}',
                      excludeSemantics: r != 0 && col != 0,
                      child: Text.rich(
                        inlineSpan(
                          context,
                          all[r][col],
                          r == 0
                              ? weighted(context.text.label, FontWeight.w600)
                              : context.text.bodySmall,
                        ),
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
  const MdTableView({super.key, required this.table, this.bleed = false});
  final MdTable table;
  final bool bleed;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final (widths, heights) = _measure(context, table);
      final total = widths.fold(0.0, (a, b) => a + b);
      final columns = widths.length;
      if (total <= constraints.maxWidth) {
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: bleed ? 16 : 0),
          child: total <= constraints.maxWidth - (bleed ? 32 : 0)
              ? TableCells(
                  table: table,
                  widths: widths,
                  heights: heights,
                  from: 0,
                  to: columns,
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: TableCells(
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
                  openViewer(context, title: 'Table', table: table),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pin)
                TableCells(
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
  const TableViewerBody({super.key, required this.table});
  final MdTable table;

  @override
  Widget build(BuildContext context) {
    final (widths, heights) = _measure(context, table);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SizedBox(
        width: widths.fold<double>(0, (a, b) => a + b),
        child: Column(
          children: [
            TableCells(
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
