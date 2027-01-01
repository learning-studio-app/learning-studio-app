import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import '../controls.dart';
import 'highlighter.dart';
import 'viewer.dart';

/// Width of one monospace column in [style] at the current text scale.
double columnWidth(BuildContext context, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: '0' * 20, style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width / 20;
  painter.dispose();
  return width;
}

/// Breaks long lines at [columns], marking continuations with `↪` and a
/// hanging indent of two characters.
List<TextSpan> wrapSpans(List<TextSpan> spans, int columns) {
  if (columns < 8) return spans;
  final out = <TextSpan>[];
  var column = 0;
  for (final span in spans) {
    final buffer = StringBuffer();
    for (final rune in span.text!.runes) {
      final combining = rune >= 0x300 && rune < 0x370;
      if (rune == 0x0A) {
        column = 0;
      } else if (!combining) {
        if (column >= columns) {
          buffer.write('\n  ↪ ');
          column = 4;
        }
        column++;
      }
      buffer.writeCharCode(rune);
    }
    out.add(TextSpan(text: buffer.toString(), style: span.style));
  }
  return out;
}

class CodeBlock extends StatefulWidget {
  const CodeBlock({
    super.key,
    required this.code,
    required this.language,
    this.bleed = false,
  });

  final String code;
  final String language;

  /// Runs to the window edges (compact).
  final bool bleed;

  @override
  State<CodeBlock> createState() => _CodeBlockState();
}

class _CodeBlockState extends State<CodeBlock> {
  bool _wrap = false;
  bool _copied = false;

  int get _lines => '\n'.allMatches(widget.code).length + 1;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (mounted) setState(() => _copied = true);
  }

  void _expand() => openViewer(
    context,
    title: widget.language.isEmpty ? 'Code' : widget.language,
    code: widget.code,
    language: widget.language,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final style = context.text.code;
    final language = widget.language.isEmpty ? 'text' : widget.language;
    final side = widget.bleed ? 16.0 : 12.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final column = columnWidth(context, style);
        final available = constraints.maxWidth - side * 2;
        final longest = widget.code
            .split('\n')
            .fold(0, (a, line) => math.max(a, line.runes.length));
        final overflows = longest * column > available;
        var spans = highlight(widget.code, widget.language, c, style);
        if (_wrap) spans = wrapSpans(spans, (available / column).floor() - 1);
        final text = Semantics(
          // The summary and the code are read apart.
          container: true,
          explicitChildNodes: true,
          label:
              'Code, ${language == 'python' ? 'Python' : language}, '
              '$_lines ${_lines == 1 ? 'line' : 'lines'}',
          child: Text.rich(TextSpan(children: spans), softWrap: _wrap),
        );
        final padding = EdgeInsets.fromLTRB(side, 4, side, 12);
        return Container(
          decoration: BoxDecoration(
            color: c.sunken,
            borderRadius: BorderRadius.circular(widget.bleed ? 0 : 4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.only(left: side),
                child: Row(
                  children: [
                    Expanded(child: Text(language, style: context.text.meta)),
                    AppIconButton(
                      _wrap ? Icons.wrap_text : Icons.notes,
                      label: _wrap ? 'Stop wrapping lines' : 'Wrap lines',
                      selected: _wrap,
                      color: _wrap ? c.accent : null,
                      onPressed: () => setState(() => _wrap = !_wrap),
                    ),
                    AppIconButton(
                      _copied ? Icons.check : Icons.copy_outlined,
                      label: _copied ? 'Copied' : 'Copy code',
                      onPressed: _copy,
                    ),
                    if (overflows)
                      AppIconButton(
                        Icons.open_in_full,
                        label: 'Open code viewer',
                        onPressed: _expand,
                      ),
                  ],
                ),
              ),
              GestureDetector(
                onDoubleTap: overflows ? _expand : null,
                excludeFromSemantics: true,
                child: _wrap || !overflows
                    ? Padding(padding: padding, child: text)
                    : Stack(
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            padding: padding,
                            child: text,
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            bottom: 0,
                            width: 24,
                            child: EdgeFade(color: c.sunken),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Shows that there is more to the right.
class EdgeFade extends StatelessWidget {
  const EdgeFade({super.key, required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [color.withValues(alpha: 0), color]),
      ),
    ),
  );
}
