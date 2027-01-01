import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/marks.dart';
import '../widgets/teacher_line.dart';
import 'ask_text.dart';

/// Whether any model would read the learner's words.
bool hasModel(AppController app) =>
    app.apiKey != null || app.settings.activeProvider != null;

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
  });

  final StudyController study;
  final AskResult result;
  final String msgId;

  /// It answers words the learner typed, not a concept they picked.
  final bool typed;

  /// Only the newest teacher turn offers actions.
  final bool newest;
  final bool announce;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final app = AppScope.of(context);
    final model = hasModel(app);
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
    final more = study.open.contains(moreKey) || !context.layout.compact;
    final tutor = study.tutors[result.questionId];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (matched && typed && !model) ...[
          Text('I matched your question to ${classification.concept.title}.'),
          const SizedBox(height: 8),
        ],
        if (matched || !model)
          Semantics(
            liveRegion: announce,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5, right: 8),
                  child: SeverityMark(severity ?? Severity.tangent),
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
          else ...[
            Text(
              explanation,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodySmall,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText('More', onTap: () => study.toggle(moreKey)),
            ),
          ],
        ],
        const SizedBox(height: 12),
        for (final line in changeLines(result, study.lectureId))
          Text(line, style: voiceStyle(context).copyWith(color: c.ink2)),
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
                if (!model)
                  AppButton(
                    'Set up a model',
                    onPressed: () => app.push(Screen.settings),
                  ),
              ] else ...[
                AppButton(
                  'Go to review',
                  kind: ButtonKind.filled,
                  onPressed: () {
                    study.closeAsk();
                    study.goToId(result.stopId!);
                  },
                ),
                AppButton('Keep reading', onPressed: study.closeAsk),
              ],
            ],
          ),
        ],
        if (tutor != null && newest) ...[
          const Rule(space: 12),
          _Tutor(study: study, questionId: result.questionId, state: tutor),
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

class _Tutor extends StatelessWidget {
  const _Tutor({
    required this.study,
    required this.questionId,
    required this.state,
  });
  final StudyController study;
  final String questionId;
  final TutorState state;

  @override
  Widget build(BuildContext context) {
    final error = state.error == null ? null : tutorError(state.error!);
    final waiting = state.running && state.text.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Tutor', style: context.text.small),
        const SizedBox(height: 4),
        if (waiting)
          Text('Tutor is reading your question…', style: context.text.label),
        if (state.text.isNotEmpty)
          MarkdownView(
            state.running && !context.layout.reduceMotion
                ? '${state.text}▍'
                : state.text,
            style: context.text.bodySmall,
          ),
        if (state.outcome != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              tutorStatus(state.outcome!, study.lectureId),
              style: context.text.small.copyWith(color: context.colors.ink2),
            ),
          ),
        if (error != null) ...[
          Text(error.$1, style: context.text.label),
          if (error.$2)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Try again',
                onPressed: () => study.askTutor(questionId),
              ),
            ),
        ],
      ],
    );
  }
}
