import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import '../../src/rust/api/types.dart';
import '../../theme/theme.dart';
import 'math_view.dart';
import 'maths.dart';
import 'parser.dart';

/// Styled spans for one run of inline markdown, its maths typeset.
///
/// [math] is given when [text] has been through [parseMaths] already. A display
/// formula takes a row of the line unless [inCell].
TextSpan inlineSpan(
  BuildContext context,
  String text,
  TextStyle base, {
  List<MathSpan>? math,
  bool inCell = false,
}) {
  final c = context.colors;
  if (math == null) {
    final parsed = parseMaths(context, text);
    (text, math) = (parsed.text, parsed.spans);
  }
  TextStyle code(TextStyle style) => style.copyWith(
    fontFamily: monoFamily,
    fontFamilyFallback: const [mathFamily],
    fontSize: base.fontSize! * .88,
    backgroundColor: c.sunken,
    fontVariations: const [],
  );
  final children = <InlineSpan>[];
  final spans = parseInline(text);
  // Characters of the next run already drawn with a formula's.
  var taken = 0;
  for (final (i, span) in spans.indexed) {
    var style = span.code ? code(base) : base;
    if (span.bold) style = weighted(style, FontWeight.w700);
    if (span.italic) style = style.copyWith(fontStyle: FontStyle.italic);
    void words(String s) {
      if (s.isNotEmpty) children.add(TextSpan(text: s, style: style));
    }

    var last = taken;
    taken = 0;
    for (final m in mathMark.allMatches(span.text, last)) {
      final formula = markedMath(m[0]!, math);
      if (formula == null) continue;
      var before = span.text.substring(last, m.start);
      // An opening bracket or quote goes with a formula set in the line.
      final head = !span.code && formula.typeset && (!formula.display || inCell)
          ? mathHead.stringMatch(before) ?? ''
          : '';
      before = before.substring(0, before.length - head.length);
      words(before);
      last = m.end;
      if (span.code) {
        // The core leaves code alone; should the two disagree, as typed.
        words(formula.source);
      } else if (!formula.typeset) {
        children.add(TextSpan(text: formula.source, style: code(style)));
      } else if (formula.display && !inCell) {
        children.add(
          WidgetSpan(
            child: Builder(
              builder: (context) => MediaQuery.withNoTextScaling(
                child: displayMath(formula, style),
              ),
            ),
          ),
        );
      } else {
        // Punctuation goes with the formula, so that it never wraps alone.
        var tail = mathTail.stringMatch(span.text.substring(last)) ?? '';
        last += tail.length;
        if (last == span.text.length && i + 1 < spans.length) {
          final next = spans[i + 1];
          final more = next.code ? null : mathTail.stringMatch(next.text);
          taken = more?.length ?? 0;
          tail += more ?? '';
        }
        children.add(
          MathWidgetSpan(formula, style: style, head: head, tail: tail),
        );
      }
    }
    words(span.text.substring(last));
  }
  return TextSpan(style: base, children: children);
}

/// A formula in a row of its own.
Widget displayMath(MathSpan formula, TextStyle style) => MathView(
  formula.latex,
  display: true,
  spoken: formula.spoken,
  asTyped: formula.source,
  style: style,
);
