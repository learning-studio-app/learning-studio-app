// The learner's own material in a lesson (R32, UX §7.12), and the small wishes
// that came with it.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/papers/paper_panel.dart';
import 'package:learning_studio/material/material_copy.dart';
import 'package:learning_studio/papers/page_text.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/format.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'papers_helpers.dart';

Future<String> _png(WidgetTester tester, String name) async {
  final path = '${Directory.systemTemp.createTempSync().path}/$name';
  await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(const Color(0xFF88AACC), BlendMode.src);
    final image = await recorder.endRecording().toImage(400, 300);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path).writeAsBytes(data!.buffer.asUint8List());
  });
  return path;
}

extension on Harness {
  Future<void> press(Finder f) async {
    await tester.ensureVisible(f.first);
    await tester.pump();
    await tester.tap(f.first);
    await pumpPdf();
  }

  Future<void> addFile() async {
    await press(find.bySemanticsLabel('Lesson menu'));
    await press(find.text('Add your own material'));
    await press(find.text('A file'));
  }
}

void main() {
  setUpAll(startPdfium);

  test('a small file is sized in KB, and a heading is a paragraph of its own', () {
    expect(megabytes(6000), '6 KB');
    expect(megabytes(2200000), '2.2 MB');
    final page = PageText.fromRaw(
      1,
      'Marbles on a Balance\r\nAbstract\r\n'
      'We weigh marbles on a two pan balance and sort them by their mass.\r\n'
      'The number of weighings grows as n log n for n marbles in the bag.\r\n'
      '1 Introduction\r\n'
      'A balance compares two marbles and says which one is the heavier one.\r\n',
    );
    expect(page.paragraphs, [
      'Marbles on a Balance',
      'Abstract',
      'We weigh marbles on a two pan balance and sort them by their mass. '
          'The number of weighings grows as n log n for n marbles in the bag.',
      '1 Introduction',
      'A balance compares two marbles and says which one is the heavier one.',
    ]);
  });

  testWidgets('slides are told to be exported, and nothing is kept', (
    tester,
  ) async {
    final files = FakeFiles()..material = await _png(tester, 'talk.pptx');
    final h = await pumpApp(tester, size: laptop, files: files);
    await h.study(1);
    final before = h.studio.paperRecords.length;
    await h.addFile();
    expect(find.text(slidesLine), findsOneWidget);
    await h.press(find.text('Close'));
    expect(h.studio.paperRecords.length, before);
    expect(h.app.route.screen, Screen.study);
  });

  testWidgets('a photo is cropped, marked, noted and found again on its step', (
    tester,
  ) async {
    final files = FakeFiles()
      ..phone = true
      ..photo = await _png(tester, 'board.png');
    final h = await pumpApp(tester, size: laptop, files: files);
    await h.study(1);
    await h.press(find.bySemanticsLabel('Lesson menu'));
    await h.press(find.text('Add your own material'));
    expect(find.text('Take a photo'), findsOneWidget);
    await h.press(find.text('Take a photo'));
    await h.pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    expect(find.text('Retake'), findsOneWidget);
    await h.press(find.text('Use this'));
    await h.pumpPdf(() => h.app.route.screen == Screen.paper);
    await h.pumpPdf(
      () => find.byKey(const ValueKey('picture stage')).evaluate().isNotEmpty,
    );
    expect(find.text('For step 1 of L01'), findsOneWidget);
    final paper = h.app.paper!;

    // A mark from the keyboard.
    await h.press(find.byKey(const ValueKey('picture stage')));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await h.pumpPdf(() => paper.marks.isNotEmpty);
    expect(find.text('Mark 1'), findsOneWidget);

    await h.press(find.text('Add a note'));
    await tester.enterText(find.byType(TextField).last, 'the chain rule step');
    await h.pumpPdf();
    await h.press(find.text('Save'));
    await h.pumpPdf(() => paper.marks.single.note != null);
    expect(h.studio.noteList.single.area, isNotNull);

    await h.press(find.text('Back to the lesson'));
    expect(h.app.route.screen, Screen.study);
    await h.pumpPdf(() => find.text('Your material · 1').evaluate().isNotEmpty);

    // The list, and deleting what is in it, the note named first.
    await h.press(find.text('Your material · 1'));
    expect(find.textContaining('mark'), findsWidgets);
    await h.press(find.bySemanticsLabel(RegExp('Actions for')));
    await h.press(find.text('Delete the material'));
    expect(find.textContaining('• the chain rule step'), findsOneWidget);
    await h.press(find.text('Delete'));
    expect(h.studio.calls, contains('deleteMaterial ${paper.paperId}'));
    await h.press(find.text('Close'));
    expect(find.textContaining('Your material ·'), findsNothing);
  });

  testWidgets('with a model, a picture says it cannot be looked at, and a '
      'typed mark is what is asked about', (tester) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    final h = await pumpApp(
      tester,
      size: laptop,
      studio: FakeStudio()..useModel(),
      files: files,
    );
    await h.study(1);
    await h.addFile();
    await h.pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    await h.press(find.text('Use this'));
    await h.pumpPdf(
      () => find.byKey(const ValueKey('picture stage')).evaluate().isNotEmpty,
    );
    final paper = h.app.paper!;
    await paper.addMark(
      paper.marks.isEmpty
          ? const PageRect(left: .1, top: .1, width: .3, height: .2)
          : paper.marks.first.rect,
    );
    paper.chat.openAsk();
    await h.pumpPdf();
    expect(find.text(cantLookLine), findsOneWidget);
    await h.app.studio.savePaperNote(
      paperId: paper.paperId,
      title: '',
      bodyMd: 'y = f(g(x))',
      page: 1,
      area: paper.marks.single.rect,
    );
    await h.app.refresh();
    await h.pumpPdf(() => paper.marks.single.note != null);
    await h.press(find.text('Ask about this'));
    expect(find.text('About: the part you marked, 1'), findsOneWidget);
    expect(find.text(typedFromPicture), findsOneWidget);
    expect(find.text(cantLookLine), findsNothing);
    await h.leave();
  });

  testWidgets('a picture that cannot be looked at: type, take off, no chips, '
      'and the mark stays above the sheet', (tester) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    final h = await pumpApp(
      tester,
      size: phone,
      studio: FakeStudio()..useModel(),
      files: files,
    );
    await h.study(1);
    await h.addFile();
    await h.pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    await h.press(find.text('Use this'));
    await h.pumpPdf(
      () => find.byKey(const ValueKey('picture stage')).evaluate().isNotEmpty,
    );
    final paper = h.app.paper!;
    // Near the foot, where the sheet would stand.
    await paper.addMark(
      const PageRect(left: .1, top: .75, width: .5, height: .2),
    );
    await h.pumpPdf();
    final mark = find.byKey(ValueKey('mark ${paper.marks.single.id}'));
    await tester.tap(mark);
    await h.pumpPdf();
    await h.press(find.text('Ask about this'));
    await h.pumpPdf();

    expect(find.text('About: the part you marked, 1'), findsOneWidget);
    expect(find.text(cantLookLine), findsOneWidget);
    for (final chip in ['Explain this', 'Derive it', 'Quiz me']) {
      expect(find.text(chip), findsNothing);
    }
    final sheet = find.byType(PaperPanel);
    expect(
      tester.getRect(mark).bottom,
      lessThanOrEqualTo(tester.getRect(sheet).top),
    );

    await h.press(find.text('Type what it says'));
    await tester.enterText(find.byType(TextField).last, 'y = f(g(x))');
    await h.pumpPdf();
    await h.press(find.text('Save'));
    await h.pumpPdf(() => find.text(typedFromPicture).evaluate().isNotEmpty);
    expect(paper.chat.attached?.text, 'y = f(g(x))');

    await h.press(find.bySemanticsLabel('Remove passage'));
    expect(paper.chat.attached, isNull);
    await h.leave();
  });

  testWidgets('a mark keeps its number when the picture is turned', (
    tester,
  ) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    final h = await pumpApp(tester, size: laptop, files: files);
    await h.study(1);
    await h.addFile();
    await h.pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    await h.press(find.text('Use this'));
    await h.pumpPdf(
      () => find.byKey(const ValueKey('picture stage')).evaluate().isNotEmpty,
    );
    final paper = h.app.paper!;
    for (final top in [.1, .6]) {
      await paper.addMark(PageRect(left: .1, top: top, width: .3, height: .2));
    }
    await h.pumpPdf();
    Map<String, int> numbers() => {
      for (final m in paper.marks) m.id: paper.numberOf(m),
    };
    final before = numbers();
    expect(before.values, [1, 2]);
    await paper.turnPicture();
    await paper.turnPicture();
    await h.pumpPdf();
    expect(numbers(), before);
    await tester.tap(find.byKey(ValueKey('mark ${before.keys.first}')));
    await h.pumpPdf();
    expect(find.text('Mark 1'), findsOneWidget);
    await h.leave();
  });

  testWidgets('lesson details and the Library list the material', (
    tester,
  ) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    final h = await pumpApp(tester, size: laptop, files: files);
    await h.study(1);
    await h.addFile();
    await h.pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    await h.press(find.text('Use this'));
    await h.pumpPdf(() => h.app.route.screen == Screen.paper);
    h.app.back();
    h.app.push(Screen.lecture, 'L01');
    await h.pumpPdf(() => find.text('Your material').evaluate().isNotEmpty);
    await h.pumpPdf(() => find.text('board').evaluate().isNotEmpty);
    h.app.go(Screen.library);
    await h.pumpPdf(() => find.text('board').evaluate().isNotEmpty);
    expect(find.text('Papers and your material'), findsOneWidget);
    await h.pumpPdf(
      () => find.textContaining('L01 step 1').evaluate().isNotEmpty,
    );
    await h.press(find.widgetWithText(ChoiceChip, 'Papers'));
    expect(find.text('board'), findsNothing);
    await h.press(find.widgetWithText(ChoiceChip, 'Yours'));
    expect(find.text('board'), findsOneWidget);
  });

  testWidgets('back to the lesson is back to the Your material row', (
    tester,
  ) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    // Short, so that the row is a scroll away.
    final h = await pumpApp(tester, size: const Size(360, 420), files: files);
    await h.study(1);
    await h.addFile();
    await h.pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    await h.press(find.text('Use this'));
    await h.pumpPdf(() => h.app.route.screen == Screen.paper);
    await h.press(find.bySemanticsLabel('Back to the lesson'));
    final row = find.text('Your material · 1');
    await h.pumpPdf(() => row.evaluate().isNotEmpty);
    ScrollController page() => tester
        .widget<SingleChildScrollView>(
          find
              .ancestor(of: row, matching: find.byType(SingleChildScrollView))
              .first,
        )
        .controller!;
    page().jumpTo(page().position.maxScrollExtent);
    await h.pumpPdf();
    final left = page().offset;
    expect(left, greaterThan(0));
    await h.press(row);
    await h.press(find.text('board'));
    await h.pumpPdf(() => h.app.route.screen == Screen.paper);
    await h.press(find.bySemanticsLabel('Back to the lesson'));
    await h.pumpPdf(() => row.evaluate().isNotEmpty);
    expect(page().offset, left);
  });
}
