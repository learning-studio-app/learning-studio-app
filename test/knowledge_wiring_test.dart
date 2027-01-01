// What the app reports back to the core, and what it keeps from its answers
// (R30.U6, U7, R30.13).
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/src/rust/api/types.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';

const _card = RefresherCard(
  refresherId: 'R-1',
  topicId: 'math.jacobian',
  title: 'Jacobian matrix',
  minutes: 3,
  note: '',
  group: RefresherGroup.beforeNext,
);

const _question = ConceptQuestion(
  conceptId: 'math.jacobian',
  quizId: 'Q1',
  promptMd: 'What do the rows stand for?',
  choices: ['Outputs', 'Inputs'],
);

FakeStudio _today() => FakeStudio()
  ..todayFacts = const TodayKnowledge(
    refresher: _card,
    refresherFilled: true,
    waiting: 1,
    nudge: NudgeKind.default_,
  )
  ..refresherRuns['R-1'] = const RefresherRun(
    refresher: _card,
    bridgeMd: 'The short version.',
    checks: [_question, _question],
    nextCheck: 1,
  );

void main() {
  testWidgets("Today's nudge: the refresher takes it, and resumes", (
    tester,
  ) async {
    final studio = _today();
    final h = await pumpApp(tester, size: phone, studio: studio);
    await h.tap('Refresh Jacobian matrix · 3 min');
    expect(studio.knowledgeCalls, ['answerNudge default_ taken']);
    expect(find.text('Check 2 of 2'), findsOneWidget);
  });

  testWidgets('one more check goes when the core drops it', (tester) async {
    final studio = FakeStudio()
      ..stepPlans['L01.S10'] = const StepPlan(
        checkFirst: false,
        oneMoreCheck: _question,
      )
      ..note = const AnswerNote(
        foldExplanation: false,
        dropOneMoreCheck: true,
        bridgeMd: 'A Jacobian has one row per output.',
      );
    final h = await pumpApp(tester, size: phone, studio: studio);
    await h.study(10);
    final study = h.app.study!;
    final quiz = study.anchorStep.quizzes.first;
    study.quizState(quiz).selected = 0;
    await study.check(quiz);
    await h.settle();
    expect(find.text('One more check'), findsNothing);
    expect(
      find.textContaining('one row per output', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('a plan question left unanswered is ignored', (tester) async {
    final studio = FakeStudio()
      ..recapPlan = const BeliefLine(id: LineId.nPlan, text: 'When?');
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.study(studio.segments.length);
    await h.app.study!.goTo(h.app.study!.index - 1);
    await h.settle();
    expect(studio.knowledgeCalls, ['answerNudge plan ignored']);
  });
}
