// Faults found on iPhone and iPad simulators, one test or more each.

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/ask_bar.dart';
import 'package:learning_studio/lesson/reply_dock.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/review_stop.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

const iphone = Size(390, 844);
const landscape = Size(844, 390);
const ipad = Size(820, 1180);

const ios = TargetPlatformVariant(<TargetPlatform>{TargetPlatform.iOS});

Finder get back => find.bySemanticsLabel('Back').hitTestable();
Finder containing(String text) => find.textContaining(text, findRichText: true);

/// The step whose page scrolls furthest.
Future<int> longest(Harness h) async {
  var best = 1;
  var most = 0.0;
  for (var step = 1; step <= 12; step++) {
    await h.study(step);
    if (h.page.maxScrollExtent > most) {
      most = h.page.maxScrollExtent;
      best = step;
    }
  }
  return best;
}

Future<void> swipeUp(Harness h, [double speed = 4000]) => h.tester.flingFrom(
  Offset(h.tester.view.physicalSize.width / 2, 500),
  const Offset(0, -300),
  speed,
);

class _ClosingStudio extends FakeStudio {
  @override
  Future<QuizResult> answerQuiz({
    required String seriesId,
    required String lectureId,
    required String quizId,
    String? opId,
    required int answerIndex,
    Confidence? confidence,
    String? reasoning,
  }) async {
    final r = await super.answerQuiz(
      seriesId: seriesId,
      lectureId: lectureId,
      quizId: quizId,
      opId: opId,
      answerIndex: answerIndex,
      confidence: confidence,
      reasoning: reasoning,
    );
    return QuizResult(
      verdict: r.verdict,
      closedGaps: const ['math.jacobian'],
      openedGaps: r.openedGaps,
      nextDueAt: r.nextDueAt,
    );
  }
}

/// Every text under [root] fits the lines it was given. The teacher's
/// question alone may end in an ellipsis on one line (UX §5.4).
void expectNothingCut(Finder root) {
  final question = find
      .descendant(
        of: find.byKey(dockQuestionKey),
        matching: find.byType(RichText),
      )
      .evaluate()
      .toSet();
  for (final element
      in find
          .descendant(of: root, matching: find.byType(RichText))
          .evaluate()) {
    if (question.contains(element)) continue;
    final paragraph = element.renderObject! as RenderParagraph;
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: 'cut: ${paragraph.text.toPlainText()}',
    );
  }
}

void main() {
  testWidgets('a: a long page stays at its end through the bounce', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: iphone);
    await h.study(await longest(h));
    final viewport = h.page.viewportDimension;
    h.page.jumpTo(0);
    await h.settle();
    for (var i = 0; i < 20 && h.page.extentAfter > 0; i++) {
      await swipeUp(h);
      await h.settle();
    }
    expect(h.page.extentAfter, 0);
    // A hard push past the end, then the spring back.
    await swipeUp(h, 8000);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(h.page.viewportDimension, viewport);
      expect(back, findsNothing, reason: 'the header came back on a bounce');
    }
    await h.settle();
    expect(h.page.pixels, moreOrLessEquals(h.page.maxScrollExtent, epsilon: 1));
  }, variant: ios);

  testWidgets('a: the expanded header never hides and nothing resizes', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(await longest(h));
    await swipeUp(h);
    await h.settle();
    expect(back, findsOneWidget);
  }, variant: ios);

  testWidgets('b: Previous while gliding leaves the new page its header', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: iphone);
    final step = await longest(h);
    await h.study(step);
    h.page.jumpTo(0);
    await h.settle();
    await swipeUp(h);
    await tester.pump(const Duration(milliseconds: 48));
    await tester.tap(find.bySemanticsLabel('Previous step'));
    await tester.pump(const Duration(milliseconds: 16));
    await h.settle();
    expect(h.app.study!.anchorStep.number, step - 1);
    expect(back, findsOneWidget);
  }, variant: ios);

  testWidgets('b: a page too short to scroll shows the header', (tester) async {
    final h = await pumpApp(tester, size: iphone);
    await h.study(await longest(h));
    await swipeUp(h);
    await h.settle();
    expect(back, findsNothing);
    // The same page grows short enough to fit.
    await h.resize(const Size(390, 4000));
    await h.resize(const Size(390, 6000));
    expect(h.page.maxScrollExtent, 0);
    expect(back, findsOneWidget);
  }, variant: ios);

  for (final (name, size, pace, drawer, inset) in const [
    ('portrait dock', iphone, Pace.withTeacher, false, 336.0),
    ('portrait with drawer', iphone, Pace.withTeacher, true, 336.0),
    ('portrait drawer field', iphone, Pace.onMyOwn, true, 336.0),
    ('landscape drawer', landscape, Pace.withTeacher, true, 200.0),
    ('landscape on own', landscape, Pace.onMyOwn, true, 200.0),
    ('medium dock', ipad, Pace.withTeacher, false, 400.0),
    ('medium with drawer', ipad, Pace.withTeacher, true, 400.0),
    ('medium drawer field', ipad, Pace.onMyOwn, true, 400.0),
  ]) {
    testWidgets('c: the field survives the keyboard, $name', (tester) async {
      final h = await pumpApp(tester, size: size);
      await h.app.saveSettings(pace: pace);
      await h.study(9);
      if (drawer) {
        h.app.study!.openPanel();
        await h.settle();
      }
      final field = find.byKey(replyFieldKey);
      // Closed on a narrow window: the Ask bar is the way in.
      await tester.tap(drawer ? field : find.byKey(askBarKey));
      await h.settle();
      final editable = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      final state = tester.state<EditableTextState>(editable);
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      addTearDown(tester.view.resetViewInsets);
      await h.settle();
      expect(tester.state<EditableTextState>(editable), same(state));
      expect(state.widget.focusNode.hasFocus, isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.enterText(field, 'still here');
      await h.settle();
      final top = size.height - inset;
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(top));
      expect(
        tester.getRect(find.bySemanticsLabel('Send')).bottom,
        lessThanOrEqualTo(top),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('d: scrolling is saved once it stops, without leaving', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: iphone);
    await h.study(await longest(h));
    final id = h.app.study!.id;
    h.page.jumpTo(0);
    await h.settle();
    await tester.pump(const Duration(seconds: 1));
    h.page.jumpTo(240);
    await tester.pump(const Duration(milliseconds: 300));
    expect(h.studio.scrolls[id] ?? 0, isNot(240));
    await tester.pump(const Duration(milliseconds: 300));
    expect(h.studio.scrolls[id], 240);
  });

  for (final width in [320.0, 360.0, 390.0, 600.0, 744.0, 834.0]) {
    testWidgets('e: no dock text is cut at ${width.round()}', (tester) async {
      final h = await pumpApp(tester, size: Size(width, 900));
      final titled = [...h.studio.segments]
        ..sort(
          (a, b) => (b['title'] as String).length.compareTo(
            (a['title'] as String).length,
          ),
        );
      final steps = [
        for (final s in titled.take(3))
          int.parse((s['segment_id'] as String).split('.S').last),
        9,
      ];
      for (final step in steps) {
        await h.study(step);
        await h.toEnd();
        expectNothingCut(find.byKey(const ValueKey('dock')));
        expectNothingCut(find.byKey(const ValueKey('prompt')));
        expect(tester.takeException(), isNull);
        h.app.study!.openAsk();
        await h.settle();
        expectNothingCut(find.bySemanticsLabel('Conversation'));
        h.app.study!.closeAsk();
        await h.settle();
      }
      // The longest move-on reply.
      await h.app.study!.openLost();
      await h.app.study!.chooseLost('math.jacobian');
      h.app.study!.closeAsk();
      await h.toEnd();
      expectNothingCut(find.byKey(const ValueKey('dock')));
    });
  }

  testWidgets('e: Stop in the field does not cut its words', (tester) async {
    final studio = FakeStudio()..useModel();
    final h = await pumpApp(tester, size: const Size(320, 700), studio: studio);
    await h.study(9);
    await h.app.study!.openLost();
    await h.app.study!.chooseLost('math.jacobian');
    // Only the turn under test is held; the lesson's greeting runs.
    studio.holdTurns = true;
    h.app.study!.reexplain();
    await h.settle();
    expect(find.bySemanticsLabel('Stop'), findsWidgets);
    expectNothingCut(find.byKey(messageBoxKey));
    expectNothingCut(find.byKey(const ValueKey('dock')));
    studio.releaseTurn();
    await h.settle();
  });

  testWidgets('f: two-digit step numbers stay whole at large text', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: iphone, textScale: 2);
    await h.study(13);
    h.app.study!.outlineSheet = true;
    h.app.study!.notify();
    await h.settle();
    final number = find.descendant(
      of: find.byWidgetPredicate((w) => w is Material),
      matching: find.text('13'),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: number.first, matching: find.byType(RichText)),
    );
    final boxes = paragraph.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 2),
    );
    expect({for (final b in boxes) b.top}, hasLength(1));
    expect(
      paragraph.size.width,
      greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity) - 1),
    );
  });

  for (final reduce in [false, true]) {
    testWidgets('g: the comparison is on screen after reveal'
        '${reduce ? ', reduced motion' : ''}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final h = await pumpApp(tester, size: iphone);
      await h.study(8);
      await tester.enterText(find.byType(TextField).first, 'Twice as many.');
      await h.settle();
      await tester.ensureVisible(find.text('Commit and reveal'));
      await h.settle();
      await h.tap('Commit and reveal');
      for (final title in ['You predicted', 'Key idea']) {
        final top = tester.getTopLeft(find.text(title)).dy;
        expect(top, greaterThan(0), reason: title);
        expect(top, lessThan(iphone.height / 2), reason: title);
        expect(find.text(title).hitTestable(), findsOneWidget, reason: title);
      }
    });
  }

  for (final (name, size, pace) in const [
    ('phone', iphone, Pace.withTeacher),
    ('landscape', landscape, Pace.withTeacher),
    ('phone on own', iphone, Pace.onMyOwn),
    ('tablet', ipad, Pace.withTeacher),
  ]) {
    testWidgets('h: reopening the conversation takes focus, $name', (
      tester,
    ) async {
      final h = await pumpApp(tester, size: size);
      await h.app.saveSettings(pace: pace);
      await h.study(9);
      final study = h.app.study!;
      for (var i = 0; i < 3; i++) {
        study.openAsk();
        await h.settle();
        expect(study.replyFocus.hasPrimaryFocus, isTrue, reason: 'round $i');
        expect(tester.testTextInput.isVisible, isTrue);
        // The keyboard put away, with the cursor still in the field.
        tester.testTextInput.hide();
        study.openAsk();
        await h.settle();
        expect(tester.testTextInput.isVisible, isTrue, reason: 'round $i');
        study.closeAsk();
        await h.settle();
      }
    });
  }

  testWidgets('i: a review stop keeps the reading measure', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(9);
    await h.app.study!.openLost();
    await h.app.study!.chooseLost('math.jacobian');
    await h.study(9, 'after:L01.S09');
    final view = tester.getSize(find.byType(ReviewStopView));
    expect(view.width, lessThanOrEqualTo(680));
  });

  testWidgets('j: a closed gap is named by its title', (tester) async {
    final h = await pumpApp(tester, size: laptop, studio: _ClosingStudio());
    await h.study(5);
    final study = h.app.study!;
    final quiz = study.anchorStep.quizzes.first;
    study.quizState(quiz).selected = 0;
    await study.check(quiz);
    await h.settle();
    expect(
      containing('That closes your gap on Jacobian matrix.'),
      findsOneWidget,
    );
    expect(containing('math.jacobian'), findsNothing);
  });

  testWidgets('j: the review session toast uses the title', (tester) async {
    final studio = _ClosingStudio()..dueQuizIds = ['L01.Q01'];
    final h = await pumpApp(tester, size: laptop, studio: studio);
    h.app.push(Screen.session);
    await h.settle();
    await tester.tap(containing('A').hitTestable().first);
    await h.settle();
    expect(containing('math.jacobian'), findsNothing);
  });

  testWidgets('k: the zoom buttons do not cover the picture', (tester) async {
    final h = await pumpApp(tester, size: landscape);
    final diagram = h.studio.segments.firstWhere((s) => s['kind'] == 'diagram');
    final step = int.parse((diagram['segment_id'] as String).split('.S').last);
    await h.study(step);
    final zoom = find.bySemanticsLabel(RegExp('Opens zoom view'));
    await tester.ensureVisible(zoom);
    await h.settle();
    await tester.tap(zoom);
    await h.settle();
    final picture = tester.getRect(find.byType(InteractiveViewer));
    for (final label in ['Zoom in', 'Zoom out', 'Close zoom view']) {
      final button = tester.getRect(find.bySemanticsLabel(label));
      expect(button.overlaps(picture), isFalse, reason: label);
    }
  });

  testWidgets('l: a choice is read with its parts apart', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpApp(tester, size: iphone);
    await h.study(5);
    final study = h.app.study!;
    final quiz = study.anchorStep.quizzes.first;
    final plain = quiz.choices.first.replaceAll('`', '');
    expect(find.bySemanticsLabel('A, $plain'), findsOneWidget);
    study.quizState(quiz).selected = 0;
    await study.check(quiz);
    await h.settle();
    final verdict = study.quizState(quiz).result!.verdict;
    expect(
      find.bySemanticsLabel(
        'A, $plain, ${verdict.correct ? 'Correct' : 'Not quite'}',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });
}
