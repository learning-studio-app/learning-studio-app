/// The teacher's lines and checks about what it knows, where they fall on a
/// lesson page (UX §7.10.6, §8.9). They speak in the page's teacher voice and
/// are repeated in the conversation.
library;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../knowledge/belief_line.dart';
import '../knowledge/fluency_question.dart';
import '../knowledge/refresher_run.dart';
import '../knowledge/topic_actions.dart';
import '../knowledge/topic_page.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'knowledge.dart';

Widget _actions(List<Widget> buttons) =>
    Wrap(spacing: 8, runSpacing: 8, children: buttons);

/// A line, with the two replies of a mismatch line (M1, M2) under it.
class KnowledgeNote extends StatelessWidget {
  const KnowledgeNote({super.key, required this.study, required this.line});
  final StudyController study;
  final BeliefLine line;

  @override
  Widget build(BuildContext context) {
    final knowledge = study.knowledge;
    void reply(MismatchReply reply) => knowledge.answerMismatch(line, reply);
    final answered = knowledge.mismatchAnswered.contains(line.text);
    final buttons = answered
        ? const <Widget>[]
        : switch (line.id) {
            LineId.m1 => [
              AppButton(
                'Keep what I said',
                kind: ButtonKind.outlined,
                onPressed: () => reply(MismatchReply.keepWhatISaid),
              ),
              AppButton(
                'Change it',
                onPressed: () => reply(MismatchReply.changeIt),
              ),
            ],
            LineId.m2 => [
              AppButton(
                'Sounds right',
                kind: ButtonKind.outlined,
                onPressed: () => reply(MismatchReply.soundsRight),
              ),
              AppButton(
                'Keep explaining in full',
                onPressed: () => reply(MismatchReply.keepExplaining),
              ),
            ],
            _ => const <Widget>[],
          };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BeliefLineView(line, seriesId: study.seriesId),
        if (buttons.isNotEmpty) ...[
          const SizedBox(height: 8),
          _actions(buttons),
        ],
        // **Change it** asks again with the four choices.
        if (knowledge.changing.contains(line.text))
          FluencyQuestion(
            seriesId: study.seriesId,
            lectureId: study.lectureId,
            stepId: study.id,
            question: line,
            onDone: (said) {
              knowledge.changing.remove(line.text);
              study.reloadThread();
            },
          ),
      ],
    );
  }
}

/// Above the explanation: the opening, the step's line and what it asks first.
class KnowledgeLead extends StatelessWidget {
  const KnowledgeLead({super.key, required this.study, required this.step});
  final StudyController study;
  final StepView step;

  List<Widget> _opening(BuildContext context) {
    final knowledge = study.knowledge;
    final opening = knowledge.opening;
    if (opening == null || knowledge.openingPage != step.segmentId) {
      return const [];
    }
    final card = opening.refresher;
    final question = opening.fluency;
    return [
      for (final line in opening.lines) ...[
        BeliefLineView(line, seriesId: study.seriesId),
        if (line.id == LineId.o1 && card != null && !knowledge.offered)
          _actions([
            AppButton(
              'Do it now',
              kind: ButtonKind.outlined,
              onPressed: () async {
                final done = await RefresherRunScreen.open(
                  context,
                  seriesId: study.seriesId,
                  refresherId: card.refresherId,
                );
                // Left half way, the offer is still there.
                if (!done) return;
                knowledge.offered = true;
                study.notify();
              },
            ),
            AppButton(
              'Later',
              onPressed: () =>
                  knowledge.respondRefresher(RefresherChoice.later),
            ),
            AppButton(
              "Don't suggest this",
              onPressed: () =>
                  knowledge.respondRefresher(RefresherChoice.dontSuggest),
            ),
          ]),
      ],
      if (question != null && !knowledge.fluencyDone)
        FluencyQuestion(
          seriesId: study.seriesId,
          lectureId: study.lectureId,
          stepId: step.segmentId,
          question: question,
          onDone: (said) {
            knowledge
              ..fluencyDone = true
              ..fluencyReply = said;
            study.reloadThread();
          },
        ),
      if (knowledge.fluencyReply case final said?)
        BeliefLineView(said, seriesId: study.seriesId),
    ];
  }

  List<Widget> _step(BuildContext context, StepKnowledge known) {
    final plan = known.plan;
    final line = plan.line;
    final quiz = study.knowledge.checkFirst(plan);
    final unanswered =
        quiz != null && study.quizState(quiz).verdictFor(quiz) == null;
    final offer = plan.checkFirst && unanswered && known.trying != false;
    final back = known.returned;
    return [
      // S3 stands with its check, at the end; S1 only with a check to try.
      if (line != null &&
          line.id != LineId.s3 &&
          (line.id != LineId.s1 || offer))
        KnowledgeNote(study: study, line: line),
      if (offer)
        _actions([
          if (known.trying == null)
            AppButton(
              'Try the check',
              kind: ButtonKind.outlined,
              onPressed: () {
                known.trying = true;
                study.notify();
              },
            ),
          AppButton(
            'Show me the explanation',
            onPressed: () {
              known.trying = false;
              study.notify();
            },
          ),
        ]),
      if (back != null && !back.skipped)
        if (back.started)
          ConceptCheckView(study: study, ask: back)
        else
          _actions([
            AppButton(
              'Try it',
              kind: ButtonKind.outlined,
              onPressed: () {
                back.started = true;
                study.notify();
              },
            ),
            AppButton(
              'Skip',
              onPressed: () {
                back.skipped = true;
                study.notify();
              },
            ),
          ]),
      if (plan.beforeThis case final bridge?)
        TeacherVoice(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Before this: ${bridge.title}', style: context.text.label),
              const SizedBox(height: 4),
              MarkdownView(bridge.bodyMd, style: voiceStyle(context)),
            ],
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final known = study.knowledge.of(step.segmentId);
    final parts = [
      ..._opening(context),
      if (known != null) ..._step(context, known),
    ];
    return _stack(parts, const EdgeInsets.only(bottom: 20));
  }
}

Widget _stack(List<Widget> parts, EdgeInsets padding) {
  if (parts.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: padding,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, part) in parts.indexed) ...[
          if (i > 0) const SizedBox(height: 12),
          part,
        ],
      ],
    ),
  );
}

/// After the explanation: **One more check**, and the plan at the recap.
class KnowledgeEnd extends StatelessWidget {
  const KnowledgeEnd({super.key, required this.study, required this.step});
  final StudyController study;
  final StepView step;

  @override
  Widget build(BuildContext context) {
    final knowledge = study.knowledge;
    final known = knowledge.of(step.segmentId);
    final more = known?.oneMore;
    final line = known?.plan.line;
    final plan = step.kind == StepKind.recap && !knowledge.recapAnswered
        ? knowledge.recap
        : null;
    return _stack([
      if (more != null && !more.skipped) ...[
        if (line != null && line.id == LineId.s3)
          BeliefLineView(line, seriesId: study.seriesId),
        if (more.started)
          ConceptCheckView(study: study, ask: more)
        else
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              'One more check',
              kind: ButtonKind.filled,
              onPressed: () {
                more.started = true;
                study.notify();
              },
            ),
          ),
      ],
      if (step.kind == StepKind.recap)
        for (final sentence in knowledge.added)
          _Added(
            // Held by what it says: Undo keeps its own row.
            key: ValueKey((sentence.topicId, sentence.text)),
            study: study,
            sentence: sentence,
          ),
      if (plan != null) ...[
        BeliefLineView(plan, seriesId: study.seriesId),
        _actions([
          for (final (label, choice) in const [
            ('Tomorrow', PlanWhen.tomorrow),
            ('In 3 days', PlanWhen.inThreeDays),
            ('Not sure', PlanWhen.notSure),
          ])
            AppButton(
              label,
              kind: ButtonKind.outlined,
              onPressed: () => knowledge.planReturn(choice),
            ),
        ]),
      ],
    ], const EdgeInsets.only(top: 24, bottom: 8));
  }
}

/// A sentence the teacher added to a topic page, with **Edit** and **Remove**.
class _Added extends StatefulWidget {
  const _Added({super.key, required this.study, required this.sentence});
  final StudyController study;
  final RecapSentence sentence;

  @override
  State<_Added> createState() => _AddedState();
}

class _AddedState extends State<_Added> {
  /// Off the page at once; removed when Undo has passed.
  bool _removed = false;

  Future<void> _edit() async {
    final changed = await editSentence(
      context,
      seriesId: widget.study.seriesId,
      topicId: widget.sentence.topicId,
      text: widget.sentence.text,
    );
    if (changed) await widget.study.knowledge.readAdded();
  }

  Future<void> _openTopic() async {
    final study = widget.study;
    await openTopic(context, study.seriesId, widget.sentence.topicId);
    await study.knowledge.readAdded();
  }

  Future<void> _remove() async {
    final study = widget.study, sentence = widget.sentence;
    setState(() => _removed = true);
    final removed = await removeSentence(
      context,
      seriesId: study.seriesId,
      topicId: sentence.topicId,
      section: sentence.section,
      text: sentence.text,
    );
    if (removed) {
      await study.knowledge.readAdded();
    } else if (mounted) {
      setState(() => _removed = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_removed) return const SizedBox.shrink();
    final sentence = widget.sentence;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TeacherVoice(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Added to your page on ${sentence.topicName}',
                style: context.text.small,
              ),
              MarkdownView(sentence.text, style: voiceStyle(context)),
            ],
          ),
        ),
        _actions([
          AppButton('Edit', onPressed: _edit),
          AppButton('Remove', onPressed: _remove),
          AppButton('Open topic', onPressed: _openTopic),
        ]),
      ],
    );
  }
}

/// The core's own question: its tries, their short versions and the verdict.
class ConceptCheckView extends StatelessWidget {
  const ConceptCheckView({super.key, required this.study, required this.ask});
  final StudyController study;
  final ConceptAsk ask;

  QuizCard _card(ConceptAsk ask) => QuizCard(
    quiz: QuizView(
      quizId: ask.question.quizId,
      prompt: ask.question.promptMd,
      choices: ask.question.choices,
      attempts: 0,
    ),
    state: ask.state,
    heading: 'Quick check',
    changed: study.notify,
    onCheck: () => study.knowledge.answerConcept(this.ask),
  );

  List<Widget> _after(BuildContext context, ConceptCheckResult result) => [
    if (result.line case final line?)
      BeliefLineView(line, seriesId: study.seriesId),
    if (result.bridgeMd case final bridge?)
      TeacherVoice(child: MarkdownView(bridge, style: voiceStyle(context))),
  ];

  @override
  Widget build(BuildContext context) => _stack([
    for (final (old, result) in ask.before) ...[
      _card(old),
      ..._after(context, result),
    ],
    _card(ask),
    if (ask.result case final result?) ...[
      ..._after(context, result),
      if (result.next != null)
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            'Try again',
            kind: ButtonKind.outlined,
            onPressed: () => study.knowledge.nextTry(ask),
          ),
        ),
    ],
  ], EdgeInsets.zero);
}

/// C1: the teacher asks before the result, with one line to answer on.
class CertaintyAsk extends StatefulWidget {
  const CertaintyAsk({
    super.key,
    required this.study,
    required this.quiz,
    required this.line,
  });
  final StudyController study;
  final QuizView quiz;
  final BeliefLine line;

  @override
  State<CertaintyAsk> createState() => _CertaintyAskState();
}

class _CertaintyAskState extends State<CertaintyAsk> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final why = _text.text.trim();
    if (why.isNotEmpty) widget.study.answerCertainty(widget.quiz, why);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BeliefLineView(widget.line, seriesId: widget.study.seriesId),
      const SizedBox(height: 8),
      TextField(
        controller: _text,
        maxLength: 600,
        textInputAction: TextInputAction.send,
        style: context.text.bodySmall,
        decoration: const InputDecoration(
          hintText: 'What makes you sure?',
          counterText: '',
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _send(),
      ),
      const SizedBox(height: 8),
      _actions([
        AppButton(
          'Send',
          kind: ButtonKind.outlined,
          onPressed: _text.text.trim().isEmpty ? null : _send,
        ),
        AppButton(
          'Just show me',
          onPressed: () => widget.study.answerCertainty(widget.quiz, null),
        ),
      ]),
    ],
  );
}
