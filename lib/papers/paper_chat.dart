/// One paper's conversation (R29.12–R29.17): the attached passage, what is sent
/// and what comes back. The panel draws it; voice speaks it.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../lesson/ask_bar.dart' show askBarLabel;
import '../lesson/teacher_host.dart';
import '../lesson/turns.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart' show uuidV4;
import '../voice/voice_session.dart';
import 'paper_controller.dart';
import 'pdf_view.dart' show attachedPin;
import 'privacy_sheet.dart';

export 'pdf_view.dart' show attachedPin;

const explainWords = 'Explain this passage at my level.';

const focusWords = {
  PaperFocus.explainAtLevel: explainWords,
  PaperFocus.deriveMath: 'Derive the maths in this passage.',
  PaperFocus.quizSection: 'Quiz me on this passage.',
  PaperFocus.hiddenAssumptions: 'What does this assume?',
  PaperFocus.checkPrereqs: 'What do I need first?',
  PaperFocus.compareRelated: 'Compare with related work.',
};

/// A passage the learner chose, waiting to be asked about.
class Attached {
  Attached({
    required this.page,
    required this.text,
    this.rects = const [],
    this.pinId,
    this.label,
    this.typed = false,
    this.markId,
  });

  /// The part of a picture it is.
  final String? markId;

  /// What the chip calls it, for a part of a picture.
  final String? label;

  /// The words were typed by the learner from a picture.
  final bool typed;

  final int page;
  final String text;
  final List<PageRect> rects;
  final String? pinId;

  /// The words the PDF gives for it may be wrong.
  bool formula = false;

  /// The learner chose **Ask** for it, not merely selected it.
  bool asked = false;
}

class PaperChat extends ChangeNotifier implements TeacherHost {
  PaperChat(this.paper) {
    _version = app.version;
    _page = paper.page;
    app.addListener(_onApp);
    paper.addListener(_onPaper);
    paper.pdf.addListener(_onPdf);
    unawaited(load());
  }

  final PaperController paper;

  @override
  AppController get app => paper.app;

  String get paperId => paper.paperId;

  @override
  late final VoiceSession voice = _voice = PaperVoice(this);
  VoiceSession? _voice;

  @override
  final replyFocus = FocusNode(debugLabel: 'paper reply');

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  // ------------------------------------------------------------ the panel

  /// A wide window: the sheet stands beside the paper and stays.
  bool beside = false;
  bool _sheet = false;
  bool full = false;

  bool get open => beside ? app.settings.panelOpen : _sheet;

  @override
  bool get askOpen => !beside && _sheet;

  @override
  bool unread = false;

  @override
  String get askLabel => askBarLabel;

  @override
  void openPanel() {
    unread = false;
    if (beside) {
      if (!app.settings.panelOpen) unawaited(app.saveSettings(panelOpen: true));
    } else {
      _sheet = true;
      // The passage stays in view above the sheet.
      final a = attached;
      if (a != null) unawaited(paper.pdf.reveal(a.page, a.rects));
    }
    notifyListeners();
  }

  @override
  void openAsk() {
    openPanel();
    focusReply();
  }

  void close() {
    full = false;
    replyFocus.unfocus();
    if (beside) {
      unawaited(app.saveSettings(panelOpen: false));
    } else {
      _sheet = false;
    }
    notifyListeners();
  }

  void setFull(bool value) {
    full = value;
    notifyListeners();
  }

  @override
  void focusReply() {
    // After the panel has been built.
    if (replyFocus.context == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) replyFocus.requestFocus();
      });
      WidgetsBinding.instance.scheduleFrame();
    } else {
      replyFocus.requestFocus();
    }
  }

  @override
  void pinReply() {}

  // ------------------------------------------------------------ the thread

  List<ThreadMessage> thread = const [];
  bool hasEarlier = false;
  PaperBrief? brief;

  /// The learner's words while the stored thread does not have them.
  final List<(ThreadMessage, Set<String>)> _echoes = [];
  int _echo = 0;

  /// Stored messages and the words still on their way.
  List<ThreadMessage> get messages => [
    ...thread,
    for (final (m, _) in _echoes) m,
  ];

  late int _version;

  /// What the brief's words depend on; a change reads it again.
  (int?, bool, String?, String?) get _briefFacts => (
    paper.view.summary.totalPages,
    paper.scanned,
    profile?.kind.name,
    profile?.model,
  );
  (int?, bool, String?, String?)? _briefFor;

  /// The core is told only once the pages are known to be pictures.
  Future<PaperBrief> _askBrief() => app.studio.paperBrief(
    paperId: paperId,
    hasText: paper.scanned ? false : null,
  );

  Future<void> _freshBrief() async {
    if (paper.gone || _briefFor == null || _briefFor == _briefFacts) return;
    _briefFor = _briefFacts;
    try {
      brief = await _askBrief();
    } on StudioError catch (e) {
      if (!paper.gone) app.handle(e);
    }
    notifyListeners();
  }

  /// Read again, such as once the reader's first place has been saved.
  Future<void> briefAgain() async {
    if (paper.gone) return;
    try {
      brief = await _askBrief();
      _briefFor = _briefFacts;
    } on StudioError catch (e) {
      if (!paper.gone) app.handle(e);
    }
    notifyListeners();
  }

  Future<void> load() async {
    if (paper.gone) return;
    try {
      final found = await _askBrief();
      brief = found;
      _briefFor = _briefFacts;
    } on StudioError catch (e) {
      if (!paper.gone) app.handle(e);
    }
    await reload();
  }

  /// The newest messages; earlier ones already read are kept.
  Future<void> reload() async {
    if (paper.gone) return;
    try {
      final page = await app.studio.paperThread(paperId: paperId);
      if (_disposed) return;
      final first = page.messages.firstOrNull?.msgId;
      final at = first == null
          ? -1
          : thread.indexWhere((m) => m.msgId == first);
      if (at > 0) {
        thread = [...thread.take(at), ...page.messages];
      } else {
        thread = page.messages;
        hasEarlier = page.hasMore;
      }
      _echoes.removeWhere(
        (echo) => thread.any(
          (m) =>
              m.role == MessageRole.learner &&
              m.textMd == echo.$1.textMd &&
              !echo.$2.contains(m.msgId),
        ),
      );
    } on StudioError catch (e) {
      if (!paper.gone) app.handle(e);
    }
    notifyListeners();
  }

  bool _loadingEarlier = false;

  Future<void> loadEarlier() async {
    if (!hasEarlier || _loadingEarlier || thread.isEmpty) return;
    _loadingEarlier = true;
    try {
      final page = await app.studio.paperThread(
        paperId: paperId,
        before: thread.first.msgId,
      );
      thread = [...page.messages, ...thread];
      hasEarlier = page.hasMore;
    } on StudioError catch (e) {
      if (!paper.gone) app.handle(e);
    }
    _loadingEarlier = false;
    notifyListeners();
  }

  void _onApp() {
    if (paper.gone) return;
    // Such as **Clear** in Contents, or a model chosen in Settings.
    if (app.version != _version) {
      _version = app.version;
      // A cleared conversation has nothing left to keep.
      if (turn != null && !turn!.running) turn = null;
      if (turn == null) _echoes.clear();
      unawaited(load());
    } else {
      unawaited(_freshBrief());
    }
    notifyListeners();
  }

  // ------------------------------------------------------------ the passage

  /// The passage the learner chose. It stays for follow-ups until they take it
  /// off, choose another or turn the page.
  Attached? attached;

  /// The page on screen when it was attached, until its own page is reached.
  int? _from;

  /// The figure or demo the next message is about.
  @override
  String? figureAbout;

  @override
  void askAbout(String about) {
    figureAbout = about;
    openAsk();
    notifyListeners();
  }

  @override
  void dropAbout() {
    figureAbout = null;
    notifyListeners();
  }

  /// **✕** on "this page": the next message is about the paper.
  bool noPage = false;

  late int _page;
  PdfSelectionKey? _selected;

  /// The page on screen is a picture; its words cannot be read.
  bool pageIsImage = false;
  int? _imageChecked;

  /// The highlight for what is attached or was just asked about.
  PaperPin? get highlight {
    final a = attached;
    if (a == null || a.rects.isEmpty || !open) return null;
    return PaperPin(
      pinId: attachedPin,
      page: a.page,
      quote: a.text,
      rects: a.rects,
      createdAt: '',
    );
  }

  void _onPaper() {
    final page = paper.page;
    if (page != _page) {
      _page = page;
      noPage = false;
      final a = attached;
      if (a != null) {
        if (page == a.page) {
          _from = null;
        } else if (page != _from) {
          attached = null;
        }
      }
      notifyListeners();
    }
    _typedOnMark();
    unawaited(_freshBrief());
    unawaited(_lookAtPage());
  }

  /// A part of a picture is asked about with the words of its note, which may
  /// be typed, or changed, after it was chosen.
  void _typedOnMark() {
    final a = attached;
    if (a?.markId == null) return;
    final mark = paper.marks.where((m) => m.id == a!.markId).firstOrNull;
    if (mark == null) return;
    final typed = mark.note?.bodyMd.trim() ?? '';
    if (typed == a!.text) return;
    attached = Attached(
      page: a.page,
      text: typed,
      pinId: a.pinId,
      label: a.label,
      typed: typed.isNotEmpty,
      markId: a.markId,
    )..asked = a.asked;
    notifyListeners();
  }

  void _onPdf() {
    final s = paper.pdf.selection;
    if (s == null) {
      _selected = null;
      return;
    }
    final key = (s.page, s.text);
    if (key == _selected) return;
    _selected = key;
    attach(Attached(page: s.page, text: s.text, rects: s.rects));
  }

  Future<void> _lookAtPage() async {
    final page = paper.page;
    if (!paper.pdf.ready || page == _imageChecked) return;
    _imageChecked = page;
    final text = await paper.pdf.pageText(page);
    if (_disposed || paper.page != page) return;
    final image = text?.isImage ?? false;
    if (image != pageIsImage) {
      pageIsImage = image;
      notifyListeners();
    }
  }

  void attach(Attached passage) {
    attached = passage;
    _from = passage.page == paper.page ? null : paper.page;
    notifyListeners();
    if (passage.typed || passage.text.isEmpty) return;
    unawaited(
      app.studio.looksLikeFormula(text: passage.text).then((formula) {
        passage.formula = formula;
        notifyListeners();
      }),
    );
  }

  void detach() {
    if (attached != null) {
      attached = null;
      paper.pdf.clearSelection();
    } else {
      noPage = true;
    }
    notifyListeners();
  }

  /// The selection was pinned or noted instead: it is not what will be asked,
  /// unless the learner said **Ask** first.
  void dropSelected() {
    if (attached == null || attached!.asked) return;
    attached = null;
    notifyListeners();
  }

  /// The words of a page, the one on screen by default, in reading order; null
  /// for a picture.
  Future<String?> pageWords([int? number]) async {
    final page = number ?? paper.page;
    if (!paper.pdf.ready) return null;
    final text = await paper.pdf.pageText(page);
    if (text == null || text.isImage) return null;
    final blocks = await paper.pdf.pageBlocks(page);
    return blocks.isEmpty
        ? text.text
        : app.studio.pageReadingOrder(blocks: blocks);
  }

  Future<PaperPassage?> _passage(Attached? chosen) async {
    if (chosen != null) {
      return PaperPassage(
        page: chosen.page,
        text: chosen.text,
        pinId: chosen.pinId,
        wholePage: false,
        maybeFormula:
            !chosen.typed &&
            await app.studio.looksLikeFormula(text: chosen.text),
        typedFromPicture: chosen.typed,
      );
    }
    if (noPage || !paper.readable || !paper.pdf.ready) return null;
    return PaperPassage(
      page: paper.page,
      text: await pageWords() ?? '',
      wholePage: true,
      maybeFormula: false,
    );
  }

  Future<PaperTurnRequest> request(
    PaperFocus focus,
    String message, {
    Attached? chosen,
    bool spoken = false,
  }) async {
    final passage = await _passage(chosen);
    return PaperTurnRequest(
      turnId: uuidV4(),
      paperId: paperId,
      focus: focus,
      message: message,
      passage: passage,
      page: paper.page,
      sectionId: paper.sectionAt(paper.page),
      pastLimit: _pastLimit,
      spoken: spoken,
      step: paper.from,
      about: figureAbout,
      // Not sent: it says where on the page the passage is.
      pageText: passage == null
          ? null
          : passage.wholePage
          ? passage.text
          : await pageWords(passage.page),
    );
  }

  // ------------------------------------------------------------ asking

  ProviderProfile? get profile => activeProfile(app.settings);
  bool get hasModel => profile != null;

  HostClass get hostClass {
    final p = profile;
    return p == null
        ? HostClass.internet
        : app.studio.hostClass(baseUrl: p.baseUrl);
  }

  @override
  String? get modelPrivacyLine =>
      profile == null ? null : paperPrivacyLine(app.studio, profile!);

  /// Kept by the app, so that leaving the paper loses nothing.
  @override
  String get draft => app.drafts['paper:$paperId'] ?? '';
  set draft(String value) => app.drafts['paper:$paperId'] = value;

  @override
  void setDraft(String value) {
    draft = value;
    notifyListeners();
  }

  /// Between pressing Send and the reply beginning.
  @override
  bool sending = false;

  @override
  double? get mediaTimeS => null;

  /// The turn streaming, failed or held at the limit.
  Turn? turn;
  PaperTurnRequest? _request;

  /// The focus of the turn shown, for its "Practice" mark.
  PaperFocus get focus => _request?.focus ?? PaperFocus.general;

  @override
  bool get speaking => turn?.running ?? false;

  bool get busy => sending || speaking;

  @override
  Future<void> send() async {
    final text = draft.trim();
    if (text.isEmpty || busy) return;
    await _ask(PaperFocus.general, text, chosen: attached, typed: true);
  }

  /// A message that was said; a passage selected by touch goes with it.
  Future<void> sendSpoken(String text) async {
    if (busy) return setDraft('$draft $text'.trim());
    await _ask(PaperFocus.general, text, chosen: attached, spoken: true);
  }

  /// A chip or a selection action.
  Future<void> ask(PaperFocus focus, [String? words]) async {
    openPanel();
    if (busy) return;
    final text = words ?? focusWords[focus]!;
    // Matched on this device, with or without a model (UX §7.9.5).
    await _ask(focus, text, chosen: attached);
  }

  Future<void> _ask(
    PaperFocus focus,
    String text, {
    Attached? chosen,
    bool typed = false,
    bool spoken = false,
  }) async {
    sending = true;
    notifyListeners();
    final onDevice = !hasModel || focus == PaperFocus.checkPrereqs;
    PaperTurnRequest made;
    try {
      made = await request(focus, text, chosen: chosen, spoken: spoken);
      if (!onDevice && !await allowSending(this, made)) {
        // Nothing went: the words stay where they can be sent from.
        if (spoken) draft = '$draft $text'.trim();
        return;
      }
    } on StudioError catch (e) {
      app.handle(e);
      return;
    } finally {
      sending = false;
      notifyListeners();
    }
    if (_disposed) return;
    if (typed) draft = '';
    if (figureAbout == made.about) figureAbout = null;
    final quote = chosen?.text;
    _echoes.add((
      ThreadMessage(
        msgId: 'local:${_echo++}',
        at: '',
        pageId: '',
        role: MessageRole.learner,
        source: MessageSource.learner,
        textMd: text,
        stopped: false,
        cards: const [],
        suggestions: const [],
        page: made.passage?.page ?? made.page,
        quote: quote,
        practice: false,
        about: made.about,
      ),
      {for (final m in thread) m.msgId},
    ));
    // Kept for follow-ups: a note or a pin made next is of something else.
    chosen?.asked = true;
    unawaited(paper.pdf.clearSelection());
    if (onDevice) {
      turn = null;
      await _onDevice(made);
    } else {
      await _run(made);
    }
  }

  Future<void> _onDevice(PaperTurnRequest made) async {
    sending = true;
    notifyListeners();
    try {
      await app.studio.paperNeeds(
        paperId: paperId,
        passage: made.passage,
        message: made.focus == PaperFocus.general ? made.message : null,
      );
    } on StudioError catch (e) {
      app.handle(e);
    }
    sending = false;
    await reload();
  }

  Future<void> _run(PaperTurnRequest made) async {
    _request = made;
    final now = turn = Turn(TurnKind.answer, pageId: paperId)..running = true;
    now.id = made.turnId;
    notifyListeners();
    try {
      final key = await app.activeKey();
      if (!now.stopped && !_disposed) {
        await for (final event in app.studio.paperTurn(
          request: made,
          apiKey: key,
        )) {
          switch (event) {
            case TurnEvent_Started(:final msgId):
              now.msgId = msgId;
            case TurnEvent_Cards() || TurnEvent_Plan():
              break;
            case TurnEvent_Text(:final field0):
              now.text += field0;
            case TurnEvent_Done(:final messages):
              now.messages = messages;
            case TurnEvent_Failed(:final field0):
              now.failure = field0;
            case TurnEvent_LimitReached(:final replies):
              now.limit = replies;
          }
          notifyListeners();
        }
      }
    } on Object catch (e) {
      if (e is StudioError && !paper.gone) app.handle(e);
      now.failure = const TurnFailure(
        kind: FailureKind.server,
        host: '',
        fellBack: false,
      );
    }
    if (_disposed) return;
    await reload();
    now.running = false;
    if (now.failure == null && now.limit == null) {
      // The stored messages stand in its place; any the thread has not caught
      // up with are added.
      final have = {for (final m in thread) m.msgId};
      thread = [
        ...thread,
        for (final m in now.messages)
          if (!have.contains(m.msgId)) m,
      ];
      turn = null;
      if (!open) unread = true;
    }
    notifyListeners();
  }

  @override
  void stop() {
    final now = turn;
    if (now == null || now.stopped) return;
    now.stopped = true;
    notifyListeners();
    unawaited(app.studio.stopTurn(turnId: now.id));
  }

  /// **Keep going** past the reply limit, here and from now on.
  bool _pastLimit = false;

  Future<void> keepGoing() async {
    _pastLimit = true;
    await retry();
  }

  Future<void> retry() async {
    final made = _request;
    if (made == null || busy) return;
    await _run(
      PaperTurnRequest(
        turnId: uuidV4(),
        paperId: made.paperId,
        focus: made.focus,
        message: made.message,
        passage: made.passage,
        page: made.page,
        sectionId: made.sectionId,
        pageText: made.pageText,
        spoken: made.spoken,
        about: made.about,
        pastLimit: _pastLimit,
      ),
    );
  }

  Future<void> tryModelAgain() async {
    await app.studio.retryModel();
    await retry();
  }

  /// Lights a pinned passage, with its actions.
  void showPin(String pinId) {
    final pin = paper.view.pins.where((p) => p.pinId == pinId).firstOrNull;
    if (pin != null) paper.tapPin(pin);
  }

  List<PaperPin> _pins = const [], _shown = const [];
  PaperPin? _lit;

  /// The learner's pins and the passage asked about. The same list until one
  /// changes, so that the pages are not drawn again for each word of a reply.
  List<PaperPin> get shownPins {
    final pins = paper.view.pins;
    final lit = highlight;
    if (identical(pins, _pins) &&
        lit?.page == _lit?.page &&
        lit?.quote == _lit?.quote &&
        (lit == null) == (_lit == null)) {
      return _shown;
    }
    _pins = pins;
    _lit = lit;
    return _shown = lit == null ? pins : [...pins, lit];
  }

  /// A selection action or a paragraph's: the passage goes with the question.
  /// With no [focus], the cursor waits in the box for the learner's words.
  void about(Attached passage, [PaperFocus? focus]) {
    attach(passage..asked = true);
    unawaited(paper.pdf.clearSelection());
    focus == null ? openAsk() : unawaited(ask(focus));
  }

  /// Cards that were opened out.
  final Set<String> opened = {};

  void toggle(String key) {
    if (!opened.remove(key)) opened.add(key);
    notifyListeners();
  }

  /// A page the panel sent the reader to; the reader offers the way back.
  void goTo(int page) {
    final from = paper.page;
    if (page == from) return;
    paper.goToPage(page);
    paper.offerBack(from);
    // A sheet over the page would hide where it went.
    if (!beside && full) setFull(false);
  }

  @override
  void dispose() {
    _disposed = true;
    final now = turn;
    if (now != null && now.running) {
      app.studio.stopTurn(turnId: now.id).catchError((_) {});
    }
    app.removeListener(_onApp);
    paper.removeListener(_onPaper);
    paper.pdf.removeListener(_onPdf);
    _voice?.dispose();
    replyFocus.dispose();
    super.dispose();
  }
}

typedef PdfSelectionKey = (int, String);
