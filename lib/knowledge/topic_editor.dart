import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';

/// The page without its header, which the preview does not render.
String pageBody(String text) {
  final header = RegExp(
    r'^---\r?\n.*?^---\r?$\n?',
    multiLine: true,
    dotAll: true,
  ).firstMatch(text);
  return header != null && header.start == 0
      ? text.substring(header.end)
      : text;
}

/// A whole page as Markdown, **Done** · **Cancel** (UX §7.10.4). Side by side
/// with its preview on a wide screen, else one of the two at a time.
class TopicEditor extends StatefulWidget {
  const TopicEditor({
    super.key,
    required this.controller,
    required this.onDone,
    required this.onCancel,
    this.prompt,
  });

  final TextEditingController controller;
  final Future<void> Function() onDone;
  final VoidCallback onCancel;

  /// Shown in the empty editor of About you.
  final String? prompt;

  @override
  State<TopicEditor> createState() => _TopicEditorState();
}

class _TopicEditorState extends State<TopicEditor> {
  bool _preview = false;
  bool _saving = false;

  Future<void> _done() async {
    if (_saving) return;
    setState(() => _saving = true);
    await widget.onDone();
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final wide = context.layout.expanded;
    final mono = context.text.code.copyWith(fontSize: 14, height: 22 / 14);
    final field = TextField(
      controller: widget.controller,
      style: mono,
      maxLines: null,
      minLines: 16,
      autofocus: context.layout.keys,
      keyboardType: TextInputType.multiline,
      decoration: InputDecoration(
        hintText: widget.prompt,
        hintMaxLines: 4,
        border: const OutlineInputBorder(),
      ),
    );
    final preview = Semantics(
      label: 'Preview',
      container: true,
      explicitChildNodes: true,
      child: ValueListenableBuilder(
        valueListenable: widget.controller,
        builder: (context, value, _) =>
            MarkdownView(pageBody(value.text), style: context.text.bodySmall),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppButton('Done', kind: ButtonKind.filled, onPressed: _done),
            AppButton('Cancel', onPressed: widget.onCancel),
            if (!wide)
              AppButton(
                _preview ? 'Keep writing' : 'Preview',
                kind: ButtonKind.outlined,
                onPressed: () => setState(() => _preview = !_preview),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          "Write anything. If you change one of my sentences it becomes "
          "yours, and I'll stop updating it.",
          style: context.text.small.copyWith(color: c.ink2),
        ),
        const SizedBox(height: 8),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: field),
              const SizedBox(width: 24),
              Expanded(child: preview),
            ],
          )
        else if (_preview)
          preview
        else
          field,
      ],
    );
  }
}
