// The screens of the paper reader (UX §7.9): adding, reading, pins, states.
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/layout.dart';
import 'package:learning_studio/lesson/teacher_panel.dart';
import 'package:learning_studio/papers/panel_place.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'papers_helpers.dart';

const landscape = Size(1180, 820);
const paperId = 'arxiv-1706.03762';
const image = 'test/fixtures/papers/image_only.pdf';
const locked = 'test/fixtures/papers/locked.pdf';

/// A library with no course installed.
Future<Harness> _library(
  WidgetTester tester, {
  FakeStudio? studio,
  Size size = phone,
  FakeFiles? files,
  double textScale = 1,
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    studio: studio,
    files: files,
    textScale: textScale,
  );
  h.app.push(Screen.library);
  await h.settle();
  return h;
}

/// The reader, open on a saved paper.
Future<Harness> _reader(
  WidgetTester tester, {
  FakeStudio? studio,
  Size size = laptop,
  double textScale = 1,
  FakeFiles? files,
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    studio: studio ?? (FakeStudio()..addTestPaper()),
    textScale: textScale,
    files: files,
  );
  await h.read();
  return h;
}

Future<void> _key(Harness h, LogicalKeyboardKey key) async {
  await h.tester.sendKeyEvent(key);
  await h.pumpPdf();
}

Future<void> _command(Harness h, LogicalKeyboardKey key) async {
  await h.tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await h.tester.sendKeyEvent(key);
  await h.tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await h.pumpPdf();
}

Future<void> _press(Harness h, Finder finder) async {
  await h.tester.tap(finder);
  await h.pumpPdf();
}

Future<void> _menu(Harness h, String entry) async {
  await _press(h, find.bySemanticsLabel('Paper menu'));
  await _press(h, find.text(entry).last);
}

/// The viewer's own controller, to stand in for a finger on the page.
PdfViewerController _viewer(Harness h) =>
    h.tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;

Future<void> _selectAll(Harness h) async {
  await h.tester.runAsync(
    () => _viewer(h).textSelectionDelegate.selectAllText(),
  );
  await h.pumpPdf(() => h.pdf.selection != null);
}

void main() {
  setUpAll(startPdfium);

  group('Library', () {
    testWidgets('Papers stand first with no course, and say when empty', (
      tester,
    ) async {
      final studio = FakeStudio()..installed = false;
      final h = await _library(tester, studio: studio);
      expect(
        find.text(
          'No papers yet. Add one by arXiv id, link or file, or open one from '
          'a lesson.',
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text('Papers and your material')).dy,
        lessThan(tester.getTopLeft(find.text('LLM Research Engineer 2027')).dy),
      );
      expect(h.app.seriesId, isNull);
    });

    testWidgets('a row says who, when, where and how big', (tester) async {
      final studio = FakeStudio()
        ..addTestPaper(
          status: ReadingStatus.reading,
          usedIn: const [
            PaperUse(seriesId: 's', lectureId: 'L01', stepNumber: 15),
          ],
        )
        ..addTestPaper(
          paperId: 'arxiv-2106.09685',
          title: 'LoRA',
          withPdf: false,
        );
      final h = await _library(tester, studio: studio, size: laptop);
      await tester.ensureVisible(find.text('LoRA'));
      expect(find.text('Vaswani et al. · 2017'), findsNWidgets(2));
      expect(find.text('◐ Reading p. 1'), findsOneWidget);
      expect(find.text('PDF · 2.2 MB'), findsOneWidget);
      expect(find.text('○ Queued'), findsOneWidget);
      expect(find.text('No PDF yet'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Papers and your material')).dy,
        greaterThan(
          tester.getTopLeft(find.text('LLM Research Engineer 2027')).dy,
        ),
      );

      final menu = find.bySemanticsLabel(
        'Actions for Attention Is All You Need',
      );
      await tester.ensureVisible(menu);
      await h.settle();
      await tester.tap(menu);
      await h.settle();
      await h.tap('Details');
      expect(find.text('Used in L01 step 15'), findsOneWidget);
      expect(find.text('PDF · 2.2 MB'), findsNWidgets(2));
      await h.tap('Close');

      await tester.tap(menu);
      await h.settle();
      await h.tap('Set status');
      await h.tap('✓ Studied');
      expect(find.text('✓ Studied'), findsOneWidget);

      await tester.tap(menu);
      await h.settle();
      await h.tap('Remove paper');
      const question =
          'Remove this paper, its pins and its conversation from this device? '
          'Notes stay in Notes.';
      expect(find.text(question), findsOneWidget);
      await h.tap('Cancel');
      expect(studio.paperRecords, contains(paperId));

      await tester.tap(menu);
      await h.settle();
      await h.tap('Remove PDF');
      expect(find.text('No PDF yet'), findsNWidgets(2));

      await tester.tap(menu);
      await h.settle();
      await h.tap('Remove paper');
      await tester.tap(find.text('Remove paper').last);
      await h.settle();
      expect(studio.paperRecords, isNot(contains(paperId)));
    });
  });

  group('Add a paper', () {
    Future<Harness> sheet(
      WidgetTester tester,
      FakeStudio studio, {
      Size size = laptop,
      FakeFiles? files,
    }) async {
      final h = await _library(
        tester,
        studio: studio,
        size: size,
        files: files,
      );
      await h.tap('Add a paper');
      return h;
    }

    Future<void> add(Harness h, [String text = '1706.03762']) async {
      await h.tester.enterText(find.byType(TextField), text);
      await _press(h, find.text('Add'));
    }

    testWidgets('says what it takes, and is the whole screen on a phone', (
      tester,
    ) async {
      await sheet(tester, FakeStudio(), size: phone);
      expect(find.text('arXiv id or link, or a link to a PDF'), findsOneWidget);
      expect(
        find.text(
          'e.g. 1706.03762 · https://arxiv.org/abs/2106.09685 · '
          'https://…/paper.pdf',
        ),
        findsOneWidget,
      );
      expect(find.text('Choose a PDF file'), findsOneWidget);
      expect(
        find.text(
          'Papers are saved on this device. Files can be added up to 100 MB; '
          'those over 50 MB stay on this device.',
        ),
        findsOneWidget,
      );
      expect(tester.getSize(find.byType(Dialog)), phone);
    });

    testWidgets('shows the download, cancels it, then opens the paper', (
      tester,
    ) async {
      final studio = FakeStudio()..holdAdd = true;
      final h = await sheet(tester, studio);
      await add(h);
      expect(find.text('Downloading PDF · 1.2 of 2.2 MB'), findsOneWidget);
      await _press(h, find.text('Cancel'));
      expect(studio.calls, contains('cancelPaperAdd'));
      expect(find.textContaining('Downloading PDF'), findsNothing);
      expect(studio.paperRecords, isEmpty);

      studio.holdAdd = false;
      await add(h);
      await h.pumpPdf(() => h.app.route.screen == Screen.paper);
      await h.pumpPdf(() => h.pdf.ready);
      expect(find.byType(Dialog), findsNothing);
      expect(h.app.paper!.paperId, paperId);
      await h.leave();
    });

    const refusals = {
      PaperProblemKind.notAnAddress: "That isn't an arXiv id or an https link.",
      PaperProblemKind.notPublic:
          'I only fetch papers over https from public sites. Choose the file '
          'instead.',
      PaperProblemKind.offline:
          "You're offline. Saved papers still open. To add one now, choose a "
          'PDF file.',
      PaperProblemKind.noSuchArxivId: 'arXiv has no paper with that id.',
      PaperProblemKind.notPdf: "That file isn't a PDF.",
    };

    testWidgets('each refusal has its own line', (tester) async {
      final studio = FakeStudio();
      final h = await sheet(tester, studio);
      Future<void> says(PaperProblem problem, String line) async {
        studio.addProblem = problem;
        await add(h);
        expect(find.text(line), findsOneWidget, reason: '${problem.kind}');
        expect(studio.paperRecords, isEmpty);
      }

      for (final MapEntry(:key, :value) in refusals.entries) {
        await says(PaperProblem(kind: key), value);
      }
      await says(
        const PaperProblem(kind: PaperProblemKind.tooLarge, bytes: 63963136),
        'This PDF is 61 MB, too large to fetch from a link. Save it in your '
        'browser, then choose the file. Files can be added up to 100 MB; those '
        'over 50 MB stay on this device.',
      );
      await says(
        const PaperProblem(kind: PaperProblemKind.tooLarge, bytes: 125829120),
        'This PDF is 120 MB. Files can be added up to 100 MB.',
      );
      await says(
        const PaperProblem(kind: PaperProblemKind.noSpace, bytes: 2100000),
        'Not enough space to save this PDF (needs 2.1 MB).',
      );
    });

    testWidgets('a PDF the site keeps back is fetched by hand', (tester) async {
      for (final (problem, why) in const [
        (
          PaperProblem(kind: PaperProblemKind.webPage, host: 'x.org'),
          'it sent a web page',
        ),
        (
          PaperProblem(
            kind: PaperProblemKind.refused,
            host: 'x.org',
            status: 403,
          ),
          'it said no: 403',
        ),
        (
          PaperProblem(kind: PaperProblemKind.timedOut, host: 'x.org'),
          'it took too long',
        ),
      ]) {
        final studio = FakeStudio()..addPdfProblem = problem;
        final h = await sheet(tester, studio);
        await add(h);
        expect(
          find.text(
            "I have the details but x.org didn't give me the PDF ($why). Open "
            'it in your browser, save the PDF, then choose the file.',
          ),
          findsOneWidget,
        );
        expect(studio.paperRecords[paperId]!.summary.hasPdf, isFalse);
        await _press(h, find.text('Open in browser'));
        expect(h.opened, ['https://arxiv.org/pdf/1706.03762.pdf']);
        studio.addPdfProblem = null;
        await _press(h, find.text('Choose a PDF file'));
        await h.pumpPdf(() => h.app.route.screen == Screen.paper);
        await h.pumpPdf(() => h.pdf.ready);
        expect(studio.calls, contains('addPaper PaperInput_Attach'));
        await h.leave();
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a chosen file opens, and a saved paper opens at once', (
      tester,
    ) async {
      final files = FakeFiles()..pdf = null;
      final studio = FakeStudio();
      final h = await sheet(tester, studio, files: files);
      await _press(h, find.text('Choose a PDF file'));
      expect(studio.paperRecords, isEmpty);
      files.pdf = '/tmp/mine.pdf';
      await _press(h, find.text('Choose a PDF file'));
      await h.pumpPdf(() => h.app.route.screen == Screen.paper);
      await h.pumpPdf(() => h.pdf.ready);
      expect(h.app.paper!.paperId, 'paper-local-1a2b3c');
      await h.leave();

      await h.tap('Add a paper');
      studio.addTestPaper();
      await add(h);
      await h.pumpPdf(() => h.app.route.screen == Screen.paper);
      await h.pumpPdf(() => h.pdf.ready);
      expect(h.app.paper!.paperId, paperId);
      await h.leave();
    });
  });

  group('Reader', () {
    testWidgets('opens at every size and turns a queued paper to reading', (
      tester,
    ) async {
      for (final size in [phone, tablet, landscape, laptop]) {
        final studio = FakeStudio()..addTestPaper();
        final h = await _reader(tester, studio: studio, size: size);
        expect(tester.takeException(), isNull, reason: '$size');
        expect(
          studio.paperRecords[paperId]!.summary.status,
          ReadingStatus.reading,
        );
        expect(
          find.text(size == phone ? '1 of 3' : 'Page 1 of 3'),
          findsOneWidget,
        );
        expect(find.byTooltip('Contents  O'), findsNothing);
        await h.leave();
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('pages turn by button, by key and by number; place is kept', (
      tester,
    ) async {
      final h = await _reader(tester);
      await _press(h, find.bySemanticsLabel('Next page'));
      expect(h.pdf.page, 2);
      await _key(h, LogicalKeyboardKey.arrowRight);
      expect(h.pdf.page, 3);
      await _key(h, LogicalKeyboardKey.arrowLeft);
      expect(h.pdf.page, 2);
      await _key(h, LogicalKeyboardKey.keyG);
      await tester.enterText(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(TextField),
        ),
        '1',
      );
      await _press(h, find.text('Go'));
      expect(h.pdf.page, 1);
      for (final key in [
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.pageDown,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.pageUp,
        LogicalKeyboardKey.arrowUp,
      ]) {
        await _key(h, key);
      }
      await _key(h, LogicalKeyboardKey.arrowRight);
      await h.leave();
      final page = h.studio.paperRecords[paperId]!.summary.currentPage;
      expect(page, greaterThan(1));
      await h.read();
      expect(h.pdf.page, page);
      await h.leave();
    });

    testWidgets('zoom keys change the page, not the reading size', (
      tester,
    ) async {
      final h = await _reader(tester);
      final size = h.app.settings.readingSize;
      final fit = h.pdf.zoom;
      await _command(h, LogicalKeyboardKey.equal);
      expect(h.pdf.zoom, greaterThan(fit));
      await _command(h, LogicalKeyboardKey.digit0);
      expect(h.pdf.zoom, closeTo(fit, .01));
      await _command(h, LogicalKeyboardKey.minus);
      expect(h.pdf.zoom, lessThanOrEqualTo(fit));
      expect(h.app.settings.readingSize, size);
      await h.leave();
    });

    testWidgets('status is set from the page row and the menu', (tester) async {
      final h = await _reader(tester);
      await _press(h, find.text('◐ Reading ▾'));
      for (final words in ['○ Queued', '✓ Studied', '✓✓ Implemented']) {
        expect(find.text(words), findsOneWidget);
      }
      await _press(h, find.text('✓ Studied'));
      expect(find.text('✓ Studied ▾'), findsOneWidget);
      await _menu(h, 'Set status');
      await _press(h, find.text('✓✓ Implemented'));
      expect(find.text('✓✓ Implemented ▾'), findsOneWidget);
      await _menu(h, 'Open original in browser');
      expect(h.opened, ['https://arxiv.org/abs/1706.03762']);
      await h.leave();
    });

    testWidgets('find counts matches and moves between them', (tester) async {
      final h = await _reader(tester);
      await _command(h, LogicalKeyboardKey.keyF);
      final field = find.widgetWithText(TextField, 'Find in paper');
      await tester.enterText(field, 'marble');
      await h.pumpPdf(() => h.pdf.matchIndex != null && !h.pdf.finding);
      final count = h.pdf.matchCount;
      expect(find.text('1 of $count'), findsOneWidget);
      await _key(h, LogicalKeyboardKey.enter);
      expect(find.text('2 of $count'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await _key(h, LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      expect(find.text('1 of $count'), findsOneWidget);
      await _press(h, find.bySemanticsLabel('Next match'));
      expect(find.text('2 of $count'), findsOneWidget);
      await tester.enterText(field, 'zebra');
      await h.pumpPdf(() => !h.pdf.finding);
      expect(find.text('No matches'), findsOneWidget);
      await _key(h, LogicalKeyboardKey.escape);
      expect(field, findsNothing);
      expect(h.app.route.screen, Screen.paper);
      await _key(h, LogicalKeyboardKey.escape);
      expect(h.app.route.screen, isNot(Screen.paper));
    });

    testWidgets('a selection is pinned, and undone', (tester) async {
      final h = await _reader(tester);
      await _selectAll(h);
      expect(find.text('Note'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
      await _press(h, find.text('Pin'));
      var pins = h.studio.paperRecords[paperId]!.pins;
      expect(pins.single.quote, contains('same marble'));
      expect(pins.single.rects, isNotEmpty);
      expect(find.text('Pinned ✓ ·'), findsOneWidget);
      await _press(h, find.text('Undo'));
      expect(h.studio.paperRecords[paperId]!.pins, isEmpty);
      expect(h.pdf.selection, isNull);

      await _selectAll(h);
      await _press(h, find.text('Pin'));
      await tester.pump(const Duration(seconds: 5));
      await h.pumpPdf(() => h.pdf.selection == null);
      expect(find.text('Pinned ✓ ·'), findsNothing);
      pins = h.studio.paperRecords[paperId]!.pins;
      expect(pins, hasLength(1));
      await h.leave();
    });

    testWidgets('Copy puts the passage on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      final h = await _reader(tester);
      await _selectAll(h);
      await _press(h, find.text('Copy'));
      expect(copied, contains('same marble'));
      await h.leave();
    });

    testWidgets('P pins the page, and a tapped highlight can be removed', (
      tester,
    ) async {
      final h = await _reader(tester);
      await _key(h, LogicalKeyboardKey.keyP);
      final pin = h.studio.paperRecords[paperId]!.pins.single;
      expect((pin.page, pin.quote), (1, ''));
      expect(find.text('Pinned ✓ ·'), findsOneWidget);
      h.app.paper!.tapPin(pin);
      await h.pumpPdf();
      expect(find.text('p. 1 · whole page'), findsOneWidget);
      await _press(h, find.text('Remove pin'));
      expect(h.studio.paperRecords[paperId]!.pins, isEmpty);
      expect(find.text('Remove pin'), findsNothing);
      await h.leave();
    });

    testWidgets('removing a PDF that cannot be downloaded again asks first', (
      tester,
    ) async {
      final h = await _reader(tester);
      final p = h.studio.paperRecords[paperId]!;
      h.studio.paperRecords[paperId] = PaperView(
        summary: p.summary,
        abstractMd: p.abstractMd,
        pdfPath: p.pdfPath,
        sections: p.sections,
        pins: p.pins,
        usedIn: p.usedIn,
        askedInPlugin: p.askedInPlugin,
      );
      await h.app.paper!.reload();
      await h.pumpPdf();
      Future<void> remove() async {
        await tester.tap(find.bySemanticsLabel('Paper menu'));
        await h.pumpPdf();
        await _press(h, find.text('Remove PDF'));
      }

      await remove();
      expect(find.textContaining("can't be downloaded again"), findsOneWidget);
      await _press(h, find.text('Cancel'));
      expect(h.studio.paperRecords[paperId]!.summary.hasPdf, isTrue);
      await remove();
      await _press(h, find.text('Remove PDF'));
      expect(h.studio.paperRecords[paperId]!.summary.hasPdf, isFalse);
      await h.leave();
    });

    testWidgets('a web link asks first, and a jump offers the way back', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final h = await _reader(tester);
      final web = find.bySemanticsLabel('Link to example.org');
      final jump = find.bySemanticsLabel('Link to page 3');
      Future<void> follow(Finder link) async {
        await h.pumpPdf(() => link.evaluate().isNotEmpty);
        await tester.tap(link);
      }

      await follow(web);
      await h.pumpPdf();
      expect(find.text('Open example.org in your browser?'), findsOneWidget);
      await _press(h, find.text('Cancel'));
      expect(h.opened, isEmpty);
      await follow(web);
      await h.pumpPdf();
      await _press(h, find.text('Open'));
      expect(h.opened, ['https://example.org/marbles']);

      await follow(jump);
      await h.pumpPdf(() => h.pdf.page == 3);
      await _press(h, find.text('Back to page 1'));
      expect(h.pdf.page, 1);
      expect(find.text('Back to page 1'), findsNothing);

      await follow(jump);
      await h.pumpPdf(() => h.pdf.page == 3);
      expect(find.text('Back to page 1'), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
      await h.pumpPdf();
      expect(find.text('Back to page 1'), findsNothing);
      semantics.dispose();
      await h.leave();
    });

    testWidgets('Contents has the outline, the pins and the details', (
      tester,
    ) async {
      for (final size in [phone, laptop]) {
        final studio = FakeStudio()..addTestPaper();
        final h = await _reader(tester, studio: studio, size: size);
        expect(studio.paperRecords[paperId]!.sections, hasLength(3));
        if (size == phone) {
          await _menu(h, 'Contents');
        } else {
          await _key(h, LogicalKeyboardKey.keyO);
        }
        expect(find.text('§2 Method · p. 2'), findsOneWidget);
        expect(
          find.text('Select a passage and choose Pin to keep it here.'),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(SingleChildScrollView).last).width,
          size == phone ? 360 : 320,
        );
        await _press(h, find.text('§2 Method · p. 2'));
        expect(h.pdf.page, 2);

        await _key(h, LogicalKeyboardKey.keyP);
        await _menu(h, 'Details');
        expect(find.text('Whole page'), findsOneWidget);
        expect(find.text('Ashish Vaswani, Noam Shazeer'), findsOneWidget);
        await _press(h, find.bySemanticsLabel('Pin actions'));
        await _press(h, find.text('Remove pin'));
        expect(studio.paperRecords[paperId]!.pins, isEmpty);

        await tester.ensureVisible(find.text('Remove paper'));
        await _press(h, find.text('Remove paper'));
        await _press(h, find.text('Remove paper').last);
        expect(studio.paperRecords, isEmpty);
        expect(h.app.route.screen, isNot(Screen.paper));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('Text view: the words, once explained, pinned by menu', (
      tester,
    ) async {
      final h = await _reader(tester);
      await _key(h, LogicalKeyboardKey.keyT);
      await h.pumpPdf();
      expect(
        find.text(
          'Text view shows the words only. Figures and formulas are in the '
          'page view.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('marble sorter weighs'), findsOneWidget);
      await _press(h, find.bySemanticsLabel('Paragraph actions').first);
      await _press(h, find.text('Pin'));
      final pin = h.studio.paperRecords[paperId]!.pins.single;
      expect(pin.quote, 'Sorting Marbles by Weight');
      // Found on the page, so the page view highlights it.
      expect(pin.rects, hasLength(1));
      expect(find.bySemanticsLabel(RegExp('pinned passage')), findsWidgets);
      await _key(h, LogicalKeyboardKey.arrowRight);
      expect(find.textContaining('Line 1 of the method'), findsOneWidget);
      await _key(h, LogicalKeyboardKey.space);
      await _key(h, LogicalKeyboardKey.keyT);
      expect(find.textContaining('Line 1 of the method'), findsNothing);
      await h.leave();
    });

    testWidgets('a screen reader starts in Text view, with actions', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final handle = tester.ensureSemantics();
      final h = await _reader(tester, size: phone);
      await h.pumpPdf();
      expect(h.app.paper!.textView, isTrue);
      expect(
        tester.getSemantics(find.text('Sorting Marbles by Weight')),
        isSemantics(
          customActions: const [
            CustomSemanticsAction(label: 'Ask'),
            CustomSemanticsAction(label: 'Pin'),
            CustomSemanticsAction(label: 'Note'),
            CustomSemanticsAction(label: 'Copy'),
          ],
        ),
      );
      await _menu(h, 'Page view');
      expect(
        find.bySemanticsLabel(
          'Page 1 of 3, image of the page. Text view available.',
        ),
        findsOneWidget,
      );
      await h.leave();
      handle.dispose();
    });

    testWidgets('a scan says so once; no search, no text', (tester) async {
      final studio = FakeStudio()..pdfFixture = image;
      studio.addTestPaper();
      final h = await _reader(tester, studio: studio);
      await h.pumpPdf(() => h.app.paper!.scanned);
      const banner =
          'This PDF is scanned images. You can read and pin pages; selecting, '
          'searching and text view need a PDF with text.';
      expect(find.text(banner), findsOneWidget);
      await _press(h, find.bySemanticsLabel('Dismiss'));
      expect(find.text(banner), findsNothing);
      await _command(h, LogicalKeyboardKey.keyF);
      expect(find.text('This PDF has no text to search.'), findsOneWidget);
      await _press(h, find.bySemanticsLabel('Close find'));
      await _key(h, LogicalKeyboardKey.keyT);
      await h.pumpPdf();
      // The Text view says it, and so does the teacher over its box.
      expect(
        find.textContaining('so there are no words to show here'),
        findsOneWidget,
      );
      await _press(h, find.text('Page view'));
      await _key(h, LogicalKeyboardKey.keyP);
      expect(studio.paperRecords[paperId]!.pins.single.quote, isEmpty);
      await h.leave();
    });

    testWidgets('a locked or damaged PDF says which, and can be replaced', (
      tester,
    ) async {
      final damaged = File('${Directory.systemTemp.path}/ui_damaged.pdf')
        ..writeAsStringSync('%PDF-1.7\nnothing else');
      addTearDown(damaged.deleteSync);
      for (final (path, why) in [
        (locked, 'password-protected'),
        (damaged.path, 'damaged'),
      ]) {
        final studio = FakeStudio()..pdfFixture = path;
        studio.addTestPaper();
        final h = await pumpApp(tester, size: phone, studio: studio);
        h.app.openPaper(paperId);
        await h.pumpPdf(() => h.app.paper?.problem != null);
        expect(
          find.text("This PDF can't be opened (it is $why)."),
          findsOneWidget,
        );
        expect(find.text('Choose another file'), findsOneWidget);
        await _press(h, find.text('Remove PDF'));
        expect(find.text('No PDF saved for this paper.'), findsOneWidget);
        await h.leave();
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a paper with no PDF offers to get one', (tester) async {
      final studio = FakeStudio()..addTestPaper(withPdf: false);
      final h = await pumpApp(tester, size: laptop, studio: studio);
      h.app.openPaper(paperId);
      await h.settle();
      expect(find.text('No PDF saved for this paper.'), findsOneWidget);
      expect(find.text('Choose a PDF file'), findsOneWidget);
      expect(find.byTooltip('Find in paper'), findsNothing);
      expect(find.textContaining('sequence transduction'), findsOneWidget);

      studio.addProblem = const PaperProblem(kind: PaperProblemKind.offline);
      await h.tap('Download PDF');
      expect(find.textContaining("You're offline."), findsOneWidget);
      studio
        ..addProblem = null
        ..holdAdd = true;
      await h.tester.tap(find.text('Download PDF'));
      await h.pumpPdf();
      expect(find.text('Downloading PDF · 1.2 of 2.2 MB'), findsOneWidget);
      studio.releaseAdd();
      await h.pumpPdf(() => h.app.paper!.hasPdf && h.pdf.ready);
      await h.pumpPdf();
      expect(find.text('Page 1 of 3'), findsOneWidget);
      await h.leave();
    });

    testWidgets('on a phone the bars go while reading down and come back', (
      tester,
    ) async {
      final h = await _reader(tester, size: phone);
      Future<void> drag(double dy) async {
        await tester.drag(find.byType(PdfViewer), Offset(0, dy));
        await h.pumpPdf();
      }

      await drag(-300);
      expect(find.text('Attention Is All You Need'), findsNothing);
      expect(find.bySemanticsLabel('Paper menu'), findsNothing);
      await drag(200);
      expect(find.bySemanticsLabel('Paper menu'), findsOneWidget);
      await h.leave();
    });

    testWidgets('a short window keeps the page arrows in the top bar', (
      tester,
    ) async {
      final h = await _reader(tester, size: const Size(780, 360));
      expect(find.text('Page 1 of 3'), findsNothing);
      await _press(h, find.bySemanticsLabel('Next page'));
      expect(find.text('2 / 3'), findsOneWidget);
      await h.leave();
    });

    testWidgets('200% text fits, and targets are 48', (tester) async {
      for (final size in [phone, tablet, laptop]) {
        final handle = tester.ensureSemantics();
        final h = await _reader(tester, size: size, textScale: 2);
        await _selectAll(h);
        await _key(h, LogicalKeyboardKey.keyP);
        await _command(h, LogicalKeyboardKey.keyF);
        expect(tester.takeException(), isNull, reason: '$size');
        // The page view, link boxes and all, then Text view.
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        h.app.paper!.toggleText();
        await h.pumpPdf();
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        if (size == phone) {
          expect(find.text('1/3'), findsOneWidget);
          expect(find.bySemanticsLabel('Text view'), findsNothing);
        }
        await h.leave();
        await tester.pumpWidget(const SizedBox());
        handle.dispose();
      }
    });
  });

  group('The teacher\'s place', () {
    testWidgets('is a sheet on the right when wide, else across the bottom', (
      tester,
    ) async {
      final h = await _reader(tester);
      expect(find.byType(TeacherPanel), findsNothing);
      for (final size in [laptop, tablet, phone]) {
        await h.resize(size);
        await h.pumpPdf();
        await tester.pumpWidget(
          MaterialApp(
            home: LayoutScope(
              info: LayoutInfo(
                size: size,
                pointer: true,
                keys: true,
                textScale: 1,
                reduceMotion: false,
                readingStep: 2,
              ),
              child: PaperPanelPlace(
                paper: h.app.paper!,
                panel: (_, place) =>
                    ColoredBox(key: Key(place.name), color: Colors.red),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
        if (size == laptop) {
          final box = tester.getRect(find.byKey(const Key('beside')));
          expect(box.right, size.width);
          expect(box.height, size.height);
          expect(box.width, inInclusiveRange(320, 480));
        } else {
          final box = tester.getRect(find.byKey(const Key('bottom')));
          expect(box.width, size.width);
          expect(box.bottom, size.height);
        }
      }
      expect(PanelPlace.values, hasLength(3));
      await tester.pumpWidget(const SizedBox());
      await h.pumpPdf();
    });
  });
}
