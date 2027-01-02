import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/maths.dart';

/// The bordered block every card sits in (UX 6.3).
class CardFrame extends StatelessWidget {
  const CardFrame({
    super.key,
    required this.name,
    required this.children,
    this.title,
  });

  /// The card's name for a screen reader.
  final String name;
  final String? title;
  final List<Widget> children;

  @override
  // The keyboard goes through a card from its top before it leaves it.
  Widget build(BuildContext context) =>
      FocusTraversalGroup(child: _card(context));

  Widget _card(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: name,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                header: true,
                child: InlineText(title!, style: context.text.label),
              ),
            ),
          ...children,
        ],
      ),
    ),
  );
}

BoxDecoration cardDecoration(BuildContext context) => BoxDecoration(
  color: context.colors.paper,
  border: Border.all(color: context.colors.rule),
  borderRadius: BorderRadius.circular(12),
);

/// A card's buttons, side by side while they fit.
class CardActions extends StatelessWidget {
  const CardActions(this.children, {super.key, this.spacing = 8});
  final List<Widget> children;

  /// Between buttons; none where their own padding is room enough.
  final double spacing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Wrap(spacing: spacing, runSpacing: spacing, children: children),
  );
}

/// The first four lines of [textMd], and **More** for the rest.
class Clamped extends StatelessWidget {
  const Clamped(
    this.textMd, {
    super.key,
    required this.open,
    required this.onMore,
  });

  final String textMd;
  final bool open;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final style = context.text.bodySmall;
    if (open) return MarkdownView(textMd, style: style);
    return LayoutBuilder(
      builder: (context, constraints) {
        final span = inlineSpan(context, textMd, style);
        // Formulas are measured by their source, which is near enough to say
        // whether there is more than four lines of it.
        final painter = TextPainter(
          text: inlineSpan(
            context,
            plainLabel(context, textMd),
            style,
            math: const [],
          ),
          maxLines: 4,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final cut = painter.didExceedMaxLines;
        painter.dispose();
        if (!cut) return MarkdownView(textMd, style: style);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text.rich(span, maxLines: 4, overflow: TextOverflow.ellipsis),
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText('More', onTap: onMore),
            ),
          ],
        );
      },
    );
  }
}
