import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/lesson/teacher_panel.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/study_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

const keyIdea = 'Forward mode needs n =';

Finder containing(String text) => find.textContaining(text, findRichText: true);

void main() {
  testWidgets('R7: gated content is absent until commit', (tester) async {
    final h = await pumpApp(tester);
    await h.study(8);
    expect(find.text('Commit and reveal'), findsOneWidget);
    expect(containing(keyIdea), findsNothing);
    expect(containing('Watch once, then replay'), findsNothing);
    expect(find.bySemanticsLabel(RegExp(keyIdea)), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextField, 'Your prediction'),
      'Many passes',
    );
    await h.settle();
    await h.tap('Commit and reveal');
    expect(containing(keyIdea), findsOneWidget);
    expect(containing('Watch once, then replay'), findsOneWidget);
    expect(find.text('Many passes'), findsOneWidget);
    // No model could read a question about it (turns_test covers one).
    expect(find.text('Ask about my prediction'), findsNothing);
  });

  testWidgets('R30.2: an opened hint is recorded, with the offset', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(8);
    expect(h.studio.hints, isEmpty);
    await h.tap('Show hint');
    await h.tap('Show hint');
    expect(h.studio.hints, ['L01.S08']);
    expect(h.studio.utcOffsetMinutes, DateTime.now().timeZoneOffset.inMinutes);
  });

  testWidgets('R7: skipping reveals and stays revealed', (tester) async {
    final h = await pumpApp(tester);
    await h.study(8);
    await h.quick('Just show me');
    expect(find.text('Skipped prediction'), findsOneWidget);
    await h.study(9);
    await h.study(8);
    expect(containing(keyIdea), findsOneWidget);
  });

  testWidgets('J2: ask what a Jacobian is, do the review', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(9);
    await h.reply('what is a Jacobian?');
    expect(containing('· gap · comes up again in this lesson'), findsOneWidget);
    expect(find.text('Short explanation'), findsOneWidget);
    expect(
      find.text('Added after this step: a 4 min bridge and 2 checks (+6 min).'),
      findsOneWidget,
    );
    expect(find.text('Added to L04: a 3 min warm-up.'), findsOneWidget);
    expect(h.studio.ops.where((o) => o.lecture == 'L01').length, 3);

    // The button carries the minutes left on the stop.
    await tester.tap(find.textContaining('Go to review'));
    await h.settle();
    expect(find.text('Review added for you · 6 min'), findsOneWidget);
    expect(containing('Review after step 9 · 6 min'), findsOneWidget);
    await h.tap('Done');
    final study = h.app.study!;
    final stop = (study.item as TimelineItem_Stop).field0;
    for (final op in stop.items) {
      for (final quiz in op.quizzes) {
        study.quizState(quiz).selected = 1;
        await study.check(quiz);
        await h.settle();
      }
    }
    expect(find.text('Review complete ✓'), findsOneWidget);
  });

  testWidgets('the move-on reply turns into Review before a stop', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(9);
    await h.reply('what is a jacobian');
    await h.tap('Later');
    await h.tap('Review · 6 min');
    await h.quick('Not needed');
    expect(
      find.text(
        'Remove this review? It will not be suggested again for this '
        'question.',
      ),
      findsOneWidget,
    );
    await h.tap('Remove');
    expect(find.text('Review added for you · 6 min'), findsNothing);
  });

  testWidgets('R19.1: the draft survives class changes', (tester) async {
    final h = await pumpApp(tester);
    await h.study(9);
    h.app.study!.openAsk();
    await h.settle();
    await tester.enterText(find.byKey(replyFieldKey), 'half a question');
    await h.settle();
    for (final size in [tablet, laptop, const Size(700, 380), phone]) {
      await h.resize(size);
      expect(find.widgetWithText(TextField, 'half a question'), findsOneWidget);
      // Still asked from step 9.
      expect(
        h.app.study!.askState.pinLabel,
        startsWith('Step 9 · From the Jacobian'),
        reason: '$size',
      );
    }
    await h.tapLabel('Close conversation');
    h.app.study!.openAsk();
    await h.settle();
    expect(find.widgetWithText(TextField, 'half a question'), findsOneWidget);
  });

  testWidgets('R19.1: gate text, quiz choice and scroll survive', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(8);
    await tester.enterText(
      find.widgetWithText(TextField, 'Your prediction'),
      'kept',
    );
    await h.resize(laptop);
    expect(find.widgetWithText(TextField, 'kept'), findsOneWidget);

    await h.resize(phone);
    await h.study(5);
    await h.tap('2');
    await h.resize(laptop);
    final quiz = h.app.study!.anchorStep.quizzes.first;
    expect(h.app.study!.quizState(quiz).selected, 2);

    await h.resize(phone);
    await h.study(9);
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -300),
    );
    await h.settle();
    final offset = h.app.study!.scroll['L01.S09']!;
    expect(offset, greaterThan(100));
    await h.study(10);
    await h.study(9);
    expect(h.studio.scrolls['L01.S09'], offset);
  });

  testWidgets('R6: a sure wrong answer, then retry', (tester) async {
    final h = await pumpApp(tester, size: tablet);
    await h.study(5);
    await h.tap('1');
    await h.tap('High');
    await h.tap('Check');
    expect(
      find.text(
        'You were sure of this one. Compare your reasoning with the '
        'explanation, line by line.',
      ),
      findsOneWidget,
    );
    expect(find.text('✕ Not quite'), findsOneWidget);
    expect(find.text('✓ Correct answer'), findsOneWidget);
    await h.tap('Try again');
    await h.tap('2');
    await h.tap('Check');
    expect(find.text('✓ Correct'), findsOneWidget);
    expect(find.text('Why'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    // Choices are locked and moving on still works.
    await h.tap('4');
    expect(find.text('✓ Correct'), findsOneWidget);
    // One of the two checks is still open.
    await h.tap('Skip checks');
    expect(h.app.study!.anchorStep.number, 6);
  });

  testWidgets(
    'R4.4: moving on marks passive steps done, quizzes need answers',
    (tester) async {
      final h = await pumpApp(tester);
      await h.study(1);
      await h.tap('Continue');
      expect(h.studio.done, contains('L01.S01'));
      await h.study(5);
      await h.tap('Skip checks');
      expect(h.studio.done, isNot(contains('L01.S05')));
      await h.study(5);
      final study = h.app.study!;
      for (final quiz in study.anchorStep.quizzes) {
        study.quizState(quiz).selected = 0;
        await study.check(quiz);
        await h.settle();
      }
      expect(h.studio.done, contains('L01.S05'));
    },
  );

  testWidgets('R8: compact shows the note, expanded the commands', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(6);
    expect(containing('Labs run on a computer.'), findsOneWidget);
    expect(find.text('Run it yourself'), findsNothing);
    expect(containing('labs/lecture_01/exercises.py'), findsWidgets);
    await h.resize(laptop);
    expect(find.text('Run it yourself'), findsOneWidget);
    expect(containing('git clone '), findsOneWidget);
    expect(containing('python -m pytest'), findsWidgets);
    await h.tap('Done');
    expect(h.studio.exercises['L01.EX1'], ExerciseStatus.selfReportedDone);
    expect(h.studio.done, contains('L01.S06'));
    expect(find.text('Self-reported'), findsOneWidget);
  });

  group('R3 media states', () {
    testWidgets('downloading, then cancel', (tester) async {
      final h = await pumpApp(tester);
      h.studio.holdDownloads = true;
      await h.study(3);
      expect(containing('Downloading · 0.8 MB'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await h.tap('Cancel');
      expect(h.app.downloads, isEmpty);
    });

    testWidgets('online downloads on entry and is ready', (tester) async {
      final h = await pumpApp(tester);
      await h.study(3);
      expect(h.studio.calls, contains('downloadStepMedia L01.M3'));
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('offline keeps the description and transcript', (tester) async {
      final h = await pumpApp(tester);
      h.studio.offline = true;
      await h.study(8);
      await h.quick('Just show me');
      expect(find.text('Not downloaded'), findsOneWidget);
      expect(containing('Connect once to download'), findsOneWidget);
      expect(containing('A function from ℝⁿ to ℝᵐ'), findsOneWidget);
      expect(containing('When a neural network maps'), findsOneWidget);
    });

    testWidgets('failed offers a retry', (tester) async {
      final h = await pumpApp(tester);
      h.studio.holdDownloads = true;
      await h.study(3);
      await h.app.cancelDownloads(seriesId);
      await h.settle();
      h.studio
        ..holdDownloads = false
        ..offline = true;
      await h.study(4);
      await h.study(3);
      await h.tap('Try again');
      expect(find.text('Not downloaded'), findsOneWidget);
    });

    testWidgets('a player that cannot start shows the transcript', (
      tester,
    ) async {
      final h = await pumpApp(tester);
      h.playerFails = true;
      h.studio.mediaCached.add('L01.M1');
      await h.study(8);
      await h.quick('Just show me');
      expect(containing('This animation cannot play here.'), findsOneWidget);
      expect(containing('When a neural network maps'), findsOneWidget);
    });
  });

  testWidgets('keys and chapters drive the player; asking pauses it', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    h.studio.mediaCached.add('L01.M1');
    await h.study(8);
    await h.quick('Just show me');
    final player = h.players.single;
    expect(player.playing, isFalse);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    expect(player.playing, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    expect(player.position.inSeconds, 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await h.settle();
    expect(player.playing, isFalse);
    expect(containing('· 0:05'), findsOneWidget);
  });

  testWidgets('keyboard: navigate, outline, choose, check, ask, escape', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(4);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await h.settle();
    expect(h.app.study!.anchorStep.number, 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await h.settle();
    expect(find.text('✓ Correct'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await h.settle();
    expect(find.text('Lesson details'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await h.settle();
    expect(h.app.study!.replyFocus.hasFocus, isTrue);
    expect(find.byType(TeacherPanel), findsOneWidget);
    // Out of the box first; only then does Esc collapse the panel.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle();
    expect(h.app.study!.replyFocus.hasFocus, isFalse);
    expect(find.byType(TeacherPanel), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle();
    expect(find.byType(TeacherPanel), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await h.settle();
    expect(h.app.route.screen, Screen.concepts);
  });

  testWidgets('outline groups by objective and jumps', (tester) async {
    final h = await pumpApp(tester);
    await h.study(9);
    await h.tapLabel(RegExp('Opens outline'));
    expect(find.text('Outline'), findsOneWidget);
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('Wrap-up'), findsOneWidget);
    expect(find.text('Break · 3 min'), findsOneWidget);
    await h.tapLabel(RegExp('^Step 10,'));
    expect(h.app.study!.anchorStep.number, 10);
    expect(find.text('Outline'), findsNothing);
    expect(h.studio.done, isNot(contains('L01.S09')));
  });

  testWidgets('R16: add, count, edit and delete a note', (tester) async {
    final h = await pumpApp(tester);
    await h.study(9);
    await tester.tap(find.bySemanticsLabel('Lesson menu'));
    await h.settle();
    await h.tap('Add note');
    await tester.enterText(find.byType(TextField).last, 'Rows are outputs');
    await h.settle();
    await h.tap('Save');
    expect(find.text('  ✎ 1'), findsOneWidget);
    await h.resize(laptop);
    // The margin needs the room the panel takes (UX §5.1).
    h.app.study!.collapsePanel();
    await h.settle();
    expect(containing('Rows are outputs'), findsOneWidget);
    await h.tapLabel(RegExp('Edit note'));
    await h.tap('Delete');
    expect(containing('Rows are outputs'), findsNothing);
    await h.tap('Undo');
    expect(containing('Rows are outputs'), findsOneWidget);
    await h.tapLabel(RegExp('Edit note'));
    await h.tap('Delete');
    expect(h.studio.noteList, isNotEmpty);
    await tester.pump(const Duration(seconds: 5));
    await h.settle();
    expect(h.studio.noteList, isEmpty);
  });

  testWidgets('R4.7: a lecture that fails to open changes nothing', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    h.studio.failOpenLecture = true;
    await h.study(1);
    expect(h.app.route.screen, Screen.today);
    expect(find.text('Lecture L01 could not be opened.'), findsOneWidget);
  });

  testWidgets('R4.8: finishing returns to Today', (tester) async {
    final h = await pumpApp(tester);
    await h.study(27);
    await h.tap('Finish lesson');
    expect(h.app.route.screen, Screen.today);
    expect(h.app.highlightLecture, 'L02');
  });

  testWidgets('the break timer counts down and ends quietly', (tester) async {
    final h = await pumpApp(tester);
    await h.study(12);
    expect(find.text('3:00'), findsOneWidget);
    await h.tap('Start');
    await tester.pump(const Duration(seconds: 181));
    expect(find.text('Break over'), findsOneWidget);
    expect(h.app.study!.anchorStep.number, 12);
  });

  testWidgets('a clip opens outside the app', (tester) async {
    final h = await pumpApp(tester);
    await h.study(2);
    await h.tap('Open on YouTube');
    expect(h.opened.single, contains('youtube.com/watch?v='));
    expect(find.text('Back from the video? Carry on below.'), findsOneWidget);
  });

  test('a request id is a UUID v4', () {
    expect(
      uuidV4(),
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-'
          r'[0-9a-f]{12}$',
        ),
      ),
    );
  });
}
