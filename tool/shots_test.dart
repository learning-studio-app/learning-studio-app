// Renders the main screens to build/shots for visual review:
// flutter test tool/shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import '../test/flutter_test_config.dart';
import '../test/helpers.dart';

const _names = ['phone', 'tablet', 'laptop'];

/// Decodes the course images before any widget asks for them; a load started
/// under the fake clock never finishes.
Future<void> _preload(WidgetTester tester) async {
  const media = '/home/claude/course-llm-research-engineer/media/lecture_01';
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

Future<void> _shot(Harness h, String name) async {
  await h.tester.pumpAndSettle();
  await h.tester.runAsync(() async {
    final view = h.tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(view.paintBounds);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/shots/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  EditableText.debugDeterministicCursor = true;
  await loadAppFonts();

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
        await h.tap('Skip and show');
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
        debugDisableShadows = true;
      });
    }
  }
}
