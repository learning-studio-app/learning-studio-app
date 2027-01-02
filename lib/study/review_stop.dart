import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/marks.dart';
import '../widgets/teacher_line.dart';
import '../widgets/markdown/maths.dart';
import 'quiz_question.dart';
import 'step_view.dart';
import 'study_controller.dart';

/// The concept a stop's opening line names (UX §8.8): the gate's, else the
/// warm-up's, else the one the learner asked about. The first item may be only
/// the warm-up that leads up to it.
String? stopConcept(ReviewStop stop) {
  if (stop.conceptTitle ?? stop.concept?.title case final title?) return title;
  OpView? first(bool Function(OpView) test) =>
      stop.items.where(test).firstOrNull;
  final named =
      first((i) => i.kind == OpKind.gate) ??
      first((i) => i.kind == OpKind.warmup) ??
      first((i) => i.questionText != null && i.concept != null) ??
      first((i) => i.concept != null);
  return named?.concept?.title;
}

/// **Not needed**: asks once, then dismisses the stop's active items (R10.3).
Future<void> dismissStop(
  BuildContext context,
  StudyController study,
  ReviewStop stop,
) async {
  final yes = await confirm(
    context,
    message:
        'Remove this review? It will not be suggested again for this '
        'question.',
    action: 'Remove',
    cancel: 'Keep',
  );
  if (!yes) return;
  final ids = [
    for (final op in stop.items)
      if (op.status == OpStatus.active) op.opId,
  ];
  final done = await study.act(
    () => study.studio.dismissOps(
      seriesId: study.seriesId,
      lectureId: study.lectureId,
      opIds: ids,
    ),
  );
  if (done) study.notify();
}

/// All overlay ops at one anchor, as one page between steps (UX §5.10).
class ReviewStopView extends StatelessWidget {
  const ReviewStopView({
    super.key,
    required this.study,
    required this.stop,
    required this.titleFocus,
    required this.inset,
    required this.margin,
  });

  final StudyController study;
  final ReviewStop stop;
  final FocusNode titleFocus;
  final double inset;
  final bool margin;

  bool _all(OpKind kind) =>
      stop.items.isNotEmpty && stop.items.every((i) => i.kind == kind);

  List<OpView> get _items => [
    for (final i in stop.items)
      if (i.status == OpStatus.active || i.status == OpStatus.completed) i,
  ];

  String get _heading {
    final time = stop.complete ? 'done' : mins(stop.estMin);
    if (_all(OpKind.warmup)) return 'Warm-up · $time';
    if (stop.items.any((i) => i.kind == OpKind.gate)) {
      return 'Before you start · $time';
    }
    if (_all(OpKind.stretch)) return 'Ahead of the course · $time';
    return 'Review added for you · $time';
  }

  String? get _origin {
    final op = stop.items.where((i) => i.questionText != null).firstOrNull;
    if (op == null) return null;
    if (_all(OpKind.warmup) || stop.items.any((i) => i.kind == OpKind.gate)) {
      return 'From your question in ${op.questionLectureId ?? 'this lecture'}';
    }
    final where = stop.place == StopPlace.afterStep
        ? ' at step ${stop.afterStepNumber}'
        : '';
    final question = op.questionText!;
    return 'You asked "$question"$where.';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final whyKey = 'why:${stop.stopId}';
    final collapsed = study.collapsedStops.contains(stop.stopId);
    final line = study.withTeacher ? stop.opening : null;
    // The teacher's line already says where the review came from.
    final origin = line == null ? _origin : null;
    Widget pad(Widget child) => Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: child,
    );

    final header = OwnBlock(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Focus(
            focusNode: titleFocus,
            child: Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                _heading,
                style: context.text.heading.copyWith(color: c.mark),
              ),
            ),
          ),
          if (origin != null) ...[
            const SizedBox(height: 4),
            Text(origin, style: context.text.label),
          ],
          Disclosure(
            title: 'Why this?',
            open: study.open.contains(whyKey),
            onToggle: () => study.toggle(whyKey),
            child: _Why(study: study, stop: stop),
          ),
        ],
      ),
    );

    if (collapsed && stop.complete) {
      return pad(
        Tappable(
          onTap: () {
            study.collapsedStops.remove(stop.stopId);
            study.notify();
          },
          child: Text('Review complete ✓', style: context.text.heading),
        ),
      );
    }

    final gates = _items.where((i) => i.kind == OpKind.gate);
    return pad(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (stop.complete)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text('Review complete ✓', style: context.text.heading),
            ),
          if (line != null) ...[
            const SizedBox(height: 20),
            TeacherLineView(line.textMd),
          ],
          for (final op in _items) ...[
            const Rule(space: 20),
            _OpView(study: study, op: op),
          ],
          const Rule(space: 20),
          for (final gate in gates)
            if (gate.gatePassed != null)
              Text(
                '${gate.quizzes.where((q) => study.quizState(q).verdictFor(q)?.correct ?? false).length}'
                ' of ${gate.quizzes.length}. '
                '${gate.gatePassed! ? "You're set." : 'A short bridge is below.'}',
                style: context.text.heading,
              ),
          // With the teacher this reply is in the dock.
          if (!study.withTeacher && !stop.complete)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Not needed',
                onPressed: () => dismissStop(context, study, stop),
              ),
            ),
        ],
      ),
    );
  }
}

class _Why extends StatelessWidget {
  const _Why({required this.study, required this.stop});
  final StudyController study;
  final ReviewStop stop;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: study.studio.reviewOverview(seriesId: study.seriesId),
    builder: (context, snapshot) {
      final ids = {for (final op in stop.items) op.gapId};
      final gaps = snapshot.data?.suggested
          .followedBy(snapshot.data?.closed ?? const [])
          .where((g) => ids.contains(g.gapId))
          .toList();
      if (gaps == null || gaps.isEmpty) {
        return Text(
          'A question or a missed check pointed at this.',
          style: context.text.label,
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final gap in gaps) Text(whyText(gap), style: context.text.label),
        ],
      );
    },
  );
}

/// The facts of R12.2 in words.
String whyText(GapView gap) {
  final c = gap.classification;
  final q = gap.question;
  final asked = q == null
      ? 'A check you missed'
      : 'You asked "${q.questionText}" at ${q.lectureId}'
            '${q.stepNumber == null ? '' : ' step ${q.stepNumber}'}';
  return '$asked · ${probeWords(c.probe)} · '
      '${relationWords(c.relation, c.taughtIn)} · '
      '${severityWord(c.severity).toLowerCase()}. '
      'Score: ${_number(c.depth)} × ${c.probeWeight} × '
      '(1 − ${c.masteryBefore.toStringAsFixed(2)}) = '
      '${c.gapScore.toStringAsFixed(2)}.';
}

String _number(double v) =>
    v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

class _OpView extends StatelessWidget {
  const _OpView({required this.study, required this.op});
  final StudyController study;
  final OpView op;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final done = op.status == OpStatus.completed;
    final selfCompleted =
        op.kind != OpKind.check && op.kind != OpKind.gate && op.quizzes.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (op.kind != OpKind.check) ...[
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    plainLabel(context, op.title),
                    style: context.text.heading,
                  ),
                ),
              ),
              if (op.estMin > 0)
                Text(mins(op.estMin), style: context.text.meta),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (op.bodyMd.isNotEmpty) MarkdownView(op.bodyMd),
        if (op.resources.isNotEmpty)
          ResourceList(op.resources, lectureId: study.lectureId),
        if (op.kind == OpKind.stretch && op.taughtIn != null)
          LinkText(
            'Taught properly in ${op.taughtIn}',
            onTap: () => app.push(Screen.lecture, op.taughtIn),
          ),
        for (var i = 0; i < op.quizzes.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: QuizQuestion(
              study: study,
              quiz: op.quizzes[i],
              number: _position(i).$1,
              total: _position(i).$2,
            ),
          ),
        if (selfCompleted)
          done
              ? Text('Done ✓', style: context.text.label)
              : Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(
                    'Done',
                    kind: ButtonKind.outlined,
                    onPressed: () => study.act(
                      () => study.studio.completeOp(
                        seriesId: study.seriesId,
                        lectureId: study.lectureId,
                        opId: op.opId,
                      ),
                    ),
                  ),
                ),
      ],
    );
  }

  /// "Check i of n" counts every check of the stop together.
  (int, int) _position(int local) {
    if (study.item case TimelineItem_Stop(:final field0)) {
      final all = [for (final o in field0.items) ...o.quizzes];
      final at = all.indexWhere((q) => q.quizId == op.quizzes[local].quizId);
      if (at >= 0) return (at + 1, all.length);
    }
    return (local + 1, op.quizzes.length);
  }
}
