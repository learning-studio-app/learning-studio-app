import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/lesson/ask_bar.dart';
import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/papers/paper_chat.dart';
import 'package:learning_studio/papers/paper_panel.dart';
import 'package:learning_studio/papers/privacy_sheet.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/voice/voice_session.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_speech_io.dart';
import 'helpers.dart';
import 'paper_panel_helpers.dart';
import 'papers_helpers.dart';

void main() {
  setUpAll(startPdfium);

  testWidgets('beside the paper it opens with the brief, and closes', (
    tester,
  ) async {
    final h = await reader(tester, model: null);
    expect(find.byType(PaperPanel), findsOneWidget);
    expect(
      find.textContaining('Attention Is All You Need, 3 pages.'),
      findsOneWidget,
    );
    expect(find.text('Set up a model'), findsOneWidget);
    expect(find.text('Nothing you write leaves this device.'), findsOneWidget);
    await h.press(find.bySemanticsLabel('Collapse the teacher panel'));
    expect(find.byType(PaperPanel), findsNothing);
    expect(h.app.settings.panelOpen, isFalse);
    await h.press(find.byType(TeacherButton));
    expect(find.byType(PaperPanel), findsOneWidget);
    await h.leave();
  });

  testWidgets('without a model a passage is matched on the device', (
    tester,
  ) async {
    final h = await reader(tester, model: null);
    await h.selectAll();
    expect(find.text('Explaining needs a model. '), findsOneWidget);
    final explain = find.widgetWithText(TextButton, 'Explain');
    if (explain.evaluate().isNotEmpty) {
      expect(tester.widget<TextButton>(explain).onPressed, isNull);
    }
    h.papers.reply =
        'I looked for course ideas in this passage and found none.';
    await h.press(find.bySemanticsLabel('More'));
    await h.press(find.text('What do I need first?').last);
    expect(h.papers.calls, contains('paperNeeds $paperId'));
    expect(h.papers.paperTurnRequests, isEmpty);
    expect(find.text(h.papers.reply), findsOneWidget);
    await h.leave();
  });

  testWidgets('Ask sends the passage with the question, under its page', (
    tester,
  ) async {
    final h = await reader(tester);
    await h.selectAll();
    final passage = h.pdf.selection!.text;
    await h.press(find.text('Ask'));
    expect(find.byKey(const ValueKey('quote chip')), findsOneWidget);
    expect(find.textContaining('❝ p. 1 · '), findsOneWidget);
    // Kept lit once the selection itself has gone.
    expect(h.chat.shownPins.single.pinId, attachedPin);
    expect(h.chat.replyFocus.hasFocus, isTrue);
    await h.say('Why the square root?');
    final request = h.papers.paperTurnRequests.single;
    expect(request.focus, PaperFocus.general);
    expect(request.passage!.text, passage);
    expect(request.passage!.wholePage, isFalse);
    expect(request.page, 1);
    expect(request.spoken, isFalse);
    expect(find.text('Page 1'), findsOneWidget);
    // Under the question, and still on the chip for the next one.
    expect(find.textContaining('❝ p. 1 · $passage'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('quote chip')), findsOneWidget);
    expect(find.text('Why the square root?'), findsOneWidget);
    expect(find.text(h.papers.reply), findsOneWidget);
    await h.leave();
  });

  testWidgets('with nothing selected the page goes, unless it is removed', (
    tester,
  ) async {
    final h = await reader(tester);
    expect(find.text('❝ p. 1 · this page'), findsOneWidget);
    await h.say('What is this about?');
    final first = h.papers.paperTurnRequests.single.passage!;
    expect(first.wholePage, isTrue);
    expect(first.text, contains('marble'));
    // Words stay apart, though the PDF's spaces are pieces of their own.
    expect(first.text, contains('A marble sorter'));
    await h.press(find.bySemanticsLabel('Remove passage'));
    expect(find.byKey(const ValueKey('quote chip')), findsNothing);
    await h.say('And the paper?');
    expect(h.papers.paperTurnRequests.last.passage, isNull);
    await h.leave();
  });

  testWidgets('Explain and Quiz me go at once; practice is marked', (
    tester,
  ) async {
    final studio = PaperStudio()..formula = true;
    final h = await reader(tester, studio: studio);
    await h.selectAll();
    await h.press(find.text('Ask'));
    expect(find.text(formulaLine), findsOneWidget);
    await h.press(find.text('Quiz me'));
    await h.pumpPdf(() => !h.chat.busy);
    final request = studio.paperTurnRequests.single;
    expect(request.focus, PaperFocus.quizSection);
    expect(request.passage!.maybeFormula, isTrue);
    expect(find.textContaining(practiceMark), findsOneWidget);
    await h.selectAll();
    await h.press(find.text('Explain'));
    await h.pumpPdf(() => !h.chat.busy);
    expect(studio.paperTurnRequests.last.message, explainWords);
    await h.leave();
  });

  testWidgets("a model's suggestions stand in place of the chips", (
    tester,
  ) async {
    final studio = PaperStudio()..offered = const ['And then?'];
    final h = await reader(tester, studio: studio);
    expect(find.text('What is this page saying?'), findsOneWidget);
    await h.press(find.text('What is this page saying?'));
    await h.pumpPdf(() => !h.chat.busy);
    expect(find.text('What is this page saying?'), findsOneWidget);
    await h.press(find.text('And then?'));
    await h.pumpPdf(() => !h.chat.busy);
    expect(studio.paperTurnRequests.last.message, 'And then?');
    await h.leave();
  });

  testWidgets('the first send to a server asks; Not now keeps the words', (
    tester,
  ) async {
    final studio = PaperStudio()
      ..paperSent = const PaperSent(
        providerLine: 'Anthropic',
        passage: 'p',
        needsConsent: true,
      );
    final h = await reader(tester, studio: studio, model: claude);
    await tester.enterText(find.byKey(replyFieldKey), 'Why?');
    await h.pumpPdf();
    await h.press(find.bySemanticsLabel('Send'));
    expect(find.textContaining('are sent to Claude'), findsWidgets);
    expect(find.text(pagesQuestion), findsOneWidget);
    await h.press(find.text('Not now'));
    expect(studio.paperTurnRequests, isEmpty);
    expect(h.chat.draft, 'Why?');
    await h.press(find.bySemanticsLabel('Send'));
    await h.press(find.text('Yes'));
    await h.press(find.text("Don't ask again for papers"));
    await h.press(find.text('Send').last);
    await h.pumpPdf(() => !h.chat.busy);
    expect(studio.paperTurnRequests, hasLength(1));
    expect(studio.knowledgeCalls, contains('setTeacherSharing true'));
    expect(h.secrets.values['papers.noAsk.claude'], isNotNull);
    await h.say('Again?');
    expect(studio.paperTurnRequests, hasLength(2));
    expect(find.text(pagesQuestion), findsNothing);
    await h.leave();
  });

  testWidgets('What is sent and Clear; a cleared thread is read again', (
    tester,
  ) async {
    final studio = PaperStudio()
      ..paperSent = const PaperSent(
        providerLine: '',
        aboutYou: 'Rows and columns.',
        passage: 'The page words.',
        needsConsent: false,
      );
    final h = await reader(tester, studio: studio);
    await h.say('Why?');
    await h.press(find.bySemanticsLabel('Conversation menu'));
    await h.press(find.text('What is sent?').last);
    expect(find.text(nothingLeaves), findsOneWidget);
    expect(find.text('Rows and columns.'), findsOneWidget);
    await h.press(find.text('Close'));
    await h.press(find.bySemanticsLabel('Conversation menu'));
    await h.press(find.text("Clear this paper's conversation"));
    await h.press(find.text('Clear'));
    await h.pumpPdf(() => h.chat.messages.isEmpty);
    expect(studio.calls, contains('clearPaperThread $paperId'));
    expect(find.text(studio.reply), findsNothing);
    await h.leave();
  });

  testWidgets('a narrow window has the Ask bar, then a sheet across it', (
    tester,
  ) async {
    for (final size in [phone, tablet]) {
      final h = await reader(tester, size: size);
      expect(find.byType(PaperPanel), findsNothing);
      h.app.paper!.goToPage(2);
      await h.pumpPdf(() => h.pdf.page == 2);
      final zoom = h.pdf.zoom;
      await h.press(find.text(askBarLabel));
      final sheet = tester.getRect(find.byType(PaperPanel));
      expect(sheet.width, size.width);
      expect(sheet.bottom, size.height);
      expect(h.pdf.page, 2);
      expect(h.pdf.zoom, closeTo(zoom, .001));
      // The box keeps its focus while the words arrive under a keyboard.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await h.pumpPdf();
      for (final words in ['W', 'Wh', 'Why']) {
        tester.testTextInput.enterText(words);
        await tester.pump();
        expect(h.chat.replyFocus.hasFocus, isTrue);
      }
      expect(
        tester.getRect(find.byKey(messageBoxKey)).bottom,
        lessThanOrEqualTo(size.height - 300),
      );
      tester.view.resetViewInsets();
      await h.press(find.bySemanticsLabel('Close conversation'));
      expect(find.byType(PaperPanel), findsNothing);
      expect(h.pdf.page, 2);
      await h.leave();
    }
  });

  testWidgets('a picture of a page says what can still be done', (
    tester,
  ) async {
    final studio = PaperStudio()
      ..pdfFixture = 'test/fixtures/papers/image_only.pdf'
      ..addTestPaper();
    expect(File(studio.pdfFixture).existsSync(), isTrue);
    studio.addTestPaper();
    final h = await reader(tester, studio: studio);
    await h.pumpPdf(() => h.chat.pageIsImage);
    expect(find.text(pictureLine), findsOneWidget);
    expect(find.text('❝ p. 1 · page image (not readable)'), findsOneWidget);
    await h.say('What is here?');
    final passage = studio.paperTurnRequests.single.passage!;
    expect(passage.text, isEmpty);
    expect(passage.wholePage, isTrue);
    await h.leave();
  });

  testWidgets('voice turns pages, and asks about what is selected', (
    tester,
  ) async {
    final io = FakeSpeechIo();
    final h = await reader(tester, speech: io);
    await h.press(find.bySemanticsLabel('Talk with the teacher'));
    io.hear('next');
    await h.pumpPdf(() => h.pdf.page == 2);
    await h.pumpPdf(() => io.listening != null);
    io.hear('back');
    await h.pumpPdf(() => h.pdf.page == 1);
    await h.selectAll();
    await h.pumpPdf(() => io.listening != null);
    io.hear('why does this matter');
    await h.pumpPdf(() => h.papers.paperTurnRequests.isNotEmpty);
    await h.pumpPdf(() => !h.chat.busy);
    final request = h.papers.paperTurnRequests.single;
    expect(request.spoken, isTrue);
    expect(request.passage!.wholePage, isFalse);
    // The reply is read aloud.
    await h.pumpPdf(() => io.spoken.any((s) => s.contains('gradients')));
    await h.leave();
    await tester.pump(noticeTime);
  });
}
