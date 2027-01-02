// What a run on a tablet with a real model asked for: the passage that stays,
// the privacy line for a server at home, rules and quotes, openers that keep to
// their formula, the side menu beside a paper, and a photo Android kept.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/papers/privacy_sheet.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/markdown/markdown_view.dart';
import 'package:learning_studio/widgets/markdown/maths.dart';
import 'package:learning_studio/widgets/markdown/parser.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'math_view_test.dart' show pump;
import 'paper_panel_helpers.dart';
import 'papers_helpers.dart';

void main() {
  setUpAll(startPdfium);

  test('a rule and a quote are drawn, not shown as signs', () {
    final blocks = parseMarkdown('One\n\n---\n\n- - -\n- a');
    expect(blocks.map((b) => b.runtimeType), [
      MdParagraph,
      MdRule,
      MdRule,
      MdList,
    ]);
    expect(splitQuotes('Said:\n> a\n> b\nDone'), [
      (quoted: false, text: 'Said:'),
      (quoted: true, text: 'a\nb'),
      (quoted: false, text: 'Done'),
    ]);
    // Neither code nor a formula is a quote.
    expect(splitQuotes('```\n> x\n```\n\$\$\n> 0\n\$\$').single.quoted, false);
    expect(mathHead.stringMatch('the key ('), '(');
    expect(mathHead.stringMatch('a “['), '“[');
    expect(mathHead.stringMatch('plain '), isNull);
  });

  testWidgets('the sign of a quote and the dashes of a rule are not text', (
    tester,
  ) async {
    await pump(tester, const MarkdownView('One\n\n---\n\n> Two'));
    expect(find.byType(Divider), findsOneWidget);
    expect(find.textContaining('---'), findsNothing);
    expect(find.textContaining('>'), findsNothing);
    expect(find.textContaining('Two'), findsOneWidget);
  });

  testWidgets('a server on your network is told what is sent to it', (
    tester,
  ) async {
    final studio = FakeStudio();
    ProviderProfile at(String url) =>
        ProviderProfile(kind: ProviderKind.local, baseUrl: url, model: 'm');
    final plain = paperPrivacyLine(studio, at('http://192.168.1.20:11434/v1'))!;
    expect(plain, contains('The passage you select'));
    expect(plain, contains('sent to 192.168.1.20 on your network'));
    expect(plain, endsWith('The connection is not encrypted.'));
    expect(
      paperPrivacyLine(studio, at('https://box.local/v1')),
      endsWith('The PDF itself is not.'),
    );
  });

  testWidgets('the passage stays for follow-ups, is quoted once, and goes '
      'with the page', (tester) async {
    final h = await reader(tester);
    final chat = h.chat;
    await h.selectAll();
    await h.pumpPdf(() => chat.attached != null);
    final words = chat.attached!.text;
    unawaited(chat.ask(PaperFocus.explainAtLevel));
    await h.pumpPdf(() => !chat.busy);
    await h.pumpPdf();
    expect(chat.attached?.text, words);
    unawaited(chat.ask(PaperFocus.general, 'And why?'));
    await h.pumpPdf(() => !chat.busy);
    await h.pumpPdf();
    expect(chat.attached?.text, words);
    expect(find.textContaining('❝ p. 1 · '), findsNWidgets(2));
    // One under the first message, one on the chip.
    h.app.paper!.goToPage(2);
    await h.pumpPdf(() => h.pdf.page == 2);
    expect(chat.attached, isNull);
    await h.leave();
  });

  testWidgets('the side menu lights where a paper was opened from', (
    tester,
  ) async {
    final h = await reader(tester);
    await h.leave();
    h.app.push(Screen.library);
    await h.pumpPdf();
    await h.read();
    expect(h.app.paperFrom, Screen.library);
    await h.leave();
    h.app.go(Screen.concepts);
    await h.pumpPdf();
    await h.read();
    expect(h.app.destination, Screen.concepts);
    await h.leave();
  });

  testWidgets('a photo Android kept goes to the step it was taken for', (
    tester,
  ) async {
    final secrets = FakeSecrets()
      ..values['material.pendingStep'] =
          '{"series":"s","lecture":"L01","step":"L01.S01","number":1,'
          '"camera":true}';
    final files = FakeFiles()..lost = '/nowhere/slides.pptx';
    await pumpApp(tester, files: files, secureStore: secrets);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(secrets.values, isNot(contains('material.pendingStep')));
  });
}
