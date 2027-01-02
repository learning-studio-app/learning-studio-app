// Demos (R33.3): sliders, the sentence, what is heard, and Ask about this.
// Goldens: flutter test --update-goldens test/demos_test.dart
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/context.dart';
import 'package:learning_studio/figures/demo_card.dart';
import 'package:learning_studio/figures/figure_card.dart';
import 'package:learning_studio/figures/grid_view.dart';
import 'package:learning_studio/figures/plot_view.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:learning_studio/widgets/track_slider.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'demo_samples.dart';
import 'figure_samples.dart';
import 'helpers.dart';

Future<DemoStudio> _show(
  WidgetTester tester,
  DemoFigure Function(DemoStudio) demo, {
  Size size = const Size(360, 780),
  double scale = 1,
  bool reduceMotion = false,
  void Function(String about)? onAsk,
}) async {
  final studio = DemoStudio();
  final h = await pumpApp(tester, studio: studio);
  await tester.pumpWidget(const SizedBox());
  tester.view.physicalSize = size;
  final figure = demo(studio);
  studio.sampled.clear();
  await tester.pumpWidget(
    figureApp(
      app: h.app,
      size: size,
      scale: scale,
      reduceMotion: reduceMotion,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(8),
        child: DemoCard(figure, onAsk: onAsk),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return studio;
}

Future<void> _focusSlider(WidgetTester tester, String label) async {
  final detector = tester.widget<FocusableActionDetector>(
    find.descendant(
      of: find.byWidgetPredicate((w) => w is TrackSlider && w.label == label),
      matching: find.byType(FocusableActionDetector),
    ),
  );
  detector.focusNode!.requestFocus();
  await tester.pump();
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

void main() {
  test('a value is written with as many places as its step', () {
    DemoParam p(double step, [List<String> choices = const []]) => DemoParam(
      name: 'a',
      label: 'a',
      min: 1,
      max: 5,
      step: step,
      value: 1,
      choices: choices,
    );
    expect(paramWords(p(.1), .30000000000000004), '0.3');
    expect(paramWords(p(.05), -4), '−4');
    expect(paramWords(p(.0001), .0003), '0.0003');
    expect(paramWords(p(10), 500), '500');
    expect(paramWords(p(1, ['The', 'cat']), 2), 'cat');
  });

  test('text on the hottest cell stays readable, light and dark', () {
    for (final brightness in Brightness.values) {
      final c = buildTheme(brightness).extension<AppColors>()!;
      expect(_contrast(c.ink, heatColor(c, 1)), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('arrows, Page keys and Reset move and restore a slider', (
    tester,
  ) async {
    await _show(tester, softmaxDemo);
    await _focusSlider(tester, 'temperature');
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.textContaining('At temperature 1.1 '), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.pageUp);
    expect(find.textContaining('At temperature 2.1 '), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.pageDown);
    await _key(tester, LogicalKeyboardKey.arrowLeft);
    expect(find.textContaining('At temperature 1 '), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.end);
    expect(find.textContaining('At temperature 5 '), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(find.textContaining('At temperature 1 '), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('dragging redraws as it goes; with Reduce Motion, on release', (
    tester,
  ) async {
    for (final still in [false, true]) {
      final studio = await _show(tester, softmaxDemo, reduceMotion: still);
      final slider = tester.getRect(find.byType(TrackSlider));
      final drag = await tester.startGesture(slider.center);
      await drag.moveBy(const Offset(30, 0));
      await tester.pump();
      await drag.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(studio.sampled, still ? isEmpty : isNotEmpty);
      expect(
        find.textContaining('At temperature 1 '),
        still ? findsOneWidget : findsNothing,
      );
      await drag.up();
      await tester.pump();
      expect(find.textContaining('At temperature 1 '), findsNothing);
      if (still) expect(studio.sampled, hasLength(1));
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('the sentence is announced at most once a second', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, softmaxDemo);
    await _focusSlider(tester, 'temperature');
    String said() => tester
        .widgetList<Semantics>(find.byType(Semantics))
        .firstWhere(
          (s) =>
              s.properties.liveRegion == true &&
              (s.properties.label ?? '').startsWith('At temperature'),
        )
        .properties
        .label!;
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(said(), startsWith('At temperature 1.1 '));
    await tester.pump(const Duration(milliseconds: 100));
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.textContaining('At temperature 1.3 '), findsOneWidget);
    expect(said(), startsWith('At temperature 1.1 '));
    await tester.pump(const Duration(seconds: 1));
    expect(said(), startsWith('At temperature 1.3 '));
    await tester.pump(const Duration(seconds: 2));
    semantics.dispose();
  });

  testWidgets('a screen reader gets the slider and its value', (tester) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, (_) => attentionDemo());
    expect(
      tester.getSemantics(find.byType(TrackSlider).first),
      isSemantics(
        label: 'word',
        value: 'cat',
        increasedValue: 'sat',
        decreasedValue: 'tired',
        isSlider: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('attention is a heat grid with its numbers, and no button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, (_) => attentionDemo());
    expect(find.text(showNumbers), findsNothing);
    expect(find.textContaining(RegExp(r'^0\.\d\d$')), findsNWidgets(25));
    final roles = <SemanticsRole>{};
    void walk(SemanticsNode node) {
      roles.add(node.role);
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(tester.getSemantics(find.byType(FigureCard)));
    expect(roles, contains(SemanticsRole.table));
    // Six columns fit a phone without scrolling.
    final card = tester.getRect(find.byType(FigureCard));
    expect(tester.getRect(find.text('down').first).right, lessThan(card.right));
    await _focusSlider(tester, 'word');
    await _key(tester, LogicalKeyboardKey.arrowRight);
    expect(find.textContaining('“sat” attends most'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    semantics.dispose();
  });

  testWidgets('descent shows its steps, and the numbers list them', (
    tester,
  ) async {
    await _show(tester, (_) => descentDemo());
    Finder onChart(String word) =>
        find.descendant(of: find.byType(PlotView), matching: find.text(word));
    expect(onChart('start'), findsOneWidget);
    expect(onChart('now'), findsOneWidget);
    await tester.ensureVisible(find.text(showNumbers));
    await tester.pumpAndSettle();
    await tester.tap(find.text(showNumbers));
    await tester.pumpAndSettle();
    expect(find.textContaining('- : '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the schedule moves its mark and keeps its axis', (tester) async {
    await _show(tester, (_) => scheduleDemo());
    final chart = tester.getRect(find.byType(PlotView));
    await _focusSlider(tester, 'at step');
    await _key(tester, LogicalKeyboardKey.home);
    expect(find.textContaining('At step 0 '), findsOneWidget);
    expect(find.textContaining('warming up'), findsOneWidget);
    await _focusSlider(tester, 'peak');
    await _key(tester, LogicalKeyboardKey.end);
    expect(tester.getRect(find.byType(PlotView)).height, chart.height);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('sliders stand beside a wide figure, else below it', (
    tester,
  ) async {
    await _show(tester, softmaxDemo, size: const Size(720, 900));
    expect(
      tester.getRect(find.byType(TrackSlider)).left,
      greaterThan(tester.getRect(find.text('mat')).right + 200),
    );
    await _show(tester, softmaxDemo);
    expect(
      tester.getRect(find.byType(TrackSlider)).top,
      greaterThan(tester.getRect(find.text('sofa')).bottom),
    );
  });

  testWidgets('every demo holds at 200% on a narrow phone', (tester) async {
    for (final demo in [
      softmaxDemo,
      (DemoStudio _) => attentionDemo(),
      (DemoStudio _) => descentDemo(),
      (DemoStudio _) => scheduleDemo(),
    ]) {
      await _show(tester, demo, scale: 2, reduceMotion: true, onAsk: (_) {});
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a course demo works with no model, and offline', (tester) async {
    final studio = DemoStudio();
    studio.stepFigures['L01.S02'] = [Card.demo(figure: softmaxDemo(studio))];
    final h = await pumpApp(tester, studio: studio);
    await h.study(2);
    expect(find.byType(DemoCard), findsOneWidget);
    expect(find.text(askAboutThis), findsNothing);
  });

  testWidgets('arrows read along a chart on a lesson page', (tester) async {
    final studio = DemoStudio();
    studio.stepFigures['L01.S02'] = [Card.plot(figure: tanhPlot)];
    final h = await pumpApp(tester, studio: studio, size: laptop);
    await h.study(2);
    tester
        .widgetList<Focus>(
          find.descendant(
            of: find.byType(PlotView),
            matching: find.byType(Focus),
          ),
        )
        .firstWhere((f) => f.focusNode?.debugLabel == 'plot')
        .focusNode!
        .requestFocus();
    await tester.pump();
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await _key(tester, LogicalKeyboardKey.home);
    expect(find.textContaining(RegExp(r'^x −3, ')), findsOneWidget);
    expect(h.app.study!.id, 'L01.S02');
  });

  testWidgets('Ask about this puts the setting on the next message', (
    tester,
  ) async {
    final studio = DemoStudio()..useModel();
    studio.stepFigures['L01.S02'] = [Card.demo(figure: softmaxDemo(studio))];
    final h = await pumpApp(tester, studio: studio, size: laptop);
    await h.study(2);
    await _focusSlider(tester, 'temperature');
    await _key(tester, LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(seconds: 2));
    // The arrows were the slider's: the lesson stayed where it was.
    expect(h.app.study!.id, 'L01.S02');
    await tester.ensureVisible(find.text(askAboutThis));
    await h.settle();
    await h.tap(askAboutThis);
    const about = 'Softmax temperature demo · temperature 1.1';
    expect(find.text('About: $about'), findsOneWidget);
    // Nothing is typed for the learner.
    expect(h.app.study!.draft, isEmpty);
    h.app.study!.setDraft('Why is it flatter?');
    await h.app.study!.send();
    await h.settle();
    expect(studio.asked, [about]);
    expect(h.app.study!.figureAbout, isNull);
  });

  // Softmax and descent wide, with sliders beside; attention on a phone.
  for (final brightness in Brightness.values) {
    testWidgets('golden: demos, ${brightness.name}', (tester) async {
      final studio = DemoStudio()..useModel();
      final h = await pumpApp(tester, studio: studio);
      await tester.pumpWidget(const SizedBox());
      const size = Size(1080, 960);
      tester.view.physicalSize = size;
      Widget column(double width, List<DemoFigure> demos) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final demo in demos)
              Padding(
                padding: const EdgeInsets.all(8),
                child: PanelType(child: DemoCard(demo, onAsk: (_) {})),
              ),
          ],
        ),
      );
      await tester.pumpWidget(
        figureApp(
          app: h.app,
          dark: brightness == Brightness.dark,
          size: size,
          child: RepaintBoundary(
            key: const Key('sheet'),
            child: Builder(
              builder: (context) => ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    column(720, [softmaxDemo(studio), descentDemo()]),
                    column(360, [attentionDemo()]),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const Key('sheet')),
        matchesGoldenFile('goldens/demos_${brightness.name}.png'),
      );
    });
  }
}
