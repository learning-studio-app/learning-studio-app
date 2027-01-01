import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

final _python = RegExp(
  r'(#[^\n]*)'
  r'|((?:\b[rbfRBF]{1,2})?(?:"""[\s\S]*?"""|'
  "'''"
  r'[\s\S]*?'
  "'''"
  r'|"(?:\\.|[^"\\\n])*"|'
  r"'(?:\\.|[^'\\\n])*'))"
  r'|(^[ \t]*@[\w.]+)'
  r'|\b(False|None|True|and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|nonlocal|not|or|pass|raise|return|try|while|with|yield)\b'
  r'|\b(0x[\da-fA-F_]+|\d[\d_]*(?:\.\d*)?(?:[eE][+-]?\d+)?j?)\b',
  multiLine: true,
);

/// Colours a Python block (UX §9.2); other languages are plain.
List<TextSpan> highlight(
  String code,
  String language,
  AppColors c,
  TextStyle base,
) {
  if (language != 'python' && language != 'py') {
    return [TextSpan(text: code, style: base)];
  }
  final spans = <TextSpan>[];
  var last = 0;
  for (final m in _python.allMatches(code)) {
    if (m.start > last) {
      spans.add(TextSpan(text: code.substring(last, m.start), style: base));
    }
    final style = m.group(1) != null
        ? base.copyWith(color: c.ink3, fontStyle: FontStyle.italic)
        : m.group(2) != null
        ? base.copyWith(color: c.mark)
        : m.group(3) != null
        ? base.copyWith(color: c.sevModerate)
        : m.group(4) != null
        ? base.copyWith(color: c.accent)
        : base.copyWith(color: c.stretch);
    spans.add(TextSpan(text: m.group(0), style: style));
    last = m.end;
  }
  if (last < code.length) {
    spans.add(TextSpan(text: code.substring(last), style: base));
  }
  return spans;
}
