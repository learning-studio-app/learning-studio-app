import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/layout.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:learning_studio/widgets/markdown/code_block.dart';
import 'package:learning_studio/widgets/markdown/markdown_view.dart';
import 'package:learning_studio/widgets/markdown/parser.dart';
import 'package:material_ui/material_ui.dart';

/// Code points a TrueType font maps (cmap formats 4 and 12).
Set<int> coverage(String path) {
  final data = ByteData.sublistView(File(path).readAsBytesSync());
  final tables = data.getUint16(4);
  var cmap = 0;
  for (var i = 0; i < tables; i++) {
    final record = 12 + i * 16;
    if (data.getUint32(record) == 0x636d6170) cmap = data.getUint32(record + 8);
  }
  final result = <int>{};
  for (var i = 0; i < data.getUint16(cmap + 2); i++) {
    final table = cmap + data.getUint32(cmap + 8 + i * 8);
    final format = data.getUint16(table);
    if (format == 12) {
      for (var g = 0; g < data.getUint32(table + 12); g++) {
        final group = table + 16 + g * 12;
        for (
          var c = data.getUint32(group);
          c <= data.getUint32(group + 4);
          c++
        ) {
          result.add(c);
        }
      }
    } else if (format == 4) {
      final segments = data.getUint16(table + 6) ~/ 2;
      for (var s = 0; s < segments; s++) {
        final end = data.getUint16(table + 14 + s * 2);
        final start = data.getUint16(table + 16 + segments * 2 + s * 2);
        if (start == 0xffff) continue;
        for (var c = start; c <= end; c++) {
          result.add(c);
        }
      }
    }
  }
  return result;
}

Widget frame(Widget child, {double width = 360}) => MaterialApp(
  theme: buildTheme(Brightness.light),
  builder: (context, app) => LayoutScope(
    info: LayoutInfo(
      size: Size(width, 780),
      pointer: false,
      keys: false,
      textScale: 1,
      reduceMotion: false,
      readingStep: 2,
    ),
    child: app!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      child: SizedBox(width: width, child: child),
    ),
  ),
);

Future<int> ink(WidgetTester tester, FontWeight weight, String family) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: const Color(0xFFFFFFFF),
            child: Text(
              'Jacobian matrix',
              style: weighted(
                TextStyle(
                  fontFamily: family,
                  fontSize: 32,
                  color: const Color(0xFF000000),
                ),
                weight,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  var dark = 0;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    for (var i = 0; i < bytes.lengthInBytes; i += 4) {
      dark += 255 - bytes.getUint8(i);
    }
  });
  return dark;
}

void main() {
  test('R5.2: every character of the course has a glyph', () {
    final points = [
      for (final line in File(
        'test/fixtures/course_codepoints.txt',
      ).readAsLinesSync())
        int.parse(line, radix: 16),
    ];
    expect(points.length, greaterThan(100));
    final serif = coverage('assets/fonts/NotoSerif.ttf');
    final math = coverage('assets/fonts/STIXTwoMath-Regular.ttf');
    final mono = coverage('assets/fonts/JuliaMono-Regular.ttf');
    final sans = coverage('assets/fonts/IBMPlexSans.ttf');
    for (final (name, chain) in [
      ('reading', [serif, math, mono]),
      ('ui', [sans, serif, math, mono]),
      ('code', [mono, math]),
    ]) {
      expect(
        [
          for (final p in points)
            if (!chain.any((f) => f.contains(p))) p.toRadixString(16),
        ],
        isEmpty,
        reason: name,
      );
    }
    // The marks the app draws itself.
    for (final mark in '✓✕○●◆◇◈▸▍✎↪→↗−…·–'.runes) {
      expect(
        [sans, serif, math, mono].any((f) => f.contains(mark)),
        isTrue,
        reason: String.fromCharCode(mark),
      );
    }
  });

  for (final family in [serifFamily, uiFamily, monoFamily]) {
    testWidgets('bold is really bold in $family', (tester) async {
      final regular = await ink(tester, FontWeight.w400, family);
      final bold = await ink(tester, FontWeight.w700, family);
      expect(bold, greaterThan(regular * 1.15));
    });
  }

  group('R5.1 markdown', () {
    test('blocks', () {
      final blocks = parseMarkdown(
        '## Title\n\nOne\ntwo\n\n- a\n- b\n\n1. x\n2. y\n\n'
        '```python\nx = 1\n```\n\n| a | b |\n|---|---|\n| `p|q` | 2 |\n'
        '<b>literal</b> [no](link)',
      );
      expect(blocks.map((b) => b.runtimeType), [
        MdHeading,
        MdParagraph,
        MdList,
        MdList,
        MdCode,
        MdTable,
        MdParagraph,
      ]);
      expect((blocks[1] as MdParagraph).text, 'One\ntwo');
      expect((blocks[5] as MdTable).rows.single, ['`p|q`', '2']);
      expect((blocks[6] as MdParagraph).text, '<b>literal</b> [no](link)');
    });

    test('inline', () {
      final spans = parseInline('**a `b`** and *c*, 2 * 3 * 4, `x*y`');
      expect(
        [for (final s in spans) (s.text, s.bold, s.italic, s.code)],
        [
          ('a ', true, false, false),
          ('b', true, false, true),
          (' and ', false, false, false),
          ('c', false, true, false),
          (', 2 * 3 * 4, ', false, false, false),
          ('x*y', false, false, true),
        ],
      );
    });

    testWidgets('a 7-column table and a 108-character line fit 360', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final line = 'x = ${'a' * 104}';
      final row = '| ${List.filled(7, 'a longer cell').join(' | ')} |';
      await tester.pumpWidget(
        frame(
          MarkdownView(
            '$row\n|${'---|' * 7}\n$row\n\n```python\n$line\n```',
            inset: 16,
            bleed: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Open table viewer'), findsOneWidget);
      expect(find.bySemanticsLabel('Open code viewer'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('^Code, Python, 1 line')),
        findsOneWidget,
      );

      await tester.tap(find.bySemanticsLabel('Wrap lines'));
      await tester.pumpAndSettle();
      expect(find.textContaining('↪', findRichText: true), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Open table viewer'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Table'), findsOneWidget);
    });

    testWidgets('copy puts the source on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.pumpWidget(
        frame(const CodeBlock(code: 'print(1)', language: 'python')),
      );
      await tester.tap(find.bySemanticsLabel('Copy code'));
      await tester.pumpAndSettle();
      expect(copied, 'print(1)');
    });
  });
}
