// Maths in the words the app draws (R33.1, UX §7.13).
import 'package:flutter/foundation.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/layout.dart';
import 'package:learning_studio/cards/card_frame.dart';
import 'package:learning_studio/lesson/panel_thread.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/quiz_question.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:learning_studio/widgets/controls.dart';
import 'package:learning_studio/widgets/markdown/markdown_view.dart';
import 'package:learning_studio/widgets/markdown/math_view.dart';
import 'package:learning_studio/widgets/markdown/maths.dart';
import 'package:learning_studio/widgets/markdown/parser.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'math_view_test.dart' show mustTypeset;

/// Finds maths as the core does, for the cases these tests write: code is set
/// aside, `$$` before `$`, a price is not maths.
class MathStudio extends FakeStudio {
  var parses = 0;

  static final _found = RegExp(
    r'(`[^`]*`)|(\\\$)|\$\$([\s\S]+?)\$\$'
    r'|(?<![A-Za-z0-9\\])\$(?=\S)([^$\n]*?[^\s\\$])\$(?!\d)',
  );

  @override
  MathText mathParse({required String source}) {
    parses++;
    final spans = <MathSpan>[];
    final text = source.replaceAllMapped(_found, (m) {
      if (m[1] != null) return m[1]!;
      if (m[2] != null) return r'$';
      final display = m[3] != null;
      final latex = (m[3] ?? m[4])!;
      spans.add(
        MathSpan(
          source: m[0]!,
          latex: latex,
          display: display,
          typeset: !latex.startsWith(r'\def'),
          copy: MathView.latex(latex, display: display),
          spoken: 'spoken $latex',
        ),
      );
      return String.fromCharCode(0xE000 + spans.length - 1);
    });
    return MathText(text: text, spans: spans);
  }

  @override
  String mathPlain({required String source}) =>
      source.replaceAllMapped(_found, (m) => m[1] ?? m[3] ?? m[4] ?? r'$');

  @override
  String mathSpeakable({required String source}) => source.replaceAllMapped(
    _found,
    (m) => m[1] ?? (m[2] != null ? r'$' : 'spoken ${m[3] ?? m[4]}'),
  );
}

/// [child] in the app's theme, with a studio that finds maths.
Future<MathStudio> _pump(
  WidgetTester tester,
  Widget child, {
  MathStudio? studio,
  double scale = 1,
  Brightness brightness = Brightness.light,
}) async {
  final found = studio ?? MathStudio();
  tester.view.physicalSize = phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = await _controller(tester, found);
  await tester.pumpWidget(
    AppScope(
      controller: controller,
      child: MaterialApp(
        theme: buildTheme(brightness),
        scaffoldMessengerKey: controller.messengerKey,
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: LayoutScope(
            info: LayoutInfo(
              size: phone,
              pointer: false,
              keys: false,
              textScale: scale,
              reduceMotion: true,
              readingStep: 2,
            ),
            child: app!,
          ),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: child,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return found;
}

AppController? _held;
Future<AppController> _controller(
  WidgetTester tester,
  MathStudio studio,
) async {
  if (_held?.studio == studio) return _held!;
  final h = await pumpApp(tester, studio: studio);
  await tester.pumpWidget(const SizedBox());
  return _held = h.app;
}

Finder get _drawn => find.byType(Math);

Finder _words(String text) => find.textContaining(text, findRichText: true);

void main() {
  test('an unfinished formula keeps its marks, and closed ones too', () {
    for (final kept in [
      r'So $x*y',
      r'So $$a * b',
      r'So \(a * b',
      r'Then $x^* + y$ here',
      r'$2x^*$ and $y_*$',
      r'A `$` then $a`b',
    ]) {
      expect(dropOpenMarks(kept), kept);
    }
    expect(dropOpenMarks(r'$x$ is *very'), r'$x$ is very');
    expect(dropOpenMarks('It costs \$5 and **more'), 'It costs \$5 and more');
  });

  testWidgets('a reply shows the source until the formula closes, and the '
      'text above does not move', (tester) async {
    final studio = await _pump(
      tester,
      MarkdownView(dropOpenMarks('Above.\n\nSo \$x^*')),
    );
    expect(_drawn, findsNothing);
    expect(_words(r'So $x^*'), findsOneWidget);
    final above = tester.getRect(_words('Above.'));
    await _pump(
      tester,
      MarkdownView(dropOpenMarks('Above.\n\nSo \$x^*\$')),
      studio: studio,
    );
    expect(_drawn, findsOneWidget);
    expect(tester.getRect(_words('Above.')), above);
  });

  testWidgets('a text is parsed once, and one without maths never', (
    tester,
  ) async {
    const plain = 'Row i holds ∂fᵢ/∂xⱼ and uᵀ·J.';
    final studio = await _pump(tester, const MarkdownView(plain));
    expect(studio.parses, 0);
    expect(_words(plain), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await _pump(
        tester,
        const MarkdownView(r'Take $a$.'),
        studio: studio,
        brightness: i.isEven ? Brightness.dark : Brightness.light,
      );
    }
    expect(studio.parses, 1);
  });

  testWidgets('paragraphs, headings, lists and quotes hold maths; a display '
      'formula has its own row', (tester) async {
    await _pump(
      tester,
      const MarkdownView(
        '## About \$x\$\n\nBefore \$\$a+b\$\$ after.\n\n- item \$y\$\n\n'
        '> quoted \$z\$\n\n`\$code\$` costs \\\$5 and \$\\def\\a{b}\$',
      ),
    );
    expect(_drawn, findsNWidgets(4));
    final row = find.byWidgetPredicate((w) => w is MathView && w.display);
    expect(row, findsOneWidget);
    expect(
      tester.getRect(row).top,
      greaterThanOrEqualTo(tester.getRect(_words('Before')).bottom),
    );
    expect(
      tester.getRect(_words('after.')).top,
      greaterThanOrEqualTo(tester.getRect(row).bottom),
    );
    expect(_words(r'$code$'), findsOneWidget);
    // Refused: as typed, in the code face.
    expect(_words(r'$\def\a{b}$'), findsOneWidget);
  });

  testWidgets('a table measures the formulas in its cells', (tester) async {
    await _pump(
      tester,
      const MarkdownView(
        '| f | derivative |\n|---|---|\n'
        '| \$\\dfrac{\\dfrac{a}{b}}{\\dfrac{c}{d}}\$ | \$x\$ |',
      ),
    );
    expect(tester.takeException(), isNull);
    final tall = find.byType(MathView).hitTestable().first;
    final cell = tester.getRect(
      find.ancestor(of: tall, matching: find.byType(Container)).first,
    );
    expect(cell.height, greaterThanOrEqualTo(tester.getRect(tall).height + 16));
  });

  testWidgets('a wide formula scrolls in its row on a phone; the page does '
      'not, in a line or alone, dark and at 200%', (tester) async {
    final wide = List.filled(14, r'\alpha x_{i}').join(' + ');
    for (final scale in [1.0, 2.0]) {
      await _pump(
        tester,
        MarkdownView('In a line \$$wide\$ and alone:\n\n\$\$$wide\$\$'),
        scale: scale,
        brightness: Brightness.dark,
      );
      expect(tester.takeException(), isNull);
      for (final formula in find.byType(MathView).evaluate()) {
        final box = formula.renderObject! as RenderBox;
        expect(box.size.width, lessThanOrEqualTo(phone.width - 32));
        final scrolls = find.descendant(
          of: find.byElementPredicate((e) => e == formula),
          matching: find.byType(Scrollable),
        );
        expect(
          tester.state<ScrollableState>(scrolls).position.maxScrollExtent,
          greaterThan(0),
        );
      }
    }
  });

  testWidgets('maths grows with the text size', (tester) async {
    await _pump(tester, const MarkdownView(r'A $x^2$'));
    final small = tester.getSize(_drawn);
    final scaled = tester.getRect(_drawn).height;
    await _pump(tester, const MarkdownView(r'A $x^2$'), scale: 2);
    expect(tester.getRect(_drawn).height, closeTo(scaled * 2, 2));
    expect(small, isNotNull);
  });

  testWidgets('a formula is one thing to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, const MarkdownView(r'So $x^2$.'));
    expect(find.bySemanticsLabel(RegExp(r'spoken x\^2')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a label shows the source without delimiters', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => Column(
          children: [
            const SectionTitle(r'Lesson on $x^2$'),
            AppButton(r'Start $y$', onPressed: () {}),
            LinkText(r'Open $z$', onTap: () {}),
            const CardFrame(name: 'Concept', title: r'Why $w$', children: []),
          ],
        ),
      ),
    );
    for (final label in ['Lesson on x^2', 'Start y', 'Open z']) {
      expect(_words(label), findsOneWidget);
    }
    // A card's title is a line of text, not a one-line label: typeset.
    final card = find.byType(CardFrame);
    expect(find.descendant(of: card, matching: _drawn), findsOneWidget);
    expect(_drawn, findsOneWidget);
  });

  testWidgets("a check's options and a card's text typeset", (tester) async {
    final studio = MathStudio();
    final h = await pumpApp(tester, studio: studio);
    await h.study(10);
    final study = h.app.study!;
    await tester.pumpWidget(
      AppScope(
        controller: h.app,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          builder: (context, app) => LayoutScope(
            info: const LayoutInfo(
              size: phone,
              pointer: false,
              keys: false,
              textScale: 1,
              reduceMotion: true,
              readingStep: 2,
            ),
            child: app!,
          ),
          home: Scaffold(
            body: ListView(
              children: [
                QuizQuestion(
                  study: study,
                  quiz: const QuizView(
                    quizId: 'q',
                    prompt: r'What is $f$?',
                    choices: [r'$x^2$', 'neither'],
                    attempts: 0,
                    followUp: false,
                  ),
                ),
                Clamped(r'Short $s$.', open: false, onMore: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_drawn, findsNWidgets(3));
    expect(find.bySemanticsLabel(RegExp(r'A, spoken x\^2')), findsOneWidget);
  });

  testWidgets('punctuation stays on the line of its formula', (tester) async {
    const source = r'We take the value $abcdefgh$, then $n$-th and **$y$**.';
    for (var width = 150.0; width <= 330; width += 6) {
      await _pump(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: const MarkdownView(source)),
        ),
      );
      expect(tester.takeException(), isNull);
      for (final tail in [',', '-th', '.']) {
        final mark = find.text(tail);
        expect(mark, findsOneWidget);
        final row = find.ancestor(of: mark, matching: find.byType(Row)).first;
        final formula = find.descendant(
          of: row,
          matching: find.byType(MathView),
        );
        // On the formula's own line, right after it.
        expect(
          tester.getRect(mark).left,
          closeTo(tester.getRect(formula).right, .5),
        );
      }
    }
    // Not drawn a second time as words.
    expect(_words(', then'), findsNothing);
  });

  testWidgets("a reply is copied with each formula between dollar signs, and "
      "the learner's own words typeset", (tester) async {
    final studio = await _pump(
      tester,
      Builder(
        builder: (context) => Column(
          children: [
            const LearnerBubble(r'Is $x^2$ right?'),
            Text(copyText(context, r'Yes: $$a+b$$ and `$c$` for $5.')),
          ],
        ),
      ),
    );
    expect(studio.parses, greaterThan(0));
    expect(_drawn, findsOneWidget);
    expect(find.text(r'Yes: $$a+b$$ and `$c$` for $5.'), findsOneWidget);
  });

  testWidgets('golden: every row of the must-typeset list', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(720, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: LayoutScope(
          info: const LayoutInfo(
            size: Size(720, 860),
            pointer: false,
            keys: false,
            textScale: 1,
            reduceMotion: true,
            readingStep: 2,
          ),
          child: Scaffold(
            body: RepaintBoundary(
              key: const Key('sheet'),
              child: ColoredBox(
                color: const Color(0xFFFFFFFF),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final MapEntry(:key, :value)
                          in mustTypeset.entries) ...[
                        Text(key, style: const TextStyle(fontSize: 12)),
                        Wrap(
                          spacing: 24,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final source in value)
                              MathView(source, display: false),
                          ],
                        ),
                        const SizedBox(height: 12),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(r'\'), findsNothing);
    await expectLater(
      find.byKey(const Key('sheet')),
      matchesGoldenFile('goldens/math_must_typeset.png'),
    );
    debugDefaultTargetPlatformOverride = null;
  });
}
