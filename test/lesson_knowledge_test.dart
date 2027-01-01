// What the teacher does inside a lesson because of what it knows (R30.U2–U9,
// UX §7.10.6), with the core's answers set on FakeStudio.
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/knowledge/fluency_question.dart';
import 'package:learning_studio/knowledge/refresher_run.dart';
import 'package:learning_studio/lesson/teacher_panel.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/quiz_question.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'fake/fake_studio.dart';
import 'helpers.dart';

BeliefLine _line(LineId id, String text, {String? area, String? concept}) =>
    BeliefLine(id: id, text: text, areaId: area, conceptId: concept);

const _question = ConceptQuestion(
  conceptId: 'math.jacobian',
  quizId: 'math.jacobian.RQ1',
  promptMd: 'What do the rows of a Jacobian stand for?',
  choices: ['Outputs', 'Inputs'],
);

const _card = RefresherCard(
  refresherId: 'R-1',
  topicId: 'math.jacobian',
  title: 'Jacobian matrix',
  minutes: 3,
  note: 'used 6 weeks ago',
  group: RefresherGroup.beforeNext,
);

/// Text on the page itself, not its copy in the conversation.
Finder _onPage(String text) => find.descendant(
  of: find.byKey(const ValueKey('lesson')),
  matching: find.textContaining(text, findRichText: true),
);

Future<Harness> _open(
  WidgetTester tester,
  FakeStudio studio, {
  int step = 9,
  Size size = phone,
}) async {
  final h = await pumpApp(tester, size: size, studio: studio);
  await h.study(step);
  return h;
}

Future<void> _press(Harness h, String label) async {
  // Mid-window: at the very top a phone's header lies over the target.
  await Scrollable.ensureVisible(
    h.tester.element(find.text(label).first),
    alignment: 0.5,
  );
  await h.settle();
  await h.tap(label);
}

/// Picks in the first question still open that offers [choice].
Future<void> _choose(Harness h, String choice, {bool newest = false}) async {
  final all = find.bySemanticsLabel(RegExp('^$choice'));
  final finder = newest ? all.last : all.first;
  await h.tester.ensureVisible(finder);
  await h.settle();
  await h.tester.tap(finder);
  await h.settle();
}

void main() {
  for (final (name, size) in const [('phone', phone), ('laptop', laptop)]) {
    testWidgets('the opening offers one refresher, $name', (tester) async {
      final studio = FakeStudio()
        ..opening = LessonOpening(
          lines: [
            _line(
              LineId.o2,
              'Softmax temperature has caught you more than once.',
            ),
            _line(
              LineId.o1,
              'This lesson builds on Jacobian matrix.',
              concept: 'math.jacobian',
            ),
          ],
          refresher: _card,
        );
      final h = await _open(tester, studio, size: size);
      expect(_onPage('caught you more than once'), findsOneWidget);
      expect(find.text('Why this?'), findsWidgets);
      expect(find.text('Do it now'), findsOneWidget);
      // Said in the conversation too.
      if (size == laptop) {
        expect(
          find.descendant(
            of: find.byType(TeacherPanel),
            matching: find.textContaining(
              'builds on Jacobian',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
      }
      await _press(h, 'Later');
      expect(find.text('Do it now'), findsNothing);
      expect(studio.knowledgeCalls, ['respondRefresher R-1 later']);
      // Once: the next page has no opening.
      await h.study(10);
      expect(_onPage('builds on Jacobian'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets("Don't suggest this, and Do it now, $name", (tester) async {
      final studio = FakeStudio()
        ..opening = LessonOpening(
          lines: [_line(LineId.o1, 'This lesson builds on Jacobian matrix.')],
          refresher: _card,
        )
        ..refresherRuns['R-1'] = const RefresherRun(
          refresher: _card,
          bridgeMd: 'The short version.',
          checks: [_question],
        );
      final h = await _open(tester, studio, size: size);
      await _press(h, 'Do it now');
      expect(find.byType(RefresherRunScreen), findsOneWidget);
      await h.tapLabel('Back');
      // Left half way: still offered.
      await _press(h, "Don't suggest this");
      expect(studio.knowledgeCalls, ['respondRefresher R-1 dontSuggest']);
      expect(find.text('Do it now'), findsNothing);
    });

    testWidgets('the fluency question, answered or passed by, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..opening = LessonOpening(
          lines: const [],
          fluency: _line(
            LineId.f1,
            'This lesson leans on Calculus. Where are you with it?',
            area: 'math',
          ),
        )
        ..fluencyReply = _line(
          LineId.f2,
          "Thanks. I'll take it from the start.",
        );
      final h = await _open(tester, studio, size: size);
      expect(find.byType(FluencyQuestion), findsOneWidget);
      await _press(h, "I've met it");
      expect(find.byType(FluencyQuestion), findsNothing);
      expect(_onPage('from the start'), findsOneWidget);
      expect(studio.knowledgeCalls, ['declareFluency math met']);
    });

    testWidgets('moving on without answering is Skip, $name', (tester) async {
      final studio = FakeStudio()
        ..opening = LessonOpening(
          lines: const [],
          fluency: _line(LineId.f1, 'Where are you with it?', area: 'math'),
        );
      final h = await _open(tester, studio, size: size);
      await h.app.study!.goTo(h.app.study!.index + 1);
      await h.settle();
      expect(studio.knowledgeCalls, ['skipFluency math']);
    });

    testWidgets('a returned topic: try, the short version, again, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = StepPlan(
          line: _line(LineId.s4, 'Quick one first.'),
          returnCheck: _question,
          checkFirst: false,
        )
        ..checkResult = ConceptCheckResult(
          correct: false,
          correctIndex: 0,
          explanationMd: 'Rows are outputs.',
          bridgeMd: 'A Jacobian has one row per output.',
          next: _question,
        );
      final h = await _open(tester, studio, size: size);
      await _press(h, 'Try it');
      await _choose(h, 'B, Inputs');
      await _press(h, 'Check');
      expect(_onPage('one row per output'), findsOneWidget);
      studio.checkResult = ConceptCheckResult(
        correct: true,
        correctIndex: 0,
        explanationMd: 'Rows are outputs.',
        line: _line(LineId.v2, 'It had faded a little and came back quickly.'),
      );
      await _press(h, 'Try again');
      await _choose(h, 'A, Outputs', newest: true);
      await _press(h, 'Check');
      expect(_onPage('had faded a little'), findsOneWidget);
      expect(studio.knowledgeCalls, [
        'answerConceptCheck math.jacobian.RQ1 1',
        'answerConceptCheck math.jacobian.RQ1 0',
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a returned topic can be skipped, $name', (tester) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = StepPlan(
          line: _line(LineId.s4, 'Quick one first.'),
          returnCheck: _question,
          checkFirst: false,
        );
      final h = await _open(tester, studio, size: size);
      await _press(h, 'Skip');
      expect(find.text('Try it'), findsNothing);
      expect(studio.knowledgeCalls, isEmpty);
    });

    testWidgets('check first, right: the explanation folds, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = StepPlan(
          line: _line(LineId.s1, 'You know this area, so try the check first?'),
          checkFirst: true,
        )
        ..note = AnswerNote(
          line: _line(LineId.s2, 'You have this.'),
          foldExplanation: true,
        );
      final h = await _open(tester, studio, size: size);
      const body = 'collects every partial derivative';
      expect(_onPage(body), findsNothing);
      await _press(h, 'Try the check');
      expect(find.byType(QuizQuestion), findsOneWidget);
      expect(_onPage(body), findsNothing);
      await _choose(h, 'A,');
      await _press(h, 'Check');
      expect(_onPage('You have this.'), findsOneWidget);
      expect(_onPage(body), findsNothing);
      expect(find.text('Show me the explanation'), findsNothing);
      await _press(h, 'Show the explanation');
      expect(_onPage(body), findsWidgets);
    });

    testWidgets('check first turned down: the page as usual, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = StepPlan(
          line: _line(LineId.s1, 'Try the check first?'),
          checkFirst: true,
        );
      final h = await _open(tester, studio, size: size);
      await _press(h, 'Show me the explanation');
      expect(_onPage('collects every partial derivative'), findsWidgets);
      expect(find.byType(QuizQuestion), findsNothing);
    });

    testWidgets('a prediction gate is never folded or asked past, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S08'] = StepPlan(
          line: _line(LineId.s1, 'Try the check first?'),
          checkFirst: true,
        );
      final h = await _open(tester, studio, step: 8, size: size);
      expect(find.text('Try the check'), findsNothing);
      expect(find.text('Hidden until you predict'), findsOneWidget);
      await _press(h, 'Just show me');
      expect(find.text('Try the check'), findsNothing);
      expect(find.text('Show the explanation'), findsNothing);
    });

    testWidgets('one more check is the filled button, $name', (tester) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = StepPlan(
          line: _line(LineId.s3, 'One more on Jacobian matrix before we go.'),
          checkFirst: false,
          oneMoreCheck: _question,
        );
      final h = await _open(tester, studio, size: size);
      expect(h.app.study!.knowledge.oneMorePending, isTrue);
      await _press(h, 'One more check');
      await _choose(h, 'A, Outputs');
      await _press(h, 'Check');
      expect(h.app.study!.knowledge.oneMorePending, isFalse);
    });

    testWidgets('One more check waits for the step\'s own checks, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S10'] = const StepPlan(
          checkFirst: false,
          oneMoreCheck: _question,
        );
      final h = await _open(tester, studio, step: 10, size: size);
      expect(h.app.study!.anchorStep.quizzes, isNotEmpty);
      expect(find.text('One more check'), findsNothing);
      expect(h.app.study!.knowledge.oneMorePending, isFalse);
    });

    testWidgets('Before this, $name', (tester) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = const StepPlan(
          checkFirst: false,
          beforeThis: Bridge(
            conceptId: 'math.gradient',
            title: 'Gradients',
            bodyMd: 'A gradient lists the slopes.',
          ),
        );
      await _open(tester, studio, size: size);
      expect(_onPage('Before this: Gradients'), findsOneWidget);
      expect(_onPage('lists the slopes'), findsOneWidget);
    });

    testWidgets('what makes you sure, then the line after, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..certaintyCheck = _line(LineId.c1, 'Before I show it.', area: 'math')
        ..note = AnswerNote(
          line: _line(LineId.c2, 'Not this time.'),
          foldExplanation: false,
        );
      final h = await _open(tester, studio, step: 10, size: size);
      final study = h.app.study!;
      final quiz = study.anchorStep.quizzes.first;
      await _choose(h, 'A,');
      await _press(h, 'Check');
      // Nothing is graded yet.
      expect(study.quizState(quiz).result, isNull);
      expect(find.text('Just show me'), findsOneWidget);
      expect(find.text('Check'), findsOneWidget); // the second question's
      await _press(h, 'Just show me');
      expect(study.quizState(quiz).result, isNotNull);
      expect(_onPage('Not this time.'), findsOneWidget);
      expect(studio.knowledgeCalls, ['answerNudge checkCertainty declined']);
    });

    testWidgets('a reason given is taken, one left is ignored, $name', (
      tester,
    ) async {
      final studio = FakeStudio()
        ..certaintyCheck = _line(LineId.c1, 'Before I show it.');
      final h = await _open(tester, studio, step: 10, size: size);
      final study = h.app.study!;
      final quiz = study.anchorStep.quizzes.first;
      await _choose(h, 'A,');
      await _press(h, 'Check');
      await tester.enterText(
        find.widgetWithText(TextField, 'What makes you sure?'),
        'Rows are outputs.',
      );
      await h.settle();
      await _press(h, 'Send');
      expect(study.quizState(quiz).reasoning, 'Rows are outputs.');
      expect(study.quizState(quiz).result, isNotNull);
      final second = study.anchorStep.quizzes[1];
      study.quizState(second).selected = 0;
      await study.check(second);
      await h.settle();
      await study.goTo(study.index + 1);
      await h.settle();
      expect(studio.knowledgeCalls, [
        'answerNudge checkCertainty taken',
        'answerNudge checkCertainty ignored',
      ]);
    });

    testWidgets('a mismatch line and its replies, $name', (tester) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = StepPlan(
          line: _line(
            LineId.m1,
            'You told me you could teach it.',
            area: 'math',
          ),
          checkFirst: false,
        );
      final h = await _open(tester, studio, size: size);
      await _press(h, 'Change it');
      expect(find.text('Keep what I said'), findsNothing);
      await _press(h, 'I use it');
      expect(studio.knowledgeCalls, [
        'answerMismatch math changeIt',
        'declareFluency math uses',
      ]);
    });

    testWidgets('a line after the answer with M2, $name', (tester) async {
      final studio = FakeStudio()
        ..note = AnswerNote(
          line: _line(
            LineId.m2,
            "You told me you'd only met it.",
            area: 'math',
          ),
          foldExplanation: false,
        );
      final h = await _open(tester, studio, step: 10, size: size);
      await _choose(h, 'A,');
      await _press(h, 'Check');
      await _press(h, 'Sounds right');
      expect(studio.knowledgeCalls, ['answerMismatch math soundsRight']);
    });

    testWidgets('the plan at the recap, $name', (tester) async {
      final studio = FakeStudio()
        ..recapPlan = _line(LineId.nPlan, 'When will you come back to this?');
      final h = await pumpApp(tester, size: size, studio: studio);
      await h.study(studio.segments.length);
      await _press(h, 'In 3 days');
      expect(studio.knowledgeCalls, ['planReturn inThreeDays']);
      expect(find.text('Tomorrow'), findsNothing);
    });

    testWidgets('what has helped is listed first, $name', (tester) async {
      final studio = FakeStudio();
      final h = await _open(tester, studio, size: size);
      await h.app.study!.openLost();
      await h.settle();
      final rows = h.app.study!.lost!.rows;
      studio.helpNote = _line(
        LineId.h1,
        'this has helped before',
        concept: rows.last.conceptId,
      );
      await h.app.study!.openLost();
      await h.settle();
      expect(find.text('this has helped before'), findsOneWidget);
      final last = find.text(rows.last.title).last;
      final first = find.text(rows.first.title).last;
      expect(tester.getTopLeft(last).dy, lessThan(tester.getTopLeft(first).dy));
    });

    testWidgets("on one's own the teacher adds nothing, $name", (tester) async {
      final studio = FakeStudio()
        ..stepPlans['L01.S09'] = StepPlan(
          line: _line(LineId.s1, 'Try the check first?'),
          checkFirst: true,
        );
      final h = await pumpApp(tester, size: size, studio: studio);
      await h.app.saveSettings(pace: Pace.onMyOwn);
      await h.study(9);
      expect(find.text('Try the check'), findsNothing);
      expect(_onPage('collects every partial derivative'), findsWidgets);
    });
  }
}
