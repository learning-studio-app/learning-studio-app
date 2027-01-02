/// The cards beside a paper (UX §7.9.5): the three that move the reader, and an
/// idea of the course with its state in words.
library;

import 'package:material_ui/material_ui.dart' hide Card;

import '../app/app_controller.dart';
import '../app/context.dart';
import '../cards/card_frame.dart';
import '../cards/card_scope.dart';
import '../knowledge/topic_page.dart';
import '../knowledge/why_this.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/markdown/markdown_view.dart';
import 'paper_chat.dart';
import '../widgets/markdown/maths.dart';

/// One line, its formulas typeset and never cut through.
class _Line extends StatelessWidget {
  const _Line(this.text, {required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => Text.rich(
    inlineSpan(context, text.replaceAll(RegExp(r'\s+'), ' '), style),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  );
}

/// A card as a row: its title, one line about it, and a sign of what a tap does.
class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.icon,
    required this.onTap,
    this.about,
    this.expanded,
  });

  final Widget title;
  final Widget? about;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool? expanded;

  @override
  Widget build(BuildContext context) => Tappable(
    onTap: onTap,
    radius: 12,
    expandedState: expanded,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [title, ?about],
              ),
            ),
            if (icon != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(icon, size: 18, color: context.colors.accent),
              ),
          ],
        ),
      ),
    ),
  );
}

/// A card that takes the reader somewhere: its words, and where that is.
class _Link extends StatelessWidget {
  const _Link({
    required this.name,
    required this.title,
    required this.here,
    required this.onTap,
  });

  final String name;
  final Widget title;

  /// The reader is there already.
  final bool here;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: name,
    child: Container(
      width: double.infinity,
      decoration: cardDecoration(context),
      child: _Row(
        title: title,
        about: here ? Text('You are here', style: context.text.small) : null,
        icon: !here && onTap != null ? Icons.arrow_forward : null,
        onTap: here ? null : onTap,
      ),
    ),
  );
}

Widget pageLinkCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final chat = scope.paper!;
    final card = scope.card as Card_PageLink;
    // "page 3" says nothing the number has not.
    final label = card.label.isEmpty || card.label == 'page ${card.page}'
        ? 'p. ${card.page}'
        : card.label.startsWith('p. ')
        ? card.label
        : 'p. ${card.page} · ${card.label}';
    return _Link(
      name: 'Page link',
      title: _Line(label, style: context.text.label),
      here: chat.paper.page == card.page,
      onTap: () => chat.goTo(card.page),
    );
  },
);

Widget passageCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final chat = scope.paper!;
    final card = scope.card as Card_Passage;
    return _Link(
      name: 'Passage',
      // The PDF's own words: a dollar sign in them is a dollar sign.
      title: Text(
        card.quote.isEmpty
            ? 'p. ${card.page} · whole page'
            : 'p. ${card.page} · ❝ ${card.quote}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.text.label,
      ),
      // A passage is a place on the page: the tap still lights it.
      here: false,
      onTap: () {
        chat.goTo(card.page);
        chat.showPin(card.pinId);
      },
    );
  },
);

Widget sectionCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final chat = scope.paper!;
    final card = scope.card as Card_Section;
    final page =
        card.page ??
        chat.paper.view.sections
            .where((s) => s.sectionId == card.sectionId)
            .firstOrNull
            ?.page;
    return _Link(
      name: 'Section',
      title: _Line(
        page == null ? card.title : 'p. $page · ${card.title}',
        style: context.text.label,
      ),
      here: page == chat.paper.page,
      onTap: page == null ? null : () => chat.goTo(page),
    );
  },
);

Widget paperConceptCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final chat = scope.paper!;
    final card = scope.card as Card_Concept;
    final concept = card.concept;
    // None while paused: nothing about the learner is said then.
    final words = card.stateWords;
    final series = chat.app.seriesId;
    final key = 'concept:${scope.message.msgId}:${concept.conceptId}';
    final open = chat.opened.contains(key);
    final summary = data['summaryMd']! as String;
    final quiet = context.text.small.copyWith(color: context.colors.ink2);
    final about = words ?? summary;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Concept',
      child: Container(
        width: double.infinity,
        decoration: cardDecoration(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              title: _Line(
                plainLabel(context, concept.title),
                style: context.text.label,
              ),
              about: about.isEmpty || (open && words == null)
                  ? null
                  : _Line(about, style: quiet),
              icon: open ? Icons.expand_less : Icons.expand_more,
              expanded: open,
              onTap: () => chat.toggle(key),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (summary.isNotEmpty)
                      MarkdownView(summary, style: context.text.bodySmall),
                    CardActions([
                      if (words != null && series != null)
                        AppButton(
                          'Why this?',
                          onPressed: () =>
                              _why(context, chat, series, concept.conceptId),
                        ),
                      AppButton(
                        'Open in Concepts',
                        kind: ButtonKind.outlined,
                        onPressed: () =>
                            chat.app.push(Screen.concept, concept.conceptId),
                      ),
                    ]),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  },
);

/// The idea's topic, opened at its reasons; where it has none, what is known.
Future<void> _why(
  BuildContext context,
  PaperChat chat,
  String series,
  String conceptId,
) async {
  try {
    final belief = await chat.app.studio.whyThis(
      seriesId: series,
      conceptId: conceptId,
    );
    if (!context.mounted) return;
    if (belief != null) {
      return await openTopic(context, series, belief.topicId, why: true);
    }
    return await showWhyThis(context, series, conceptId);
  } on StudioError catch (e) {
    chat.app.handle(e);
  }
}
