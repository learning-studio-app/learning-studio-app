// What the teacher knows, outside a lesson (R30, UX §7.10).
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/knowledge/fluency_question.dart';
import 'package:learning_studio/knowledge/refresher_run.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';

const card = RefresherCard(
  refresherId: 'R-1',
  topicId: 'math.jacobian',
  conceptId: 'math.jacobian',
  title: 'Jacobian matrix',
  minutes: 3,
  note: 'used 6 weeks ago; L03 builds on it',
  group: RefresherGroup.beforeNext,
);

const other = RefresherCard(
  refresherId: 'R-2',
  topicId: 'nn.softmax',
  title: 'Softmax temperature',
  minutes: 4,
  note: 'wrong on 3 Dec and 9 Dec when sure',
  group: RefresherGroup.worthAnotherLook,
);

const line = BeliefLine(
  id: LineId.a1,
  text: "Welcome back. It's been 6 weeks.",
  conceptId: 'math.jacobian',
);

ConceptQuestion question(String id) => ConceptQuestion(
  conceptId: 'math.jacobian',
  quizId: id,
  promptMd: 'What is a Jacobian? ($id)',
  choices: const ['Partials', 'A scalar'],
);

FakeStudio studio({bool filled = true}) => FakeStudio()
  ..todayFacts = TodayKnowledge(
    line: line,
    refresher: card,
    refresherFilled: filled,
    waiting: 2,
  )
  ..backlog = const RefresherBacklog(
    nextLectureId: 'L03',
    waiting: [card, other],
    doneLately: [],
  )
  ..refresherRuns['R-1'] = RefresherRun(
    refresher: card,
    bridgeMd: 'All the partials in one matrix.',
    checks: [question('Q1'), question('Q2')],
    lectureId: 'L03',
  )
  ..refresherClosing = const BeliefLine(
    id: LineId.v1,
    text: 'Still there after 6 weeks. On we go.',
  );

bool filled(WidgetTester tester, String label) =>
    tester
        .widgetList<Container>(
          find.ancestor(of: find.text(label), matching: find.byType(Container)),
        )
        .isNotEmpty &&
    tester
        .widgetList<DecoratedBox>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(DecoratedBox),
          ),
        )
        .any(
          (b) =>
              b.decoration is BoxDecoration &&
              (b.decoration as BoxDecoration).color ==
                  Theme.of(tester.element(find.text(label)))
                      .colorScheme
                      .primary,
        );

void main() {
  for (final (name, size) in const [
    ('phone', phone),
    ('tablet', tablet),
    ('laptop', laptop),
  ]) {
    testWidgets('$name: after time away Today offers the refresher first, '
        'and the run ends with its verdict', (tester) async {
      final fake = studio();
      final h = await pumpApp(tester, size: size, studio: fake);
      h.app.go(Screen.today);
      await h.settle();
      expect(
        find.textContaining('Welcome back. It', findRichText: true),
        findsWidgets,
      );
      final refresh = find.text('Refresh Jacobian matrix · 3 min');
      expect(refresh, findsOneWidget);
      // One line, the refresher and one way past it.
      expect(
        find.textContaining('You stopped at', findRichText: true),
        findsNothing,
      );
      expect(
        find.textContaining(RegExp(r'^(Start|Continue) L')),
        findsOneWidget,
      );
      expect(find.textContaining('Review first'), findsNothing);
      expect(
        tester.getTopLeft(refresh).dy,
        lessThanOrEqualTo(
          tester
              .getTopLeft(find.textContaining(RegExp(r'^(Start|Continue) L0')))
              .dy,
        ),
      );
      await tester.tap(refresh);
      await h.settle();
      expect(find.text('Check 1 of 2'), findsOneWidget);
      await h.tap('Partials');
      await h.tap('Check');
      await h.tap('Next check');
      await h.tap('Partials');
      await h.tap('Check');
      expect(
        find.textContaining('Still there after', findRichText: true),
        findsOneWidget,
      );
      expect(fake.knowledgeCalls, [
        'answerConceptCheck Q1 0',
        'answerConceptCheck Q2 0',
        'finishRefresher R-1',
      ]);
      expect(find.text('Back to L03'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name: the backlog lists in groups, and Later is sent', (
      tester,
    ) async {
      final fake = studio(filled: false);
      final h = await pumpApp(tester, size: size, studio: fake);
      h.app.go(Screen.today);
      await h.settle();
      await h.tap('Refreshers · 2');
      expect(find.text('Before L03'), findsOneWidget);
      expect(find.text('Worth another look'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('More for Softmax temperature'));
      await h.settle();
      await h.tap('Later');
      expect(fake.knowledgeCalls, ['respondRefresher R-2 later']);
      await tester.tap(find.bySemanticsLabel('Back'));
      await h.settle();
      expect(find.text('Before L03'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a wrong answer shows the bridge and the next try', (
    tester,
  ) async {
    final fake = studio()
      ..checkResult = ConceptCheckResult(
        correct: false,
        correctIndex: 0,
        explanationMd: 'Rows are outputs.',
        bridgeMd: 'One row per output.',
        next: question('Q9'),
      );
    final h = await pumpApp(tester, studio: fake);
    h.app.go(Screen.today);
    await h.settle();
    await h.tap('Refresh Jacobian matrix · 3 min');
    await h.tap('A scalar');
    await h.tap('Check');
    expect(find.text('Not quite.'), findsOneWidget);
    expect(find.text('The short version'), findsOneWidget);
    await h.tap('Try again');
    expect(find.textContaining('(Q9)', findRichText: true), findsOneWidget);
    expect(fake.knowledgeCalls, ['answerConceptCheck Q1 1']);
    expect(find.byType(RefresherRunScreen), findsOneWidget);
  });

  testWidgets('the first run asks what is known, subject by subject', (
    tester,
  ) async {
    final fake = FakeStudio()
      ..todayAt(TodayStage.firstRun)
      ..subjects = const [
        SubjectFluency(
          areaId: 'autodiff',
          title: 'Automatic differentiation',
          declared: FluencyLevel.unsaid,
        ),
      ];
    final h = await pumpApp(tester, studio: fake);
    await h.tap('Tell me what you already know · 1 min');
    expect(find.text('Automatic differentiation'), findsOneWidget);
    await h.tap('I use it');
    await h.tap('Done');
    expect(fake.knowledgeCalls, ['declareFluency autodiff uses']);
  });

  testWidgets('the fluency question sends one tap or Skip', (tester) async {
    final fake = FakeStudio()
      ..fluencyReply = const BeliefLine(id: LineId.f3, text: 'Thanks.');
    final h = await pumpApp(tester, studio: fake);
    final replies = <String?>[];
    h.app.navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          body: FluencyQuestion(
            seriesId: h.app.seriesId!,
            question: const BeliefLine(
              id: LineId.f1,
              text: 'Where are you with it?',
              areaId: 'autodiff',
            ),
            onDone: (reply) => replies.add(reply?.text),
          ),
        ),
      ),
    );
    await h.settle();
    await h.tap('I could teach it');
    await h.tap('Skip');
    expect(fake.knowledgeCalls, [
      'declareFluency autodiff teaches',
      'skipFluency autodiff',
    ]);
    expect(replies, ['Thanks.', null]);
  });

  testWidgets('Settings turns suggestions off', (tester) async {
    final fake = FakeStudio();
    final h = await pumpApp(tester, size: laptop, studio: fake);
    h.app.push(Screen.settings);
    await h.settle();
    await tester.ensureVisible(find.text('Suggestions'));
    await h.settle();
    await h.tap('Suggestions');
    expect(fake.suggestionsOn, isFalse);
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
  });
}
