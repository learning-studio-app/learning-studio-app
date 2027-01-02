import 'package:learning_studio/lesson/message_box.dart';
import 'package:learning_studio/papers/paper_chat.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/voice/speech_io.dart';
import 'package:learning_studio/voice/no_speech_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:pdfrx/pdfrx.dart';

import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'papers_helpers.dart';

const paperId = 'arxiv-1706.03762';

/// A studio whose paper turns and on-device answers reach the thread, as the
/// core's do.
class PaperStudio extends FakeStudio {
  PaperStudio() {
    addTestPaper();
  }

  bool formula = false;

  /// What the teacher's stored reply carries.
  String reply = 'The scale keeps the gradients large.';
  List<Card> cards = const [];
  List<String> offered = const [];
  int _n = 0;

  ThreadMessage said(
    MessageRole role,
    String text, {
    int page = 1,
    String? quote,
    List<Card> cards = const [],
    List<String> suggestions = const [],
    bool practice = false,
    String? whyConceptId,
    bool model = false,
  }) => ThreadMessage(
    msgId: 'm${_n++}',
    at: '2026-01-01T00:00:00Z',
    pageId: '',
    role: role,
    source: role == MessageRole.learner
        ? MessageSource.learner
        : model
        ? MessageSource.model
        : MessageSource.onDeviceCheck,
    textMd: text,
    stopped: false,
    cards: cards,
    suggestions: suggestions,
    page: page,
    quote: quote,
    practice: practice,
    whyConceptId: whyConceptId,
    model: model
        ? ModelTag(
            provider: ProviderKind.local,
            model: 'llama3.2',
            host: HostClass.thisDevice,
            inputTokens: BigInt.from(10),
            outputTokens: BigInt.from(10),
            readPages: false,
          )
        : null,
  );

  void _add(ThreadMessage m) =>
      paperThreads[paperId] = [...?paperThreads[paperId], m];

  @override
  Stream<TurnEvent> paperTurn({
    required PaperTurnRequest request,
    String? apiKey,
  }) async* {
    paperTurnRequests.add(request);
    _add(
      said(
        MessageRole.learner,
        request.message,
        page: request.passage?.page ?? request.page,
        quote: request.passage?.wholePage ?? true
            ? null
            : request.passage!.text,
      ),
    );
    final answer = said(
      MessageRole.teacher,
      reply,
      page: request.passage?.page ?? request.page,
      cards: cards,
      suggestions: offered,
      practice: request.focus == PaperFocus.quizSection,
      model: true,
    );
    yield TurnEvent.started(msgId: answer.msgId);
    yield TurnEvent.text(reply);
    _add(answer);
    yield TurnEvent.done(messages: [answer]);
  }

  @override
  Future<PaperNeeds> paperNeeds({
    required String paperId,
    PaperPassage? passage,
    String? message,
  }) async {
    final found = await super.paperNeeds(
      paperId: paperId,
      passage: passage,
      message: message,
    );
    // The core keeps the question with its answer.
    _add(
      said(
        MessageRole.learner,
        message ?? focusWords[PaperFocus.checkPrereqs]!,
        page: passage?.page ?? 1,
      ),
    );
    _add(
      said(MessageRole.teacher, reply, page: passage?.page ?? 1, cards: cards),
    );
    return found;
  }

  @override
  Future<bool> looksLikeFormula({required String text}) async => formula;
}

const local = ProviderProfile(
  kind: ProviderKind.local,
  baseUrl: 'http://localhost:11434/v1',
  model: 'llama3.2',
);
const claude = ProviderProfile(
  kind: ProviderKind.claude,
  baseUrl: 'https://api.anthropic.com',
  model: 'claude-opus-5-6',
);

/// The reader open on the test paper, with [model] as the teacher's.
Future<Harness> reader(
  WidgetTester tester, {
  PaperStudio? studio,
  Size size = laptop,
  ProviderProfile? model = local,
  SpeechIo speech = const NoSpeechIo(),
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    studio: studio ?? PaperStudio(),
    speech: speech,
  );
  if (model != null) {
    await h.app.saveSettings(
      providers: [model],
      activeProvider: () => model.kind,
    );
  }
  await h.app.saveSettings(introSeen: true);
  await h.read(paperId);
  return h;
}

extension Beside on Harness {
  PaperStudio get papers => studio as PaperStudio;
  PaperChat get chat => app.paper!.chat;

  Future<void> press(Finder finder) async {
    await tester.tap(finder);
    await pumpPdf();
  }

  Future<void> selectAll() async {
    final viewer = tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
    await tester.runAsync(() => viewer.textSelectionDelegate.selectAllText());
    await pumpPdf(() => pdf.selection != null);
  }

  Future<void> say(String text) async {
    await tester.enterText(find.byKey(replyFieldKey), text);
    await pumpPdf();
    await press(find.bySemanticsLabel('Send'));
    await pumpPdf(() => !chat.busy);
  }
}
