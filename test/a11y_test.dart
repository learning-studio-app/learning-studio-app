import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';

/// Run at 200% text: at 12 px the contrast guideline reads the antialiased edge
/// of a glyph as its colour. The token pairs are checked exactly below.
Future<void> check(Harness h, String screen) async {
  await h.settle();
  for (final guideline in [
    androidTapTargetGuideline,
    labeledTapTargetGuideline,
    textContrastGuideline,
  ]) {
    await expectLater(h.tester, meetsGuideline(guideline), reason: screen);
  }
}

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

void main() {
  test('R20.3: every text colour on every ground it is drawn on', () {
    for (final c in [AppColors.light, AppColors.dark]) {
      final grounds = [c.paper, c.surface, c.sunken];
      final pairs = [
        for (final text in [
          c.ink,
          c.ink2,
          c.ink3,
          c.accent,
          c.mark,
          c.success,
          c.sevMinor,
          c.sevModerate,
          c.sevSevere,
          c.stretch,
        ])
          for (final ground in grounds) (text, ground),
        (c.onAccent, c.accent),
        (c.ink, c.accentTint),
        (c.accent, c.accentTint),
        (c.ink, c.markTint),
        (c.mark, c.markTint),
      ];
      for (final (text, ground) in pairs) {
        expect(
          contrast(text, ground),
          greaterThanOrEqualTo(4.5),
          reason: '$text on $ground',
        );
      }
      for (final ground in grounds) {
        expect(contrast(c.ruleStrong, ground), greaterThanOrEqualTo(3));
      }
    }
  });

  for (final theme in [ThemeChoice.light, ThemeChoice.dark]) {
    for (final size in [phone, laptop]) {
      testWidgets('R20 guidelines, ${theme.name} at ${size.width}', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        final h = await pumpApp(tester, size: size, textScale: 2);
        await h.app.saveSettings(theme: theme);
        h.studio.dueQuizIds = ['L01.Q01'];
        await h.app.refresh();
        await check(h, 'today');
        h.app.go(Screen.course);
        await check(h, 'course');
        h.app.push(Screen.lecture, 'L01');
        await check(h, 'lecture');
        for (final step in [2, 3, 5, 6, 8, 9, 12]) {
          await h.study(step);
          await check(h, 'step $step');
        }
        await h.study(9);
        h.app.study!.openAsk();
        await check(h, 'ask');
        h.app.study!.askState.draft = 'what is a jacobian';
        h.app.study!.send();
        await check(h, 'result');
        h.app.study!.closeAsk();
        await h.study(9, 'after:L01.S09');
        await check(h, 'stop');
        h.app.study!
          ..outlineSheet = true
          ..notify();
        await check(h, 'outline');
        h.app.study!.outlineSheet = false;
        h.app.go(Screen.review);
        await check(h, 'review');
        h.app.push(Screen.session);
        await check(h, 'session');
        h.app.go(Screen.concepts);
        await check(h, 'concepts');
        h.app.push(Screen.concept, 'math.jacobian');
        await check(h, 'concept');
        h.app.push(Screen.library);
        await check(h, 'library');
        h.app.push(Screen.settings);
        await check(h, 'settings');
        semantics.dispose();
      });
    }
  }

  testWidgets('R20 guidelines on first run and recovery', (tester) async {
    final semantics = tester.ensureSemantics();
    var h = await pumpApp(
      tester,
      studio: FakeStudio(installed: false),
      textScale: 2,
    );
    await check(h, 'first run');
    await tester.pumpWidget(const SizedBox());
    h = await pumpApp(
      tester,
      studio: FakeStudio()..corrupt = true,
      textScale: 2,
    );
    await check(h, 'recovery');
    semantics.dispose();
  });
}
