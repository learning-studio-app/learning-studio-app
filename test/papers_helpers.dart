import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/papers/pdf_view.dart';
import 'package:pdfrx/pdfrx.dart';

import 'helpers.dart';

Future<void> startPdfium() async {
  Pdfrx.cacheDirectoryPath = Directory.systemTemp.path;
  await pdfrxFlutterInitialize();
}

extension Papers on Harness {
  /// PDFium works on an isolate of its own, which the test's clock does not
  /// drive, and a loading spinner never lets `pumpAndSettle` end.
  Future<void> pumpPdf([bool Function()? until]) async {
    for (var i = 0; i < 300; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (until == null ? i >= 30 : until() && i >= 3) return;
    }
    expect(until?.call() ?? true, isTrue, reason: 'never happened');
  }

  PdfViewController get pdf => app.paper!.pdf;

  /// Opens a saved paper and waits for its pages.
  Future<void> read([String paperId = 'arxiv-1706.03762']) async {
    app.openPaper(paperId);
    await pumpPdf(() => app.paper != null && pdf.ready);
    await pumpPdf();
  }

  /// Leaves the reader so that no timer or page render outlives the test.
  Future<void> leave() async {
    app.back();
    await pumpPdf();
  }
}
