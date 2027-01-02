// The learner's own material in a lesson (R32, UX §7.12), and the small wishes
// that came with it.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/papers/paper_panel.dart';
import 'package:learning_studio/material/material_copy.dart';
import 'package:learning_studio/material/picture_geometry.dart';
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

/// Saves a turn slowly, and notes whether two were ever under way at once.
class _SlowTurns extends FakeStudio {
  int _saving = 0;
  bool overlapped = false;

  @override
  Future<PaperView> editPicture({
    required String paperId,
    PageRect? crop,
    int? turns,
  }) async {
    overlapped |= _saving > 0;
    _saving++;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    _saving--;
    return super.editPicture(paperId: paperId, crop: crop, turns: turns);
  }
}

const _stage = ValueKey('picture stage');

/// [r] of the picture as it lies on screen.
Rect _onStage(WidgetTester tester, PageRect r) {
  final stage = tester.getRect(find.byKey(_stage));
  return Rect.fromLTWH(
    stage.left + r.left * stage.width,
    stage.top + r.top * stage.height,
    r.width * stage.width,
    r.height * stage.height,
  );
}

Matcher _near(Rect want) => predicate<Rect>(
  (got) =>
      (got.left - want.left).abs() < 2 &&
      (got.top - want.top).abs() < 2 &&
      (got.width - want.width).abs() < 2 &&
      (got.height - want.height).abs() < 2,
  'near $want',
);

extension on Harness {
  /// Adds [files]' picture to step 1 and waits for the reader.
  Future<void> addPicture({String? called}) async {
    await study(1);
    await addFile();
    await pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    if (called != null) {
      await tester.enterText(find.widgetWithText(TextField, 'Name'), called);
    }
    await press(find.text('Use this'));
    await pumpPdf(() => find.byKey(_stage).evaluate().isNotEmpty);
  }

  /// Draws a region with the mouse, and gives it as fractions of the picture
  /// as it lies. The picture is not to move from before **Mark** is pressed
  /// until the region is kept.
  Future<PageRect> draw(double left, double top) async {
    final stage = tester.getRect(find.byKey(_stage));
    void unmoved(String when) =>
        expect(tester.getRect(find.byKey(_stage)), stage, reason: when);
    await press(find.text('Mark'));
    unmoved('marking');
    final from = stage.topLeft + Offset(left * stage.width, top * stage.height);
    final drag = await tester.startGesture(
      from,
      kind: ui.PointerDeviceKind.mouse,
    );
    await drag.moveBy(Offset(.1 * stage.width, .05 * stage.height));
    await tester.pump();
    unmoved('drawing');
    expect(find.text('Keep mark'), findsNothing, reason: 'still drawing');
    await drag.moveTo(from + Offset(.2 * stage.width, .15 * stage.height));
    await tester.pump();
    unmoved('still drawing');
    await drag.up();
    await tester.pump();
    unmoved('drawn');
    await tester.tap(find.text('Keep mark'));
    await tester.pump();
    await tester.pump();
    unmoved('kept');
    return PageRect(left: left, top: top, width: .2, height: .15);
  }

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

  testWidgets('quick turns show at once, and the marks turn with the picture', (
    tester,
  ) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    final studio = _SlowTurns();
    final h = await pumpApp(tester, size: laptop, files: files, studio: studio);
    await h.addPicture();
    final paper = h.app.paper!;

    // Each mark as it was drawn: on the file, which no turn touches.
    final kept = <String, PageRect>{};
    void check(int turns) {
      expect(paper.turns, turns);
      final stage = tester.getSize(find.byKey(_stage));
      expect(stage.width > stage.height, turns.isEven, reason: '$turns');
      expect(paper.marks, hasLength(kept.length));
      for (final m in paper.marks) {
        final stored = kept[m.id]!;
        expect(m.rect.left, closeTo(stored.left, .005));
        expect(m.rect.top, closeTo(stored.top, .005));
        expect(
          tester.getRect(find.byKey(ValueKey('mark ${m.id}'))),
          _near(_onStage(tester, turned(stored, turns))),
          reason: 'mark ${m.id} at $turns',
        );
      }
    }

    Future<void> draw(double left, double top) async {
      final drawn = await h.draw(left, top);
      final id = paper.marks
          .map((m) => m.id)
          .firstWhere((id) => !kept.containsKey(id));
      kept[id] = unturned(drawn, paper.turns);
    }

    Future<void> turn() async {
      await tester.tap(find.text('Turn'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }

    await draw(.1, .1);
    check(0);
    await turn();
    check(1);
    await turn();
    check(2);
    // Drawn while the turns are still being kept.
    await draw(.6, .2);
    check(2);
    await turn();
    check(3);
    await turn();
    check(0);
    await turn();
    check(1);
    await draw(.3, .6);
    // The saves come back one by one; none shows an older turn.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      check(1);
    }
    expect(studio.overlapped, isFalse);
    expect(studio.calls.where((c) => c.startsWith('editPicture')).toList(), [
      for (final n in [1, 2, 3, 0, 1]) 'editPicture ${paper.paperId} $n',
    ]);
    expect(studio.paperRecords[paper.paperId]!.summary.turns, 1);

    final id = paper.paperId;
    await h.press(find.text('Back to the lesson'));
    await h.app.openPaper(id);
    await h.pumpPdf(() => find.byKey(_stage).evaluate().isNotEmpty);
    await h.pumpPdf();
    check(1);
    await h.leave();
  });

  for (final size in [laptop, phone]) {
    testWidgets('what is kept is what was drawn, ${size.width.round()} wide', (
      tester,
    ) async {
      final files = FakeFiles()..material = await _png(tester, 'board.png');
      final h = await pumpApp(tester, size: size, files: files);
      await h.addPicture();
      final paper = h.app.paper!;
      for (final (turns, left, top) in [(0, .1, .1), (1, .5, .6)]) {
        if (turns > 0) await paper.turnPicture();
        await h.pumpPdf();
        final before = {for (final m in paper.marks) m.id};
        final drawn = await h.draw(left, top);
        await h.pumpPdf(() => paper.marks.length > before.length);
        final got = paper.marks.firstWhere((m) => !before.contains(m.id)).rect;
        final want = unturned(drawn, turns);
        expect(got.left, closeTo(want.left, .005), reason: '$turns');
        expect(got.top, closeTo(want.top, .005), reason: '$turns');
        expect(got.width, closeTo(want.width, .005), reason: '$turns');
        expect(got.height, closeTo(want.height, .005), reason: '$turns');
      }
      await h.leave();
    });
  }

  testWidgets('a region being drawn turns with the picture', (tester) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    final h = await pumpApp(tester, size: laptop, files: files);
    await h.addPicture();
    final paper = h.app.paper!;
    await h.press(find.byKey(_stage));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    }
    await tester.pump();
    await tester.tap(find.text('Turn'));
    await h.pumpPdf();
    await tester.tap(find.text('Keep mark'));
    await h.pumpPdf(() => paper.marks.isNotEmpty);
    expect(paper.marks.single.rect.left, closeTo(.15, .005));
    expect(paper.marks.single.rect.top, closeTo(.4, .005));
    expect(paper.marks.single.rect.width, closeTo(.3, .005));
    await h.leave();
  });

  testWidgets('a picture is named as it is added, and renamed later', (
    tester,
  ) async {
    final files = FakeFiles()..material = await _png(tester, 'board.png');
    final h = await pumpApp(tester, size: laptop, files: files);
    await h.study(1);
    await h.addFile();
    await h.pumpPdf(() => find.text('Use this').evaluate().isNotEmpty);
    // The file's name, to keep or to change.
    expect(find.widgetWithText(TextField, 'board'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Chain rule on the board',
    );
    await h.press(find.text('Use this'));
    await h.pumpPdf(() => find.byKey(_stage).evaluate().isNotEmpty);
    final paper = h.app.paper!;
    expect(paper.summary.title, 'Chain rule on the board');

    await h.press(find.bySemanticsLabel('Paper menu'));
    await h.press(find.text('Rename'));
    await tester.enterText(find.byType(TextField).last, 'Backward pass');
    await h.press(find.text('Save'));
    await h.pumpPdf(() => paper.summary.title == 'Backward pass');
    expect(find.text('Backward pass'), findsOneWidget);

    await h.press(find.text('Back to the lesson'));
    await h.pumpPdf(() => find.text('Your material · 1').evaluate().isNotEmpty);
    await h.press(find.text('Your material · 1'));
    await h.press(find.bySemanticsLabel(RegExp('Actions for')));
    await h.press(find.text('Rename'));
    await tester.enterText(find.byType(TextField).last, 'Gradients');
    await h.press(find.text('Save'));
    await h.pumpPdf(() => find.text('Gradients').evaluate().isNotEmpty);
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
