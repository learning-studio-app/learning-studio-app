// Lesson round 4: the answer first, a drawer sized to the exchange, and the
// device QA findings.
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/ask_text.dart';
import 'package:learning_studio/lesson/conversation_drawer.dart';
import 'package:learning_studio/lesson/dock_state.dart';
import 'package:learning_studio/lesson/reply_dock.dart';
import 'package:learning_studio/lesson/reply_field.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/outline.dart';
import 'package:learning_studio/widgets/controls.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'lesson_helpers.dart';

/// Marks a learner's message with no model answer after it, as the core does.
class _Unanswered extends FakeStudio {
  @override
  Future<List<ThreadMessage>> thread({
    required String seriesId,
    required String lectureId,
    required String pageId,
  }) async {
    final all = await super.thread(
      seriesId: seriesId,
      lectureId: lectureId,
      pageId: pageId,
    );
    return [
      for (final (i, m) in all.indexed)
        if (m.role == MessageRole.learner &&
            !all.skip(i + 1).any((n) => n.model != null))
          ThreadMessage(
            msgId: m.msgId,
            at: m.at,
            pageId: m.pageId,
            role: m.role,
            source: m.source,
            textMd: m.textMd,
            stopped: false,
            retryQuestionId: 'Q-1',
          )
        else
          m,
    ];
  }
}

Finder containing(String text) => find.textContaining(text, findRichText: true);

const long = Size(844, 390);
const words = 'every partial derivative.';
const lessonKey = ValueKey('lesson');

/// A model answer far taller than a phone's drawer.
final essay = [
  'A Jacobian collects every partial derivative.',
  for (var i = 1; i <= 30; i++)
    'Line $i says a little more about rows and columns.\n\n',
  'That is the end of it.',
].join(' ');

Future<Harness> model(
  WidgetTester tester, {
  Size size = phone,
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

Future<void> ask(Harness h, String text) async {
  h.app.study!.openAsk();
  await h.settle();
  await h.reply(text);
}

double drawer(Harness h) =>
    h.tester.getSize(find.byType(ConversationDrawer)).height;

/// The drawer's own scroll position.
ScrollPosition thread(Harness h) => h.tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(ConversationDrawer),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

void main() {
  group('answer first (UX §6.3)', () {
    testWidgets('the on-device result is one line under the answer', (
      tester,
    ) async {
      final h = await model(tester, size: laptop);
      await ask(h, 'what is a jacobian');
      final line = containing('Jacobian matrix · gap ·');
      expect(line, findsOneWidget);
      expect(containing('review added'), findsOneWidget);
      expect(
        tester.getTopLeft(line).dy,
        greaterThan(tester.getTopLeft(containing(words)).dy),
      );
      expect(containing('Short explanation'), findsNothing);
      expect(find.text('Go to review'), findsOneWidget);
      await tester.tap(line);
      await h.settle();
      expect(containing('Short explanation'), findsOneWidget);
    });

    testWidgets('while the answer is awaited only the line shows', (
      tester,
    ) async {
      final h = await model(tester, size: laptop);
      h.studio.holdTurns = true;
      await ask(h, 'what is a jacobian');
      expect(containing('Jacobian matrix · gap ·'), findsOneWidget);
      expect(containing('Short explanation'), findsNothing);
      h.studio.releaseTurn();
      await h.settle();
    });

    testWidgets('an unanswered question keeps its button during the next '
        'reply', (tester) async {
      final h = await model(tester, size: laptop);
      h.studio.turnFails = FailureKind.rateLimited;
      await ask(h, 'asdf qwer');
      expect(find.text('Choose a concept'), findsOneWidget);
      h.studio
        ..turnFails = null
        ..holdTurns = true;
      await h.reply('zxcv tyui');
      expect(find.text('Choose a concept'), findsOneWidget);
      h.studio.releaseTurn();
      await h.settle();
      expect(containing(words), findsOneWidget);
    });

    testWidgets('a question that matched nothing shows only the answer', (
      tester,
    ) async {
      final h = await model(tester, size: laptop);
      await ask(h, 'asdf qwer');
      expect(containing(words), findsOneWidget);
      expect(containing('I could not'), findsNothing);
      expect(find.text('Choose a concept'), findsNothing);
    });

    testWidgets('a model that fails leaves the result in full', (tester) async {
      final h = await model(tester, size: laptop);
      h.studio.turnFails = FailureKind.rateLimited;
      await ask(h, 'what is a jacobian');
      expect(containing('Short explanation'), findsOneWidget);
    });
  });

  group('the drawer (UX §6.1)', () {
    for (final size in [phone, laptop]) {
      testWidgets('is sized to the exchange at ${size.width.round()}', (
        tester,
      ) async {
        final h = await model(tester, size: size);
        await ask(h, 'asdf qwer');
        expect(drawer(h), inInclusiveRange(120, size.height * .46 + .5));
        expect(drawer(h), lessThan(size.height * .42));
      });
    }

    testWidgets('stops at 46 % for a long answer', (tester) async {
      final h = await model(
        tester,
        studio: FakeStudio()..replies[TurnKind.answer] = essay,
      );
      await ask(h, 'what is a jacobian');
      expect(drawer(h), moreOrLessEquals(phone.height * .46, epsilon: 1));
    });

    for (final stop in [false, true]) {
      testWidgets('P1: the end stays in view when a long answer '
          '${stop ? 'is stopped' : 'finishes'}', (tester) async {
        final studio = FakeStudio()..replies[TurnKind.answer] = essay;
        final h = await model(tester, studio: studio);
        studio.holdTurns = true;
        await ask(h, 'what is a jacobian');
        if (stop) {
          await h.tapLabel('Stop');
        } else {
          studio.releaseTurn();
          await h.settle();
        }
        expect(thread(h).extentAfter, lessThan(1));
        expect(thread(h).maxScrollExtent, greaterThan(0));
      });
    }

    for (final after in [false, true]) {
      testWidgets('P2: Explain it differently is answered in sight'
          '${after ? ' after a reply' : ''}', (tester) async {
        final h = await model(tester);
        if (after) await ask(h, 'what is a jacobian');
        await h.app.study!.openLost();
        await h.settle();
        await h.tap('Explain it differently');
        expect(
          containing('Take one weight first').hitTestable(),
          findsOneWidget,
        );
        // One button, and N19: it keeps off the reply.
        final again = find.descendant(
          of: find.byType(ConversationDrawer),
          matching: find.widgetWithText(AppButton, 'Explain it differently'),
        );
        expect(again, findsOneWidget);
        expect(
          tester.getTopLeft(again).dy,
          greaterThan(
            tester
                    .getBottomLeft(containing('llama3.2 · on this device').last)
                    .dy +
                8,
          ),
        );
      });
    }

    testWidgets('N13: the ways on stay when the model replies', (tester) async {
      final h = await model(tester, size: laptop);
      await h.app.study!.openLost();
      await h.app.study!.chooseLost('math.jacobian');
      await h.settle();
      await h.reply('what is a jacobian');
      expect(containing(words), findsOneWidget);
      expect(find.text('Go to review'), findsOneWidget);
      expect(find.text('Keep reading'), findsOneWidget);
    });

    testWidgets('R23.9: a saved question without an answer offers Try again', (
      tester,
    ) async {
      final studio = _Unanswered();
      final h = await model(tester, size: laptop, studio: studio);
      studio.turnFails = FailureKind.rateLimited;
      await ask(h, 'what is a jacobian');
      studio.turnFails = null;
      // As the core reports it after a restart.
      await tester.pumpWidget(const SizedBox());
      final again = await pumpApp(tester, size: laptop, studio: studio);
      await again.arrive(Screen.course, 9);
      again.app.study!.openAsk();
      await again.settle();
      // It keeps its place, out of use, while another question is answered.
      AppButton button() =>
          tester.widget<AppButton>(find.widgetWithText(AppButton, 'Try again'));
      expect(button().onPressed, isNotNull);
      studio.holdTurns = true;
      again.app.study!.reexplain();
      await again.settle();
      expect(button().onPressed, isNull);
      studio.releaseTurn();
      await again.settle();
      expect(button().onPressed, isNotNull);
      studio.holdTurns = false;
      await again.tap('Try again');
      expect(containing(words), findsOneWidget);
    });
  });

  testWidgets('P3: no field rewrites a technical word', (tester) async {
    final h = await pumpApp(tester);
    await h.study(8);
    void plain(TextField field) {
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.smartDashesType, SmartDashesType.disabled);
      expect(field.smartQuotesType, SmartQuotesType.disabled);
    }

    for (final field in tester.widgetList<TextField>(find.byType(TextField))) {
      plain(field);
    }
    expect(find.byKey(replyFieldKey), findsOneWidget);
  });

  testWidgets('P5: the review move stays on one line', (tester) async {
    final h = await pumpApp(tester);
    await h.study(9);
    await h.app.study!.openLost();
    await h.app.study!.chooseLost('math.jacobian');
    h.app.study!.closeAsk();
    await h.settle();
    expect(tester.getSize(find.text('Review · 6 min')).height, lessThan(28));
  });

  for (final size in [const Size(390, 844), long]) {
    testWidgets(
      'P4: sheets reach the edges of a ${size.width.round()} window',
      (tester) async {
        final wide = size.width > size.height;
        final h = await pumpApp(tester, size: size);
        tester.view.padding = wide
            ? const FakeViewPadding(left: 47, right: 47, bottom: 21)
            : const FakeViewPadding(top: 47, bottom: 34);
        addTearDown(tester.view.resetPadding);
        await h.study(9);
        h.app.study!.outlineSheet = true;
        h.app.study!.notify();
        await h.settle();
        final sheet = tester.getRect(find.byType(OutlineSheet));
        expect(sheet, Offset.zero & size);
        h.app.study!.outlineSheet = false;
        h.app.study!.notify();
        await h.settle();
        if (wide) {
          final strip = tester.getRect(find.byType(DockStrip));
          expect(strip.right, lessThanOrEqualTo(size.width - 47));
          expect(h.tester.getRect(find.byKey(lessonKey)).left, 47);
        } else {
          final field = tester.getRect(find.byKey(replyFieldKey));
          expect(field.bottom, lessThanOrEqualTo(size.height - 34));
        }
      },
    );
  }

  for (final width in [360.0, 390.0]) {
    testWidgets('P7: the header line is one line at ${width.round()}', (
      tester,
    ) async {
      final h = await pumpApp(tester, size: Size(width, 780));
      await h.study(9);
      await h.app.study!.openLost();
      await h.app.study!.chooseLost('math.jacobian');
      h.app.study!.closeAsk();
      await h.settle();
      final replies = find.text('2 replies');
      expect(replies, findsOneWidget);
      expect(containing('· 2 replies'), findsNothing);
      final meta = containing('9 of 27');
      expect(tester.getSize(meta.first).height, lessThan(24));
      expect(containing('review'), findsWidgets);
    });
  }

  testWidgets('P8: the end of a page stays in view through a rotation', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: const Size(390, 844));
    await h.study(9);
    await h.toEnd();
    await h.resize(long);
    expect(h.page.extentAfter, lessThan(1));
    await h.resize(const Size(390, 844));
    expect(h.page.extentAfter, lessThan(1));
  });

  for (final size in [long, const Size(740, 360), const Size(932, 430)]) {
    testWidgets(
      'N7: after Commit at ${size.width.round()} the prediction stays '
      'in sight',
      (tester) async {
        final studio = FakeStudio();
        if (size.width == 932) studio.useModel();
        final h = await pumpApp(tester, size: size, studio: studio);
        await h.arrive(Screen.course, 8);
        final field = find.widgetWithText(TextField, 'Your prediction');
        await tester.ensureVisible(field);
        await h.settle();
        await tester.tap(field);
        tester.view.viewInsets = const FakeViewPadding(bottom: 200);
        addTearDown(tester.view.resetViewInsets);
        await h.settle();
        await tester.enterText(field, 'Many passes');
        await h.settle();
        await tester.ensureVisible(find.text('Commit and reveal'));
        await h.settle();
        await tester.tap(find.text('Commit and reveal'));
        // The keyboard leaves over several frames, as on a device.
        for (var inset = 160.0; inset >= 0; inset -= 40) {
          await tester.pump(const Duration(milliseconds: 60));
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
        }
        await h.settle();
        expect(find.text('You predicted').hitTestable(), findsOneWidget);
      },
    );
  }

  testWidgets('N18: the outline reads as sentences without backticks', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpApp(tester);
    await h.study(9);
    h.app.study!.outlineSheet = true;
    h.app.study!.notify();
    await h.settle();
    final labels = <String>[];
    void walk(SemanticsNode node) {
      labels.add(node.label);
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(tester.getSemantics(find.byType(OutlineList)));
    expect(labels.where((l) => l.contains('`')), isEmpty);
    expect(
      labels.where((l) => RegExp(r', \d+ of \d+ done, ').hasMatch(l)),
      isNotEmpty,
    );
    semantics.dispose();
  });

  testWidgets('N4: at large text an outline title has the row\'s width', (
    tester,
  ) async {
    final h = await pumpApp(tester, textScale: 2);
    await h.study(9);
    h.app.study!.outlineSheet = true;
    h.app.study!.notify();
    await h.settle();
    final title = find.descendant(
      of: find.byType(OutlineList),
      matching: find.text(h.app.study!.anchorStep.title.replaceAll('`', '')),
    );
    expect(tester.widget<Text>(title).maxLines, isNull);
    expect(tester.getSize(title).width, greaterThan(200));
  });

  testWidgets('N9: a finished review says done, not 0 min', (tester) async {
    final h = await pumpApp(tester, studio: FakeStudio());
    await h.study(9);
    await h.app.study!.openLost();
    await h.app.study!.chooseLost('math.jacobian');
    h.app.study!.closeAsk();
    await h.settle();
    for (final op in h.studio.ops) {
      op.status = OpStatus.completed;
    }
    await h.app.study!.afterTurn();
    await h.study(9, 'after:L01.S09');
    expect(containing('done'), findsWidgets);
    expect(find.textContaining(RegExp(r'\b0 min')), findsNothing);
  });

  test('R23.10: the line and the change count what was just added', () {
    const result = AskResult(
      questionId: 'Q-1',
      classification: Classification(
        concept: ConceptRef(conceptId: 'c', title: 'Jacobian matrix'),
        probe: Probe.definitional,
        depth: 1,
        probeWeight: 1,
        masteryBefore: .3,
        gapScore: .7,
        severity: Severity.moderate,
        relation: Relation.reviewed,
      ),
      lowConfidence: false,
      added: [],
      addedMin: 4,
      alreadyInPlace: false,
    );
    expect(resultLine(result), 'Jacobian matrix · gap · 4 min review added');
  });

  test('the recap dock takes a suggestion at its one hook', () {
    final dock = dockFor(
      const DockInput(
        kind: StepKind.recap,
        recap: RecapSuggestion(
          prompt: 'That is the lesson.',
          checksSegmentId: 'L01.S05',
        ),
      ),
    );
    expect([for (final r in dock.replies) r.label], ['Do the checks']);
    expect(dock.move!.label, 'Finish lesson');
  });
}
