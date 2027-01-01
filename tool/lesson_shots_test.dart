// Renders the lesson states to build/shots for visual review:
// flutter test tool/lesson_shots_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/panel_thread.dart';
import 'package:learning_studio/lesson/transcript_page.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake/fake_speech_io.dart';
import '../test/fake/fake_studio.dart';
import '../test/flutter_test_config.dart';
import '../test/helpers.dart';
import '../test/lesson_helpers.dart';

Future<void> _shot(Harness h, String name, {bool settle = true}) async {
  if (settle) await h.tester.pumpAndSettle();
  await h.tester.runAsync(() async {
    final view = h.tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(view.paintBounds);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/shots/lesson_$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  EditableText.debugDeterministicCursor = true;
  await loadAppFonts();

  const runs = [
    ('phone', phone, 1.0),
    ('tablet', tablet, 1.0),
    ('laptop', laptop, 1.0),
    ('narrow', Size(320, 640), 1.0),
    ('large', phone, 2.0),
    ('short', Size(740, 360), 1.0),
  ];
  for (final (name, size, scale) in runs) {
    for (final theme in [ThemeChoice.light, ThemeChoice.dark]) {
      if (theme == ThemeChoice.dark && name != 'phone' && name != 'laptop') {
        continue;
      }
      final tag = '${name}_${theme.name}';
      testWidgets('lesson shots $tag', (tester) async {
        debugDisableShadows = false;
        final h = await pumpApp(tester, size: size, textScale: scale);
        await h.app.saveSettings(theme: theme);
        h.studio.done.addAll([for (var i = 1; i <= 8; i++) 'L01.S0$i']);
        await h.app.refresh();
        await h.settle();

        await h.study(4);
        await _shot(h, '${tag}_01_line');
        await h.toEnd();
        await _shot(h, '${tag}_02_dock');
        await h.study(8);
        await _shot(h, '${tag}_03_gate');
        await h.toEnd();
        await _shot(h, '${tag}_04_gate_end');
        final study = h.app.study!;
        study.gate('L01.S08')
          ..text = 'Forward needs one pass per weight; reverse only one.'
          ..confidence = Confidence.medium;
        await study.resolveGate(study.anchorStep, skip: false);
        await h.settle();
        await study.rate(study.anchorStep, SelfRating.missedIt);
        h.page.jumpTo(0);
        await _shot(h, '${tag}_05_predicted');
        await h.study(9);
        await h.app.study!.openLost();
        await _shot(h, '${tag}_06_lost');
        await h.app.study!.chooseLost('math.jacobian');
        await _shot(h, '${tag}_07_lost_result');
        h.app.study!.closeAsk();
        await h.toEnd();
        await _shot(h, '${tag}_08_review_next');
        h.app.study!.setDraft('asdf qwer');
        await h.app.study!.send();
        await _shot(h, '${tag}_09_unread');
        h.app.study!.closeAsk();
        await h.study(9, 'after:L01.S09');
        await _shot(h, '${tag}_10_stop');
        await h.study(5);
        await h.toEnd();
        await _shot(h, '${tag}_11_quiz');
        await h.app.saveSettings(pace: Pace.onMyOwn);
        h.app.study!.notify();
        await h.study(9);
        await _shot(h, '${tag}_12_own');
        h.app.study!.openAsk();
        await _shot(h, '${tag}_13_own_ask');
        h.app.study!.closeAsk();
        await h.app.saveSettings(pace: Pace.withTeacher);
        h.app.study!.notify();
        await h.study(h.studio.segments.length);
        await _shot(h, '${tag}_14_recap');
        await h.toEnd();
        await _shot(h, '${tag}_15_recap_end');
        if (name == 'short') {
          await h.study(9);
          h.app.study!.openAsk();
          await h.settle();
          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          await _shot(h, '${tag}_16_keyboard');
          tester.view.resetViewInsets();
        }
        debugDisableShadows = true;
      });
    }
  }

  for (final (name, size) in const [('phone', phone), ('laptop', laptop)]) {
    testWidgets('lesson shots voice $name', (tester) async {
      debugDisableShadows = false;
      final io = FakeSpeechIo();
      final h = await pumpApp(tester, size: size, speech: io);
      await h.app.saveSettings(introSeen: true);
      await h.study(9);
      if (name == 'laptop') {
        await _shot(h, 'voice_laptop_talk');
      }
      await h.tapLabel('Talk with the teacher');
      io.hear('why does reverse mode need', last: false);
      await tester.pump();
      await tester.pump();
      await _shot(h, 'voice_${name}_listening');
      h.app.study!.voice.end();
      await h.study(4);
      io.holdSpeech = true;
      await h.tapLabel('Talk with the teacher');
      await _shot(h, 'voice_${name}_speaking');
      h.app.study!.voice.end();
      io.holdSpeech = false;
      await h.study(5);
      await h.tapLabel('Talk with the teacher');
      io
        ..holdSpeech = true
        ..finishSpeaking();
      // Let the page's reading run out, then answer.
      for (var n = 0; n < 60 && io.listening == null; n++) {
        io.finishSpeaking();
        await tester.pump();
      }
      io.hear('b');
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await h.settle();
      await tester.ensureVisible(find.bySemanticsLabel(RegExp('^A, ')).first);
      await _shot(h, 'voice_${name}_selected');
      h.app.study!.voice.end();
      await tester.pump(const Duration(seconds: 5));
      debugDisableShadows = true;
    });
  }

  for (final (name, size) in const [('phone', phone), ('laptop', laptop)]) {
    for (final theme in [ThemeChoice.light, ThemeChoice.dark]) {
      final tag = 'model_${name}_${theme.name}';
      testWidgets('lesson shots $tag', (tester) async {
        debugDisableShadows = false;
        final studio = FakeStudio()..useModel();
        final h = await pumpApp(tester, size: size, studio: studio);
        await h.app.saveSettings(theme: theme);
        await h.arrive(Screen.course, 8);
        h.app.study!.greet();
        await _shot(h, '${tag}_01_greeting');
        h.app.study!.gate('L01.S08').text = 'One pass per weight.';
        await h.app.study!.resolveGate(h.app.study!.anchorStep, skip: false);
        await _shot(h, '${tag}_02_feedback');
        await h.study(9);
        studio
          ..offerCheck = 'L01.Q03'
          ..offerStep = 'L01.S07';
        h.app.study!.openAsk();
        h.app.study!.setDraft('what is a jacobian?');
        await h.app.study!.send();
        h.app.study!.setPanelFull(true);
        await _shot(h, '${tag}_03_answer');
        studio.holdTurns = true;
        h.app.study!.setDraft('why reverse mode?');
        await h.app.study!.send();
        await h.settle();
        h.app.study!.setDraft('and forward mode?');
        await h.app.study!.send();
        await _shot(h, '${tag}_04_streaming_queued');
        studio.holdTurns = false;
        studio.turnFails = FailureKind.unreachable;
        await h.app.study!.turns.stop();
        await _shot(h, '${tag}_05_failed');
        studio.turnFails = null;
        studio.limitAt = 40;
        h.app.study!.setDraft('once more');
        await h.app.study!.send();
        await _shot(h, '${tag}_06_limit');
        h.app.study!.closeAsk();
        studio.limitAt = null;
        await h.study(5);
        final study = h.app.study!;
        final quiz = study.anchorStep.quizzes.first;
        study.quizState(quiz)
          ..selected = 0
          ..confidence = Confidence.high;
        await study.check(quiz);
        await h.settle();
        await h.tap('Tell me your reasoning');
        await tester.ensureVisible(find.text('Send to the model'));
        await _shot(h, '${tag}_07_reasoning');
        await tester.enterText(
          find.ancestor(
            of: find.text('Your reasoning'),
            matching: find.byType(TextField),
          ),
          'I thought Python ran every time.',
        );
        await h.settle();
        await h.tap('Send to the model');
        await _shot(h, '${tag}_09_disputed');
        study.closeAsk();
        await h.study(studio.segments.length);
        await h.toEnd();
        await _shot(h, '${tag}_10_recap_end');
        unawaited(
          openTranscript(
            h.app.navigatorKey.currentContext!,
            seriesId: study.seriesId,
            lectureId: study.lectureId,
            study: study,
          ),
        );
        await _shot(h, '${tag}_08_transcript');
        debugDisableShadows = true;
      });
    }
  }

  for (final (name, size) in const [('phone', phone), ('laptop', laptop)]) {
    for (final theme in [ThemeChoice.light, ThemeChoice.dark]) {
      final tag = 'round_${name}_${theme.name}';
      testWidgets('lesson shots $tag', (tester) async {
        debugDisableShadows = false;
        final studio = FakeStudio()
          ..useModel()
          ..position = 'L01.S09'
          ..reentry = true;
        await studio.setScrollOffset(
          seriesId: 's',
          itemId: 'L01.S09',
          offset: 265,
        );
        final h = await pumpApp(tester, size: size, studio: studio);
        await h.app.saveSettings(theme: theme);
        await h.tap('Continue L01');
        await _shot(h, '${tag}_01_reentry');
        studio.holdTurns = true;
        await h.app.study!.openLost();
        await h.settle();
        await h.tap('Explain it differently');
        await _shot(h, '${tag}_02_explain_streaming');
        h.app.study!.setDraft('why reverse mode vjp');
        await h.app.study!.send();
        await _shot(h, '${tag}_03_saved_and_queued');
        studio
          ..holdTurns = false
          ..releaseTurn();
        await h.settle();
        h.app.study!.closeAsk();
        await h.study(1);
        h.app.study!.greet();
        await _shot(h, '${tag}_04_greeting_s01');
        debugDisableShadows = true;
      });
    }
  }

  // The teacher panel at the sizes the plan names (PLAN §8).
  for (final theme in [ThemeChoice.light, ThemeChoice.dark]) {
    for (final (name, size) in const [
      ('laptop', laptop),
      ('ipad_land', Size(1180, 820)),
      ('ipad_port', tablet),
      ('phone', phone),
    ]) {
      final tag = 'panel_${name}_${theme.name}';
      testWidgets('lesson shots $tag', (tester) async {
        debugDisableShadows = false;
        final studio = FakeStudio()..useModel();
        final h = await pumpApp(tester, size: size, studio: studio);
        await h.app.saveSettings(theme: theme);
        await h.study(9);
        final study = h.app.study!;
        await studio.clearConversation(
          seriesId: study.seriesId,
          lectureId: study.lectureId,
        );
        await study.forgetConversation();
        await h.settle();
        await _shot(h, '${tag}_0_closed');
        study.openPanel();
        await _shot(h, '${tag}_1_empty');
        await study.openLost();
        await study.chooseLost('math.jacobian');
        await _shot(h, '${tag}_2_result');
        studio
          ..offerCheck = 'L01.Q03'
          ..offerStep = 'L01.S07';
        study.setDraft('what is a jacobian?');
        await study.send();
        await _shot(h, '${tag}_3_answer');
        if (!study.docked) {
          study.setPanelFull(true);
          await _shot(h, '${tag}_4_full');
          await tester.drag(find.byType(PanelThread), const Offset(0, 400));
          await _shot(h, '${tag}_5_full_back');
        } else {
          await tester.drag(find.byType(PanelThread), const Offset(0, 400));
          await _shot(h, '${tag}_5_back');
          study.collapsePanel();
          await _shot(h, '${tag}_6_collapsed');
        }
        // A plain reply, so that its actions are on screen.
        study.openPanel();
        await h.settle();
        study.setDraft('why reverse mode?');
        await study.send();
        await h.settle();
        await _shot(h, '${tag}_7_actions');
        debugDisableShadows = true;
      });
    }
  }
}
