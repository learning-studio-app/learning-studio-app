// Shell and lesson round 6: the iPhone pass.
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/conversation_drawer.dart';
import 'package:learning_studio/lesson/dock_state.dart';
import 'package:learning_studio/lesson/lost_me.dart';
import 'package:learning_studio/widgets/controls.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/today/today_page.dart';
import 'package:learning_studio/widgets/markdown/parser.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

Finder containing(String text) => find.textContaining(text, findRichText: true);

const landscape = Size(844, 390);

void main() {
  test('one skipped check is not "checks"', () {
    expect(
      const SkippedChecks(1, 2, 'L01.S05').label,
      startsWith('Do the check ·'),
    );
    expect(DockReplyKind.doChecks.labelFor(one: true), 'Do the check');
    expect(DockReplyKind.doChecks.labelFor(one: false), 'Do the checks');
  });

  test('marks left open by a cut reply do not show', () {
    expect(dropOpenMarks('Take **one weig'), 'Take one weig');
    expect(dropOpenMarks('Take **one*'), 'Take one');
    expect(dropOpenMarks('Take *one'), 'Take one');
    expect(dropOpenMarks('Call `jax.gr'), 'Call jax.gr');
    for (final whole in [
      'A **bold** and *slanted* `x * y` word.',
      '2 * 3 and x*y',
      '```py\na ** 2',
    ]) {
      expect(dropOpenMarks(whole), whole);
    }
  });

  testWidgets('one idea is asked about as one', (tester) async {
    final h = await pumpApp(tester, studio: _OneIdea());
    await h.study(9);
    await h.app.study!.openLost();
    await h.settle();
    expect(find.text(lostQuestionOne), findsOneWidget);
    expect(find.text(lostQuestion), findsNothing);
  });

  testWidgets('in landscape the teacher speaks once', (tester) async {
    final h = await pumpApp(tester, size: landscape);
    await h.study(9);
    final line = containing('Take your time.');
    expect(line, findsOneWidget);
    h.app.study!.openAsk();
    await h.settle();
    expect(line, findsOneWidget);
  });

  testWidgets('at large text That lost me starts at its question', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    final h = await pumpApp(tester, textScale: 2, studio: studio);
    await h.arrive(Screen.course, 9);
    // A reply followed to its end must not hold the drawer there.
    studio.holdTurns = true;
    h.app.study!.openAsk();
    h.app.study!.setDraft('what is a jacobian');
    await h.app.study!.send();
    await h.settle();
    studio.releaseTurn();
    await h.settle();
    await h.app.study!.openLost();
    await h.settle();
    expect(find.text(lostQuestion).hitTestable(), findsOneWidget);
  });

  testWidgets('doing skipped checks goes check to check, then back', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(27);
    await h.tap('Do the checks');
    final study = h.app.study!;
    final first = study.anchorStep.number;
    Future<void> answerAll() async {
      for (final quiz in study.anchorStep.quizzes) {
        study.quizState(quiz)
          ..selected = 0
          ..confidence = Confidence.high;
        await study.check(quiz);
      }
      await h.settle();
    }

    await answerAll();
    expect(find.text('Next check'), findsOneWidget);
    await h.tap('Next check');
    expect(study.anchorStep.number, greaterThan(first));
    expect(study.anchorStep.quizzes, isNotEmpty);
    for (var i = 0; i < 20; i++) {
      await answerAll();
      if (find.text('Back to the recap').evaluate().isNotEmpty) break;
      // A double tap guard sits between two moves.
      await tester.pump(const Duration(seconds: 1));
      await h.tap('Next check');
    }
    await h.tap('Back to the recap');
    expect(study.anchorStep.kind, StepKind.recap);
    expect(study.doingChecks, isFalse);
  });

  testWidgets('chapters and code are read apart', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpApp(tester, size: const Size(390, 2000));
    await h.study(22);
    expect(
      find.bySemanticsLabel(RegExp(r'^0:01, 1\. Hardware')),
      findsOneWidget,
    );
    await h.study(9);
    expect(find.bySemanticsLabel('Code, Python, 7 lines'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a second concept in one question is offered too', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(9);
    await h.reply('what is a jacobian and the chain rule?');
    expect(find.text('You also named'), findsOneWidget);
    final other = h.app.study!.thread.last.askResult!.alsoNamed.single;
    await h.tap(other.title);
    expect(h.app.study!.thread.last.askResult!.classification!.concept, other);
  });

  testWidgets('scrolling up while a reply streams is not pulled back', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    studio.replies[TurnKind.reexplain] = List.filled(
      60,
      'One more line.\n\n',
    ).join(' ');
    final h = await pumpApp(tester, size: const Size(402, 874), studio: studio);
    await h.arrive(Screen.course, 9);
    final study = h.app.study!;
    study.reexplain();
    await h.settle();
    studio.holdTurns = true;
    study.reexplain();
    await h.settle();
    final list = find.descendant(
      of: find.byType(ConversationDrawer),
      matching: find.byType(Scrollable),
    );
    double at() => tester.state<ScrollableState>(list.first).position.pixels;
    final end = at();
    final drag = await tester.startGesture(tester.getCenter(list.first));
    await drag.moveBy(const Offset(0, 30));
    await drag.moveBy(const Offset(0, 10));
    await tester.pump();
    studio.releaseTurn();
    await h.settle();
    await drag.up();
    await h.settle();
    expect(at(), lessThan(end));
  });

  testWidgets('trying a failed explanation again says its line once', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.arrive(Screen.course, 9);
    final said = find.descendant(
      of: find.byType(OwnBlock),
      matching: find.textContaining(
        'Explain it differently',
        findRichText: true,
      ),
    );
    studio.turnFails = FailureKind.rateLimited;
    h.app.study!.reexplain();
    await h.settle();
    expect(said, findsOneWidget);
    studio
      ..turnFails = null
      ..holdTurns = true;
    await h.tap('Try again');
    expect(said, findsOneWidget);
    studio.releaseTurn();
    await h.settle();
    expect(said, findsOneWidget);
  });

  for (final failing in [false, true]) {
    final how = failing ? 'failed' : 'waiting at the limit';
    testWidgets('a held request, $how, is in view after Settings', (
      tester,
    ) async {
      final studio = FakeStudio()..useModel();
      studio.replies[TurnKind.reexplain] = List.filled(
        60,
        'One more line.\n\n',
      ).join(' ');
      final h = await pumpApp(
        tester,
        size: const Size(820, 1180),
        studio: studio,
      );
      await h.arrive(Screen.course, 9);
      h.app.study!.reexplain();
      await h.settle();
      if (failing) {
        studio.turnFails = FailureKind.rateLimited;
      } else {
        studio.limitAt = 40;
      }
      h.app.study!.reexplain();
      await h.settle();
      h.app.push(Screen.settings);
      await h.settle();
      h.app.back();
      await h.settle();
      expect(
        find.text(failing ? 'Try again' : 'Keep going').hitTestable(),
        findsOneWidget,
      );
    });
  }

  testWidgets(
    'a swipe up holds while a fast reply streams',
    (tester) async {
      final studio = FakeStudio()..useModel();
      studio.replies[TurnKind.reexplain] = List.filled(
        300,
        'One\n\n',
      ).join(' ');
      final h = await pumpApp(
        tester,
        size: const Size(402, 874),
        studio: studio,
      );
      await h.arrive(Screen.course, 9);
      studio.pace = const Duration(milliseconds: 20);
      h.app.study!.reexplain();
      Future<void> stream(int pieces) async {
        for (var i = 0; i < pieces; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      await stream(100);
      final list = find
          .descendant(
            of: find.byType(ConversationDrawer),
            matching: find.byType(Scrollable),
          )
          .first;
      ScrollPosition at() => tester.state<ScrollableState>(list).position;
      expect(at().extentAfter, lessThan(1), reason: 'followed');
      final drag = await tester.startGesture(tester.getCenter(list));
      for (var i = 0; i < 20; i++) {
        await drag.moveBy(const Offset(0, 8));
        await stream(1);
      }
      await drag.up();
      await stream(20);
      final held = at().pixels;
      expect(at().extentAfter, greaterThan(100));
      await stream(40);
      expect(at().pixels, held);
      // Back at the end, it follows again.
      await tester.fling(list, const Offset(0, -2000), 8000);
      await stream(60);
      expect(at().extentAfter, lessThan(1));
      h.app.study!.turns.stop();
      await stream(3);
      await h.settle();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('Explain it differently is in the thread as the turn starts', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.arrive(Screen.course, 9);
    await h.app.study!.openLost();
    await h.settle();
    studio.holdTurns = true;
    await h.tap('Explain it differently');
    // The picker's button and the learner's own line.
    final line = find.text('Explain it differently');
    expect(line, findsNWidgets(2));
    final said = tester.getTopLeft(line.last).dx;
    expect(h.app.study!.timesSaid('Explain it differently'), 0);
    studio.releaseTurn();
    await h.settle();
    // Stored now, shown once, on the same side.
    expect(h.app.study!.timesSaid('Explain it differently'), 1);
    final stored = find.text('Explain it differently');
    expect(
      [for (var i = 0; i < stored.evaluate().length; i++) i]
          .where((i) => tester.getTopLeft(stored.at(i)).dx == said),
      hasLength(1),
    );
  });
}

class _OneIdea extends FakeStudio {
  @override
  Future<List<ConceptRow>> lostCandidates({
    required String seriesId,
    required String lectureId,
    required String segmentId,
  }) async => [
    (await super.lostCandidates(
      seriesId: seriesId,
      lectureId: lectureId,
      segmentId: segmentId,
    )).first,
  ];
}
