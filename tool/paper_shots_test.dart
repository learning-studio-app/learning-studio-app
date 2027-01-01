// Renders the paper reader's states to build/shots for visual review:
// flutter test tool/paper_shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import '../test/fake/fake_studio.dart';
import '../test/flutter_test_config.dart';
import '../test/helpers.dart';
import '../test/papers_helpers.dart';

Future<void> _shot(Harness h, String name) async {
  await h.tester.runAsync(() async {
    final view = h.tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final image = await layer.toImage(view.paintBounds);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/shots/paper_$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<void> _select(Harness h) async {
  final viewer = h.tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
  await h.tester.runAsync(() => viewer.textSelectionDelegate.selectAllText());
  await h.pumpPdf(() => h.pdf.selection != null);
}

/// A short selection: the first fragments of the page.
Future<void> _pinSome(Harness h) async {
  final studio = h.studio;
  await studio.pinPassage(
    paperId: 'arxiv-1706.03762',
    page: 1,
    quote:
        'We drop the same marble many times and it always lands in the '
        'same cup, which the later sections explain.',
    rects: const [PageRect(left: .12, top: .3, width: .3, height: .016)],
  );
  await studio.pinPassage(
    paperId: 'arxiv-1706.03762',
    page: 2,
    quote: '',
    rects: const [],
  );
  await h.app.paper!.reload();
  await h.pumpPdf();
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  EditableText.debugDeterministicCursor = true;
  await loadAppFonts();
  setUpAll(startPdfium);

  const used = [PaperUse(seriesId: 's', lectureId: 'L01', stepNumber: 15)];

  for (final (name, size, scale) in [
    ('laptop', laptop, 1.0),
    ('landscape', const Size(1180, 820), 1.0),
    ('portrait', tablet, 1.0),
    ('phone', phone, 1.0),
    ('phone200', phone, 2.0),
    ('phonelandscape', const Size(780, 360), 1.0),
  ]) {
    testWidgets('shots $name', (tester) async {
      final studio = FakeStudio()..addTestPaper(usedIn: used);
      final h = await pumpApp(
        tester,
        size: size,
        studio: studio,
        textScale: scale,
      );
      await h.read();
      await _pinSome(h);
      await _shot(h, name);
      await _select(h);
      await _shot(h, '${name}_selected');
      h.pdf.clearSelection();
      await h.pumpPdf(() => h.pdf.selection == null);
      h.app.paper!.toggleText();
      await h.pumpPdf();
      await _shot(h, '${name}_text');
      h.app.paper!.toggleText();
      h.app.paper!.openFind();
      await h.pumpPdf();
      await tester.enterText(find.byType(TextField), 'marble');
      await h.pumpPdf(() => h.pdf.matchIndex != null);
      await _shot(h, '${name}_find');
      h.app.paper!.closeFind();
      await h.pumpPdf();
      await tester.tap(
        name.startsWith('phone') && name != 'phonelandscape'
            ? find.byTooltip('Paper menu')
            : find.bySemanticsLabel('Contents').first,
      );
      await h.pumpPdf();
      if (name.startsWith('phone') && name != 'phonelandscape') {
        await _shot(h, '${name}_menu');
        await tester.tap(find.text('Contents').last);
        await h.pumpPdf();
      }
      await _shot(h, '${name}_contents');
    });
  }

  testWidgets('shots dark', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final studio = FakeStudio()..addTestPaper();
    final h = await pumpApp(tester, size: laptop, studio: studio);
    await h.read();
    await _pinSome(h);
    await _select(h);
    await _shot(h, 'laptop_dark');
  });

  testWidgets('shots states', (tester) async {
    for (final (name, size) in [('phone', phone), ('laptop', laptop)]) {
      final studio = FakeStudio()
        ..addTestPaper(status: ReadingStatus.reading)
        ..addTestPaper(
          paperId: 'arxiv-2106.09685',
          title: 'LoRA: Low-Rank Adaptation of Large Language Models',
          withPdf: false,
        );
      final h = await pumpApp(tester, size: size, studio: studio);
      h.app.push(Screen.library);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add a paper'));
      await tester.pumpAndSettle();
      await _shot(h, '${name}_library');
      await h.tap('Add a paper');
      await _shot(h, '${name}_add');
      studio.paperRecords.remove('arxiv-1706.03762');
      studio.addPdfProblem = const PaperProblem(
        kind: PaperProblemKind.refused,
        host: 'openreview.net',
        status: 403,
      );
      await tester.enterText(find.byType(TextField), '2301.00001');
      await tester.tap(find.text('Add'));
      await h.pumpPdf();
      await _shot(h, '${name}_refusal');
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      h.app.openPaper('arxiv-2106.09685');
      await tester.pumpAndSettle();
      await _shot(h, '${name}_nopdf');
      h.app.back();
      studio.pdfFixture = 'test/fixtures/papers/image_only.pdf';
      studio.addTestPaper(paperId: 'paper-scan-abcdef', title: 'A scanned one');
      await h.read('paper-scan-abcdef');
      await h.pumpPdf(() => h.app.paper!.scanned);
      await _shot(h, '${name}_scanned');
      h.app.back();
      await h.pumpPdf();
      await tester.pumpWidget(const SizedBox());
    }
  });
}
