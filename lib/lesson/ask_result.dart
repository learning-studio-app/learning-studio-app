import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/marks.dart';
import '../widgets/teacher_line.dart';
import 'ask_text.dart';

bool _isGap(AskResult result) =>
    !result.lowConfidence &&
    const [
      Severity.minor,
      Severity.moderate,
      Severity.severe,
    ].contains(result.classification?.severity);

/// A result with a review to go to.
bool leadsToReview(AskResult result) => _isGap(result) && result.stopId != null;

void _toReview(StudyController study, AskResult result) {
  study.closeAsk();
  study.goToId(result.stopId!);
}

/// Under a model's answer the on-device result is one line, which opens (R23.10).
class CollapsedResult extends StatelessWidget {
  const CollapsedResult({
    super.key,
    required this.study,
    required this.result,
    required this.msgId,
    this.newest = false,
  });

  final StudyController study;
  final AskResult result;
  final String msgId;
  final bool newest;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final line = resultLine(result)!;
    final key = 'result:$msgId';
    final open = study.open.contains(key);
    final style = context.text.small.copyWith(color: c.ink2);
    final toggle = Tappable(
      onTap: () => study.toggle(key),
      label: line,
      expandedState: open,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: SeverityMark(result.classification!.severity),
          ),
          const SizedBox(width: 8),
          Flexible(child: Text('$line ${open ? '▾' : '▸'}', style: style)),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            toggle,
            // The ways on stay when the model's reply folds the result.
            if (!open && newest && leadsToReview(result)) ...[
              AppButton(
                'Go to review',
                onPressed: () => _toReview(study, result),
              ),
              AppButton('Keep reading', onPressed: study.closeAsk),
            ],
          ],
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 4),
            child: OnDeviceResult(
              study: study,
              result: result,
              msgId: msgId,
              newest: newest,
              verdict: false,
            ),
          ),
      ],
    );
  }
}

/// The on-device result of one message (UX §6.3), as a teacher turn's body.
class OnDeviceResult extends StatelessWidget {
  const OnDeviceResult({
    super.key,
    required this.study,
    required this.result,
    required this.msgId,
    this.typed = false,
    this.newest = false,
    this.announce = false,
    this.verdict = true,
  });

  final StudyController study;
  final AskResult result;
  final String msgId;

  /// It answers words the learner typed, not a concept they picked.
  final bool typed;

  /// The verdict line, which an opened collapsed result already shows.
  final bool verdict;

  /// Only the newest result offers actions.
  final bool newest;
  final bool announce;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final app = AppScope.of(context);
    // False once the teacher is back to the course, so nothing claims more.
    final model = study.turns.reading;
    final classification = result.classification;
    final matched = classification != null && !result.lowConfidence;
    final severity = matched ? classification.severity : null;
    final (concept, rest) = verdictLine(result);
    final gap = const [
      Severity.minor,
      Severity.moderate,
      Severity.severe,
    ].contains(severity);
    final explanation = result.shortExplanationMd;
    final moreKey = 'more:$msgId';
    final more = study.open.contains(moreKey);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (matched && typed && !model) ...[
          Text('I matched your question to ${classification.concept.title}.'),
          const SizedBox(height: 8),
        ],
        if (verdict && (matched || !model))
          Semantics(
            liveRegion: announce,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5, right: 8),
                  child: ExcludeSemantics(
                    child: SeverityMark(severity ?? Severity.tangent),
                  ),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        if (concept != null)
                          TextSpan(
                            text: concept,
                            style: weighted(
                              voiceStyle(context),
                              FontWeight.w700,
                            ),
                          ),
                        TextSpan(text: rest),
                      ],
                    ),
                    style: voiceStyle(context),
                  ),
                ),
              ],
            ),
          ),
        if (matched && explanation != null && explanation.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Short explanation', style: context.text.small),
          const SizedBox(height: 4),
          if (more)
            MarkdownView(explanation, style: context.text.bodySmall)
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final span = inlineSpan(
                  context,
                  explanation,
                  context.text.bodySmall,
                );
                final painter = TextPainter(
                  text: TextSpan(text: span.toPlainText(), style: span.style),
                  maxLines: 4,
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                )..layout(maxWidth: constraints.maxWidth);
                final cut = painter.didExceedMaxLines;
                painter.dispose();
                if (!cut) {
                  return MarkdownView(
                    explanation,
                    style: context.text.bodySmall,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text.rich(
                      span,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: LinkText(
                        'More',
                        onTap: () => study.toggle(moreKey),
                      ),
                    ),
                  ],
                );
              },
            ),
        ],
        const SizedBox(height: 12),
        for (final line in changeLines(result, study.lectureId))
          Text(line, style: voiceStyle(context).copyWith(color: c.ink2)),
        if (newest && matched && result.alsoNamed.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('You also named', style: context.text.small),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final other in result.alsoNamed)
                AppButton(
                  other.title,
                  onPressed: () => study.chooseLost(other.conceptId),
                ),
            ],
          ),
        ],
        if (newest && (!matched || (gap && result.stopId != null))) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!matched) ...[
                AppButton(
                  'Choose a concept',
                  kind: ButtonKind.outlined,
                  onPressed: () => _choose(context),
                ),
                if (!study.turns.modelActive)
                  AppButton(
                    'Set up a model',
                    onPressed: () => app.push(Screen.settings),
                  ),
              ] else ...[
                AppButton(
                  'Go to review',
                  kind: ButtonKind.filled,
                  onPressed: () => _toReview(study, result),
                ),
                AppButton('Keep reading', onPressed: study.closeAsk),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _choose(BuildContext context) async {
    final app = AppScope.of(context);
    final rows = await app.studio.concepts(seriesId: study.seriesId);
    if (!context.mounted) return;
    final here = {for (final ref in study.anchorStep.concepts) ref.conceptId};
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) {
        var query = '';
        return StatefulBuilder(
          builder: (context, set) {
            final matches = [
              for (final r in rows)
                if (query.isEmpty
                    ? here.contains(r.conceptId)
                    : r.title.toLowerCase().contains(query))
                  r,
            ];
            return Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 420,
                  maxHeight: 480,
                ),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search concepts',
                        ),
                        onChanged: (v) => set(() => query = v.toLowerCase()),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        children: [
                          for (final r in matches)
                            Tappable(
                              onTap: () => Navigator.pop(context, r.conceptId),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Text(r.title, style: context.text.label),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (chosen != null) {
      await study.chooseConcept(result.questionId, chosen);
    }
  }
}
