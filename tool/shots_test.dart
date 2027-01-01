// Renders the main screens to build/shots for visual review:
//   flutter test tool/shots_test.dart
// and the curated set in docs/screenshots, which the README shows:
//   LS_DOCS_SHOTS=1 flutter test tool/shots_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/context.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/recap_facts.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake/fake_studio.dart';
import '../test/flutter_test_config.dart';
import '../test/helpers.dart';
import '../test/lesson_helpers.dart';

const _names = ['phone', 'tablet', 'laptop'];

/// Decodes the course images before any widget asks for them; a load started
/// under the fake clock never finishes.
Future<void> _preload(WidgetTester tester) async {
  final course =
      Platform.environment['LS_COURSE_DIR'] ??
      '../course-llm-research-engineer';
  final media = '$course/media/lecture_01';
  final element = tester.element(find.byType(MaterialApp));
  for (final file
      in Directory(media).existsSync()
          ? Directory(media).listSync().whereType<File>()
          : <File>[]) {
    if (file.path.endsWith('.png')) {
      await tester.runAsync(() => precacheImage(FileImage(file), element));
    }
  }
}

Future<void> _shot(Harness h, String name) =>
    _write(h, 'build/shots/$name.png');

Future<void> _write(Harness h, String path, {double ratio = 1}) async {
  await h.tester.pumpAndSettle();
  await h.tester.runAsync(() async {
    final view = h.tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(view.paintBounds, pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

List<Map<String, dynamic>> _quizBank() {
  final course =
      Platform.environment['LS_COURSE_DIR'] ??
      '../course-llm-research-engineer';
  final lecture =
      jsonDecode(File('$course/lectures/L01.json').readAsStringSync()) as Map;
  return (lecture['quizzes'] as List).cast<Map<String, dynamic>>();
}

/// The README's screenshots: six scenes on a phone and six on a laptop, one of
/// each in dark, every file under 300 KB.
void _docs() {
  const scenes = {
    'phone': [
      'today',
      'prediction_before',
      'prediction_after',
      'lost_me_dark',
      'model_answer',
      'recap',
    ],
    'laptop': [
      'today',
      'prediction_after',
      'lost_me',
      'model_answer_dark',
      'provider_setup',
      'recap',
    ],
  };
  for (final MapEntry(key: device, value: names) in scenes.entries) {
    for (final name in names) {
      testWidgets('docs $device $name', (tester) async {
        debugDisableShadows = false;
        final studio = FakeStudio()..todayAt(TodayStage.midLesson);
        if (name.startsWith('model') || name == 'provider_setup') {
          studio.useModel();
        }
        final dark = name.endsWith('_dark');
        final scene = name.replaceFirst('_dark', '');
        final h = await pumpApp(
          tester,
          size: device == 'phone' ? phone : laptop,
          studio: studio,
        );
        // No video decodes under test: the animation shows its transcript.
        h.playerFails = true;
        if (dark) await h.app.saveSettings(theme: ThemeChoice.dark);
        await h.settle();
        await _preload(tester);
        switch (scene) {
          case 'today':
            break;
          case 'prediction_before' || 'prediction_after':
            await h.arrive(Screen.course, 8);
            if (scene == 'prediction_after') {
              await tester.enterText(
                find.byType(TextField).first,
                'One pass for each input, so forward mode is the slow one.',
              );
              await h.settle();
              await h.tap('Commit and reveal');
              h.page.jumpTo(device == 'phone' ? h.page.pixels : 0);
            }
          case 'lost_me':
            await h.arrive(Screen.course, 9);
            await h.app.study!.openLost();
          case 'model_answer':
            await h.arrive(Screen.course, 9);
            h.app.study!.openAsk();
            await h.settle();
            await h.reply('Why does one backward pass give every gradient?');
          case 'provider_setup':
            h.app.push(Screen.settings, 'tutor');
            await h.settle();
            await h.tap('Test');
            await tester.ensureVisible(find.text('What is sent?'));
          case 'recap':
            await h.arrive(Screen.course, 5);
            final study = h.app.study!;
            final key = <String, int>{
              for (final q in _quizBank())
                q['quiz_id'] as String: q['answer_index'] as int,
            };
            for (final quiz in study.anchorStep.quizzes) {
              study.quizState(quiz)
                ..selected = key[quiz.quizId]
                ..confidence = Confidence.medium;
              await study.check(quiz);
            }
            studio.done.addAll([
              for (final s in studio.segments) s['segment_id'] as String,
            ]);
            await h.app.openStudy(
              'L01',
              segmentId: studio.segments.last['segment_id'] as String,
            );
        }
        final path = 'docs/screenshots/${device}_$name.png';
        await _write(h, path, ratio: device == 'phone' ? 2 : 1);
        expect(File(path).lengthSync(), lessThan(300 * 1024), reason: path);
        debugDisableShadows = true;
      });
    }
  }
}

/// Today in each of its stages, and the recap block. Leaves the fake and the
/// app where it found them.
Future<void> _today(Harness h, String tag) async {
  final studio = h.studio;
  final done = {...studio.done};
  final due = [...studio.dueQuizIds];
  Future<void> show(TodayStage stage, String name) async {
    studio.todayAt(stage);
    h.app.go(Screen.today);
    await h.app.refresh();
    await _shot(h, '${tag}_$name');
  }

  studio.dueQuizIds = [];
  await show(TodayStage.firstRun, '00a_today_first_run');
  studio.dueQuizIds = due;
  await studio.ask(
    request: const AskRequest(
      seriesId: seriesId,
      lectureId: 'L01',
      segmentId: 'L01.S09',
      questionText: 'what is a Jacobian?',
      requestId: 'today',
    ),
  );
  await show(TodayStage.midLesson, '00b_today_mid_lesson');

  final facts = await studio.recapFacts(seriesId: seriesId, lectureId: 'L01');
  h.app.navigatorKey.currentState!.push(
    PageRouteBuilder<void>(
      pageBuilder: (context, _, _) => Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.all(context.layout.margin),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: RecapFactsBlock(
                facts: facts,
                body: Text('(authored recap)', style: context.text.body),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _shot(h, '${tag}_00c_recap_facts');
  h.app.navigatorKey.currentState!.pop();

  await show(TodayStage.betweenLessons, '00d_today_between_lessons');
  studio.ops.clear();
  studio.gaps.clear();
  studio.questions.clear();
  studio.statuses.clear();
  studio.dueQuizIds = [];
  await show(TodayStage.complete, '00e_today_complete');
  studio.todayFails = true;
  await h.tester.pumpWidget(const SizedBox());
  await h.tester.pumpWidget(LearningStudioApp(controller: h.app));
  await _shot(h, '${tag}_00f_today_error');
  studio
    ..todayFails = false
    ..todayAt(TodayStage.firstRun)
    ..done.addAll(done)
    ..dueQuizIds = due;
  await h.app.refresh();
  await h.settle();
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  EditableText.debugDeterministicCursor = true;
  await loadAppFonts();

  if (Platform.environment['LS_DOCS_SHOTS'] != null) {
    _docs();
    return;
  }

  for (var s = 0; s < sizes.length; s++) {
    for (final theme in [ThemeChoice.light, ThemeChoice.dark]) {
      final tag = '${_names[s]}_${theme.name}';
      testWidgets('shots $tag', (tester) async {
        debugDisableShadows = false;
        final h = await pumpApp(tester, size: sizes[s]);
        await h.app.saveSettings(theme: theme);
        h.studio.done.addAll([for (var i = 1; i <= 8; i++) 'L01.S0$i']);
        h.studio.dueQuizIds = ['L01.Q01', 'L01.Q02', 'L01.Q03'];
        h.studio.mediaCached.addAll(['L01.M1', 'L01.M3', 'L01.M4']);
        await h.app.refresh();
        await h.settle();

        await _preload(tester);
        await _today(h, tag);
        await h.study(9);
        await _shot(h, '${tag}_01_reading');
        await h.study(3);
        await _shot(h, '${tag}_02_diagram');
        await h.study(8);
        await _shot(h, '${tag}_03_gate');
        await h.study(5);
        final study = h.app.study!;
        final quiz = study.anchorStep.quizzes.first;
        study.quizState(quiz)
          ..selected = 1
          ..confidence = Confidence.high;
        study.check(quiz);
        await h.settle();
        await _shot(h, '${tag}_04_quiz');
        await h.study(9);
        h.app.study!.openAsk();
        await h.settle();
        await _shot(h, '${tag}_05_ask');
        h.app.study!.askState.draft = 'what is a Jacobian?';
        h.app.study!.send();
        await h.settle();
        await _shot(h, '${tag}_06_ask_result');
        h.app.study!.closeAsk();
        await h.study(9, 'after:L01.S09');
        await _shot(h, '${tag}_07_review_stop');
        await h.study(9);
        h.app.study!
          ..outlineSheet = true
          ..notify();
        await h.settle();
        await _shot(h, '${tag}_08_outline');
        h.app.study!.outlineSheet = false;
        await h.study(11);
        await _shot(h, '${tag}_09_exercise');
        await h.study(8);
        if (find.text('Just show me').hitTestable().evaluate().isNotEmpty) {
          await h.tap('Just show me');
        }
        await _shot(h, '${tag}_10_animation');

        h.app.go(Screen.course);
        await h.settle();
        await _shot(h, '${tag}_11_course');
        h.app.push(Screen.lecture, 'L01');
        await h.settle();
        await _shot(h, '${tag}_12_lecture');
        h.app.go(Screen.review);
        await h.settle();
        await _shot(h, '${tag}_13_review');
        h.app.push(Screen.session);
        await h.settle();
        await _shot(h, '${tag}_14_session');
        h.app.go(Screen.concepts);
        await h.settle();
        await _shot(h, '${tag}_15_concepts');
        h.app.push(Screen.concept, 'math.jacobian');
        await h.settle();
        await _shot(h, '${tag}_16_concept');
        h.app.push(Screen.library);
        await h.settle();
        await _shot(h, '${tag}_17_library');
        h.app.push(Screen.settings);
        await h.settle();
        await _shot(h, '${tag}_18_settings');
        // dev D: the provider forms and the recap page.
        Future<void> model(String choice, String name) async {
          await h.tap(choice);
          await _shot(h, '${tag}_$name');
        }

        await model(
          'Local server (Ollama, MLX, any OpenAI-compatible)',
          '19_setup_local',
        );
        await tester.enterText(
          find.byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == 'Model',
          ),
          'llama3.2:3b',
        );
        await h.settle();
        await h.tap('Test');
        await h.tap('Use this model');
        await tester.ensureVisible(find.text('What is sent?'));
        await _shot(h, '${tag}_20_setup_in_use');
        await h.tap('Claude');
        await tester.ensureVisible(find.text('Load models'));
        await _shot(h, '${tag}_21_setup_claude');
        h.app.go(Screen.today);
        await h.settle();
        await _shot(h, '${tag}_22_today_model');
        await h.app.openStudy(
          'L01',
          segmentId: h.studio.segments.last['segment_id'] as String,
        );
        await h.settle();
        await _shot(h, '${tag}_23_recap');
        debugDisableShadows = true;
      });
    }
  }
}
