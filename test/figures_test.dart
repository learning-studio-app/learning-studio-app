import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/cards/card_view.dart';
import 'package:learning_studio/figures/diagram_view.dart';
import 'package:learning_studio/figures/figure_card.dart';
import 'package:learning_studio/figures/plot_view.dart';
import 'package:learning_studio/figures/scale.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:learning_studio/widgets/markdown/data_table.dart';
import 'package:learning_studio/widgets/markdown/math_view.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'figure_samples.dart';
import 'helpers.dart';
import 'math_text_test.dart' show MathStudio;

Future<AppController> _show(
  WidgetTester tester,
  Object figure, {
  Size size = const Size(360, 780),
  double scale = 1,
  VoidCallback? onAsk,
  bool reduceMotion = false,
}) async {
  final app = await mathController(tester);
  tester.view.physicalSize = size;
  tester.platformDispatcher.clearTextScaleFactorTestValue();
  await tester.pumpWidget(
    figureApp(
      app: app,
      size: size,
      scale: scale,
      reduceMotion: reduceMotion,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(8),
        child: FigureCard(figure, onAsk: onAsk),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

double _luminance(Color c) => c.computeLuminance();

void main() {
  test('the lines stand out from the paper in light and dark', () {
    for (final brightness in Brightness.values) {
      final c = buildTheme(brightness).extension<AppColors>()!;
      final colors = {for (var i = 0; i < 4; i++) seriesColor(c, i)};
      expect(colors, hasLength(4));
      for (final color in colors) {
        final a = _luminance(color), b = _luminance(c.paper);
        final ratio = (math.max(a, b) + .05) / (math.min(a, b) + .05);
        expect(ratio, greaterThanOrEqualTo(3), reason: '$color $brightness');
      }
    }
  });

  test('a value is said shortly, with a true minus', () {
    expect(formatValue(1.5), '1.5');
    expect(formatValue(-.905148), '−0.91');
    expect(formatValue(0), '0');
    expect(formatValue(-0.0), '0');
    expect(formatValue(12000), '12k');
    expect(formatValue(3000000), '3e+6');
  });

  testWidgets('the keyboard steps along a line and the value is said', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _show(
      tester,
      plot(lines: {'tanh': tanh, 'ReLU': relu}),
      size: const Size(720, 900),
    );
    // Into the chart.
    final focus = tester
        .widgetList<Focus>(
          find.descendant(
            of: find.byType(PlotView),
            matching: find.byType(Focus),
          ),
        )
        .firstWhere((f) => f.focusNode?.debugLabel == 'plot')
        .focusNode!;
    focus.requestFocus();
    await tester.pump();
    Future<void> key(LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pump();
    }

    await key(LogicalKeyboardKey.arrowRight);
    expect(find.text('x −3, tanh −1'), findsOneWidget);
    await key(LogicalKeyboardKey.end);
    expect(find.text('x 3, tanh 1'), findsOneWidget);
    await key(LogicalKeyboardKey.arrowLeft);
    expect(find.text('x 2.7, tanh 0.99'), findsOneWidget);
    // Tab goes to the next line at the same place, then on out of the chart.
    await key(LogicalKeyboardKey.tab);
    expect(find.text('x 2.7, ReLU 2.7'), findsOneWidget);
    expect(focus.hasFocus, isTrue);
    await key(LogicalKeyboardKey.tab);
    expect(focus.hasFocus, isFalse);
    semantics.dispose();
  });

  testWidgets('a tap shows the value, and nothing moves for it', (
    tester,
  ) async {
    await _show(tester, tanhPlot);
    final before = tester.getRect(find.text(showNumbers));
    await tester.tapAt(tester.getCenter(find.byType(PlotView)));
    await tester.pump();
    expect(find.textContaining(RegExp(r'^x .+, ')), findsOneWidget);
    expect(tester.getRect(find.text(showNumbers)), before);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a screen reader hears alt, summary, then the numbers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, tanhPlot);
    const opening =
        'How the activations squash their input. '
        'Line chart, 3 lines, x from −3 to 3.';
    final said = <String>[];
    void walk(SemanticsNode node) {
      if (node.label.isNotEmpty) said.add(node.label);
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(tester.getSemantics(find.byType(FigureCard)));
    final chart = said.indexOf(opening);
    final table = said.indexWhere((s) => s.startsWith('x −3, '));
    expect(chart, isNonNegative, reason: '$said');
    expect(table, greaterThan(chart), reason: '$said');
    semantics.dispose();
  });

  testWidgets('Show the numbers gives a table, and hides it again', (
    tester,
  ) async {
    await _show(tester, tanhPlot);
    await tester.tap(find.text(showNumbers));
    await tester.pumpAndSettle();
    expect(find.byType(MdTableView), findsOneWidget);
    expect(find.textContaining('flat: x −2'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text(hideNumbers));
    await tester.pumpAndSettle();
    await tester.tap(find.text(hideNumbers));
    await tester.pumpAndSettle();
    expect(find.byType(MdTableView), findsNothing);
    // With no model there is no one to ask.
    expect(find.text(askAboutThis), findsNothing);
  });

  testWidgets('a diagram lists its arrows, and says them in order', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var asked = 0;
    await _show(tester, pipeline, onAsk: () => asked++);
    expect(
      find.bySemanticsLabel(RegExp('4 parts. Tokens goes to Embedding')),
      findsOneWidget,
    );
    expect(find.text(showNumbers), findsNothing);
    await tester.tap(find.text(showAsText));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tokens → Embedding'), findsOneWidget);
    expect(find.text(hideText), findsOneWidget);
    await tester.tap(find.text(askAboutThis));
    expect(asked, 1);
    semantics.dispose();
  });

  testWidgets('labels hold typeset maths', (tester) async {
    await _show(tester, pipeline);
    expect(find.byType(MathView), findsWidgets);
    expect(find.textContaining(r'$'), findsNothing);
  });

  testWidgets('a long flow runs downwards and scrolls inside its card', (
    tester,
  ) async {
    await _show(tester, longFlow);
    final diagram = tester.renderObject<RenderDiagram>(
      find.byElementPredicate((e) => e.renderObject is RenderDiagram).first,
    );
    expect(diagram.downwards, isTrue);
    expect(diagram.size.height, greaterThan(780 * .6));
    // No taller than its room, and shorter only to end between two layers.
    final shown = tester.getSize(find.byType(DiagramView)).height;
    expect(shown, lessThanOrEqualTo(780 * .6));
    expect(shown, greaterThanOrEqualTo(780 * .6 * .6));
    final first = find.text('Raw text');
    final before = tester.getTopLeft(first).dy;
    await tester.drag(first, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dy, lessThan(before));
  });

  testWidgets('a short flow runs across where there is room', (tester) async {
    await _show(tester, pipeline, size: const Size(900, 780));
    final diagram = tester.renderObject<RenderDiagram>(
      find.byElementPredicate((e) => e.renderObject is RenderDiagram).first,
    );
    expect(diagram.downwards, isFalse);
  });

  testWidgets('no box covers another, and no arrow crosses one', (
    tester,
  ) async {
    for (final figure in [longFlow, tree, stack, pipeline]) {
      for (final (width, scale) in [(360.0, 1.0), (360.0, 2.0), (900.0, 1.0)]) {
        await _show(tester, figure, size: Size(width, 780), scale: scale);
        final d = tester.renderObject<RenderDiagram>(
          find.byElementPredicate((e) => e.renderObject is RenderDiagram).first,
        );
        final boxes = d.nodeRects;
        for (var i = 0; i < boxes.length; i++) {
          for (var j = i + 1; j < boxes.length; j++) {
            expect(boxes[i].overlaps(boxes[j]), isFalse, reason: '$i $j');
          }
        }
        for (final route in d.routes) {
          for (var i = 1; i < route.length; i++) {
            final leg = Rect.fromPoints(route[i - 1], route[i]);
            for (final box in boxes) {
              final inside = box.deflate(1);
              expect(
                leg.left < inside.right &&
                    leg.right > inside.left &&
                    leg.top < inside.bottom &&
                    leg.bottom > inside.top,
                isFalse,
                reason: '${figure.title} $width×$scale $leg $box',
              );
            }
          }
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('a grid says its headers and what is picked out', (tester) async {
    final semantics = tester.ensureSemantics();
    await _show(tester, shapes);
    expect(
      find.bySemanticsLabel(RegExp('^Shape: .* highlighted')),
      findsNWidgets(2),
    );
    // Five columns on a phone: sideways, inside the card.
    final header = find.text('Tensor');
    final before = tester.getTopLeft(header).dx;
    await tester.drag(header, const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(header).dx, lessThan(before));
    // A grid is text already, and is read as a table.
    expect(find.text(showNumbers), findsNothing);
    final roles = <SemanticsRole, int>{};
    void walk(SemanticsNode node) {
      roles.update(node.role, (n) => n + 1, ifAbsent: () => 1);
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(tester.getSemantics(find.byType(FigureCard)));
    expect(roles[SemanticsRole.table], 1);
    expect(roles[SemanticsRole.row], 5);
    expect(roles[SemanticsRole.columnHeader], 5);
    semantics.dispose();
  });

  testWidgets('every figure holds at 200% on a narrow phone', (tester) async {
    for (final figure in [tanhPlot, pipeline, longFlow, tree, stack, shapes]) {
      await _show(tester, figure, scale: 2, onAsk: () {}, reduceMotion: true);
      expect(tester.takeException(), isNull);
      expect(tester.hasRunningAnimations, isFalse);
      final more = switch (figure) {
        PlotFigure() => showNumbers,
        DiagramFigure() => showAsText,
        _ => null,
      };
      if (more == null) continue;
      await tester.ensureVisible(find.text(more));
      await tester.pumpAndSettle();
      await tester.tap(find.text(more));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('moving a line redraws it in place', (tester) async {
    final app = await mathController(tester);
    tester.view.physicalSize = const Size(360, 780);
    final live = ValueNotifier<Object>(tanhPlot);
    addTearDown(live.dispose);
    await tester.pumpWidget(
      figureApp(
        app: app,
        child: FigureCard(tanhPlot, live: live),
      ),
    );
    final before = tester.getSize(find.byType(FigureCard));
    await tester.tapAt(tester.getCenter(find.byType(PlotView)));
    await tester.pump();
    live.value = plot(lines: {'a': sigmoid, 'b': relu, 'c': tanh});
    await tester.pump();
    expect(tester.getSize(find.byType(FigureCard)), before);
    // The reading stays at its place on the line as it moves.
    expect(find.textContaining(RegExp(r'^x .+, ')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tall diagram is cut between layers, and fades there', (
    tester,
  ) async {
    await _show(tester, longFlow);
    final d = tester.renderObject<RenderDiagram>(
      find.byElementPredicate((e) => e.renderObject is RenderDiagram).first,
    );
    final view = tester.getRect(find.byType(DiagramView));
    // The cut halves no box.
    for (final box in d.nodeRects) {
      expect(
        box.top < view.height - 1 && box.bottom > view.height + 1,
        isFalse,
        reason: '$box across ${view.height}',
      );
    }
    expect(find.byKey(const ValueKey('fade below')), findsOneWidget);
    expect(find.byKey(const ValueKey('fade above')), findsNothing);
    await tester.drag(find.text('Raw text'), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fade above')), findsOneWidget);
    expect(find.byKey(const ValueKey('fade below')), findsNothing);
  });

  testWidgets('a title and a column head are typeset', (tester) async {
    final figure = plot(
      title: r'Where $\tanh$ saturates',
      lines: {r'$\tanh x$': tanh},
    );
    await _show(tester, figure);
    await tester.ensureVisible(find.text(showNumbers));
    await tester.pumpAndSettle();
    await tester.tap(find.text(showNumbers));
    await tester.pumpAndSettle();
    expect(find.textContaining(r'\tanh'), findsNothing);
    // Title, legend or end name, and the head of its column.
    expect(find.byType(MathView), findsAtLeastNWidgets(3));
  });

  testWidgets('Tab goes from the chart to its buttons, then on', (
    tester,
  ) async {
    final app = await mathController(tester);
    tester.view.physicalSize = const Size(720, 900);
    final after = FocusNode(debugLabel: 'after');
    final before = FocusNode(debugLabel: 'before');
    addTearDown(after.dispose);
    addTearDown(before.dispose);
    await tester.pumpWidget(
      figureApp(
        app: app,
        child: Column(
          children: [
            // Beside the card and level with its buttons, as a header or the
            // message box can be.
            TextButton(
              focusNode: before,
              onPressed: () {},
              child: const Text('before'),
            ),
            FigureCard(plot(), onAsk: () {}),
            TextButton(
              focusNode: after,
              onPressed: () {},
              child: const Text('after'),
            ),
          ],
        ),
      ),
    );
    before.requestFocus();
    await tester.pump();
    final seen = <String>[];
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!;
      final words = <String>[];
      void walk(Element e) {
        final w = e.widget;
        if (w is Text && w.data != null) words.add(w.data!);
        e.visitChildren(walk);
      }

      if (focused.debugLabel != 'plot') walk(focused.context! as Element);
      seen.add(focused.debugLabel == 'plot' ? 'plot' : words.join(' '));
    }
    expect(seen, ['plot', showNumbers, askAboutThis, 'after']);
  });

  // ------------------------------------------------------------ in the app

  testWidgets('a figure of the course needs no model, and stays on the page', (
    tester,
  ) async {
    final fake = MathStudio()
      ..stepFigures['L01.S02'] = [Card.diagram(figure: pipeline)];
    final h = await pumpApp(tester, studio: fake);
    await h.study(2);
    expect(find.byType(DiagramView), findsOneWidget);
    expect(find.text(showAsText), findsOneWidget);
    expect(find.text(askAboutThis), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ask about this names the figure on the next message', (
    tester,
  ) async {
    final fake = MathStudio()
      ..useModel()
      ..stepFigures['L01.S02'] = [Card.plot(figure: tanhPlot)];
    final h = await pumpApp(tester, studio: fake, size: laptop);
    await h.study(2);
    await tester.ensureVisible(find.text(askAboutThis));
    await h.settle();
    await h.tap(askAboutThis);
    expect(h.app.study!.figureAbout, tanhPlot.about);
    expect(h.app.study!.draft, isEmpty);
    await h.tapLabel('Remove');
    expect(h.app.study!.figureAbout, isNull);
  });

  testWidgets('a reply draws its figure whole, on the first frame', (
    tester,
  ) async {
    final h = await pumpApp(tester, studio: MathStudio(), size: laptop);
    await h.study(2);
    for (final card in [
      Card.plot(figure: tanhPlot),
      Card.diagram(figure: longFlow),
      Card.grid(figure: shapes),
    ]) {
      h.app.navigatorKey.currentState!.push(
        PageRouteBuilder<void>(
          transitionDuration: Duration.zero,
          pageBuilder: (context, _, _) => Scaffold(
            body: SingleChildScrollView(
              child: CardView(
                study: h.app.study,
                message: ThreadMessage(
                  msgId: 'M1',
                  at: '2027-01-01T10:00:00Z',
                  pageId: 'L01.S02',
                  role: MessageRole.teacher,
                  source: MessageSource.course,
                  textMd: '',
                  stopped: false,
                  cards: [card],
                  suggestions: const [],
                ),
                card: card,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      final first = tester.getSize(find.byType(FigureCard));
      await h.settle();
      expect(tester.getSize(find.byType(FigureCard)), first);
      expect(tester.takeException(), isNull);
      h.app.navigatorKey.currentState!.pop();
      await h.settle();
    }
  });

  // One sheet of every kind, light and dark.
  // flutter test --update-goldens test/figures_test.dart
  for (final brightness in Brightness.values) {
    testWidgets('golden: figures, ${brightness.name}', (tester) async {
      final app = await mathController(tester);
      tester.view.physicalSize = const Size(1080, 1290);
      Widget column(double width, List<Object> figures) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final figure in figures)
              Padding(
                padding: const EdgeInsets.all(8),
                child: FigureCard(figure, onAsk: () {}),
              ),
          ],
        ),
      );
      await tester.pumpWidget(
        figureApp(
          app: app,
          dark: brightness == Brightness.dark,
          size: const Size(1080, 1290),
          child: RepaintBoundary(
            key: const Key('sheet'),
            child: Builder(
              builder: (context) => ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    column(720, [tanhPlot, pipeline, shapes, tree]),
                    column(360, [longFlow]),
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
        matchesGoldenFile('goldens/figures_${brightness.name}.png'),
      );
    });
  }
}
