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
import 'paper_chat.dart';

/// A card that takes the reader somewhere: its words, and where that is.
class _Link extends StatelessWidget {
  const _Link({
    required this.name,
    required this.words,
    required this.here,
    required this.onTap,
  });

  final String name;
  final String words;

  /// The reader is there already.
  final bool here;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: name,
      child: Tappable(
        onTap: here ? null : onTap,
        radius: 12,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(context),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      words,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.label,
                    ),
                    if (here) Text('You are here', style: context.text.small),
                  ],
                ),
              ),
              if (!here && onTap != null)
                Icon(Icons.arrow_forward, size: 18, color: c.accent),
            ],
          ),
        ),
      ),
    );
  }
}

Widget pageLinkCard(CardScope scope, Map<String, Object?> data) {
  final chat = scope.paper!;
  final card = scope.card as Card_PageLink;
  final label = card.label.isEmpty
      ? 'p. ${card.page}'
      : card.label.startsWith('p. ')
      ? card.label
      : 'p. ${card.page} · ${card.label}';
  return _Link(
    name: 'Page link',
    words: label,
    here: chat.paper.page == card.page,
    onTap: () => chat.goTo(card.page),
  );
}

Widget passageCard(CardScope scope, Map<String, Object?> data) {
  final chat = scope.paper!;
  final card = scope.card as Card_Passage;
  return _Link(
    name: 'Passage',
    words: card.quote.isEmpty
        ? 'p. ${card.page} · whole page'
        : '❝ ${card.quote} · p. ${card.page}',
    // A passage is a place on the page: the tap still lights it.
    here: false,
    onTap: () {
      chat.goTo(card.page);
      chat.showPin(card.pinId);
    },
  );
}

Widget sectionCard(CardScope scope, Map<String, Object?> data) {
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
    words: page == null ? card.title : '${card.title} · p. $page',
    here: page == chat.paper.page,
    onTap: page == null ? null : () => chat.goTo(page),
  );
}

Widget paperConceptCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final chat = scope.paper!;
    final card = scope.card as Card_Concept;
    final concept = card.concept;
    // None while paused: nothing about the learner is said then.
    final words = card.stateWords;
    final series = chat.app.seriesId;
    final key = 'concept:${scope.message.msgId}:${concept.conceptId}';
    final summary = data['summaryMd']! as String;
    return CardFrame(
      name: 'Concept',
      title: concept.title,
      children: [
        if (words != null)
          Text(
            words,
            style: context.text.small.copyWith(color: context.colors.ink2),
          ),
        if (summary.isNotEmpty) ...[
          const SizedBox(height: 8),
          Clamped(
            summary,
            open: chat.opened.contains(key),
            onMore: () => chat.toggle(key),
          ),
        ],
        CardActions([
          if (words != null && series != null)
            AppButton(
              'Why this?',
              onPressed: () => _why(context, chat, series, concept.conceptId),
            ),
          AppButton(
            'Open in Concepts',
            kind: ButtonKind.outlined,
            onPressed: () => chat.app.push(Screen.concept, concept.conceptId),
          ),
        ]),
      ],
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
