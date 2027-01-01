import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/step_view.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Any overflow or layout assertion fails the test by itself.
Future<void> walk(Harness h) async {
  await h.study(1);
  final study = h.app.study!;
  for (var i = 1; i <= 27; i++) {
    expect(study.anchorStep.number, i);
    expect(find.byType(StepContent), findsOneWidget);
    if (study.anchorStep.prediction?.status == PredictionStatus.open) {
      await study.resolveGate(study.anchorStep, skip: true);
      await h.settle();
    }
    // Down to the end, so that everything is laid out.
    final scroll = find
        .descendant(of: find.byType(StepContent), matching: find.byType(Text))
        .first;
    await h.tester.drag(scroll, const Offset(0, -2000), warnIfMissed: false);
    await h.settle();
    await study.next();
    await h.settle();
  }
  expect(h.app.route.screen, Screen.today);
}

Future<void> tour(Harness h) async {
  await h.study(9);
  h.app.study!.openAsk();
  await h.settle();
  h.app.study!.askState.draft = 'what is a jacobian?';
  h.app.study!.send();
  await h.settle();
  h.app.study!.closeAsk();
  await h.study(9, 'after:L01.S09');
  h.app.study!
    ..outlineSheet = true
    ..notify();
  await h.settle();
  h.app.study!.outlineSheet = false;
  h.app.study!.openNote();
  await h.settle();
  h.app.study!.closeNote();
  h.studio.dueQuizIds = ['L01.Q01'];
  await h.app.refresh();
  for (final (screen, id) in [
    (Screen.today, null),
    (Screen.course, null),
    (Screen.lecture, 'L01'),
    (Screen.review, null),
    (Screen.session, null),
    (Screen.concepts, null),
    (Screen.concept, 'math.jacobian'),
    (Screen.concept, 'math.vectors_matrices'),
    (Screen.library, null),
    (Screen.settings, null),
  ]) {
    id == null &&
            screen != Screen.session &&
            screen != Screen.library &&
            screen != Screen.settings
        ? h.app.go(screen)
        : h.app.push(screen, id);
    await h.settle();
    expect(h.tester.takeException(), isNull, reason: '$screen $id');
    final scrollable = find.byType(Scrollable);
    if (scrollable.evaluate().isNotEmpty) {
      await h.tester.drag(
        scrollable.last,
        const Offset(0, -3000),
        warnIfMissed: false,
      );
      await h.settle();
    }
  }
}

void main() {
  for (final size in sizes) {
    testWidgets('all 27 steps of L01 at $size', (tester) async {
      await walk(await pumpApp(tester, size: size));
    });
  }

  for (final width in [320.0, 599.0, 600.0, 1023.0, 1024.0]) {
    testWidgets('every screen at width $width', (tester) async {
      await tour(await pumpApp(tester, size: Size(width, 760)));
    });
  }

  testWidgets('every screen on a short window', (tester) async {
    await tour(await pumpApp(tester, size: const Size(740, 360)));
  });

  testWidgets('short windows: all steps', (tester) async {
    await walk(await pumpApp(tester, size: const Size(740, 360)));
  });

  testWidgets('200% text and the largest reading size at 360', (tester) async {
    final h = await pumpApp(tester, textScale: 2);
    await h.app.saveSettings(readingSize: 4);
    await walk(h);
    await tour(h);
  });

  testWidgets('the smallest desktop window', (tester) async {
    await tour(await pumpApp(tester, size: const Size(320, 480)));
  });

  testWidgets('dark theme applies at once', (tester) async {
    final h = await pumpApp(tester);
    await h.app.saveSettings(theme: ThemeChoice.dark);
    await h.settle();
    expect(
      Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
      Brightness.dark,
    );
  });
}
