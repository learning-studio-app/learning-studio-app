// The real viewer over real PDFium, on the PDFs of tool/make_test_pdfs.py.
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/papers/pdf_view.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/theme/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

const twoColumn = 'test/fixtures/papers/two_column.pdf';

/// PDFium works on an isolate of its own, which the test's clock does not drive.
Future<void> settle(WidgetTester tester, [bool Function()? until]) async {
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (until == null ? i >= 20 : until()) return;
  }
  expect(until?.call() ?? true, isTrue, reason: 'never happened');
}

/// The answer to [asked], which was started on the test's own clock: the viewer shares
/// its text loading with it, so it cannot be moved to `runAsync`.
Future<T> wait<T>(WidgetTester tester, Future<T> asked) async {
  late T answer;
  var done = false;
  unawaited(
    asked.then((value) {
      answer = value;
      done = true;
    }),
  );
  await settle(tester, () => done);
  return answer;
}

/// Touches page 1 at these fractions of its width and height.
Future<void> tapPage(WidgetTester tester, double x, double y) async {
  final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
  final page = viewer.layout.pageLayouts[0];
  await tester.tapAt(
    tester.getTopLeft(find.byType(PdfViewer)) +
        viewer.documentToLocal(
          page.topLeft + Offset(page.width * x, page.height * y),
        ),
    kind: PointerDeviceKind.touch,
  );
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
    await pdfrxFlutterInitialize();
  });

  Future<PdfViewController> show(
    WidgetTester tester, {
    String path = twoColumn,
    Size size = const Size(900, 1100),
    List<PaperPin> pins = const [],
    ValueChanged<PdfSelection?>? onSelection,
    ValueChanged<PaperPin>? onPinTap,
    ValueChanged<Uri>? onExternalLink,
    void Function(int, int, double)? onPosition,
    ValueChanged<PdfOpenProblem>? onProblem,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = PdfViewController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Scaffold(
          body: PdfView(
            path: path,
            controller: controller,
            pins: pins,
            selectionActions: (_, s) => const SizedBox(
              key: Key('actions'),
              width: 100,
              height: 40,
              child: ColoredBox(color: Colors.blue),
            ),
            onSelection: onSelection,
            onPinTap: onPinTap,
            onExternalLink: onExternalLink,
            onPosition: onPosition,
            onProblem: onProblem,
          ),
        ),
      ),
    );
    return controller;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }

  testWidgets('pages, outline, text, finding and moving', (tester) async {
    final told = <(int, int)>[];
    final view = await show(
      tester,
      onPosition: (page, pages, _) => told.add((page, pages)),
    );
    await settle(tester, () => view.ready && view.outline.isNotEmpty);
    expect(view.pageCount, 3);
    expect(view.outline.map((e) => (e.title, e.page)), [
      ('1 Introduction', 1),
      ('2 Method', 2),
      ('3 Results', 3),
    ]);

    final text = await wait(tester, view.pageText(1));
    // Broken across two lines in the file.
    expect(text!.text, contains('marble always lands'));
    expect(await wait(tester, view.isScanned()), isFalse);

    view.find('MARBLE');
    await settle(tester, () => !view.finding && view.matchIndex != null);
    final count = view.matchCount;
    // "marble" three times in the text, once in the title, once broken by a hyphen.
    expect(count, greaterThanOrEqualTo(6));
    expect(view.matchIndex, 0);
    view.findPrevious();
    await settle(tester);
    expect(view.matchIndex, count - 1);
    view.findNext();
    await settle(tester);
    expect(view.matchIndex, 0);
    view.endFind();
    await settle(tester);
    expect(view.matchCount, 0);

    view.goToPage(3);
    await settle(tester, () => view.page == 3);
    await settle(tester, () => told.contains((3, 3)));
    view.goToPage(99);
    await settle(tester);
    expect(view.page, 3);

    final fit = view.zoom;
    view.zoomIn();
    await settle(tester);
    expect(view.zoom, greaterThan(fit));
    view.fitWidth();
    await settle(tester);
    expect(view.zoom, closeTo(fit, 0.01));
    await close(tester);
  });

  testWidgets('links are reported, never opened, and a jump can be undone', (
    tester,
  ) async {
    final opened = <Uri>[];
    final view = await show(tester, onExternalLink: opened.add);
    await settle(tester, () => view.ready);
    await settle(tester);
    // The two links of page 1, where tool/make_test_pdfs.py draws them.
    await tapPage(tester, 0.63, 0.246);
    await settle(tester, () => opened.isNotEmpty);
    expect(opened, [Uri.parse('https://example.org/marbles')]);
    expect(view.backPage, isNull);

    await tapPage(tester, 0.63, 0.21);
    await settle(tester, () => view.page == 3);
    expect(view.backPage, 1);
    view.goBack();
    await settle(tester, () => view.page == 1);
    expect(view.backPage, isNull);
    await close(tester);
  });

  testWidgets('a selection has its text, line rects and actions beside it', (
    tester,
  ) async {
    PdfSelection? selected;
    final view = await show(tester, onSelection: (s) => selected = s);
    await settle(tester, () => view.ready);
    await settle(tester);
    final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
    await wait(tester, viewer.textSelectionDelegate.selectAllText());
    await settle(tester, () => selected != null);
    expect(selected!.page, 1);
    expect(selected!.text, contains('same marble always'));
    expect(selected!.text, isNot(contains('\n')));
    expect(selected!.rects.length, greaterThan(5));
    for (final r in selected!.rects) {
      expect(r.left >= 0 && r.left + r.width <= 1, isTrue);
      expect(r.top >= 0 && r.top + r.height <= 1, isTrue);
      // The columns are not joined.
      expect(r.width, lessThan(0.75));
    }
    expect(find.byKey(const Key('actions')), findsOneWidget);
    view.clearSelection();
    await settle(tester, () => selected == null);
    expect(find.byKey(const Key('actions')), findsNothing);
    await close(tester);
  });

  testWidgets('tapping a pinned passage reports the pin', (tester) async {
    const pin = PaperPin(
      pinId: 'PIN-1',
      page: 1,
      quote: 'x',
      rects: [PageRect(left: 0.1, top: 0.4, width: 0.3, height: 0.05)],
      createdAt: '',
    );
    final tapped = <PaperPin>[];
    final view = await show(tester, pins: const [pin], onPinTap: tapped.add);
    await settle(tester, () => view.ready);
    await settle(tester);
    await tapPage(tester, 0.8, 0.8);
    expect(tapped, isEmpty);
    await tapPage(tester, 0.2, 0.42);
    expect(tapped, [pin]);
    await close(tester);
  });

  testWidgets('a double tap fits a column, and another the page', (
    tester,
  ) async {
    final view = await show(tester);
    await settle(tester, () => view.ready);
    await settle(tester);
    final fit = view.zoom;
    Future<void> twice() async {
      final viewer = tester
          .widget<PdfViewer>(find.byType(PdfViewer))
          .controller!;
      final page = viewer.layout.pageLayouts[0];
      final at =
          tester.getTopLeft(find.byType(PdfViewer)) +
          viewer.documentToLocal(
            page.topLeft + Offset(page.width * 0.2, page.height * 0.2),
          );
      await tester.tapAt(at, kind: PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(at, kind: PointerDeviceKind.touch);
    }

    await twice();
    await settle(tester, () => view.zoom > fit * 1.5);
    await settle(tester);
    await twice();
    await settle(tester, () => view.zoom < fit * 1.05);
    await close(tester);
  });

  testWidgets('a change made as a frame ends still reaches listeners', (
    tester,
  ) async {
    final view = await show(tester);
    await settle(tester, () => view.ready);
    await settle(tester);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'a still screen');
    var heard = 0;
    view.addListener(() => heard++);
    // Where the viewer's own callbacks can land: nothing else draws a frame.
    tester.binding.addPostFrameCallback((_) => view.dismissBack());
    tester.binding.scheduleFrame();
    await tester.pump();
    await tester.pump();
    expect(heard, 1);
    await close(tester);
  });

  testWidgets('a wide view caps the pages until the reader zooms in', (
    tester,
  ) async {
    final view = await show(tester, size: const Size(1600, 1000));
    await settle(tester, () => view.ready);
    await settle(tester);
    double drawn() {
      final viewer = tester
          .widget<PdfViewer>(find.byType(PdfViewer))
          .controller!;
      return viewer.layout.pageLayouts[0].width * viewer.currentZoom;
    }

    expect(tester.getSize(find.byType(PdfViewer)).width, 1600);
    final fit = drawn();
    expect(fit, lessThanOrEqualTo(PdfView.maxPageWidth + 1));
    expect(fit, greaterThan(900));
    for (var i = 0; i < 2; i++) {
      view.zoomIn();
      await settle(tester);
    }
    expect(drawn(), greaterThan(1200));
    view.fitWidth();
    await settle(tester);
    expect(drawn(), closeTo(fit, 1));
    await close(tester);
  });

  testWidgets('a quote is found on its page, one rect a line', (tester) async {
    final view = await show(tester);
    await settle(tester, () => view.ready);
    await settle(tester);
    // Broken over two lines, by a hyphen, in the file.
    final rects = await wait(
      tester,
      view.locate(1, 'the same marble always lands'),
    );
    expect(rects, hasLength(2));
    expect(rects[0].top, lessThan(rects[1].top));
    expect(await wait(tester, view.locate(1, 'no such words')), isEmpty);
    await close(tester);
  });

  testWidgets('a pinned passage is named, and can be opened, without sight', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    const pin = PaperPin(
      pinId: 'PIN-1',
      page: 1,
      quote: 'same mar',
      rects: [PageRect(left: 0.1, top: 0.4, width: 0.3, height: 0.05)],
      createdAt: '',
    );
    final tapped = <PaperPin>[];
    final view = await show(tester, pins: const [pin], onPinTap: tapped.add);
    await settle(tester, () => view.ready);
    final named = find.semantics.byLabel('pinned passage');
    await settle(tester, () => named.evaluate().isNotEmpty);
    final id = const CustomSemanticsAction(label: 'Open pin');
    tester.semantics.performAction(
      named,
      SemanticsAction.customAction,
      args: CustomSemanticsAction.getIdentifier(id),
    );
    expect(tapped, [pin]);
    await close(tester);
    semantics.dispose();
  });

  testWidgets('a slow file shows a bar, but only after 300 ms', (tester) async {
    // Without `runAsync` PDFium never answers: the file stays opening.
    final view = await show(tester);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await settle(tester, () => view.ready);
    await close(tester);
  });

  testWidgets('a scan has no text', (tester) async {
    final view = await show(
      tester,
      path: 'test/fixtures/papers/image_only.pdf',
    );
    await settle(tester, () => view.ready);
    expect(await wait(tester, view.isScanned()), isTrue);
    expect((await wait(tester, view.pageText(1)))!.isImage, isTrue);
    await close(tester);
  });

  testWidgets('files that cannot be shown say why', (tester) async {
    final damaged = File('${Directory.systemTemp.path}/damaged_paper.pdf')
      ..writeAsStringSync('%PDF-1.7\nnothing else');
    addTearDown(damaged.deleteSync);
    for (final (path, why) in [
      ('test/fixtures/papers/locked.pdf', PdfOpenProblem.passwordProtected),
      (damaged.path, PdfOpenProblem.damaged),
      ('test/fixtures/papers/absent.pdf', PdfOpenProblem.missing),
    ]) {
      final problems = <PdfOpenProblem>[];
      final view = await show(tester, path: path, onProblem: problems.add);
      await settle(tester, () => problems.isNotEmpty);
      await settle(tester);
      expect(problems, [why], reason: path);
      expect(view.ready, isFalse);
      await close(tester);
    }
  });
}
