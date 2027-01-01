import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import 'code_block.dart';
import 'data_table.dart';
import 'inline.dart';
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
    final blocks = parseMarkdown(source);
    final gap = base.fontSize! * .8;
    Widget pad(Widget child) => Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
            child: switch (blocks[i]) {
              MdParagraph(:final text) => pad(
                Text.rich(inlineSpan(context, text, base)),
              ),
              MdHeading(:final text, :final level) => pad(
                Semantics(
                  header: true,
                  headingLevel: level + 1,
                  child: Text.rich(
                    inlineSpan(
                      context,
                      text,
                      level <= 2
                          ? context.text.heading
                          : context.text.heading.copyWith(
                              fontSize: base.fontSize,
                            ),
                    ),
                  ),
                ),
              ),
              MdCode(:final code, :final language) =>
                bleed
                    ? CodeBlock(code: code, language: language, bleed: true)
                    : pad(CodeBlock(code: code, language: language)),
              MdList(:final items, :final ordered, :final start) => pad(
                Column(
                  children: [
                    for (var n = 0; n < items.length; n++)
                      Padding(
                        padding: EdgeInsets.only(top: n == 0 ? 0 : 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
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
                            Expanded(
                              child: Text.rich(
                                inlineSpan(context, items[n], base),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              final MdTable table =>
                bleed
                    ? MdTableView(table: table, bleed: true)
                    : pad(MdTableView(table: table)),
            },
          ),
      ],
    );
  }
}
