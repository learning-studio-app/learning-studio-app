import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/context.dart';
import '../../src/rust/api/types.dart';
import '../controls.dart';
import 'code_block.dart';
import 'data_table.dart';
import 'highlighter.dart';
import 'parser.dart';

/// Full-screen Code or Table viewer (UX §5.6).
Future<void> openViewer(
  BuildContext context, {
  required String title,
  String? code,
  String language = '',
  MdTable? table,
  List<MathSpan> math = const [],
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => _Viewer(
      title: title,
      code: code,
      language: language,
      table: table,
      math: math,
    ),
  ),
);

class _Viewer extends StatefulWidget {
  const _Viewer({
    required this.title,
    required this.code,
    required this.language,
    required this.table,
    required this.math,
  });

  final String title;
  final String? code;
  final String language;
  final MdTable? table;
  final List<MathSpan> math;

  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  double _size = 14;
  bool _wrap = false;

  void _zoom(double delta) =>
      setState(() => _size = (_size + delta).clamp(10, 20));

  @override
  Widget build(BuildContext context) {
    final code = widget.code;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
        for (final control in [true, false]) ...{
          SingleActivator(
            LogicalKeyboardKey.equal,
            control: control,
            meta: !control,
          ): () =>
              _zoom(1),
          SingleActivator(
            LogicalKeyboardKey.minus,
            control: control,
            meta: !control,
          ): () =>
              _zoom(-1),
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    AppIconButton(
                      Icons.close,
                      label: 'Close viewer',
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(widget.title, style: context.text.label),
                    ),
                    if (code != null) ...[
                      AppIconButton(
                        Icons.text_decrease,
                        label: 'Smaller text',
                        onPressed: () => _zoom(-1),
                      ),
                      AppIconButton(
                        Icons.text_increase,
                        label: 'Larger text',
                        onPressed: () => _zoom(1),
                      ),
                      AppIconButton(
                        Icons.wrap_text,
                        label: 'Wrap lines',
                        selected: _wrap,
                        onPressed: () => setState(() => _wrap = !_wrap),
                      ),
                      AppIconButton(
                        Icons.copy_outlined,
                        label: 'Copy code',
                        onPressed: () =>
                            Clipboard.setData(ClipboardData(text: code)),
                      ),
                    ],
                  ],
                ),
                const Rule(),
                Expanded(
                  child: code == null
                      ? TableViewerBody(table: widget.table!, math: widget.math)
                      : _code(context, code),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _code(BuildContext context, String code) {
    final style = context.text.code.copyWith(fontSize: _size, height: 1.5);
    return LayoutBuilder(
      builder: (context, constraints) {
        var spans = highlight(code, widget.language, context.colors, style);
        if (_wrap) {
          spans = wrapSpans(
            spans,
            ((constraints.maxWidth - 32) / columnWidth(context, style))
                    .floor() -
                1,
          );
        }
        final text = Padding(
          padding: const EdgeInsets.all(16),
          child: Text.rich(TextSpan(children: spans), softWrap: _wrap),
        );
        return GestureDetector(
          onScaleUpdate: (d) {
            if (d.pointerCount > 1) {
              _zoom((d.scale - 1) * 1.5);
            }
          },
          child: SingleChildScrollView(
            child: _wrap
                ? SizedBox(width: constraints.maxWidth, child: text)
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: text,
                  ),
          ),
        );
      },
    );
  }
}
