// Lesson round 5: thread order, the iPad rail, and the third QA pass.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/reply_dock.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/outline.dart';
import 'package:learning_studio/study/quiz_question.dart';
import 'package:learning_studio/widgets/markdown/parser.dart';
import 'package:learning_studio/widgets/marks.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

Finder containing(String text) => find.textContaining(text, findRichText: true);

const answer = 'A Jacobian collects every partial derivative.';

Future<Harness> model(
  WidgetTester tester, {
  Size size = laptop,
  FakeStudio? studio,
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    studio: (studio ?? FakeStudio())..useModel(),
  );
  await h.arrive(Screen.course, 9);
  return h;
}

/// The thread as "who: words", results left out.
List<String> said(Harness h) => [
  for (final m in h.app.study!.thread)
    if (m.askResult == null) m.model != null ? 'model' : m.textMd,
];

void main() {
  group('A: an answer stays under its question', () {
    const asked = ['asdf qwer', 'what is a jacobian', 'zzz blorp'];
    final order = [
      for (final q in asked) ...[q, 'model'],
    ];

    testWidgets('one after another, reopened and paged away', (tester) async {
      final h = await model(tester);
      h.app.study!.openAsk();
      await h.settle();
      for (final q in asked) {
        await h.reply(q);
        h.app.study!.closeAsk();
        await h.settle();
        await h.study(10);
        await h.study(9);
        h.app.study!.openPanel();
        await h.settle();
      }
      expect(said(h), order);
    });

    testWidgets('queued while the first is still coming', (tester) async {
      final studio = FakeStudio();
      final h = await model(tester, studio: studio);
      studio.holdTurns = true;
      h.app.study!.openAsk();
      await h.settle();
      for (final q in asked) {
        // Send turns into Stop while the teacher speaks; Enter still sends.
        h.app.study!.setDraft(q);
        await h.app.study!.send();
        await h.settle();
      }
      // The live reply is under the first question, above the later ones.
      final live = tester.getTopLeft(containing('A Jacobian collects')).dy;
      expect(live, greaterThan(tester.getTopLeft(find.text(asked[0])).dy));
      expect(live, lessThan(tester.getTopLeft(find.text(asked[1]).first).dy));
      for (var i = 0; i < asked.length; i++) {
        studio.releaseTurn();
        await h.settle();
      }
      expect(said(h), order);
    });
  });

  for (final (name, padding) in const [
    ('status bar', FakeViewPadding(top: 24, bottom: 20)),
    ('windowed inset', FakeViewPadding(top: 52)),
    ('notch', FakeViewPadding(left: 47, bottom: 21)),
  ]) {
    testWidgets('B: the lesson rail keeps clear of the $name', (tester) async {
      final h = await pumpApp(tester, size: const Size(1180, 820));
      tester.view.padding = padding;
      addTearDown(tester.view.resetPadding);
      await h.study(9);
      final today = tester.getRect(find.text('Today'));
      expect(today.top, greaterThan(padding.top));
      expect(today.left, greaterThanOrEqualTo(padding.left));
      // The inset is taken once: the lesson starts where the rail ends.
      expect(
        tester.getRect(find.byKey(const ValueKey('lesson'))).left,
        lessThanOrEqualTo(80 + padding.left + 320 + 1),
      );
    });
  }

  testWidgets('D: after Commit the margin shows the prediction beside the key '
      'idea', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(8);
    // The margin needs the room the panel takes (UX §5.1).
    h.app.study!.collapsePanel();
    await h.settle();
    await tester.enterText(find.byType(TextField).first, 'Many passes');
    await h.settle();
    await h.tap('Commit and reveal');
    final mine = find.text('You predicted').hitTestable();
    expect(mine, findsOneWidget);
    expect(
      (tester.getTopLeft(mine).dy - tester.getTopLeft(find.text('Key idea')).dy)
          .abs(),
      lessThan(24),
    );
  });

  testWidgets('E: a dock question takes two lines on a phone, and says when '
      'there is more', (tester) async {
    final h = await pumpApp(tester);
    await h.study(9);
    final question = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(dockQuestionKey),
        matching: find.byType(RichText),
      ),
    );
    expect(question.didExceedMaxLines, isFalse);
    expect(find.byIcon(Icons.expand_more), findsNothing);
    await h.resize(const Size(320, 700));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await h.settle();
    expect(find.byIcon(Icons.expand_more), findsOneWidget);
  });

  testWidgets('F: a picked idea has nothing to try again', (tester) async {
    final h = await model(tester);
    await h.app.study!.openLost();
    await h.app.study!.chooseLost('math.jacobian');
    await h.settle();
    expect(find.text('Try again'), findsNothing);
    expect(containing('Short explanation'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('G: the outline never splits a word at $scale×', (
      tester,
    ) async {
      final studio = FakeStudio();
      studio.segments[8]['title'] =
          'Read TransformerConfig, unembedding and 3Blue1Brown';
      final h = await pumpApp(tester, textScale: scale, studio: studio);
      await h.study(9);
      h.app.study!.outlineSheet = true;
      h.app.study!.notify();
      await h.settle();
      final title = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byType(OutlineList),
          matching: find.byWidgetPredicate(
            (w) =>
                w is RichText &&
                w.text
                    .toPlainText()
                    .replaceAll('\u200B', '')
                    .startsWith('Read'),
          ),
        ),
      );
      final text = title.text.toPlainText();
      for (final piece in ['Transformer', 'Config', 'unembedding', 'Brown']) {
        final at = text.indexOf(piece);
        expect(at, greaterThanOrEqualTo(0), reason: piece);
        final lines = title
            .getBoxesForSelection(
              TextSelection(baseOffset: at, extentOffset: at + piece.length),
            )
            .map((b) => b.top.round())
            .toSet();
        expect(lines, hasLength(1), reason: piece);
      }
    });
  }

  testWidgets('H: an objective met again is marked continued', (tester) async {
    final studio = FakeStudio();
    final first = studio.segments[7]['objective_ids'];
    studio.segments[8]['objective_ids'] = studio.segments[20]['objective_ids'];
    studio.segments[9]['objective_ids'] = first;
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.study(9);
    expect(containing('(continued)'), findsWidgets);
  });

  testWidgets('I: an added review replaces "Picking up at step"', (
    tester,
  ) async {
    final studio = FakeStudio()
      ..position = 'L01.S09'
      ..reentry = true;
    await studio.setScrollOffset(seriesId: 's', itemId: 'L01.S09', offset: 265);
    final h = await pumpApp(tester, studio: studio);
    await h.tap('Continue L01');
    final line = containing('Picking up at step 9');
    expect(line.hitTestable(), findsOneWidget);
    await h.app.study!.chooseLost('math.jacobian');
    await h.settle();
    expect(find.byKey(dockQuestionKey), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(dockQuestionKey)).data,
      isNot(contains('Picking up')),
    );
  });

  testWidgets('J: the prediction keeps its name once typed in', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpApp(tester);
    await h.study(8);
    await tester.enterText(find.byType(TextField).first, 'Many passes');
    await h.settle();
    expect(find.bySemanticsLabel(RegExp('Your prediction')), findsOneWidget);
    semantics.dispose();
  });

  for (final (scale, stop) in [(1.0, false), (2.0, false), (2.0, true)]) {
    testWidgets('a long other explanation ends in view, x$scale'
        '${stop ? ', stopped' : ''}', (tester) async {
      final studio = FakeStudio()..useModel();
      studio.replies[TurnKind.reexplain] =
          '${List.filled(12, 'Take one weight first and follow it through the '
          'whole chain before you touch the next.').join(' ')} The end.';
      final h = await pumpApp(
        tester,
        size: const Size(402, 874),
        textScale: scale,
        studio: studio,
      );
      await h.study(9);
      await h.app.study!.openLost();
      await h.settle();
      studio.holdTurns = true;
      await tester.ensureVisible(find.text('Explain it differently'));
      await h.settle();
      await h.tap('Explain it differently');
      if (stop) {
        await h.app.study!.turns.stop();
        await h.settle();
      }
      studio.releaseTurn();
      await h.settle();
      expect(tester.takeException(), isNull);
      final reply = tester.getRect(containing('Take one weight').last);
      final field = tester.getRect(find.byType(TextField).last);
      expect(reply.bottom, lessThanOrEqualTo(field.top + 1));
      expect(reply.bottom, greaterThan(field.top - 400));
    });
  }

  test('K: a one-letter name with an index reads as a subscript', () {
    String read(String s) => parseInline(s).map((e) => e.text).join();
    expect(read('x_l + f(Norm(x_l))'), 'xₗ + f(Norm(xₗ))');
    expect(read('∂L/∂x_l'), '∂L/∂xₗ');
    expect(read('in_place my_var'), 'in_place my_var');
    expect(read('`x_l`'), 'x_l');
  });

  testWidgets('L: a check an answer brought is introduced', (tester) async {
    final studio = _OneMore();
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.study(9);
    await h.app.study!.chooseLost('math.jacobian');
    await h.study(9, 'after:L01.S09');
    expect(find.text(followUpLine), findsNothing);
    final study = h.app.study!;
    final item = study.item as TimelineItem_Stop;
    final quiz = item.field0.items.expand((o) => o.quizzes).first;
    study.quizState(quiz)
      ..selected = 0
      ..confidence = Confidence.high;
    await study.check(quiz);
    await h.settle();
    expect(containing(followUpLine), findsOneWidget);
  });

  test('M: a course review is not said to be done already', () {
    expect(
      relationWords(Relation.reviewed, null),
      'comes up again in this lesson',
    );
  });
}

/// An answer adds one more check to the stop.
class _OneMore extends FakeStudio {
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
    final result = await super.answerQuiz(
      seriesId: seriesId,
      lectureId: lectureId,
      quizId: quizId,
      opId: opId,
      answerIndex: answerIndex,
      confidence: confidence,
      reasoning: reasoning,
    );
    ops.add(
      FakeOp(
        'more',
        OpKind.check,
        'L01',
        'L01.S09',
        title: 'Check',
        est: 1,
        quizzes: ['L01.Q03'],
        conceptId: 'math.jacobian',
        gapId: ops.first.gapId,
      ),
    );
    return result;
  }
}
