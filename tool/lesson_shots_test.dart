// Renders the lesson states to build/shots for visual review:
// flutter test tool/lesson_shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import '../test/flutter_test_config.dart';
import '../test/helpers.dart';
import '../test/lesson_helpers.dart';

Future<void> _shot(Harness h, String name) async {
  await h.tester.pumpAndSettle();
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
        debugDisableShadows = true;
      });
    }
  }
}
