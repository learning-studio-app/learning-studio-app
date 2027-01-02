// The teacher panel (R28, UX §5.4, §6.2, §6.6): where it goes at each width,
// what survives a resize and a restart, and how it reads.
import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/ask_bar.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/lesson/panel_thread.dart';
import 'package:learning_studio/lesson/teacher_panel.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/study_controller.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'fake/fake_speech_io.dart';
import 'fake/fake_studio.dart';
import 'figure_samples.dart' show longFlow, tanhPlot;
import 'helpers.dart';
import 'lesson_helpers.dart';

const _label = 'Conversation with your teacher';

Finder get _panel => find.byType(TeacherPanel);

void _theme(WidgetTester tester, Brightness brightness) {
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
}

/// A lesson with a picked concept: a bubble, cards and chips in the thread.
Future<Harness> _talked(
  WidgetTester tester, {
  Size size = phone,
  FakeStudio? studio,
}) async {
  final h = await pumpApp(tester, size: size, studio: studio);
  await h.study(9);
  await h.app.study!.openLost();
  await h.app.study!.chooseLost('math.jacobian');
  await h.settle();
  return h;
}

/// [child] over the app's theme, on its own layer, for a golden.
Future<void> _alone(
  Harness h,
  Widget Function(StudyController) child, {
  double width = 360,
}) async {
  final study = h.app.study!;
  h.app.navigatorKey.currentState!.push(
    PageRouteBuilder<void>(
      pageBuilder: (context, _, _) => Material(
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: const Key('alone'),
            child: Material(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: width,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListenableBuilder(
                        listenable: Listenable.merge([study, study.voice]),
                        builder: (context, _) => child(study),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await h.settle();
}

Future<void> _golden(String name) => expectLater(
  find.byKey(const Key('alone')),
  matchesGoldenFile('goldens/panel_$name.png'),
);

void main() {
  testWidgets('no Try again while a question is being saved', (tester) async {
    final studio = _Slow();
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.study(9);
    final gate = studio.gate = Completer<void>();
    unawaited(h.app.study!.sendText('what is a jacobian'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('what is a jacobian'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    gate.complete();
    await h.settle();
    expect(find.text('Try again'), findsNothing);
  });

  testWidgets('a reply with figures is read from its start', (tester) async {
    final studio = _Figures();
    studio.replies[TurnKind.reexplain] = 'Here is another way to see it.';
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.study(9);
    // A piece at a time, so that the reply is followed as it comes.
    studio.pace = const Duration(milliseconds: 20);
    h.app.study!.reexplain();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    await h.settle();
    final list = find
        .descendant(
          of: find.byType(TeacherPanel),
          matching: find.byType(Scrollable),
        )
        .first;
    final at = tester.state<ScrollableState>(list).position;
    expect(at.extentAfter, greaterThan(100), reason: 'longer than the panel');
    final said = find.textContaining('another way to see it');
    expect(
      tester.getRect(said).top,
      greaterThanOrEqualTo(tester.getRect(list).top - 1),
    );
    expect(said.hitTestable(), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    for (final width in [360.0, 599.0, 820.0, 1023.0]) {
      testWidgets('a sheet at ${width.round()}, ${brightness.name}', (
        tester,
      ) async {
        _theme(tester, brightness);
        final h = await pumpApp(tester, size: Size(width, 900));
        await h.study(9);
        // Closed: the Ask bar and the first quick reply, no panel.
        expect(_panel, findsNothing);
        expect(find.byKey(askBarKey).hitTestable(), findsOneWidget);
        expect(find.text('That lost me').hitTestable(), findsOneWidget);
        await tester.tap(find.byKey(askBarKey));
        await h.settle();
        final sheet = tester.getRect(_panel);
        expect(sheet.left, 0);
        expect(sheet.width, width);
        expect(sheet.bottom, 900);
        expect(sheet.height, 450);
        expect(tester.takeException(), isNull);
      });
    }
    for (final (width, panel) in [
      (1024.0, 320.0),
      (1279.0, 380.0),
      (1280.0, 380.0),
      (1440.0, 380.0),
    ]) {
      testWidgets('beside the page at ${width.round()}, ${brightness.name}', (
        tester,
      ) async {
        _theme(tester, brightness);
        final h = await pumpApp(tester, size: Size(width, 900));
        await h.study(9);
        // Open from the start, part of the layout, full height.
        final rect = tester.getRect(_panel);
        expect(rect.right, width);
        expect(rect.top, 0);
        expect(rect.height, 900);
        expect(rect.width, moreOrLessEquals(panel, epsilon: 1));
        expect(find.byKey(askBarKey), findsNothing);
        expect(find.byKey(replyFieldKey).hitTestable(), findsOneWidget);
        expect(
          tester.getRect(find.byKey(const ValueKey('dock'))).right,
          lessThanOrEqualTo(rect.left),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('the width it was dragged to is there after a restart', (
    tester,
  ) async {
    final studio = FakeStudio();
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.study(9);
    await tester.drag(
      find.byKey(const ValueKey('panel edge')),
      const Offset(-60, 0),
      touchSlopX: 0,
    );
    await h.settle();
    final width = tester.getSize(_panel).width;
    expect(width, moreOrLessEquals(440, epsilon: 2));
    await tester.pumpWidget(const SizedBox());
    final again = await pumpApp(tester, size: laptop, studio: studio);
    await again.study(9);
    expect(tester.getSize(_panel).width, width);
  });

  testWidgets('a resize across 1024 keeps the draft, thread and scroll', (
    tester,
  ) async {
    final studio = FakeStudio()..useModel();
    studio.replies[TurnKind.answer] = List.filled(
      14,
      'Rows are outputs and columns are inputs.',
    ).join(' ');
    final h = await pumpApp(tester, size: tablet, studio: studio);
    await h.study(9);
    await h.reply('what is a jacobian');
    await h.reply('and why reverse mode');
    await tester.enterText(find.byKey(replyFieldKey), 'half a question');
    await h.settle();
    // Read back to the top.
    await tester.drag(find.byType(PanelThread), const Offset(0, 2000));
    await h.settle();
    final study = h.app.study!;
    final ids = [for (final m in study.thread) m.msgId];
    expect(study.threadAt!.following, isFalse);
    for (final size in [const Size(1280, 900), tablet]) {
      await h.resize(size);
      expect(find.widgetWithText(TextField, 'half a question'), findsOneWidget);
      expect([for (final m in study.thread) m.msgId], ids);
      expect(study.threadAt!.following, isFalse, reason: '$size');
      expect(study.threadAt!.offset, lessThan(40), reason: '$size');
      expect(find.bySemanticsLabel('Jump to newest'), findsOneWidget);
    }
    // Back on the narrow window it is still the half-open sheet.
    expect(tester.getSize(_panel).height, tablet.height / 2);
  });

  testWidgets('a landmark, named speakers and detents for screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await _talked(tester);
    expect(find.bySemanticsLabel(_label), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^You')), findsWidgets);
    expect(
      find.bySemanticsLabel(RegExp('^Teacher, on-device check')),
      findsWidgets,
    );
    final actions = <String, VoidCallback>{
      for (final s in tester.widgetList<Semantics>(find.byType(Semantics)))
        for (final e
            in s.properties.customSemanticsActions?.entries ??
                const <MapEntry<CustomSemanticsAction, VoidCallback>>[])
          if (e.key.label case final String label) label: e.value,
    };
    expect(actions.keys, containsAll(['Half', 'Full']));
    final half = tester.getSize(_panel).height;
    actions['Full']!();
    await h.settle();
    expect(tester.getSize(_panel).height, greaterThan(half));
    // The header button does the same, for those who cannot drag.
    await h.tapLabel('Half');
    expect(tester.getSize(_panel).height, half);
    semantics.dispose();
  });

  for (final brightness in Brightness.values) {
    testWidgets('contrast of the open panel, ${brightness.name}', (
      tester,
    ) async {
      _theme(tester, brightness);
      final semantics = tester.ensureSemantics();
      // Tall, so that bubble, cards, chips and Send are all on screen.
      final h = await _talked(tester, size: const Size(600, 2400));
      h.app.study!
        ..openPanel()
        ..setPanelFull(true);
      await h.settle();
      await tester.enterText(find.byKey(replyFieldKey), 'why');
      await h.settle();
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });

    testWidgets('golden: bubble and empty state, ${brightness.name}', (
      tester,
    ) async {
      _theme(tester, brightness);
      final h = await pumpApp(tester, size: const Size(600, 900));
      await h.study(9);
      await _alone(
        h,
        (_) => const LearnerBubble(
          'Why does reverse mode need one pass for a scalar loss?',
        ),
      );
      await _golden('bubble_${brightness.name}');
    });

    testWidgets('golden: the message box, ${brightness.name}', (tester) async {
      _theme(tester, brightness);
      final io = FakeSpeechIo();
      final studio = FakeStudio()..useModel();
      final h = await pumpApp(
        tester,
        size: const Size(600, 900),
        studio: studio,
        speech: io,
      );
      await h.app.saveSettings(introSeen: true);
      await h.study(9);
      await _alone(h, (study) => MessageBox(study: study));
      final study = h.app.study!;
      final name = brightness.name;
      await _golden('box_rest_$name');

      study.replyFocus.requestFocus();
      await h.settle();
      await _golden('box_focused_$name');
      study.replyFocus.unfocus();

      studio.holdTurns = true;
      study.reexplain();
      await h.settle();
      expect(find.bySemanticsLabel('Stop'), findsOneWidget);
      await _golden('box_streaming_$name');
      studio.releaseTurn();
      await h.settle();

      study.voice.start();
      await h.settle();
      io.holdSpeech = true;
      expect(find.textContaining('Listening'), findsOneWidget);
      await _golden('box_listening_$name');

      study.voice.end();
      await tester.pump(const Duration(seconds: 5));
      study.voice.readLine('Which row would a scalar loss have?');
      study.voice.start();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Speaking'), findsOneWidget);
      await _golden('box_speaking_$name');
      study.voice.end();
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('golden: nothing said yet', (tester) async {
    final h = await pumpApp(tester, size: laptop);
    await h.study(9);
    await h.studio.clearConversation(
      seriesId: h.app.study!.seriesId,
      lectureId: h.app.study!.lectureId,
    );
    await h.app.study!.forgetConversation();
    await h.settle();
    await expectLater(
      find.byType(TeacherPanel),
      matchesGoldenFile('goldens/panel_empty.png'),
    );
  });
}

/// A model's reply that ends with figures.
class _Figures extends FakeStudio {
  _Figures() {
    useModel();
  }

  /// The real core takes a while over what a turn reads once it is done, so
  /// the stored reply is on screen before the turn is over.
  @override
  Future<LessonUsage> lessonUsage({
    required String seriesId,
    required String lectureId,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return super.lessonUsage(seriesId: seriesId, lectureId: lectureId);
  }

  @override
  Stream<TurnEvent> teacherTurn({
    required TurnRequest request,
    String? apiKey,
  }) async* {
    await for (final event in super.teacherTurn(
      request: request,
      apiKey: apiKey,
    )) {
      if (event is TurnEvent_Done) {
        final thread = threads[request.pageId]!;
        final m = thread.removeLast();
        thread.add(
          ThreadMessage(
            msgId: m.msgId,
            at: m.at,
            pageId: m.pageId,
            role: m.role,
            source: m.source,
            textMd: m.textMd,
            model: m.model,
            cards: [
              Card.plot(figure: tanhPlot),
              Card.diagram(figure: longFlow),
            ],
            suggestions: const [],
            stopped: false,
          ),
        );
      }
      yield event;
    }
  }
}

/// A core that is slow to say how the course stands.
class _Slow extends FakeStudio {
  _Slow() {
    useModel();
  }

  Completer<void>? gate;

  @override
  Future<CourseOverview> courseOverview({required String seriesId}) async {
    await gate?.future;
    return super.courseOverview(seriesId: seriesId);
  }
}
