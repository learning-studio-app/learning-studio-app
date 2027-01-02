import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../widgets/markdown/code_block.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/teacher_line.dart';
import 'card_frame.dart';
import 'card_scope.dart';

// The cards whose words the model wrote: nothing to act on but Copy.

List<String> _strings(Object? value) => (value! as List).cast<String>();

/// One list entry, read as "1. text" rather than as two stray nodes.
Widget _entry(BuildContext context, String mark, String textMd) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: MergeSemantics(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 24),
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(mark, style: voiceStyle(context)),
          ),
        ),
        Expanded(child: MarkdownView(textMd, style: voiceStyle(context))),
      ],
    ),
  ),
);

Widget stepsCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final items = _strings(data['items']);
    return CardFrame(
      name: 'Steps',
      title: data['title'] as String?,
      children: [
        for (var i = 0; i < items.length; i++)
          _entry(context, '${i + 1}.', items[i]),
      ],
    );
  },
);

Widget compareCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    Widget column(String side) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              plainLabel(context, data['${side}Title']! as String),
              style: context.text.label,
            ),
          ),
        ),
        for (final point in _strings(data[side])) _entry(context, '•', point),
      ],
    );
    return CardFrame(
      name: 'Comparison',
      children: [
        LayoutBuilder(
          builder: (context, constraints) =>
              constraints.maxWidth < 360 || context.layout.largeText
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    column('left'),
                    Divider(color: context.colors.rule, height: 16),
                    column('right'),
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: column('left')),
                    const SizedBox(width: 16),
                    Expanded(child: column('right')),
                  ],
                ),
        ),
      ],
    );
  },
);

Widget codeCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final caption = data['caption'] as String?;
    return CardFrame(
      name: 'Code',
      children: [
        // The language label, Wrap and Copy are the block's own.
        CodeBlock(
          code: data['code']! as String,
          language: data['language'] as String? ?? '',
        ),
        if (scope.paper != null) ...[
          const SizedBox(height: 8),
          Text(
            'Not run. Copy it to try it yourself.',
            style: context.text.small,
          ),
        ],
        if (caption != null) ...[
          const SizedBox(height: 8),
          InlineText(caption, style: context.text.small),
        ],
      ],
    );
  },
);
