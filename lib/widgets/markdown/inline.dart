import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import '../../theme/theme.dart';
import 'parser.dart';

/// Styled spans for one run of inline markdown.
TextSpan inlineSpan(BuildContext context, String text, TextStyle base) {
  final c = context.colors;
  return TextSpan(
    style: base,
    children: [
      for (final span in parseInline(text))
        () {
          var style = base;
          if (span.code) {
            style = base.copyWith(
              fontFamily: monoFamily,
              fontFamilyFallback: const [mathFamily],
              fontSize: base.fontSize! * .88,
              backgroundColor: c.sunken,
              fontVariations: const [],
            );
          }
          if (span.bold) style = weighted(style, FontWeight.w700);
          if (span.italic) style = style.copyWith(fontStyle: FontStyle.italic);
          return TextSpan(text: span.text, style: style);
        }(),
    ],
  );
}
