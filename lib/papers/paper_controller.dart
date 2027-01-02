import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app/app_controller.dart';
import '../src/rust/api/types.dart';
import 'fetch.dart';
import 'page_text.dart';
import 'paper_notes.dart';
import 'picture_marks.dart';
import 'paper_chat.dart';
import 'pdf_view.dart';

const pinnedFor = Duration(seconds: 4);
const backChipFor = Duration(seconds: 8);

/// One open paper: its record, the view's state and what the learner does.
class PaperController extends ChangeNotifier {
  PaperController(this.app, this.paperId, {this.from}) {
    pdf.addListener(_onPdf);
    app.addListener(_onApp);
    fetch = PaperFetch(app.studio)..addListener(notifyListeners);
  }

  final AppController app;
  final String paperId;

  /// The lesson's step it was opened from, to go back to.
  final MaterialStep? from;
  final pdf = PdfViewController();

  /// Fetching or attaching the PDF of this paper.
  late final PaperFetch fetch;

  late PaperView view;
  PaperSummary get summary => view.summary;

  /// The page it was opened for, such as a highlight's, over the saved one.
  int? openAt;

  /// Bumped when the file changes, so the view loads it again.
  int file = 0;

  bool textView = false;
  bool findOpen = false;
  bool chromeHidden = false;
  bool scanned = false;
  bool bannerDismissed = false;
  PdfOpenProblem? problem;

  /// The pin just made, offered for **Undo**.
  String? justPinned;

  /// The highlight the learner tapped.
  PaperPin? tappedPin;

  PaperChat? _chat;

  bool _gone = false;

  /// It is deleted, or being deleted: nothing asks the core about it again.
  /// The reader is kept after leaving, so it would be told of the change.
  bool get gone => _gone;

  set gone(bool value) {
    _gone = value;
    if (value) _chat?.stop();
  }

  /// The teacher beside this paper.
  PaperChat get chat => _chat ??= PaperChat(this);

  final textScroll = ScrollController();
  final findFocus = FocusNode(debugLabel: 'find');

  /// Picks the note to open over the paper, once.
  NoteView? Function(List<NoteView> notes)? openNote;

  /// The paper's notes, and their marks on its pages.
  List<NoteView> notes = const [];
  List<PageNote> noteMarks = const [];
  (int, int)? _notesFor;
  int _marking = 0;

  int _seenPage = 0;

  Timer? _pinTimer, _backTimer;
  int? _backPage;
  bool _outlined = false, _checked = false, _disposed = false;

  bool get hasPdf =>
      summary.hasPdf &&
      view.pdfPath != null &&
      problem != PdfOpenProblem.missing;
  bool get readable => hasPdf && problem == null;

  /// Material that is a picture: it is marked, not read.
  bool get picture => summary.kind == MaterialKind.image;

  List<Mark> get marks => picturedMarks(view.pins, notes);

  /// Each mark's number, by its pin and its note.
  Map<String, int> _numbers = const {};

  /// The number a mark keeps, however the picture is turned (R32.3).
  int numberOf(Mark mark) =>
      _numbers[mark.pin?.pinId] ??
      _numbers[mark.note?.noteId] ??
      marks.indexWhere((m) => m.id == mark.id) + 1;

  /// The number of the mark that holds the note [noteId], or stands on [area];
  /// 0 for neither.
  int partNumber({String? noteId, PageRect? area}) {
    final at = markNumber(marks, noteId: noteId, area: area);
    return at == 0 ? 0 : numberOf(marks[at - 1]);
  }

  Future<void> _loadNumbers() async {
    if (gone || !picture) return;
    try {
      final found = await app.studio.paperMarks(paperId: paperId);
      _numbers = {
        for (final m in found) ...{?m.pinId: m.number, ?m.noteId: m.number},
      };
    } on StudioError catch (e) {
      if (!gone) app.handle(e);
    }
  }

  /// The picture on screen, which the bar above it marks.
  final picturePane = GlobalKey();

  /// The mark in hand.
  String? selectedMark;

  void selectMark(String? id) {
    selectedMark = id;
    notifyListeners();
  }

  /// A region drawn on the picture: kept as a pin.
  Future<void> addMark(PageRect rect) async {
    await _try(() async {
      final made = await app.studio.pinPassage(
        paperId: paperId,
        page: 1,
        quote: '',
        rects: [rect],
      );
      selectedMark = made.pinId;
    }, 'That mark could not be kept.');
    await reload();
  }

  /// **Remove** takes the region away: its pin now, its note once **Undo** has
  /// gone.
  Future<void> removeMark(Mark mark) async {
    selectedMark = null;
    if (mark.note case final note?) deletePaperNote(this, note);
    if (mark.pin case final pin?) await removePin(pin.pinId);
    await reload();
  }

  /// The number of quarter turns clockwise the picture is shown at: what was
  /// last asked for while it is being saved, else what is kept.
  int get turns => _turnsAsked ?? summary.turns;
  int? _turnsAsked;
  int _presses = 0;
  Future<void> _turning = Future.value();

  /// **Turn**, a quarter clockwise. It shows at once; the number wanted is then
  /// kept, one press after another. The marks stay where they are on the file,
  /// and are drawn turned with it.
  Future<void> turnPicture() {
    final wanted = _turnsAsked = (turns + 1) % 4;
    final press = ++_presses;
    notifyListeners();
    return _turning = _turning.then((_) async {
      await _try(
        () => app.studio.editPicture(paperId: paperId, turns: wanted),
        'The picture could not be turned.',
      );
      if (press != _presses) return;
      // Back to what is kept, which a failed save leaves as it was.
      _turnsAsked = null;
      notifyListeners();
    });
  }

  int get page => pdf.ready ? pdf.page : summary.currentPage;
  int? get pageCount => pdf.ready ? pdf.pageCount : summary.totalPages;

  /// Opens the paper: a queued one becomes "reading" (R29.8).
  Future<void> load() async {
    view = await app.studio.openPaper(paperId: paperId);
    _seenPage = page;
    await loadNotes();
  }

  /// The file came through sync while the paper was open: shown.
  FileState? _file;

  void _onApp() {
    if (gone) return;
    final state = app.sync.stateOf(paperId);
    if (state != _file) {
      const away = [FileState.toDownload, FileState.notHere, FileState.damaged];
      final arrived = away.contains(_file) && !away.contains(state);
      _file = state;
      if (arrived) {
        unawaited(
          reload().then((_) {
            if (!_disposed) _newFile();
          }),
        );
      }
    }
    if (_notesFor != (app.version, app.deletingNotes.length)) {
      unawaited(loadNotes());
    }
  }

  NoteView? noteById(String id) =>
      notes.where((n) => n.noteId == id).firstOrNull;

  Future<NoteView?> takeNote() async {
    final pick = openNote;
    openNote = null;
    if (pick == null) return null;
    await loadNotes();
    return pick(notes);
  }

  Future<void> loadNotes() async {
    if (gone) return;
    _notesFor = (app.version, app.deletingNotes.length);
    try {
      final found = await app.studio.paperNotes(paperId: paperId);
      notes = [
        for (final n in found)
          if (!app.deletingNotes.contains(n.noteId)) n,
      ];
    } on StudioError catch (e) {
      if (!gone) app.handle(e);
    }
    await _loadNumbers();
    if (!_disposed) await _mark();
  }

  /// A note whose words are not known, or not found, is marked by its page.
  Future<void> _mark() async {
    final asked = ++_marking;
    final marks = <PageNote>[];
    for (final n in notes) {
      final page = n.page;
      if (page == null) continue;
      final quote = n.quote;
      final rects = quote == null || !pdf.ready
          ? const <PageRect>[]
          : await pdf.locate(page, quote);
      if (_disposed || asked != _marking) return;
      marks.add(PageNote(n.noteId, page, rects));
    }
    noteMarks = marks;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> reload() async {
    if (gone) return;
    try {
      view = await app.studio.paper(paperId: paperId);
    } on StudioError catch (e) {
      if (!gone) app.handle(e);
    }
    await _loadNumbers();
    notifyListeners();
  }

  void _onPdf() {
    // Leaving a pin's page puts its actions away.
    final now = page;
    if (now != _seenPage) {
      if (tappedPin?.page == _seenPage) tappedPin = null;
      _seenPage = now;
    }
    // The outline arrives a moment after the pages.
    if (pdf.ready && !_outlined && pdf.outline.isNotEmpty) {
      _outlined = true;
      if (view.sections.isEmpty && !gone) {
        unawaited(
          _try(
            () => app.studio.savePaperOutline(
              paperId: paperId,
              entries: pdf.outline,
            ),
          ),
        );
      }
    }
    if (pdf.ready && !_checked) {
      _checked = true;
      unawaited(_mark());
      unawaited(
        pdf.isScanned().then((value) {
          scanned = value;
          notifyListeners();
        }),
      );
    }
    if (pdf.backPage != _backPage) {
      _backPage = pdf.backPage;
      _backTimer?.cancel();
      if (_backPage != null) {
        _backTimer = Timer(backChipFor, pdf.dismissBack);
      }
    }
    notifyListeners();
  }

  Future<bool> _try(Future<void> Function() action, [String? message]) async {
    if (gone) return false;
    try {
      await action();
    } on StudioError catch (e) {
      if (!gone) app.handle(e, message);
      return false;
    }
    await reload();
    return true;
  }

  bool _placed = false;

  Future<void> onPosition(int page, int pages, double zoom) async {
    if (_disposed) return;
    final saved = await _try(
      () => app.studio.savePaperPosition(
        paperId: paperId,
        page: page,
        totalPages: pages,
        zoom: zoom,
      ),
    );
    // The first place saved gives the core the number of pages.
    if (saved && !_placed && !_disposed) {
      _placed = true;
      await chat.briefAgain();
    }
  }

  void onProblem(PdfOpenProblem value) {
    problem = value;
    notifyListeners();
  }

  Future<void> goToPage(int page) {
    if (tappedPin != null && tappedPin!.page != page) tapPin(null);
    final pages = pageCount;
    return pdf.goToPage(pages == null ? page : page.clamp(1, pages));
  }

  /// Offers **Back to page n** after the panel moved the reader (UX §7.9.6).
  void offerBack(int page) => pdf.offerBack(page);

  /// The id of the section [page] is in.
  String? sectionAt(int page) {
    String? id;
    for (final s in view.sections) {
      if (s.page != null && s.page! <= page) id = s.sectionId;
    }
    return id;
  }

  /// Keyboard scrolling, by parts of a window.
  void scrollBy(double viewports) {
    if (!readable) return;
    if (!textView) {
      pdf.scrollBy(viewports);
      return;
    }
    if (!textScroll.hasClients) return;
    final at = textScroll.position;
    textScroll.jumpTo(
      (at.pixels + viewports * at.viewportDimension).clamp(
        at.minScrollExtent,
        at.maxScrollExtent,
      ),
    );
  }

  bool _defaulted = false;

  /// Text view is where a screen reader starts (UX §7.9.7).
  void openIn({required bool screenReader}) {
    if (_defaulted) return;
    _defaulted = true;
    textView = screenReader;
  }

  void toggleText() {
    if (!readable) return;
    textView = !textView;
    notifyListeners();
  }

  void openFind() {
    if (!readable) return;
    findOpen = true;
    textView = false;
    chromeHidden = false;
    notifyListeners();
    findFocus.requestFocus();
  }

  void closeFind() {
    findOpen = false;
    pdf.endFind();
    notifyListeners();
  }

  void dismissBanner() {
    bannerDismissed = true;
    notifyListeners();
  }

  void hideChrome(bool hidden) {
    if (hidden == chromeHidden) return;
    chromeHidden = hidden;
    notifyListeners();
  }

  /// Pins [quote] on [page]; an empty quote pins the whole page.
  /// These words, or words holding them, are pinned on [page] already.
  bool isPinned(int page, String quote) {
    final words = quoteText(quote);
    return words.isNotEmpty &&
        view.pins.any(
          (p) => p.page == page && quoteText(p.quote).contains(words),
        );
  }

  Future<void> pin(int page, String quote, List<PageRect> rects) async {
    PaperPin? made;
    final ok = await _try(() async {
      made = await app.studio.pinPassage(
        paperId: paperId,
        page: page,
        quote: quote,
        rects: rects,
      );
    }, 'That could not be pinned.');
    if (!ok) return;
    _chat?.dropSelected();
    justPinned = made!.pinId;
    tappedPin = null;
    _pinTimer?.cancel();
    _pinTimer = Timer(pinnedFor, () {
      justPinned = null;
      pdf.clearSelection();
      notifyListeners();
    });
    notifyListeners();
  }

  /// **P**: the selection, or the page when nothing is selected.
  Future<void> pinHere() async {
    if (!hasPdf) return;
    final selection = pdf.selection;
    if (selection == null) {
      await pin(page, '', const []);
    } else {
      await pin(selection.page, selection.text, selection.rects);
    }
  }

  Future<void> removePin(String pinId) async {
    if (pinId == justPinned) {
      _pinTimer?.cancel();
      justPinned = null;
    }
    if (pinId == tappedPin?.pinId) tappedPin = null;
    await _try(
      () => app.studio.removePin(paperId: paperId, pinId: pinId),
      'The pin could not be removed.',
    );
  }

  void tapPin(PaperPin? pin) {
    tappedPin = pin;
    notifyListeners();
  }

  Future<void> setStatus(ReadingStatus status) => _try(
    () => app.studio.setPaperStatus(paperId: paperId, status: status),
    'The status could not be saved.',
  );

  Future<void> removePdf() async {
    final ok = await _try(
      () => app.studio.removePaperPdf(paperId: paperId),
      'The PDF could not be removed.',
    );
    if (ok) _newFile();
  }

  /// Download or choose the PDF of this paper.
  Future<void> getPdf(PaperInput input) async {
    final result = await fetch.run(input);
    if (result == null || _disposed) return;
    await reload();
    if (result.pdfProblem == null) _newFile();
  }

  void _newFile() {
    problem = null;
    scanned = false;
    textView = false;
    findOpen = false;
    _outlined = false;
    _checked = false;
    file++;
    notifyListeners();
  }

  @override
  void dispose() {
    _chat?.dispose();
    _disposed = true;
    app.removeListener(_onApp);
    _pinTimer?.cancel();
    _backTimer?.cancel();
    pdf
      ..removeListener(_onPdf)
      ..dispose();
    fetch
      ..removeListener(notifyListeners)
      ..dispose();
    textScroll.dispose();
    findFocus.dispose();
    super.dispose();
  }
}
