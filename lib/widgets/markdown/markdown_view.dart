import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import 'code_block.dart';
import 'data_table.dart';
import 'inline.dart';
import 'maths.dart';
import 'parser.dart';

class MarkdownView extends StatelessWidget {
  const MarkdownView(
    this.source, {
    super.key,
    this.style,
    this.inset = 0,
    this.bleed = false,
  });

  final String source;
  final TextStyle? style;

  /// Side padding of prose; code and tables ignore it when [bleed] is set.
  final double inset;
  final bool bleed;

  @override
  Widget build(BuildContext context) {
    final base = style ?? context.text.body;
    final parts = splitQuotes(source);
    if (parts.any((p) => p.quoted)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, part)
              in parts.where((p) => p.text.trim().isNotEmpty).indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : base.fontSize! * .8),
              child: part.quoted
                  ? _quote(context, part.text, base)
                  : MarkdownView(
                      part.text,
                      style: style,
                      inset: inset,
                      bleed: bleed,
                    ),
            ),
        ],
      );
    }
    final parsed = parseMaths(context, source);
    final math = parsed.spans;
    final blocks = parseMarkdown(parsed.text);
    final gap = base.fontSize! * .8;
    Widget pad(Widget child) => Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: child,
    );
    // A display formula has a row of its own, even within a paragraph.
    Widget flow(String text, TextStyle style) {
      Widget words(String s) =>
          Text.rich(inlineSpan(context, s, style, math: math));
      final rows = <Widget>[];
      var last = 0;
      void upTo(int end) {
        final before = text.substring(last, end).trim();
        if (before.isNotEmpty) rows.add(words(before));
      }

      for (final m in mathMark.allMatches(text)) {
        final formula = markedMath(m[0]!, math);
        if (formula == null || !formula.display || !formula.typeset) continue;
        upTo(m.start);
        rows.add(displayMath(formula, style));
        last = m.end;
      }
      if (rows.isEmpty) return words(text);
      upTo(text.length);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
            child: switch (blocks[i]) {
              MdRule() => pad(Divider(height: 1, color: context.colors.rule)),
              MdParagraph(:final text) => pad(flow(text, base)),
              MdHeading(:final text, :final level) => pad(
                Semantics(
                  header: true,
                  headingLevel: level + 1,
                  child: flow(
                    text,
                    level <= 2
                        ? context.text.heading
                        : context.text.heading.copyWith(
                            fontSize: base.fontSize,
                          ),
                  ),
                ),
              ),
              MdCode(:final code, :final language) => () {
                // A fence the core read differently keeps its own text.
                final typed = unmarkMaths(code, math, (f) => f.source);
                return bleed
                    ? CodeBlock(code: typed, language: language, bleed: true)
                    : pad(CodeBlock(code: typed, language: language));
              }(),
              MdList(:final items, :final ordered, :final start) => pad(
                Column(
                  children: [
                    for (var n = 0; n < items.length; n++)
                      Padding(
                        padding: EdgeInsets.only(top: n == 0 ? 0 : 4),
                        child: Row(
                          // The mark stays with its line when a formula makes
                          // that line tall.
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            SizedBox(
                              width:
                                  24 *
                                  MediaQuery.textScalerOf(context).scale(10) /
                                  10,
                              child: Text(
                                ordered ? '${start + n}.' : '•',
                                style: base,
                              ),
                            ),
                            Expanded(child: flow(items[n], base)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              final MdTable table =>
                bleed
                    ? MdTableView(table: table, math: math, bleed: true)
                    : pad(MdTableView(table: table, math: math)),
            },
          ),
      ],
    );
  }

  /// Quoted words, set in behind a line.
  Widget _quote(BuildContext context, String text, TextStyle base) => Padding(
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: Container(
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: context.colors.rule, width: 3)),
      ),
      child: MarkdownView(
        text,
        style: base.copyWith(color: context.colors.ink2),
      ),
    ),
  );
}
