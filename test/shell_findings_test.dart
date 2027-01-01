// Regressions for what the iPhone and iPad simulators showed in the shell.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/lesson/transcript_page.dart';
import 'package:learning_studio/study/outline.dart';
import 'package:learning_studio/widgets/controls.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/recap_facts.dart';
import 'package:learning_studio/widgets/teacher_line.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';

Finder containing(String text) => find.textContaining(text, findRichText: true);

const ask = AskRequest(
  seriesId: seriesId,
  lectureId: 'L01',
  segmentId: 'L01.S09',
  questionText: 'what is a jacobian?',
  requestId: 'r1',
);

class _Markdown extends FakeStudio {
  @override
  Future<CourseOverview> courseOverview({required String seriesId}) async {
    final o = await super.courseOverview(seriesId: seriesId);
    return CourseOverview(
      seriesId: o.seriesId,
      title: o.title,
      subtitle: 'Built on `jax.jit`',
      gitUrl: o.gitUrl,
      commit: o.commit,
      lecturesCompleted: o.lecturesCompleted,
      lecturesTotal: o.lecturesTotal,
      hoursDone: o.hoursDone,
      coreHours: o.coreHours,
      resume: o.resume,
      remedialPace: o.remedialPace,
      reviewBadge: o.reviewBadge,
      phases: o.phases,
    );
  }

  @override
  Future<LectureDetail> lectureDetail({
    required String seriesId,
    required String lectureId,
  }) async {
    final d = await super.lectureDetail(
      seriesId: seriesId,
      lectureId: lectureId,
    );
    return LectureDetail(
      row: d.row,
      title: d.title,
      summary: 'Trace `jax.vjp` by **hand**.',
      objectives: d.objectives,
      teaches: d.teaches,
      resources: d.resources,
      mediaBytes: d.mediaBytes,
      mediaBytesCached: d.mediaBytesCached,
      resumeStepNumber: d.resumeStepNumber,
      questions: d.questions,
      notes: d.notes,
    );
  }

  @override
  Future<TodayView> today({required String seriesId}) async {
    final t = await super.today(seriesId: seriesId);
    return TodayView(
      seriesId: t.seriesId,
      courseTitle: t.courseTitle,
      stage: t.stage,
      greeting: const ['You finished L01.', 'Next, `jax.scan` in **anger**.'],
      lesson: t.lesson,
      resume: t.resume,
      dueCount: t.dueCount,
      dueMin: t.dueMin,
      topGap: t.topGap,
    );
  }
}

class _ClosesGap extends FakeStudio {
  @override
  Future<QuizResult> answerDueCard({
    required String seriesId,
    required String cardId,
    required int answerIndex,
    Confidence? confidence,
  }) async {
    final r = await super.answerDueCard(
      seriesId: seriesId,
      cardId: cardId,
      answerIndex: answerIndex,
      confidence: confidence,
    );
    return QuizResult(
      verdict: r.verdict,
      concept: r.concept,
      closedGaps: const ['math.jacobian'],
      openedGaps: const [],
      nextDueAt: r.nextDueAt,
    );
  }
}

/// An iPad screen of 1024×1366 with the app in a window of [window].
Future<Harness> iPad(WidgetTester tester, Size window) async {
  tester.view.display.size = const Size(1024, 1366);
  tester.view.display.devicePixelRatio = 1;
  addTearDown(tester.view.display.reset);
  return pumpApp(tester, size: window);
}

Future<void> startReview(Harness h) async {
  h.studio.dueQuizIds = ['L01.Q01', 'L01.Q02', 'L01.Q03'];
  await h.app.refresh();
  h.app.push(Screen.session);
  await h.settle();
}

/// Picks the first choice of the card on screen and checks it.
Future<void> answer(Harness h) async {
  h.app.reviewRun!.quiz.selected = 0;
  await h.app.refresh();
  await h.settle();
  await h.tap('Check');
}

void main() {
  group('a: iPadOS window controls', () {
    double top(WidgetTester tester, Finder f) => tester.getTopLeft(f.first).dy;

    testWidgets('a window leaves the corner free', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final h = await iPad(tester, const Size(500, 1000));
      await h.study(9);
      expect(
        top(tester, find.bySemanticsLabel('Back')),
        greaterThanOrEqualTo(52),
      );
      h.app.go(Screen.course);
      await h.settle();
      h.app.push(Screen.lecture, 'L01');
      await h.settle();
      expect(
        top(tester, find.bySemanticsLabel('Back')),
        greaterThanOrEqualTo(52),
      );
      // Wide enough for the rail: its first item clears the controls too.
      await h.resize(const Size(800, 1000));
      expect(
        top(tester, find.bySemanticsLabel(RegExp('^Today'))),
        greaterThanOrEqualTo(52),
      );
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('full screen, either way up, and phones keep their top', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final h = await iPad(tester, const Size(1024, 1366));
      await h.study(9);
      expect(top(tester, find.bySemanticsLabel('Back')), lessThan(20));
      await h.resize(const Size(1366, 1024));
      expect(top(tester, find.bySemanticsLabel('Back')), lessThan(20));
      tester.view.display.size = const Size(390, 844);
      await h.resize(const Size(390, 760));
      expect(top(tester, find.bySemanticsLabel('Back')), lessThan(20));
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('b: after a kill, Continue opens the step where it was', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(9);
    final page = find.byType(SingleChildScrollView).first;
    await tester.drag(page, const Offset(0, -300));
    await h.settle();
    final offset = tester
        .widget<SingleChildScrollView>(page)
        .controller!
        .offset;
    expect(offset, greaterThan(100));
    // What the system does before it may kill the app.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await h.settle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());

    final again = await pumpApp(tester, studio: h.studio);
    expect(again.app.route.screen, Screen.today);
    await again.tap('Continue L01');
    expect(again.app.study!.anchorStep.number, 9);
    expect(
      tester.widget<SingleChildScrollView>(page).controller!.offset,
      offset,
    );
  });

  testWidgets('c: a concept opened from a review does not restart it', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await startReview(h);
    await answer(h);
    await h.tap('Next');
    await answer(h);
    final concept = h.app.reviewRun!.quiz.result!.concept!;
    await h.tap(concept.title);
    expect(h.app.route.screen, Screen.concept);
    await h.tapLabel('Back');
    expect(find.text('2 of 3'), findsOneWidget);
    expect(containing('Next review:'), findsOneWidget);
    await h.tap('Next');
    await answer(h);
    await h.tap('Next');
    expect(containing('3 reviewed ·'), findsOneWidget);
    // A session entered afresh starts again.
    await h.tap('Done');
    await startReview(h);
    expect(find.text('1 of 3'), findsOneWidget);
    expect(h.app.reviewRun!.index, 0);
  });

  testWidgets('d: pages run under the home indicator and end above it', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    await h.settle();

    double bottom() => find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .evaluate()
        .map((e) => tester.getRect(find.byWidget(e.widget)).bottom)
        .reduce((a, b) => a > b ? a : b);

    Future<void> ends(String name, Finder last) async {
      expect(bottom(), 780, reason: name);
      await tester.ensureVisible(last);
      await tester.drag(
        find.byType(Scrollable).first,
        const Offset(0, -4000),
        warnIfMissed: false,
      );
      await h.settle();
      expect(
        tester.getRect(last).bottom,
        lessThanOrEqualTo(780 - 34),
        reason: name,
      );
    }

    h.app.push(Screen.settings);
    await h.settle();
    await ends('settings', containing('Your progress, answers'));
    h.app.push(Screen.library);
    await h.settle();
    expect(bottom(), 780, reason: 'library');
    h.studio.dueQuizIds = ['L01.Q01'];
    await h.app.refresh();
    h.app.push(Screen.session);
    await h.settle();
    expect(bottom(), 780, reason: 'session');
    // Under a bottom bar the bar takes the inset, once.
    h.app.go(Screen.today);
    await h.settle();
    final bar = tester.getRect(find.bySemanticsLabel('Course'));
    expect(bar.bottom, lessThanOrEqualTo(780 - 34));
  });

  testWidgets('e: authored markdown is rendered, not shown', (tester) async {
    final h = await pumpApp(tester, studio: _Markdown(), size: laptop);
    expect(containing('jax.scan in anger'), findsOneWidget);
    expect(containing('`'), findsNothing);
    h.app.go(Screen.course);
    await h.settle();
    expect(containing('Built on jax.jit'), findsOneWidget);
    h.app.push(Screen.lecture, 'L01');
    await h.settle();
    expect(containing('Trace jax.vjp by hand.'), findsOneWidget);
    expect(containing('`'), findsNothing);
  });

  testWidgets('f: Settings leaves no destination lit', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpApp(tester, size: tablet);
    h.app.go(Screen.review);
    await h.settle();
    Iterable<String> lit() => tester
        .widgetList<Semantics>(find.byType(Semantics))
        .where((s) => s.properties.selected == true)
        .map((s) => s.properties.label)
        .nonNulls
        .where(
          (l) => RegExp('^(Today|Course|Review|Concepts|Settings)').hasMatch(l),
        );
    expect(lit().single, startsWith('Review'));
    h.app.push(Screen.settings);
    await h.settle();
    expect(lit().single, 'Settings');
    expect(find.text('Review'), findsNothing, reason: 'no lit rail label');
    semantics.dispose();
  });

  testWidgets('g: a closed gap is named, not numbered', (tester) async {
    final h = await pumpApp(tester, studio: _ClosesGap());
    await startReview(h);
    h.app.reviewRun!.quiz.selected = 0;
    await h.app.refresh();
    await h.settle();
    await tester.ensureVisible(find.text('Check'));
    await tester.tap(find.text('Check'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Gap closed: Jacobian matrix.'), findsOneWidget);
    expect(containing('math.jacobian'), findsNothing);
  });

  testWidgets('h: a finished review is no longer on the course', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    await h.studio.ask(request: ask);
    await h.app.refresh();
    h.app.go(Screen.course);
    await h.settle();
    expect(find.textContaining(RegExp(r'^\+\d+ min review$')), findsWidgets);
    for (final op in h.studio.ops) {
      op.status = OpStatus.completed;
    }
    await h.app.refresh();
    await h.settle();
    expect(find.textContaining(RegExp(r'^\+\d+ min review$')), findsNothing);
    h.app.go(Screen.today);
    await h.settle();
    expect(find.textContaining(RegExp(r'^\+\d+ min review$')), findsNothing);
  });

  testWidgets('i, j: one teacher voice; the recap page has the facts', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: laptop);
    expect(find.byType(TeacherVoice), findsOneWidget);
    await h.app.openStudy(
      'L01',
      segmentId: h.studio.segments.last['segment_id'] as String,
    );
    await h.settle();
    expect(h.app.study!.anchorStep.kind, StepKind.recap);
    expect(find.byType(RecapFactsBlock), findsOneWidget);
    expect(containing('You worked through'), findsOneWidget);
    // The facts follow the records.
    h.studio.done.addAll(['L01.S01', 'L01.S02']);
    await h.app.refresh();
    await h.settle();
    expect(containing('You worked through 2 of'), findsOneWidget);
  });

  testWidgets('skipped work never traps: the next lesson is offered first', (
    tester,
  ) async {
    final studio = FakeStudio()..todayAt(TodayStage.midLesson);
    studio
      ..reachedEnd = true
      ..dueQuizIds = ['L01.Q01'];
    await studio.ask(request: ask);
    final h = await pumpApp(tester, studio: studio);
    // The first is the way on, then the way back; never more than three.
    final labels = tester
        .widgetList<AppButton>(find.byType(AppButton))
        .toList();
    expect(labels.map((b) => b.label), [
      'Start L02',
      'Do the 4 checks · 8 min',
      'Review first · 1 min',
    ]);
    expect(labels.first.kind, ButtonKind.filled);
    expect(labels.skip(1).map((b) => b.kind).toSet(), {ButtonKind.text});
    await h.tap('Do the 4 checks · 8 min');
    expect(h.app.study!.lectureId, 'L01');
    expect(h.app.study!.anchorStep.kind, StepKind.quiz);
  });

  testWidgets('lesson details lead to the conversation', (tester) async {
    final h = await pumpApp(tester);
    h.app.go(Screen.course);
    h.app.push(Screen.lecture, 'L01');
    await h.settle();
    await h.tap('No replies yet');
    expect(find.byType(TranscriptPage), findsOneWidget);
    await h.tapLabel('Close conversation history');
    expect(h.app.route.screen, Screen.lecture);
  });

  testWidgets('a heading in the transcript goes back into the lesson', (
    tester,
  ) async {
    final h = await pumpApp(tester);
    await h.study(9);
    h.app.study!.openAsk();
    await h.settle();
    h.app.study!.askState.draft = ask.questionText;
    await h.app.study!.send();
    h.app.study!.closeAsk();
    await h.study(3);
    h.app.push(Screen.lecture, 'L01');
    await h.settle();
    await h.tap('1 reply');
    await tester.tap(containing('Step 9 ·').first);
    await h.settle();
    expect(h.app.route.screen, Screen.study);
    expect(h.app.study!.anchorStep.number, 9);
  });

  testWidgets('destructive dialogs say what they take', (tester) async {
    final h = await pumpApp(tester, size: tablet);
    h.app.push(Screen.settings);
    await h.settle();
    await h.tap('Data');
    await h.tap('Reset progress');
    expect(
      find.text(
        'This deletes your progress, questions, conversations and reviews for '
        'this course on this device. Your notes are kept. Type the course '
        'title to confirm.',
      ),
      findsOneWidget,
    );
    await h.tap('Cancel');
    await h.tap('Import data');
    expect(
      containing('conversations and notes with this file'),
      findsOneWidget,
    );
  });

  group('window controls: nothing reaches into the top strip', () {
    void clear(WidgetTester tester, Finder f, String what) => expect(
      tester.getTopLeft(f.first).dy,
      greaterThanOrEqualTo(52),
      reason: what,
    );

    testWidgets('rail, Today, pushed routes, sheets and dialogs', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      // A short medium window at large text, so that the dialog is tall.
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await iPad(tester, const Size(700, 600));
      clear(tester, find.bySemanticsLabel(RegExp('^Today')), 'rail');
      clear(tester, find.text('LLM Research Engineer 2027'), 'Today');
      h.app.push(Screen.settings);
      await h.settle();
      await h.tap('Data');
      await h.tap('Reset progress');
      clear(
        tester,
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(Material),
        ),
        'dialog',
      );
      await h.tap('Cancel');
      await h.study(9);
      h.app.study!
        ..outlineSheet = true
        ..notify();
      await h.settle();
      clear(tester, find.byType(OutlineList), 'outline sheet');
      h.app.study!.outlineSheet = false;
      unawaited(
        openTranscript(
          h.app.navigatorKey.currentContext!,
          seriesId: seriesId,
          lectureId: 'L01',
        ),
      );
      await h.settle();
      clear(
        tester,
        find.bySemanticsLabel('Close conversation history'),
        'pushed route',
      );
      debugDefaultTargetPlatformOverride = null;
    });
  });

  // The media frame is a 16:9 box, or capped on a short window: its message
  // has to fit in either.
  for (final size in [const Size(360, 460), const Size(568, 320)]) {
    testWidgets('a missing diagram fits ${size.width}×${size.height} at 2×', (
      tester,
    ) async {
      final studio = FakeStudio()..offline = true;
      final h = await pumpApp(tester, size: size, textScale: 2, studio: studio);
      await h.study(3);
      expect(containing('Not downloaded'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Try again'));
      await h.settle();
      expect(find.text('Try again').hitTestable(), findsOneWidget);
    });
  }

  // "Accessibility large" on a narrow phone: nothing clipped, everything
  // reachable, on the three screens a learner cannot do without.
  for (final width in [320.0, 360.0]) {
    for (final scale in [2.0, 3.1]) {
      testWidgets('large text $scale× at $width', (tester) async {
        void unclipped(String where) {
          expect(tester.takeException(), isNull, reason: where);
          final cut = [
            for (final p
                in tester.allRenderObjects.whereType<RenderParagraph>())
              if (p.attached && p.didExceedMaxLines) p.text.toPlainText(),
          ];
          expect(cut, isEmpty, reason: where);
        }

        Future<void> reach(String text) async {
          await tester.scrollUntilVisible(
            find.text(text),
            120,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(find.text(text).first);
          await tester.pumpAndSettle();
          expect(find.text(text).hitTestable(), findsWidgets, reason: text);
        }

        final studio = FakeStudio()..todayAt(TodayStage.midLesson);
        studio.dueQuizIds = ['L01.Q01'];
        await studio.ask(request: ask);
        final h = await pumpApp(
          tester,
          size: Size(width, 640),
          textScale: scale,
          studio: studio,
        );
        for (final label in [
          'Continue L01',
          'Review first · 1 min',
          'Set up a model',
        ]) {
          await reach(label);
          unclipped('Today $label');
        }
        await h.tap('Set up a model');
        for (final label in [
          'Local server (Ollama, MLX, any OpenAI-compatible)',
          'Reset progress',
        ]) {
          await reach(label);
          unclipped('Settings $label');
        }
        await reach('Claude');
        await h.tap('Claude');
        for (final label in ['Save key', 'Advanced', 'Use this model']) {
          await reach(label);
          unclipped('Claude $label');
        }
        await reach('Local server (Ollama, MLX, any OpenAI-compatible)');
        await h.tap('Local server (Ollama, MLX, any OpenAI-compatible)');
        await tester.ensureVisible(find.byType(TextField).last);
        await tester.enterText(
          find.byType(TextField).last,
          'llama3.2:3b-instruct-q4_K_M',
        );
        await h.settle();
        for (final label in ['Custom', 'Load models', 'Test']) {
          await reach(label);
          unclipped('Local $label');
        }
        await h.tap('Test');
        await h.tap('Use this model');
        await reach('Stop using');
        unclipped('in use');
      });
    }
  }
}
