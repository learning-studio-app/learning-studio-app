import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/layout.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:learning_studio/lesson/ask_text.dart';
import 'package:learning_studio/lesson/teacher_panel.dart';
import 'package:learning_studio/lesson/dock_state.dart';
import 'package:learning_studio/lesson/lost_me.dart';
import 'package:learning_studio/lesson/reply_dock.dart';
import 'package:learning_studio/lesson/ask_bar.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/study_page.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';
import 'lesson_helpers.dart';

Finder containing(String text) => find.textContaining(text, findRichText: true);

const passive =
    "Take your time. Tell me when you're ready, or if this loses you.";
const guess = 'A guess is fine. Being wrong here is useful.';

void main() {
  group('dock (R22.2, UX 8.8)', () {
    void expectDock(
      DockInput input, {
      String? prompt,
      String? move,
      MoveStyle? style,
      List<String> replies = const [],
    }) {
      final dock = dockFor(input);
      expect(dock.prompt, prompt);
      expect(dock.move?.label, move);
      if (style != null) expect(dock.move!.style, style);
      expect([for (final r in dock.replies) r.label], replies);
      expect(dock.replies.length + (dock.move == null ? 0 : 1), lessThan(4));
    }

    const review = UpcomingReview(6, 'Jacobian matrix');

    test('an uncommitted prediction has no move-on reply', () {
      expectDock(
        const DockInput(
          kind: StepKind.manim,
          predictionOpen: true,
          upcoming: review,
        ),
        prompt: guess,
        replies: ['Just show me'],
      );
    });

    test('passive steps', () {
      for (final kind in [
        StepKind.reading,
        StepKind.video,
        StepKind.manim,
        StepKind.diagram,
        StepKind.paper,
        StepKind.break_,
      ]) {
        expectDock(
          DockInput(kind: kind),
          prompt: passive,
          move: 'Continue',
          style: MoveStyle.filled,
          replies: ['That lost me'],
        );
      }
    });

    test('a quiz, unanswered then answered', () {
      expectDock(
        const DockInput(
          kind: StepKind.quiz,
          checks: 2,
          answered: 1,
          right: 1,
          upcoming: review,
        ),
        prompt: 'Have a go at the checks above.',
        move: 'Skip checks',
        style: MoveStyle.outlined,
        replies: ['That lost me'],
      );
      expectDock(
        const DockInput(kind: StepKind.quiz, checks: 2, answered: 2, right: 2),
        prompt: '2 of 2. On we go.',
        move: 'Continue',
      );
      expectDock(
        const DockInput(kind: StepKind.quiz, checks: 2, answered: 2, right: 1),
        prompt: '1 of 2. The explanations above are worth a second read.',
        move: 'Continue',
      );
    });

    test('exercise, recap and the last page', () {
      expectDock(
        const DockInput(kind: StepKind.exercise),
        prompt:
            'Mark it when you have run the tests. You can carry on meanwhile.',
        move: 'Continue',
      );
      expectDock(
        const DockInput(kind: StepKind.recap, isLast: true),
        prompt: 'That is the lesson.',
        move: 'Finish lesson',
      );
    });

    test('before a review stop, and on it', () {
      expectDock(
        const DockInput(kind: StepKind.reading, upcoming: review),
        prompt:
            'Next is a short review of Jacobian matrix, added from your '
            'question.',
        move: 'Review · 6 min',
        style: MoveStyle.mark,
        replies: ['Not now'],
      );
      expectDock(
        const DockInput(stopPlace: StopPlace.afterStep, stopOpen: true),
        prompt: 'Do this now, or come back to it?',
        move: 'Continue',
        replies: ['Not needed'],
      );
      expectDock(
        const DockInput(stopPlace: StopPlace.start),
        move: 'Continue to step 1',
      );
    });

    test("on one's own pace there is no prompt and no reply", () {
      expectDock(
        const DockInput(
          pace: Pace.onMyOwn,
          kind: StepKind.reading,
          upcoming: review,
        ),
        move: 'Next',
      );
      expectDock(
        const DockInput(pace: Pace.onMyOwn, kind: StepKind.recap, isLast: true),
        move: 'Finish lesson',
      );
    });
  });

  testWidgets("the teacher's line opens the page and is never repeated", (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(4);
    expect(containing('This is where you meet '), findsOneWidget);
    expect(find.text('from the course'), findsOneWidget);

    // A diagram's notes are the teacher's line, and only that.
    await h.study(3);
    final notes = h.app.study!.anchorStep.bodyMd;
    final opening = notes.split(' ').take(4).join(' ');
    expect(containing(opening), findsOneWidget);

    // On one's own, the same words are part of the material.
    await h.app.saveSettings(pace: Pace.onMyOwn);
    await h.settle();
    expect(containing(opening), findsOneWidget);
    expect(find.text('from the course'), findsNothing);
  });

  for (final size in [phone, laptop]) {
    testWidgets('the next move shows from the start at ${size.width.round()} '
        'and never covers the page', (tester) async {
      final h = await pumpApp(tester, size: size);
      await h.study(9);
      expect(h.page.pixels, 0);
      final prompt = find.byKey(const ValueKey('prompt'));
      expect(find.text(passive).hitTestable(), findsOneWidget);
      expect(find.text('That lost me').hitTestable(), findsOneWidget);
      await h.toEnd();
      expect(find.text('That lost me').hitTestable(), findsOneWidget);
      // The last line of the page ends above the prompt.
      final last = find.textContaining('JAX Autodiff Cookbook');
      expect(
        tester.getBottomLeft(last).dy,
        lessThan(tester.getTopLeft(prompt).dy),
      );
    });
  }

  testWidgets('a cut question is read whole on a tap', (tester) async {
    final h = await pumpApp(tester, size: const Size(320, 700), textScale: 1.5);
    await h.study(9);
    final question = find.byKey(dockQuestionKey);
    final one = tester.getSize(question).height;
    await tester.tap(question);
    await h.settle();
    expect(tester.getSize(question).height, greaterThan(one));
  });

  testWidgets('a page that fits shows its prompt at once', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(12);
    expect(find.text(passive).hitTestable(), findsOneWidget);
  });

  testWidgets('That lost me: concepts, the result and the review', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(9);
    await h.quick('That lost me');
    expect(find.text(lostQuestion), findsOneWidget);
    await h.tap('Jacobian matrix');
    expect(h.studio.calls, contains('lostOn L01.S09 math.jacobian'));
    expect(containing('· gap · comes up again in this lesson'), findsOneWidget);
    // A picked concept is not "matched" from words.
    expect(containing('I matched your question'), findsNothing);
    expect(
      find.text('Added after this step: a 4 min bridge and 2 checks (+6 min).'),
      findsOneWidget,
    );
    // The card stays in the thread with the pick marked.
    expect(find.text(lostQuestion), findsOneWidget);
    expect(find.text('Review · 6 min'), findsOneWidget);
    expect(containing('3 messages'), findsOneWidget);

    await h.tapLabel('Close conversation');
    await h.quick('Not now');
    expect(h.app.study!.anchorStep.number, 10);
    expect(h.studio.ops.every((o) => o.status == OpStatus.active), isTrue);
  });

  testWidgets("None of these asks for the learner's words", (tester) async {
    final h = await pumpApp(tester);
    await h.study(9);
    await h.quick('That lost me');
    await h.tap('None of these');
    expect(find.text(lostOwnWords), findsOneWidget);
    expect(h.app.study!.replyFocus.hasFocus, isTrue);
  });

  testWidgets('with no candidates only the question for words is shown', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(1);
    await h.quick('That lost me');
    expect(find.text(lostQuestion), findsNothing);
    expect(find.text(lostOwnWords), findsOneWidget);
  });

  testWidgets('free text: matched, and not read', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(9);
    await h.reply('what is a Jacobian?');
    expect(
      find.text('I matched your question to Jacobian matrix.'),
      findsOneWidget,
    );
    await h.reply('asdf qwer');
    expect(containing(unreadLine), findsOneWidget);
    expect(find.text('Your question is saved with this step.'), findsOneWidget);
    expect(find.text('Choose a concept'), findsOneWidget);
    // Nowhere is it claimed that the words were understood.
    expect(containing('I matched your question'), findsOneWidget);
    expect(containing('understood'), findsNothing);
    await h.tap('Set up a model');
    expect(h.app.route.screen, Screen.settings);
  });

  testWidgets('the conversation belongs to its page and survives restart', (
    tester,
  ) async {
    var h = await pumpApp(tester);
    await h.study(9);
    await h.reply('why does vjp give a row');
    expect(find.text('why does vjp give a row'), findsOneWidget);
    await h.study(10);
    expect(find.text('why does vjp give a row'), findsNothing);
    expect(containing('messages'), findsNothing);

    final studio = h.studio;
    await tester.pumpWidget(const SizedBox());
    h = await pumpApp(tester, studio: studio);
    await h.study(9);
    // Closed until asked for.
    expect(find.text('why does vjp give a row'), findsNothing);
    await h.tapLabel('2 messages, opens conversation');
    expect(find.text('Step 9 · here'), findsOneWidget);
    expect(find.text('why does vjp give a row'), findsOneWidget);
  });

  testWidgets('Enter sends, Shift+Enter does not; Shift+Esc fills', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(9);
    // A hardware keyboard is known once a key arrives outside a field.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await h.settle();
    await tester.tap(find.byKey(replyFieldKey));
    await h.settle();
    await tester.enterText(find.byKey(replyFieldKey), 'what is a jacobian');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await h.settle();
    expect(h.studio.questions, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(lateWords);
    await h.settle();
    expect(h.studio.questions.single.questionText, 'what is a jacobian');

    // Full height is the bottom sheet's.
    await h.resize(tablet);
    final half = tester.getSize(find.byType(TeacherPanel)).height;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await h.settle();
    expect(tester.getSize(find.byType(TeacherPanel)).height, greaterThan(half));
  });

  testWidgets('a question from a review stop stays on that page', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(9);
    await h.reply('what is a jacobian');
    await h.study(9, 'after:L01.S09');
    await h.reply('asdf');
    expect(find.text('asdf'), findsOneWidget);
    // The thread is the lesson's: the step's question is above the divider.
    expect(find.text('what is a jacobian'), findsOneWidget);
    expect(h.app.study!.pageThread.first.textMd, 'asdf');
  });

  testWidgets('prediction: hidden until commit, then rated', (tester) async {
    var h = await pumpApp(tester);
    await h.study(8);
    final prompt = h.app.study!.anchorStep.prediction!.promptMd;
    expect(containing(prompt.substring(0, 30)), findsOneWidget);
    expect(containing('Forward mode needs n ='), findsNothing);
    expect(containing('Watch once, then replay'), findsNothing);
    expect(find.text('Had it'), findsNothing);
    expect(find.text('Continue'), findsNothing);
    await h.toEnd();
    expect(find.text(guess).hitTestable(), findsOneWidget);

    h.page.jumpTo(0);
    await h.settle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Your prediction'),
      'Many passes',
    );
    await h.settle();
    await h.tap('Commit and reveal');
    expect(containing('Forward mode needs n ='), findsOneWidget);
    expect(containing('Watch once, then replay'), findsOneWidget);
    expect(
      find.text('Here is the key idea. Compare it with yours.'),
      findsOneWidget,
    );
    expect(find.text('Continue'), findsOneWidget);
    await h.tap('Missed it');
    const missed =
        'That is what this step is for. Read on, then try the check.';
    expect(find.text(missed), findsOneWidget);
    expect(h.studio.ratings['L01.S08'], SelfRating.missedIt);
    await h.tap('Partly');
    expect(find.text(missed), findsNothing);

    final studio = h.studio;
    await tester.pumpWidget(const SizedBox());
    h = await pumpApp(tester, studio: studio);
    await h.study(8);
    expect(h.app.study!.anchorStep.prediction!.selfRating, SelfRating.partly);
    expect(containing('Forward mode needs n ='), findsOneWidget);
  });

  testWidgets('pace: on my own and back, keeping the page', (tester) async {
    final h = await pumpApp(tester);
    await h.study(4);
    await tester.tap(find.bySemanticsLabel('Lesson menu'));
    await h.settle();
    // The checked item ignores pointers; the menu row behind it takes them.
    await tester.tap(find.text('On my own'), warnIfMissed: false);
    await h.settle();
    expect(h.studio.appSettings.pace, Pace.onMyOwn);
    expect(h.app.study!.anchorStep.number, 4);
    expect(find.text('from the course'), findsNothing);
    expect(find.byKey(replyFieldKey), findsNothing);
    expect(find.text('Ask'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
    await h.toEnd();
    expect(find.text(passive), findsNothing);

    await h.tap('Ask');
    expect(find.byKey(replyFieldKey), findsOneWidget);
    await h.tapLabel('Close conversation');

    // Scrolling up brings the top bar back.
    h.page.jumpTo(0);
    await h.settle();
    await tester.tap(find.bySemanticsLabel('Lesson menu'));
    await h.settle();
    // The checked item ignores pointers; the menu row behind it takes them.
    await tester.tap(find.text('With teacher'), warnIfMissed: false);
    await h.settle();
    expect(h.studio.appSettings.pace, Pace.withTeacher);
    expect(find.text('from the course'), findsOneWidget);
    // Narrow windows have the Ask bar, not a field, in the dock.
    expect(find.byKey(askBarKey), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('the recap takes the lesson facts from its builder', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(27);
    expect(find.text('Finish lesson'), findsOneWidget);
    await tester.pumpWidget(
      AppScope(
        controller: h.app,
        child: LayoutScope(
          info: const LayoutInfo(
            size: phone,
            pointer: false,
            keys: false,
            textScale: 1,
            reduceMotion: false,
            readingStep: 2,
          ),
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Scaffold(
              body: StudyPage(
                controller: h.app.study!,
                recapBuilder: (context, study, body) =>
                    Column(children: [const Text('the facts'), body]),
              ),
            ),
          ),
        ),
      ),
    );
    await h.settle();
    expect(find.text('the facts'), findsOneWidget);
  });

  for (final width in [
    320.0,
    360.0,
    599.0,
    600.0,
    820.0,
    1023.0,
    1024.0,
    1440.0,
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('lesson states at $width, text $scale', (tester) async {
        final h = await pumpApp(
          tester,
          size: Size(width, 780),
          textScale: scale,
        );
        await h.study(8);
        await h.toEnd();
        await h.study(9);
        await h.app.study!.openLost();
        await h.settle();
        await h.app.study!.chooseLost('math.jacobian');
        await h.settle();
        h.app.study!.closeAsk();
        await h.toEnd();
        // Every reply stays reachable.
        for (final label in ['Review · 6 min', 'Not now']) {
          expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
        }
        h.app.study!.setDraft('asdf qwer');
        await h.app.study!.send();
        await h.settle();
        h.app.study!.setPanelFull(true);
        await h.settle();
        await h.study(9, 'after:L01.S09');
        await h.toEnd();
        expect(find.text('Not needed').hitTestable(), findsOneWidget);
        await h.app.saveSettings(pace: Pace.onMyOwn);
        await h.study(9);
        h.app.study!.openAsk();
        await h.settle();
      });
    }
  }

  testWidgets('a short window keeps the replies reachable', (tester) async {
    final h = await pumpApp(tester, size: const Size(740, 360));
    await h.study(8);
    await h.tap('Just show me');
    await h.study(9);
    await h.tapLabel('Ask your teacher');
    await h.tap('That lost me');
    expect(find.text(lostQuestion), findsOneWidget);
  });

  testWidgets('targets and labels in the dock and panel', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpApp(tester, textScale: 2);
    await h.study(9);
    await h.app.study!.openLost();
    await h.settle();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await h.app.study!.chooseLost('math.jacobian');
    await h.settle();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('reduced motion leaves no animation running', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final h = await pumpApp(tester);
    await h.study(9);
    h.app.study!.openPanel();
    await tester.pump();
    await tester.pump();
    expect(find.text('Step 9 · here'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
