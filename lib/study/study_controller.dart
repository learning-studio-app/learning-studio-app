import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/media_player.dart';
import '../app/utc_offset.dart';
import '../lesson/ask_text.dart';
import '../lesson/dock_state.dart';
import '../lesson/ask_bar.dart' show askBarLabel;
import '../lesson/knowledge.dart';
import '../lesson/teacher_host.dart';
import '../lesson/turns.dart';
import '../settings/providers.dart' show privacyLine;
import '../src/rust/api/studio.dart';
import '../src/rust/api/types.dart';
import '../voice/voice_session.dart';

/// A learner's unsent input and last verdict on one question.
class QuizState {
  int? selected;
  Confidence? confidence;
  String reasoning = '';
  bool explain = false;
  QuizResult? result;

  /// Titles of the concepts whose gap the last answer closed.
  List<String> closed = const [];

  /// The reasoning has gone to the model.
  bool followedUp = false;

  /// **Tell me your reasoning** is open.
  bool telling = false;

  /// Set after **Try again**, so the stored verdict is hidden.
  bool retrying = false;
  bool busy = false;

  /// C1 is waiting for its answer, before this one is checked (U6).
  BeliefLine? certainty;
  bool certaintyAsked = false;

  /// What the teacher added after the result (S2, C2, C3, M1, M2), and the
  /// short version after a return.
  BeliefLine? note;
  String? bridge;

  QuizVerdict? verdictFor(QuizView quiz) =>
      retrying ? null : result?.verdict ?? quiz.last;
}

class GateDraft {
  String text = '';
  Confidence? confidence;
  bool hint = false;
}

class BreakTimerState {
  double remaining = 0;
  bool started = false;
  Timer? timer;
  bool get running => timer != null;
}

/// The lesson's unsent message and the pin it will be sent with.
class AskState {
  AskState(this.requestId, this._drafts, this._key);
  String requestId;

  /// Kept by the app, so that leaving the lesson loses nothing.
  final Map<String, String> _drafts;
  final String _key;
  String get draft => _drafts[_key] ?? '';
  set draft(String value) => _drafts[_key] = value;

  /// The frozen pin.
  String? segmentId;
  String pinLabel = '';
  String? mediaId;
  double? mediaTimeS;

  /// The figure or demo the next message is about.
  String? about;

  bool sending = false;
}

/// **That lost me** still waiting for the learner's pick, from its card in the
/// thread.
@immutable
class LostState {
  const LostState(this.msgId, this.rows, {this.none = false});
  final String msgId;
  final List<ConceptRow> rows;

  /// The learner said **None of these**.
  final bool none;

  @override
  bool operator ==(Object other) => other is LostState && other.msgId == msgId;

  @override
  int get hashCode => msgId.hashCode;
}

/// Messages read into the thread at a time (R24.2).
const threadPageSize = 30;

enum MediaPhase { idle, downloading, offline, failed }

String uuidV4() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
  return '${hex.sublist(0, 4).join()}-${hex.sublist(4, 6).join()}-'
      '${hex.sublist(6, 8).join()}-${hex.sublist(8, 10).join()}-'
      '${hex.sublist(10).join()}';
}

String itemId(TimelineItem item) => switch (item) {
  TimelineItem_Step(:final field0) => field0.segmentId,
  TimelineItem_Stop(:final field0) => field0.stopId,
};

/// State of the lecture player. Survives refreshes and size-class changes.
class StudyController extends ChangeNotifier implements TeacherHost {
  @override
  String get draft => askState.draft;
  @override
  bool get sending => askState.sending;
  @override
  double? get mediaTimeS => askState.mediaTimeS;
  @override
  bool get speaking => turns.speaking;
  @override
  void stop() => turns.stop();
  @override
  String get askLabel => withTeacher ? askBarLabel : 'Ask';
  @override
  String? get modelPrivacyLine {
    final profile = turns.profile;
    return turns.on && profile != null ? privacyLine(studio, profile) : null;
  }

  StudyController(this.app, this.seriesId, this.lectureId);

  @override
  final AppController app;
  final String seriesId;
  final String lectureId;
  Studio get studio => app.studio;

  late LectureView view;
  bool _loaded = false;
  int index = 0;

  bool outlineSheet = false;
  bool outlinePane = true;

  // The teacher panel (UX §6.1). Beside the page it is part of the layout and
  // stays open; on narrow and short windows it is a sheet over it.

  /// The sheet is open.
  @override
  bool askOpen = false;

  /// The bottom sheet is at its full detent.
  bool panelFull = false;

  /// The window places the panel beside the page.
  bool docked = false;

  /// On one's own pace the panel starts collapsed, whatever was saved.
  bool _ownOpen = false;

  /// The outline fits beside the page; else it is a sheet.
  bool outlineFits = true;

  /// The teacher has said something the learner has not seen.
  @override
  bool unread = false;

  /// Says one line over the page, where the panel does not open by itself.
  void Function(String line)? toast;

  /// Where the thread was last scrolled to, kept while the panel is closed or
  /// moves to another side.
  ({String page, double offset, bool following})? threadAt;

  @override
  final replyFocus = FocusNode(debugLabel: 'reply');

  /// The lesson's conversation as far as it has been read in, oldest first.
  List<ThreadMessage> _messages = const [];

  /// Earlier messages are still in the store.
  bool hasEarlier = false;
  bool _readingEarlier = false;
  late final TeacherTurns turns = TeacherTurns(this);
  late final LessonKnowledge knowledge = LessonKnowledge(this);

  VoiceSession? _voice;
  @override
  VoiceSession get voice => _voice ??= LessonVoice(this);

  /// The page for which the conversation has been read in.
  String? loadedPage;

  /// Model replies and tokens used in this lesson, for the menu (R23.8).
  LessonUsage? usage;

  /// The step whose comparison should be scrolled into view.
  String? reveal;
  bool focus = false;
  bool noteOpen = false;
  NoteView? editingNote;
  final Map<String, bool> groups = {};

  final Map<String, double> scroll = {};
  final Map<String, QuizState> quizzes = {};
  final Map<String, GateDraft> gates = {};
  final Map<String, ExerciseStatus> exercises = {};
  late final AskState ask = AskState(
    uuidV4(),
    app.drafts,
    'lesson:$seriesId/$lectureId',
  );
  final Map<String, BreakTimerState> breaks = {};
  final Set<String> open = {};
  final Set<String> collapsedStops = {};
  final Map<String, MediaPhase> media = {};
  final Map<String, PlayerHandle?> _players = {};
  List<NoteView> notes = const [];
  bool _disposed = false;

  List<TimelineItem> get items => view.items;
  TimelineItem get item => items[index];
  String get id => itemId(item);
  List<StepView> get steps => [
    for (final i in items)
      if (i is TimelineItem_Step) i.field0,
  ];

  /// The step the learner's own material goes to.
  MaterialStep get materialStep => MaterialStep(
    seriesId: seriesId,
    lectureId: lectureId,
    stepId: anchorStep.segmentId,
    stepNumber: anchorStep.number,
  );

  /// The step on screen, or the one a stop follows.
  StepView get anchorStep {
    for (var i = index; i >= 0; i--) {
      if (items[i] case TimelineItem_Step(:final field0)) return field0;
    }
    return steps.first;
  }

  Pace get pace => app.settings.pace;
  bool get withTeacher => pace == Pace.withTeacher;

  /// The lesson's conversation, oldest first. The core stores each answer
  /// under what it answers, so the order is the stored one.
  List<ThreadMessage> get thread => _messages;

  /// What was said on the page on screen.
  List<ThreadMessage> get pageThread => [
    for (final m in _messages)
      if (m.pageId == id) m,
  ];

  /// How many of the learner's messages on this page read [line].
  int timesSaid(String line) => pageThread
      .where((m) => m.role == MessageRole.learner && m.textMd == line)
      .length;

  /// Where a reply still coming to [question] belongs: after the question and
  /// what was said on it at once, else the end.
  int questionEnd(List<ThreadMessage> messages, String question) {
    var at = messages.lastIndexWhere(
      (m) =>
          m.retryQuestionId == question || m.askResult?.questionId == question,
    );
    if (at < 0) return messages.length;
    while (at + 1 < messages.length &&
        messages[at + 1].role != MessageRole.learner &&
        messages[at + 1].pageId == messages[at].pageId) {
      at++;
    }
    return at + 1;
  }

  int get replyCount => switch (item) {
    TimelineItem_Step(:final field0) => field0.replyCount,
    TimelineItem_Stop(:final field0) => field0.replyCount,
  };

  /// The newest **That lost me** of this page that still waits for a pick.
  LostState? get lost {
    for (final m in _messages.reversed) {
      if (m.pageId != id) continue;
      if (m.role == MessageRole.learner) return null;
      for (final card in m.cards) {
        if (card case Card_LostMe(:final concepts, chosenConceptId: null)) {
          return LostState(
            m.msgId,
            concepts,
            none: open.contains('none:${m.msgId}'),
          );
        }
      }
    }
    return null;
  }

  void notify() {
    if (!_disposed) notifyListeners();
  }

  /// R30.2: an opened hint is help on the step. Nothing on screen waits for it.
  Future<void> hintShown(String segmentId) async {
    try {
      tellUtcOffset(studio);
      await studio.hintShown(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: segmentId,
      );
    } on StudioError {
      // The hint is shown either way.
    }
  }

  void toggle(String key) {
    open.contains(key) ? open.remove(key) : open.add(key);
    notify();
  }

  /// [greet] starts the lesson with the model's greeting, which by default is
  /// what arriving from Today does (R23.1).
  Future<void> load({String? stopId, String? segmentId, bool? greet}) async {
    final fromToday = greet ?? app.route.screen.name == 'today';
    // Today opens a lesson at a step only for its skipped checks.
    if (fromToday && segmentId != null) doingChecks = true;
    final fresh = await studio.lectureView(
      seriesId: seriesId,
      lectureId: lectureId,
    );
    final was = _loaded ? id : null;
    view = fresh;
    _loaded = true;
    final target = stopId ?? segmentId;
    final at = target == null
        ? -1
        : items.indexWhere((i) => itemId(i) == target);
    index = (at >= 0 ? at : fresh.resumeIndex).clamp(0, items.length - 1);
    // The sheet does not follow the learner to another page.
    if (was != null && was != id) {
      askOpen = false;
      panelFull = false;
    }
    await _arrive();
    await _loadUsage();
    if (fromToday && stopId == null) this.greet();
  }

  /// The model's greeting under this page's scripted line. Without a model, or
  /// when it fails, nothing shows.
  void greet() {
    if (!withTeacher || item is! TimelineItem_Step) return;
    if (anchorStep.kind == StepKind.recap) return;
    turns.request(Turn(TurnKind.lessonOpen, pageId: id));
  }

  Future<void> _loadUsage() async {
    if (!turns.modelActive) return;
    try {
      usage = await studio.lessonUsage(
        seriesId: seriesId,
        lectureId: lectureId,
      );
    } on StudioError {
      usage = null;
    }
  }

  /// A turn may have written messages, changed the plan and used tokens.
  Future<void> afterTurn() async {
    try {
      await reload();
    } on StudioError catch (e) {
      app.handle(e);
    }
    await _loadUsage();
    await app.refresh();
  }

  final Set<String> _reentered = {};

  /// The core's "Picking up" sentence, shown by the dock when the learner comes
  /// back partway down a page, until they scroll or move on.
  String? get reentryLine => _reentry?.$1 == id ? _reentry!.$2 : null;

  /// The page it belongs to, and the sentence.
  (String, String)? _reentry;

  void dismissReentry() {
    if (_reentry == null) return;
    _reentry = null;
    notify();
  }

  OpenSteps? _leftOpen;

  /// What the recap dock suggests next (R22.2, R25.5). Null when nothing was
  /// left open.
  RecapSuggestion? get recapSuggestion => switch (_leftOpen) {
    null => null,
    final open => recapSuggestionFor(open),
  };

  /// The learner is going through the checks they skipped.
  bool doingChecks = false;

  void doChecks() {
    doingChecks = true;
    goToId(recapSuggestion!.checksSegmentId!);
  }

  /// **Next check** or **Back to the recap**, offered in place of **Continue**
  /// while doing the skipped checks; null otherwise.
  String? get checksNext {
    if (!doingChecks) return null;
    if (item case TimelineItem_Step(:final field0)
        when field0.quizzes.isNotEmpty) {
      final next = _leftOpen?.firstCheckSegmentId;
      final more = next != null && next != field0.segmentId;
      return more ? 'Next check' : 'Back to the recap';
    }
    return null;
  }

  Future<void> _loadLeftOpen() async {
    if (item case TimelineItem_Step(:final field0)
        when field0.kind == StepKind.recap || doingChecks) {
      if (field0.kind == StepKind.recap) doingChecks = false;
      final facts = await studio.recapFacts(
        seriesId: seriesId,
        lectureId: lectureId,
      );
      _leftOpen = facts.leftOpen;
    }
  }

  /// When the last move on happened; a second one right after it is the same
  /// double tap, which would skip a page nobody saw.
  DateTime? _movedOn;
  bool _moving = false;

  /// Set once the model's close has been asked for (R23.2g).
  bool _closed = false;

  /// Re-reads the view, staying on the same item.
  Future<void> reload() async {
    final fresh = await studio.lectureView(
      seriesId: seriesId,
      lectureId: lectureId,
    );
    // The page may have been turned meanwhile: stay on the one shown now.
    final current = id;
    final anchor = anchorStep.segmentId;
    if (fresh.pendingReviewMin != view.pendingReviewMin ||
        fresh.items.length != view.items.length) {
      _reentry = null;
    }
    view = fresh;
    var at = items.indexWhere((i) => itemId(i) == current);
    if (at < 0) at = items.indexWhere((i) => itemId(i) == anchor);
    index = (at < 0 ? index : at).clamp(0, items.length - 1);
    await _loadNotes();
    await _loadThread();
    await _loadLeftOpen();
    notify();
  }

  /// After a call that added to the conversation.
  Future<void> reloadThread() async {
    try {
      await _loadThread();
    } on StudioError catch (e) {
      app.handle(e);
    }
    notify();
  }

  /// After an erasure: messages may be gone, so what was read in is not kept.
  Future<void> rereadThread() {
    _messages = const [];
    hasEarlier = false;
    return reloadThread();
  }

  /// Reads the newest messages again; earlier ones already read stay.
  Future<void> _loadThread() async {
    final page = id;
    final newest = await studio.lessonThread(
      seriesId: seriesId,
      lectureId: lectureId,
      limit: (_messages.length + 8).clamp(threadPageSize, 200),
    );
    final first = newest.messages.firstOrNull?.msgId;
    final at = _messages.indexWhere((m) => m.msgId == first);
    if (at > 0) {
      _messages = [..._messages.sublist(0, at), ...newest.messages];
    } else {
      _messages = newest.messages;
      hasEarlier = newest.hasMore;
    }
    loadedPage = page;
  }

  /// The next [threadPageSize] messages before the ones read in.
  Future<void> loadEarlier() async {
    if (!hasEarlier || _readingEarlier || _messages.isEmpty) return;
    _readingEarlier = true;
    try {
      final before = _messages.first.msgId;
      final page = await studio.lessonThread(
        seriesId: seriesId,
        lectureId: lectureId,
        before: before,
        limit: threadPageSize,
      );
      if (_messages.firstOrNull?.msgId == before) {
        _messages = [...page.messages, ..._messages];
        hasEarlier = page.hasMore;
      }
    } on StudioError catch (e) {
      app.handle(e);
    } finally {
      _readingEarlier = false;
    }
    notify();
  }

  /// A mutation followed by a re-read.
  Future<bool> act(Future<void> Function() action, [String? message]) async {
    try {
      tellUtcOffset(studio);
      await action();
      await reload();
    } on StudioError catch (e) {
      app.handle(e, message);
      return false;
    }
    await app.refresh();
    return true;
  }

  Future<void> _loadNotes() async {
    notes = await studio.notes(seriesId: seriesId, lectureId: lectureId);
  }

  bool get _arrivedOnce => loadedPage != null;

  Future<void> _arrive() async {
    final key = id;
    scroll[key] ??= await studio.scrollOffset(
      seriesId: seriesId,
      itemId: _scrollKey(key),
    );
    await _loadNotes();
    await _loadThread();
    await _loadLeftOpen();
    // Turned past while loading: the later arrival does the rest.
    if (id != key) return;
    if (item case TimelineItem_Step(:final field0)) {
      await knowledge.arrive(field0);
      if (id != key) return;
      // Near the top the line is on the page itself.
      if (withTeacher &&
          (field0.opening?.textMd.startsWith('Picking up at step') ?? false) &&
          _reentered.add(key) &&
          scroll[key]! > 80) {
        _reentry = (
          key,
          'Picking up at step ${field0.number} of ${steps.length}: '
              '${field0.title}.',
        );
      }
      await studio.setPosition(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: field0.segmentId,
        mediaId: field0.media?.mediaId,
      );
      unawaited(_fetchMedia(field0));
      if (field0.kind == StepKind.recap &&
          withTeacher &&
          !_closed &&
          turns.on) {
        _closed = true;
        turns.request(Turn(TurnKind.lessonClose, pageId: key));
      }
    } else if (item case TimelineItem_Stop(:final field0)) {
      if (field0.complete) {
        collapsedStops.add(field0.stopId);
      }
    }
  }

  String _scrollKey(String key) =>
      items.any((i) => i is TimelineItem_Step && i.field0.segmentId == key)
      ? key
      : '$lectureId/$key';

  /// Stops media and writes the position; on leaving Study or backgrounding.
  void leave() {
    if (!_loaded) return;
    for (final player in _players.values) {
      player?.pause();
    }
    saveScroll(id);
    if (item case TimelineItem_Step(:final field0)) {
      final time = playerFor(field0)?.position;
      studio
          .setPosition(
            seriesId: seriesId,
            lectureId: lectureId,
            segmentId: field0.segmentId,
            mediaId: field0.media?.mediaId,
            mediaTimeS: time == null ? null : time.inMilliseconds / 1000,
          )
          .catchError((_) {});
    }
  }

  Future<void> goTo(int target) async {
    if (target < 0 || target >= items.length || target == index) return;
    leave();
    knowledge.left(id);
    index = target;
    loadedPage = null;
    _reentry = null;
    outlineSheet = false;
    noteOpen = false;
    askOpen = false;
    panelFull = false;
    if (!docked) threadAt = null;
    replyFocus.unfocus();
    notify();
    await _arrive();
    await reload();
    await app.refresh();
  }

  void goToId(String target) {
    final at = items.indexWhere((i) => itemId(i) == target);
    if (at >= 0) goTo(at);
  }

  bool _passive(StepKind kind) =>
      kind != StepKind.quiz && kind != StepKind.exercise;

  /// R4.4: pressing Next marks passive steps done.
  Future<void> next() async {
    if (checksNext != null &&
        item is TimelineItem_Step &&
        anchorStep.quizzes.every((q) => quizState(q).verdictFor(q) != null)) {
      final target = checksNext == 'Next check'
          ? _leftOpen!.firstCheckSegmentId!
          : steps.lastWhere((s) => s.kind == StepKind.recap).segmentId;
      goToId(target);
      return;
    }
    await _advance(1);
  }

  /// **Not now**: past the review that follows, which stays active.
  Future<void> skipReview() => _advance(2);

  Future<void> _advance(int by) async {
    final now = clock.now();
    if (_moving ||
        (_movedOn != null &&
            now.difference(_movedOn!) < const Duration(milliseconds: 400))) {
      return;
    }
    _moving = true;
    try {
      await _moveOn(by);
    } finally {
      _moving = false;
    }
  }

  Future<void> _moveOn(int by) async {
    if (item case TimelineItem_Step(:final field0)) {
      final gated = field0.prediction?.status == PredictionStatus.open;
      if (!field0.done && _passive(field0.kind) && !gated) {
        await studio.setStepDone(
          seriesId: seriesId,
          lectureId: lectureId,
          segmentId: field0.segmentId,
          done: true,
        );
      }
    }
    if (index + by > items.length - 1) {
      final nextId = view.nextLectureId;
      await app.refresh();
      app.finishLecture(nextId);
      return;
    }
    _movedOn = clock.now();
    // The page is on screen from here; what is left is reading it in.
    _moving = false;
    await goTo(index + by);
  }

  void previous() => goTo(index - 1);

  Future<void> setDone(StepView step, bool done) => act(
    () => studio.setStepDone(
      seriesId: seriesId,
      lectureId: lectureId,
      segmentId: step.segmentId,
      done: done,
    ),
  );

  // ------------------------------------------------------------ quizzes, gate

  QuizState quizState(QuizView quiz) => quizzes.putIfAbsent(
    '${quiz.opId ?? ''}/${quiz.quizId}',
    () => QuizState()..selected = quiz.last?.answerIndex,
  );

  /// Checks that appeared on the page because of an answer given this visit.
  final Set<String> followUps = {};

  Set<String> _quizIds() => switch (item) {
    TimelineItem_Step(:final field0) => {
      for (final q in field0.quizzes) q.quizId,
    },
    TimelineItem_Stop(:final field0) => {
      for (final op in field0.items)
        for (final q in op.quizzes) q.quizId,
    },
  };

  Future<void> check(QuizView quiz) async {
    final state = quizState(quiz);
    final choice = state.selected;
    if (choice == null || state.busy) return;
    state.busy = true;
    final step = anchorStep;
    final onStep = item is TimelineItem_Step;
    // Asked once for each try, before the result is shown (U6).
    if (withTeacher && !state.certaintyAsked) {
      state.certaintyAsked = true;
      final line = await knowledge.beforeReveal(quiz, state.confidence);
      if (line != null) {
        state
          ..certainty = line
          ..busy = false;
        await reloadThread();
        return;
      }
    }
    final page = id;
    final reasoning = state.reasoning.trim();
    final before = _quizIds();
    final saved = await act(() async {
      state.result = await studio.answerQuiz(
        seriesId: seriesId,
        lectureId: lectureId,
        quizId: quiz.quizId,
        opId: quiz.opId,
        answerIndex: choice,
        confidence: state.confidence,
        reasoning: reasoning.isEmpty ? null : reasoning,
      );
      state.closed = await conceptTitles(
        studio,
        seriesId,
        state.result!.closedGaps,
      );
      state.retrying = false;
    }, 'Your answer could not be saved.');
    state.busy = false;
    if (saved && id == page) followUps.addAll(_quizIds().difference(before));
    if (saved && withTeacher) {
      final added = await knowledge.answerNote(step.segmentId, quiz);
      state
        ..note = added?.line
        ..bridge = added?.bridgeMd;
      // U7: unsure and right where that is usual needs no extra check.
      if (added?.dropOneMoreCheck ?? false) {
        knowledge.of(step.segmentId)?.oneMore?.skipped = true;
      }
      if (added?.line != null) await reloadThread();
      // Never a step with a prediction: its gate decides what shows.
      if ((added?.foldExplanation ?? false) && step.prediction == null) {
        knowledge.of(step.segmentId)?.folded = true;
      }
    }
    notify();
    if (saved &&
        turns.on &&
        !state.result!.verdict.correct &&
        reasoning.isNotEmpty) {
      followUp(quiz, reasoning, page: page);
    }
    if (onStep && id == step.segmentId) {
      final now = anchorStep;
      if (!now.done &&
          now.kind == StepKind.quiz &&
          now.quizzes.every((q) => q.attempts > 0)) {
        await setDone(now, true);
      }
    }
  }

  /// The model looks at why the learner chose what they did (R23.2c).
  void followUp(QuizView quiz, String reasoning, {String? page}) {
    quizState(quiz)
      ..reasoning = reasoning
      ..followedUp = true;
    turns.request(
      Turn(
        TurnKind.reasoningFollowup,
        pageId: page ?? id,
        quizId: quiz.quizId,
        opId: quiz.opId,
        reasoning: reasoning,
      ),
    );
    if (page == null || page == id) openPanel();
  }

  /// **Explain it differently** (R23.2d).
  void reexplain() {
    turns.request(Turn(TurnKind.reexplain, pageId: id));
    openPanel();
  }

  /// The reply to "what makes you sure?": a reason, or **Just show me**.
  Future<void> answerCertainty(QuizView quiz, String? why) async {
    final state = quizState(quiz);
    if (state.certainty == null) return;
    state.certainty = null;
    if (why != null) state.reasoning = why;
    await knowledge.answerNudge(
      why == null ? NudgeReply.declined : NudgeReply.taken,
    );
    await check(quiz);
  }

  void retry(QuizView quiz) {
    final state = quizState(quiz);
    state
      ..certainty = null
      ..certaintyAsked = false
      ..note = null
      ..bridge = null
      ..retrying = true
      ..followedUp = false
      ..telling = false
      ..closed = const []
      ..result = null
      ..selected = null;
    notify();
  }

  GateDraft gate(String segmentId) =>
      gates.putIfAbsent(segmentId, GateDraft.new);

  Future<void> resolveGate(StepView step, {required bool skip}) async {
    final draft = gate(step.segmentId);
    if (!skip && draft.text.trim().isEmpty) return;
    final ok = await act(() async {
      await studio.resolvePrediction(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: step.segmentId,
        text: skip ? null : draft.text.trim(),
        confidence: skip ? null : draft.confidence,
      );
      reveal = step.segmentId;
    }, 'Your prediction could not be saved.');
    if (!ok) return;
    unawaited(_fetchMedia(anchorStep));
    if (!skip && withTeacher) {
      turns.request(Turn(TurnKind.predictionFeedback, pageId: step.segmentId));
    }
  }

  Future<void> setExercise(StepView step, ExerciseStatus status) async {
    final exercise = step.exercise!;
    await act(() async {
      await studio.setExerciseStatus(
        seriesId: seriesId,
        lectureId: lectureId,
        exerciseId: exercise.exerciseId,
        status: status,
      );
      await studio.setStepDone(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: step.segmentId,
        done: status == ExerciseStatus.selfReportedDone,
      );
    });
  }

  // ------------------------------------------------------------ media

  MediaPhase phase(String mediaId) => media[mediaId] ?? MediaPhase.idle;

  Future<void> _fetchMedia(StepView step) async {
    final m = step.media;
    if (m == null || m.clip != null || m.localPath != null) return;
    if (phase(m.mediaId) == MediaPhase.downloading) return;
    media[m.mediaId] = MediaPhase.downloading;
    notify();
    await app.download(
      mediaKey(m.mediaId),
      studio.downloadStepMedia(
        seriesId: seriesId,
        lectureId: lectureId,
        mediaId: m.mediaId,
      ),
    );
    if (_disposed) return;
    final error = app.downloads[mediaKey(m.mediaId)]?.error;
    media[m.mediaId] = error == null
        ? MediaPhase.idle
        : error.kind == ErrorKind.offline
        ? MediaPhase.offline
        : MediaPhase.failed;
    await reload();
  }

  String mediaKey(String mediaId) => 'media:$seriesId:$mediaId';

  void retryMedia(StepView step) {
    media.remove(step.media!.mediaId);
    _fetchMedia(step);
  }

  Future<void> cancelMedia() => app.cancelDownloads(seriesId);

  PlayerHandle? playerFor(StepView step) {
    final path = step.media?.localPath;
    if (step.kind != StepKind.manim || path == null) return null;
    return _players.putIfAbsent(path, () => app.services.players(path));
  }

  // ------------------------------------------------------------ prediction

  Future<void> rate(StepView step, SelfRating rating) => act(
    () => studio.ratePrediction(
      seriesId: seriesId,
      lectureId: lectureId,
      segmentId: step.segmentId,
      rating: rating,
    ),
    'Your rating could not be saved.',
  );

  // ------------------------------------------------------------ conversation

  AskState get askState => ask;

  @override
  void setDraft(String text) {
    askState.draft = text;
    notify();
  }

  @override
  String? get figureAbout => askState.about;

  @override
  void askAbout(String about) {
    askState.about = about;
    openAsk();
    notify();
  }

  @override
  void dropAbout() {
    askState.about = null;
    notify();
  }

  /// R9.1: where the learner is asking from. Pauses media.
  @override
  void pinReply() {
    final step = anchorStep;
    final player = item is TimelineItem_Step ? playerFor(step) : null;
    player?.pause();
    final time = player?.position;
    final playhead = time != null && time > Duration.zero;
    askState
      ..segmentId = step.segmentId
      ..mediaId = playhead ? step.media!.mediaId : null
      ..mediaTimeS = playhead ? (time.inMilliseconds / 100).round() / 10 : null
      ..pinLabel = 'Step ${step.number} · ${step.title}';
  }

  // ------------------------------------------------------------ the panel

  /// The panel beside the page is open, collapsed or not.
  bool get dockedOpen => withTeacher ? app.settings.panelOpen : _ownOpen;

  /// The conversation is on screen.
  bool get panelVisible => docked ? dockedOpen && !focus : askOpen;

  void _setDocked(bool open) {
    _ownOpen = open;
    if (withTeacher) unawaited(app.saveSettings(panelOpen: open));
  }

  /// Shows the panel: beside the page, or as a sheet.
  @override
  void openPanel() {
    noteOpen = false;
    outlineSheet = false;
    unread = false;
    if (docked) {
      focus = false;
      if (!dockedOpen) _setDocked(true);
    } else {
      askOpen = true;
    }
    notify();
  }

  /// Opens the conversation, ready to type.
  @override
  void openAsk([String? prefill]) {
    pinReply();
    if (prefill != null) askState.draft = prefill;
    openPanel();
    focusReply();
  }

  /// Puts the cursor in the field, and brings the keyboard back if the field
  /// already had it but the keyboard had been put away.
  @override
  void focusReply() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      if (!replyFocus.hasPrimaryFocus) {
        replyFocus.requestFocus();
        return;
      }
      replyFocus.context
          ?.findAncestorStateOfType<EditableTextState>()
          ?.requestKeyboard();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Puts the sheet away, back to the **Ask** bar. A panel beside the page
  /// stays: see [collapsePanel].
  void closeAsk() {
    askOpen = false;
    panelFull = false;
    // Opened again, it is at this step, not where it was read to.
    threadAt = null;
    replyFocus.unfocus();
    notify();
  }

  /// **✕** on a sheet, **»** beside the page.
  void collapsePanel() {
    if (docked && dockedOpen) _setDocked(false);
    closeAsk();
  }

  void setPanelFull(bool full) {
    panelFull = full;
    notify();
  }

  /// The window has put the panel beside the page, or taken it from there: it
  /// keeps its thread and draft and takes the new place.
  void place({required bool beside}) {
    if (beside == docked) return;
    final was = panelVisible;
    docked = beside;
    if (beside) {
      final open = askOpen;
      askOpen = false;
      panelFull = false;
      if (open && !dockedOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!_disposed) openPanel();
        });
      }
    } else if (was && _arrivedOnce) {
      askOpen = true;
    }
  }

  /// Something was said that the learner has to answer, such as a failure: a
  /// sheet opens with it; beside the page a dot and one line say so.
  void teacherNeeds(String line) {
    if (panelVisible) return;
    if (docked) {
      unread = true;
      toast?.call(line);
      notify();
    } else {
      openPanel();
    }
  }

  // ------------------------------------------------------------ messages

  @override
  Future<void> send() async {
    final state = askState;
    final question = state.draft.trim();
    if (question.isEmpty || state.sending) return;
    pinReply();
    final message = Outgoing(
      pageId: id,
      requestId: state.requestId,
      segmentId: state.segmentId,
      mediaId: state.mediaId,
      mediaTimeS: state.mediaTimeS,
      text: question,
      about: state.about,
    );
    state.sending = true;
    notify();
    final ok = await _deliver(message);
    state.sending = false;
    if (ok) {
      state
        ..draft = ''
        ..requestId = uuidV4();
    }
    notify();
  }

  /// A chip, or a message said aloud: the same path as a typed one, leaving
  /// what is in the box alone.
  Future<bool> sendText(String text) async {
    pinReply();
    final state = askState;
    final message = Outgoing(
      pageId: id,
      requestId: uuidV4(),
      segmentId: state.segmentId,
      mediaId: state.mediaId,
      mediaTimeS: state.mediaTimeS,
      text: text,
      about: state.about,
    );
    final ok = await _deliver(message);
    notify();
    return ok;
  }

  /// A message said aloud. The voice session does not open the panel by
  /// itself.
  Future<void> sendSpoken(String text) async {
    if (!await sendText(text)) {
      askState.draft = '${askState.draft.trim()} $text'.trim();
      notify();
    }
  }

  /// The question is saved with its on-device check at once; the model's
  /// answer waits its turn if the teacher is speaking (R23.7).
  Future<bool> _deliver(Outgoing message) async {
    saving.add(message.text);
    try {
      return await _save(message);
    } finally {
      saving.remove(message.text);
      notify();
    }
  }

  /// Questions being saved: their answer is asked for next, so none of them is
  /// offered **Try again** yet.
  final saving = <String>[];

  Future<bool> _save(Outgoing message) async {
    AskResult? result;
    final ok = await act(
      () async => result = await studio.ask(
        request: AskRequest(
          requestId: message.requestId,
          seriesId: seriesId,
          lectureId: lectureId,
          segmentId: message.segmentId,
          pageId: message.pageId,
          mediaId: message.mediaId,
          mediaTimeS: message.mediaTimeS,
          questionText: message.text,
          about: message.about,
        ),
      ),
      'Your question could not be saved. It is still in the box.',
    );
    if (ok) {
      // It went with this message; one chosen meanwhile stays.
      if (askState.about == message.about) askState.about = null;
      final added = result!;
      if (added.added.isNotEmpty && id == message.pageId) {
        teacherNeeds(resultLine(added) ?? 'A review was added.');
      }
      turns.request(
        Turn(
          TurnKind.answer,
          pageId: message.pageId,
          questionId: result!.questionId,
          asked: message.text,
        ),
      );
    }
    return ok;
  }

  Future<void> chooseConcept(String questionId, String conceptId) => act(
    () => studio.chooseConcept(
      seriesId: seriesId,
      questionId: questionId,
      conceptId: conceptId,
      pageId: id,
    ),
  );

  /// **That lost me**: the teacher asks which idea is shaky, in the thread.
  Future<void> openLost() async {
    final page = id;
    pinReply();
    final ok = await act(
      () => studio.lostMe(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: anchorStep.segmentId,
        pageId: page,
      ),
      'That could not be saved.',
    );
    if (!ok || id != page) return;
    await knowledge.lostMe(page, anchorStep.segmentId);
    openPanel();
    if (lost?.rows.isEmpty ?? true) focusReply();
  }

  void noneOfThese() {
    notify();
    focusReply();
  }

  Future<void> chooseLost(String conceptId) async {
    final page = id;
    final ok = await act(
      () => studio.lostOn(
        requestId: uuidV4(),
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: anchorStep.segmentId,
        pageId: page,
        conceptId: conceptId,
      ),
      'That could not be saved.',
    );
    if (ok) notify();
  }

  /// After **Clear this lesson's conversation**.
  Future<void> forgetConversation() async {
    _messages = const [];
    hasEarlier = false;
    threadAt = null;
    turns.forget();
    await afterTurn();
  }

  /// Writes the position of the page [key] once it has come to rest.
  void saveScroll(String key) {
    final offset = scroll[key];
    if (offset == null || _disposed) return;
    studio
        .setScrollOffset(
          seriesId: seriesId,
          itemId: _scrollKey(key),
          offset: offset,
        )
        .catchError((_) {});
  }

  // ------------------------------------------------------------ notes

  List<NoteView> get stepNotes => [
    for (final n in notes)
      if (n.segmentId == anchorStep.segmentId &&
          !app.deletingNotes.contains(n.noteId))
        n,
  ];

  void openNote([NoteView? note]) {
    editingNote = note;
    noteOpen = true;
    askOpen = false;
    panelFull = false;
    notify();
  }

  void closeNote() {
    noteOpen = false;
    notify();
  }

  Future<void> saveNote(String title, String body) async {
    final ok = await act(
      () => studio.saveNote(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: anchorStep.segmentId,
        noteId: editingNote?.noteId,
        title: title,
        bodyMd: body,
      ),
      'Your note could not be saved.',
    );
    if (ok) closeNote();
  }

  void deleteNote(NoteView note) {
    closeNote();
    app.deleteNoteWithUndo(
      note.noteId,
      () =>
          act(() => studio.deleteNote(seriesId: seriesId, noteId: note.noteId)),
      changed: notify,
    );
  }

  BreakTimerState breakTimer(StepView step) => breaks.putIfAbsent(
    step.segmentId,
    () => BreakTimerState()..remaining = step.durationMin * 60,
  );

  void toggleBreak(StepView step) {
    final state = breakTimer(step);
    if (state.running) {
      state.timer!.cancel();
      state.timer = null;
    } else if (state.remaining > 0) {
      state.started = true;
      state.timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        state.remaining = max(0, state.remaining - 1);
        if (state.remaining == 0) {
          timer.cancel();
          state.timer = null;
        }
        notify();
      });
    }
    notify();
  }

  @override
  void dispose() {
    if (_loaded) knowledge.left(id);
    _voice?.dispose();
    _disposed = true;
    turns.dispose();
    replyFocus.dispose();
    for (final player in _players.values) {
      player?.dispose();
    }
    for (final state in breaks.values) {
      state.timer?.cancel();
    }
    super.dispose();
  }
}

/// The core reports closed gaps by concept; a learner reads titles.
Future<List<String>> conceptTitles(
  Studio studio,
  String seriesId,
  List<String> concepts,
) async {
  if (concepts.isEmpty) return const [];
  final rows = await studio.concepts(seriesId: seriesId);
  final titles = {for (final r in rows) r.conceptId: r.title};
  return [for (final c in concepts) titles[c] ?? c];
}
