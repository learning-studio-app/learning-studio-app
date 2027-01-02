import 'package:material_ui/material_ui.dart' hide Card;

import '../app/app_controller.dart';
import '../app/context.dart';
import '../lesson/ask_text.dart';
import '../lesson/lost_me.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/marks.dart';
import '../widgets/teacher_line.dart';
import 'card_frame.dart';
import 'card_scope.dart';
import 'concept_chooser.dart';
import 'course_cards.dart';

// The cards only the core produces, from the on-device check (R22.8).

Widget resultCard(CardScope scope, Map<String, Object?> data) => _Result(
  study: scope.study,
  message: scope.message,
  result: (scope.card as Card_Result).result,
  planUpdated: data['planUpdated'] as bool?,
);

const _gaps = [Severity.minor, Severity.moderate, Severity.severe];

class _Result extends StatelessWidget {
  const _Result({
    required this.study,
    required this.message,
    required this.result,
    required this.planUpdated,
  });

  final StudyController study;
  final ThreadMessage message;
  final AskResult result;
  final bool? planUpdated;

  bool get _matched => result.classification != null && !result.lowConfidence;

  bool get _toReview =>
      _matched &&
      _gaps.contains(result.classification!.severity) &&
      result.stopId != null;

  @override
  Widget build(BuildContext context) {
    final thread = study.thread;
    final at = thread.indexWhere((m) => m.msgId == message.msgId);
    final before = at > 0 ? thread[at - 1] : null;
    // R23.10: under a model's answer, or while one is coming, one line.
    // A concept the learner picked is not free text.
    final picked =
        before?.role == MessageRole.learner &&
        before!.textMd == result.classification?.concept.title;
    final answered =
        planUpdated == null &&
        !picked &&
        (message.model != null ||
            thread
                .skip(at + 1)
                .takeWhile((m) => m.role != MessageRole.learner)
                .any((m) => m.model != null) ||
            study.turns.answering(result.questionId));
    // A later no-match folded away under its answer takes no buttons.
    final newest =
        at < 0 ||
        !thread.skip(at + 1).any((m) {
          final later = m.askResult;
          return later != null &&
              (resultLine(later) != null ||
                  !study.turns.answering(later.questionId));
        });
    if (!answered) {
      // A question that matched nothing is a line and a button, not a card.
      return _matched || planUpdated != null
          ? _full(context, before, newest, verdict: true)
          : _unmatched(context, newest);
    }
    final line = resultLine(result);
    // A no-match is not shown beside an answer.
    if (line == null) return const SizedBox.shrink();
    final key = 'result:${message.msgId}';
    final open = study.open.contains(key);
    if (open) {
      return _full(context, before, newest, verdict: false, header: line);
    }
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'On-device result',
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _toggle(context, line, false),
          if (_toReview) _review(context),
        ],
      ),
    );
  }

  Widget _unmatched(BuildContext context, bool newest) {
    final model = study.turns.modelActive;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'On-device result',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in [
            if (model) noMatchLine else unreadLine,
            if (!model) ...changeLines(result, study.lectureId),
          ])
            Text(
              line,
              style: context.text.small.copyWith(color: context.colors.ink2),
            ),
          if (newest)
            Wrap(
              spacing: 8,
              children: [
                AppButton(
                  'Choose a concept',
                  onPressed: () =>
                      chooseConcept(context, study, result.questionId),
                ),
                if (!model)
                  AppButton(
                    'Set up a model',
                    onPressed: () => AppScope.of(context).push(Screen.settings),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _toggle(BuildContext context, String line, bool open) => Tappable(
    onTap: () => study.toggle('result:${message.msgId}'),
    label: line,
    expandedState: open,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: SeverityMark(result.classification!.severity)),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            '$line ${open ? '▾' : '▸'}',
            style: context.text.small.copyWith(color: context.colors.ink2),
          ),
        ),
      ],
    ),
  );

  Widget _review(BuildContext context) {
    final minutes =
        result.stopMin ??
        result.addedMin ??
        result.added.fold<double>(0, (a, o) => a + o.estMin);
    return AppButton(
      minutes >= 1 ? 'Go to review · ${minutes.round()} min' : 'Go to review',
      kind: ButtonKind.mark,
      onPressed: () => showStep(context, study, result.stopId!),
    );
  }

  Widget _full(
    BuildContext context,
    ThreadMessage? before,
    bool newest, {
    required bool verdict,
    String? header,
  }) {
    final app = AppScope.of(context);
    final model = study.turns.reading;
    final classification = result.classification;
    final matched = _matched;
    final (concept, rest) = verdictLine(result);
    final explanation = result.shortExplanationMd;
    final moreKey = 'more:${message.msgId}';
    // A picked concept arrives as the learner turn "<Concept>".
    final typed =
        before?.role == MessageRole.learner &&
        before!.textMd != classification?.concept.title;
    return CardFrame(
      name: 'On-device result',
      title: switch (planUpdated) {
        true => 'Plan updated',
        false => 'No change',
        null => null,
      },
      children: [
        if (header != null) _toggle(context, header, true),
        if (matched && typed && !model) ...[
          Text(
            plainLabel(
              context,
              'I matched your question to ${classification!.concept.title}.',
            ),
            style: voiceStyle(context),
          ),
          const SizedBox(height: 8),
        ],
        if (verdict)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                // Level with the middle of the first line at any text size.
                padding: EdgeInsets.only(
                  top: MediaQuery.textScalerOf(context).scale(22) / 2 - 6,
                  right: 8,
                ),
                child: ExcludeSemantics(
                  child: SeverityMark(
                    matched ? classification!.severity : Severity.tangent,
                  ),
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      if (concept != null)
                        TextSpan(
                          text: plainLabel(context, concept),
                          style: weighted(voiceStyle(context), FontWeight.w700),
                        ),
                      TextSpan(text: plainLabel(context, rest)),
                    ],
                  ),
                  style: voiceStyle(context),
                ),
              ),
            ],
          ),
        if (matched && explanation != null && explanation.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Short explanation', style: context.text.small),
          const SizedBox(height: 4),
          Clamped(
            explanation,
            open: study.open.contains(moreKey),
            onMore: () => study.toggle(moreKey),
          ),
        ],
        const SizedBox(height: 12),
        for (final line in changeLines(result, study.lectureId))
          Text(
            plainLabel(context, line),
            style: voiceStyle(context).copyWith(color: context.colors.ink2),
          ),
        if (newest && matched && result.alsoNamed.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('You also named', style: context.text.small),
          CardActions([
            for (final other in result.alsoNamed)
              AppButton(
                other.title,
                onPressed: () => study.chooseLost(other.conceptId),
              ),
          ]),
        ],
        if (!matched && newest)
          CardActions([
            AppButton(
              'Choose a concept',
              kind: ButtonKind.outlined,
              onPressed: () => chooseConcept(context, study, result.questionId),
            ),
            if (!study.turns.modelActive)
              AppButton(
                'Set up a model',
                onPressed: () => app.push(Screen.settings),
              ),
          ]),
        if (_toReview)
          CardActions([
            _review(context),
            AppButton('Later', onPressed: study.closeAsk),
          ]),
      ],
    );
  }
}

Widget lostMeCard(CardScope scope, Map<String, Object?> data) => Builder(
  builder: (context) {
    final study = scope.study;
    // H1 (R30.U8): what has helped before is listed first.
    final note = study.knowledge.help[scope.message.pageId];
    final helped = note?.line;
    final all = (scope.card as Card_LostMe).concepts;
    final rows = [
      ...all.where((r) => r.conceptId == helped?.conceptId),
      ...all.where((r) => r.conceptId != helped?.conceptId),
    ];
    final chosen = data['chosenConceptId'] as String?;
    final key = 'none:${scope.message.msgId}';
    final none = study.open.contains(key);
    final answered = chosen != null || none;
    final again =
        study.turns.reading &&
        chosen == null &&
        study.thread.lastOrNull?.msgId == scope.message.msgId;
    // The card offers two kinds of help: going back to an idea, and another
    // explanation. The one that has worked comes first.
    final anotherWay = again && note?.kind == HelpKind.anotherWay;
    return CardFrame(
      name: 'Which idea is unclear',
      title: rows.isEmpty
          ? null
          : rows.length == 1
          ? lostQuestionOne
          : lostQuestion,
      children: [
        if (anotherWay)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppButton('Explain it differently', onPressed: study.reexplain),
                InlineText(helped!.text, style: context.text.small),
              ],
            ),
          ),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Choice(
                  row: row,
                  chosen: row.conceptId == chosen,
                  onTap: answered
                      ? null
                      : () => study.chooseLost(row.conceptId),
                ),
                if (row.conceptId == helped?.conceptId)
                  InlineText(helped!.text, style: context.text.small),
              ],
            ),
          ),
        // About no one row: said under the list.
        if (!anotherWay && helped != null && helped.conceptId == null)
          InlineText(helped.text, style: context.text.small),
        if (rows.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppButton(
                'None of these',
                onPressed: answered
                    ? null
                    : () {
                        study.open.add(key);
                        study.noneOfThese();
                      },
              ),
              if (again && !anotherWay)
                AppButton('Explain it differently', onPressed: study.reexplain),
            ],
          ),
        if (rows.isEmpty || none)
          Text(lostOwnWords, style: voiceStyle(context)),
      ],
    );
  },
);

class _Choice extends StatelessWidget {
  const _Choice({required this.row, required this.chosen, this.onTap});
  final ConceptRow row;
  final bool chosen;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final gap = row.openGapSeverity;
    final state = gap == null
        ? conceptStatusWord(row.status)
        : severityWord(gap);
    return Tappable(
      onTap: onTap,
      selected: chosen ? true : null,
      label: '${row.title}, $state${chosen ? ', chosen' : ''}',
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: chosen ? c.accentTint : null,
          border: Border.all(
            color: chosen
                ? c.accent
                : onTap == null
                ? c.rule
                : c.ruleStrong,
            width: chosen ? 2 : 1,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            if (chosen) ...[
              Icon(Icons.check, size: 18, color: c.accent),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                plainLabel(context, row.title),
                style: voiceStyle(context)
                    .copyWith(color: onTap == null && !chosen ? c.ink3 : null),
              ),
            ),
            const SizedBox(width: 12),
            gap == null ? Ladder.mastery(row.status) : SeverityMark(gap),
          ],
        ),
      ),
    );
  }
}
