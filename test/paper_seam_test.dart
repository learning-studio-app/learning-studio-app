// What the reader passes to the core and shows from it, and notes after a
// restart.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/papers/paper_panel.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'paper_panel_helpers.dart';
import 'papers_helpers.dart';

class _Counting extends PaperStudio {
  int briefs = 0;

  @override
  Future<PaperBrief> paperBrief({required String paperId, bool? hasText}) {
    briefs++;
    return super.paperBrief(paperId: paperId, hasText: hasText);
  }
}

class _Bare extends PaperStudio {
  @override
  Future<PaperView> openPaper({required String paperId}) async =>
      _bare(await super.openPaper(paperId: paperId));

  @override
  Future<PaperView> paper({required String paperId}) async =>
      _bare(await super.paper(paperId: paperId));

  PaperView _bare(PaperView p) {
    return PaperView(
      summary: p.summary,
      abstractMd: '',
      pdfPath: p.pdfPath,
      sections: p.sections,
      pins: p.pins,
      usedIn: p.usedIn,
      askedInPlugin: p.askedInPlugin,
    );
  }
}

NoteView _note(String quote) => NoteView(
  noteId: 'N-1',
  title: '',
  bodyMd: 'kept from before',
  updatedAt: '2026-01-01T00:00:00Z',
  paperId: paperId,
  page: 1,
  quote: quote,
);

void main() {
  setUpAll(startPdfium);

  testWidgets('a question carries its page in reading order, and the brief is '
      'read again once a place is saved', (tester) async {
    final studio = _Counting();
    final h = await reader(tester, studio: studio);
    await h.pumpPdf(() => studio.briefs > 1);
    await h.pumpPdf();
    // Opening it, and again with the number of pages.
    expect(studio.briefs, greaterThan(1));
    await h.say('Why?');
    final request = studio.paperTurnRequests.single;
    expect(request.pageText, request.passage!.text);
    expect(request.pageText, contains('marble'));
    await h.leave();
  });

  testWidgets('What is sent lists the paper, the conversation and the notes', (
    tester,
  ) async {
    final studio = PaperStudio()
      ..paperSent = const PaperSent(
        providerLine: '',
        passage: 'p',
        needsConsent: false,
        aboutPaper: 'Title: Sorting',
        conversation: 'You asked why.',
        notesLine: 'No notes go.',
      );
    final h = await reader(tester, studio: studio);
    await h.press(find.text('What is sent?').last);
    for (final words in ['Title: Sorting', 'You asked why.', 'No notes go.']) {
      expect(find.text(words), findsOneWidget);
    }
    await h.press(find.text('Close'));
    await h.leave();
  });

  testWidgets('a picture with no abstract asks for the words', (tester) async {
    final studio = _Bare()
      ..pdfFixture = 'test/fixtures/papers/image_only.pdf'
      ..addTestPaper();
    final h = await reader(tester, studio: studio);
    await h.pumpPdf(() => h.chat.pageIsImage);
    expect(find.text(barePictureLine), findsOneWidget);
    await h.leave();
  });

  testWidgets('without a model a typed question has one link under its '
      'answer', (tester) async {
    final h = await reader(tester, model: null);
    expect(find.text('Set up a model'), findsOneWidget);
    await h.say('Why do they weigh them?');
    expect(find.text('Set up a model'), findsNWidgets(2));
    // A chip's question is not the learner's own words.
    await h.press(find.text('What do I need first?').first);
    await h.pumpPdf(() => !h.chat.busy);
    expect(find.text('Set up a model'), findsOneWidget);
    await h.leave();
  });

  testWidgets('a note from an earlier run is marked, on the page and in Text '
      'view, with its words', (tester) async {
    final studio = PaperStudio()..noteList.add(_note('weighs each marble'));
    final h = await reader(tester, studio: studio);
    await h.pumpPdf(
      () => h.app.paper!.noteMarks.singleOrNull?.rects.isNotEmpty ?? false,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await h.pumpPdf(
      () => find.bySemanticsLabel('Note on this passage').evaluate().isNotEmpty,
    );
    final underlined = <String>[];
    for (final text in tester.widgetList<Text>(find.byType(Text))) {
      text.textSpan?.visitChildren((span) {
        if (span is TextSpan &&
            span.style?.decorationStyle == TextDecorationStyle.dashed) {
          underlined.add(span.text!);
        }
        return true;
      });
    }
    expect(underlined.single, 'weighs each marble');
    await h.press(find.bySemanticsLabel('Note on this passage'));
    expect(find.text('❝ p. 1 · weighs each marble'), findsOneWidget);
    await h.press(find.bySemanticsLabel('Close note').last);
    await h.leave();
  });
}
