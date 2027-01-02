import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/layout.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:learning_studio/widgets/markdown/math_view.dart';
import 'package:material_ui/material_ui.dart';

/// R33.1 "must typeset", a row of the list per entry.
const mustTypeset = {
  'scripts': [r'x^{2}_{i}'],
  'fractions': [
    r'\frac{a}{b}',
    r'\dfrac{a}{b}',
    r'\tfrac{a}{b}',
    r'\binom{n}{k}',
  ],
  'roots': [r'\sqrt{x}', r'\sqrt[3]{x}'],
  'operators': [
    r'\sum_{i=1}^{n} x \prod_{i}^{n} y \int_a^b f \lim_{x\to0} g',
    r'\max_x \min_x \arg\max_x',
    r'\log x \ln x \exp x \sin x \cos x \tan x \tanh x',
  ],
  'operatorname': [r'\operatorname{softmax}(z)', r'\operatorname*{argmax}_x'],
  'symbols': [r'\partial \nabla \infty \top \ell'],
  'greek': [
    r'\alpha\beta\gamma\delta\epsilon\zeta\eta\theta\iota\kappa\lambda\mu',
    r'\nu\xi\pi\rho\sigma\tau\upsilon\phi\chi\psi\omega\varepsilon\varphi',
    r'\Gamma\Delta\Theta\Lambda\Xi\Pi\Sigma\Upsilon\Phi\Psi\Omega',
  ],
  'relations': [
    r'\cdot \times \pm \le \leq \ge \geq \neq \approx \equiv',
    r'\propto \sim \in \notin \subset \subseteq \cup \cap',
    r'\to \rightarrow \leftarrow \Rightarrow \Leftrightarrow \mapsto',
    r'\forall \exists \mid',
  ],
  'delimiters': [
    r'\left( x \right) \left[ x \right] \left\{ x \right\}',
    r'\left| x \right| \left\| x \right\| \left\langle x \right\rangle',
    r'\left. x \right|',
  ],
  'fonts': [
    r'\mathbb{R} \mathbf{x} \mathcal{L} \mathrm{d} \mathit{a}',
    r'\boldsymbol{\theta} \text{if }x',
  ],
  'accents': [
    r'\hat{y} \bar{x} \tilde{x} \vec{x} \dot{x} \overline{AB}',
    r'\underbrace{a+b}_{n} \overbrace{a+b}^{n}',
  ],
  'dots and spacing': [
    r'a \ldots b \cdots c \dots',
    r'a\,b\;c\!d\quad e\qquad f',
  ],
  'matrices': [
    r'\begin{matrix}a&b\\c&d\end{matrix}',
    r'\begin{pmatrix}a&b\\c&d\end{pmatrix}',
    r'\begin{bmatrix}a&b\\c&d\end{bmatrix}',
    r'\begin{vmatrix}a&b\\c&d\end{vmatrix}',
  ],
  'cases and lines': [
    r'\begin{cases}1 & x>0\\0 & \text{otherwise}\end{cases}',
    r'\begin{aligned}a&=b\\&=c\end{aligned}',
    r'\begin{gathered}a=\frac{1}{2}\\c=d\\\end{gathered}',
  ],
};

Future<void> pump(
  WidgetTester tester,
  Widget child, {
  double width = 360,
  double scale = 1,
  Brightness brightness = Brightness.light,
}) => tester.pumpWidget(
  MaterialApp(
    theme: buildTheme(brightness),
    builder: (context, app) => LayoutScope(
      info: const LayoutInfo(
        size: Size(360, 780),
        pointer: false,
        keys: false,
        textScale: 1,
        reduceMotion: false,
        readingStep: 2,
      ),
      child: app!,
    ),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  ),
);

Finder get drawn => find.byType(Math);

const base = TextStyle(fontSize: 16, color: Color(0xFF000000));

Widget paragraph(List<InlineSpan> spans) => SelectionArea(
  child: Text.rich(TextSpan(style: base, children: spans)),
);

void main() {
  for (final MapEntry(key: row, value: formulas) in mustTypeset.entries) {
    testWidgets('typesets $row', (tester) async {
      for (final source in formulas) {
        for (final display in [false, true]) {
          await pump(tester, MathView(source, display: display));
          await tester.pump();
          expect(tester.takeException(), isNull, reason: source);
          expect(drawn, findsOneWidget, reason: source);
          expect(find.textContaining(r'$'), findsNothing, reason: source);
        }
      }
    });
  }

  testWidgets('what cannot be drawn shows as typed, in the code face', (
    tester,
  ) async {
    for (final source in [
      r'\frac{a}{',
      r'\foo{x}',
      r'\href{https://example.com}{x}',
      r'\url{https://example.com}',
      r'\includegraphics{/etc/passwd}',
      r'\input{/etc/passwd}',
      r'\def\a{\a\a}\a',
      r'\htmlClass{a}{x}',
    ]) {
      await pump(tester, MathView(source, asTyped: '\\($source\\)'));
      expect(tester.takeException(), isNull, reason: source);
      expect(drawn, findsNothing, reason: source);
      final text = tester.widget<Text>(find.text('\\($source\\)'));
      expect(text.style!.fontFamily, monoFamily);
    }
  });

  testWidgets('fifty levels of braces draw', (tester) async {
    await pump(tester, MathView('${'{' * 50}x${'}' * 50}'));
    expect(tester.takeException(), isNull);
    expect(drawn, findsOneWidget);
  });

  test('gathered and numbered environments are said another way', () {
    expect(forDrawing(r'x^2'), r'x^2');
    expect(
      forDrawing(r'\begin{gathered}a\\b\\\end{gathered}'),
      r'\begin{array}{c}\displaystyle a\\\displaystyle b\\\end{array}',
    );
    // A matrix inside keeps its own rows.
    expect(
      forDrawing(r'\begin{gather}\begin{matrix}a\\b\end{matrix}\end{gather}'),
      r'\begin{array}{c}\displaystyle \begin{matrix}a\\b\end{matrix}\end{array}',
    );
    expect(
      forDrawing(r'\begin{equation}\begin{align*}a\end{align*}\end{equation}'),
      r'\begin{aligned}a\end{aligned}',
    );
  });

  testWidgets('grows with the text size, once, in a line and alone', (
    tester,
  ) async {
    Future<Size> alone(double scale) async {
      await pump(tester, const MathView('x+y', style: base), scale: scale);
      return tester.getSize(drawn);
    }

    Future<double> inLine(double scale) async {
      await pump(
        tester,
        paragraph([MathView.span('x+y', style: base)]),
        scale: scale,
      );
      await tester.pump();
      return tester.getRect(drawn).width;
    }

    final one = await alone(1);
    expect((await alone(2)).width, closeTo(one.width * 2, 1));
    final line = await inLine(1);
    expect(line, closeTo(one.width, 1));
    expect(await inLine(2), closeTo(line * 2, 1));
  });

  testWidgets('a reply that grows does not draw its formulas again', (
    tester,
  ) async {
    Widget reply(String tail) => paragraph([
      const TextSpan(text: 'Let '),
      MathView.span(r'x^2', style: base),
      TextSpan(text: tail),
    ]);
    await pump(tester, reply(' be'));
    final first = tester.widget<Math>(drawn);
    await pump(tester, reply(' be the square'));
    expect(identical(tester.widget<Math>(drawn), first), isTrue);
  });

  testWidgets('takes the text colour of the theme', (tester) async {
    for (final brightness in Brightness.values) {
      await pump(tester, const MathView('x'), brightness: brightness);
      await tester.pumpAndSettle();
      final glyph = tester.widget<RichText>(
        find.descendant(of: drawn, matching: find.byType(RichText)),
      );
      final colors = brightness == Brightness.light
          ? AppColors.light
          : AppColors.dark;
      expect(glyph.text.style!.color, colors.ink);
    }
  });

  testWidgets('inline sits on the baseline of its words', (tester) async {
    Future<(double, double)> place(String source) async {
      await pump(
        tester,
        paragraph([
          const TextSpan(text: 'Let '),
          MathView.span(source, style: base),
        ]),
      );
      await tester.pump();
      // The same words alone, in the paragraph's own style, say where the
      // baseline is within their box; the box moves down when the formula
      // rises above them.
      final text = tester.renderObject<RenderParagraph>(
        find.byType(RichText).first,
      );
      const word = TextSelection(baseOffset: 0, extentOffset: 3);
      final words = TextPainter(
        text: TextSpan(
          text: 'Let ',
          style: (text.text as TextSpan).style!.merge(base),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final rise =
          words.computeLineMetrics().single.baseline -
          words.getBoxesForSelection(word).first.top;
      words.dispose();
      final baseline = text.getBoxesForSelection(word).first.top + rise;
      final box = tester.getRect(drawn);
      final top = tester.getTopLeft(find.byType(RichText).first).dy;
      return (box.top - top - baseline, box.bottom - top - baseline);
    }

    // No descender: the foot rests on the baseline.
    expect((await place('x')).$2, closeTo(0, 1));
    // A descender and a fraction go below it.
    expect((await place('y')).$2, greaterThan(2));
    expect((await place(r'\frac{a}{b}')).$2, greaterThan(4));
  });

  testWidgets('sits in a table, a dialog and intrinsic sizes', (tester) async {
    for (final source in [r'\overbrace{a+b}^{n}', r'\sqrt{\frac{a}{b}}']) {
      await pump(
        tester,
        Column(
          children: [
            IntrinsicWidth(child: MathView(source, display: true)),
            IntrinsicHeight(
              child: paragraph([MathView.span(source, style: base)]),
            ),
            Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                TableRow(
                  children: [
                    const Text('a', style: base),
                    paragraph([MathView.span(source, style: base)]),
                  ],
                ),
              ],
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull, reason: source);
      // Asked again once laid out, the intrinsic width is the drawing's own.
      final drawing = tester.getSize(drawn.first);
      expect(
        tester.getSize(find.byType(IntrinsicWidth)).width,
        closeTo(drawing.width, 5),
        reason: source,
      );
    }
  });

  testWidgets('a wide display formula scrolls in its own row', (tester) async {
    final wide = List.filled(30, 'a_1').join('+');
    await pump(tester, MathView(wide, display: true));
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    final row = tester.getSize(find.byType(Scrollable));
    expect(row.width, lessThanOrEqualTo(360));
    expect(tester.getSize(drawn).width, greaterThan(360));
    // The cut edge fades, and the keys scroll it.
    expect(find.byType(ShaderMask), findsOneWidget);
    final left = tester.getRect(drawn).left;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(tester.getRect(drawn).left, lessThan(left));
  });

  testWidgets('a short one is centred and is no keyboard stop', (tester) async {
    await pump(tester, const MathView('x', display: true));
    await tester.pump();
    expect(tester.getCenter(drawn).dx, closeTo(180, 1));
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('an inline formula wider than the line gets a row and scrolls', (
    tester,
  ) async {
    final wide = List.filled(30, 'a_1').join('+');
    await pump(
      tester,
      paragraph([
        const TextSpan(text: 'Here: '),
        MathView.span(wide, style: base),
        const TextSpan(text: ' done.'),
      ]),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final row = tester.getRect(find.byType(Scrollable));
    expect(row.width, lessThanOrEqualTo(360));
    // Below the words before it.
    expect(row.top, greaterThan(15));
  });

  testWidgets('is one thing to a screen reader', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, const MathView('x^2', spoken: 'x squared'));
    expect(
      tester.getSemantics(find.byType(MathView)),
      isSemantics(label: 'x squared', hint: 'maths'),
    );
    expect(find.semantics.byLabel('x'), findsNothing);
    handle.dispose();
  });

  Future<List<String?>> clipboard(WidgetTester tester) async {
    final copied = <String?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    return copied;
  }

  testWidgets('copies as LaTeX or as words from its menu', (tester) async {
    final copied = await clipboard(tester);
    await pump(
      tester,
      const SelectionArea(
        child: MathView('x^2', display: true, spoken: 'x squared'),
      ),
    );
    await tester.longPress(drawn);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy as LaTeX'));
    await tester.pumpAndSettle();
    await tester.tap(drawn, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy as text'));
    await tester.pumpAndSettle();
    expect(copied, [r'$$x^2$$', 'x squared']);
  });

  testWidgets('a selection across a formula copies its source', (tester) async {
    final copied = await clipboard(tester);
    await pump(
      tester,
      paragraph([
        const TextSpan(text: 'Let '),
        MathView.span(r'x^2', style: base),
        const TextSpan(text: ' be '),
        MathView.span(r'\frac{a}{b}', style: base),
        const TextSpan(text: ' then.'),
      ]),
    );
    await tester.pump();
    final box = tester.getRect(find.byType(RichText).first);
    final mouse = await tester.startGesture(
      box.centerLeft + const Offset(1, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await mouse.moveTo(box.centerRight + const Offset(20, 0));
    await tester.pump();
    await mouse.up();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(copied, [r'Let $x^2$ be $\frac{a}{b}$ then.']);
  });

  testWidgets('select all takes words and formulas in order', (tester) async {
    final copied = await clipboard(tester);
    await pump(
      tester,
      SelectionArea(
        child: Column(
          children: [
            const Text('Before', style: base),
            const MathView('E=mc^2', display: true),
            const Text('After', style: base),
          ],
        ),
      ),
    );
    await tester.pump();
    // A selection area takes keys once it has been clicked.
    await tester.tap(find.text('Before'), kind: PointerDeviceKind.mouse);
    await tester.pump();
    tester
        .state<SelectableRegionState>(find.byType(SelectableRegion))
        .selectAll(SelectionChangedCause.keyboard);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(copied, [r'Before$$E=mc^2$$After']);
  });
}
