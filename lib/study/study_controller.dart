import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/media_player.dart';
import '../src/rust/api/studio.dart';
import '../src/rust/api/types.dart';

/// A learner's unsent input and last verdict on one question.
class QuizState {
  int? selected;
  Confidence? confidence;
  String reasoning = '';
  bool explain = false;
  QuizResult? result;

  /// Set after **Try again**, so the stored verdict is hidden.
  bool retrying = false;
  bool busy = false;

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

class AskState {
  AskState(this.requestId);
  String requestId;
  String draft = '';

  /// The frozen pin.
  String? segmentId;
  String pinLabel = '';
  String? mediaId;
  double? mediaTimeS;

  bool sending = false;
  AskResult? result;
  String? question;
  bool moreExplanation = false;

  String tutorText = '';
  TutorOutcome? outcome;
  ErrorKind? tutorError;
  bool tutorRunning = false;
}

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
class StudyController extends ChangeNotifier {
  StudyController(this.app, this.seriesId, this.lectureId);

  final AppController app;
  final String seriesId;
  final String lectureId;
  Studio get studio => app.studio;

  late LectureView view;
  bool _loaded = false;
  int index = 0;

  bool outlineSheet = false;
  bool outlinePane = true;
  bool askOpen = false;
  bool focus = false;
  bool noteOpen = false;
  NoteView? editingNote;
  final Map<String, bool> groups = {};

  final Map<String, double> scroll = {};
  final Map<String, QuizState> quizzes = {};
  final Map<String, GateDraft> gates = {};
  final Map<String, ExerciseStatus> exercises = {};
  final Map<String, AskState> asks = {};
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

  /// The step on screen, or the one a stop follows.
  StepView get anchorStep {
    for (var i = index; i >= 0; i--) {
      if (items[i] case TimelineItem_Step(:final field0)) return field0;
    }
    return steps.first;
  }

  void notify() {
    if (!_disposed) notifyListeners();
  }

  void toggle(String key) {
    open.contains(key) ? open.remove(key) : open.add(key);
    notify();
  }

  Future<void> load({String? stopId, String? segmentId}) async {
    final fresh = await studio.lectureView(
      seriesId: seriesId,
      lectureId: lectureId,
    );
    view = fresh;
    _loaded = true;
    final target = stopId ?? segmentId;
    final at = target == null
        ? -1
        : items.indexWhere((i) => itemId(i) == target);
    index = (at >= 0 ? at : fresh.resumeIndex).clamp(0, items.length - 1);
    await _arrive();
  }

  /// Re-reads the view, staying on the same item.
  Future<void> reload() async {
    final current = id;
    final anchor = anchorStep.segmentId;
    view = await studio.lectureView(seriesId: seriesId, lectureId: lectureId);
    var at = items.indexWhere((i) => itemId(i) == current);
    if (at < 0) at = items.indexWhere((i) => itemId(i) == anchor);
    index = (at < 0 ? index : at).clamp(0, items.length - 1);
    await _loadNotes();
    notify();
  }

  /// A mutation followed by a re-read.
  Future<bool> act(Future<void> Function() action, [String? message]) async {
    try {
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

  Future<void> _arrive() async {
    final key = id;
    scroll[key] ??= await studio.scrollOffset(
      seriesId: seriesId,
      itemId: _scrollKey(key),
    );
    await _loadNotes();
    if (item case TimelineItem_Step(:final field0)) {
      await studio.setPosition(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: field0.segmentId,
        mediaId: field0.media?.mediaId,
      );
      unawaited(_fetchMedia(field0));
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

  void _saveScroll() {
    final offset = scroll[id];
    if (offset != null) {
      studio
          .setScrollOffset(
            seriesId: seriesId,
            itemId: _scrollKey(id),
            offset: offset,
          )
          .catchError((_) {});
    }
  }

  /// Stops media and writes the position; on leaving Study or backgrounding.
  void leave() {
    if (!_loaded) return;
    for (final player in _players.values) {
      player?.pause();
    }
    _saveScroll();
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
    index = target;
    outlineSheet = false;
    noteOpen = false;
    askOpen = false;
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
    if (index == items.length - 1) {
      final nextId = view.nextLectureId;
      await app.refresh();
      app.finishLecture(nextId);
      return;
    }
    await goTo(index + 1);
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

  Future<void> check(QuizView quiz) async {
    final state = quizState(quiz);
    final choice = state.selected;
    if (choice == null || state.busy) return;
    state.busy = true;
    final step = anchorStep;
    final onStep = item is TimelineItem_Step;
    await act(() async {
      state.result = await studio.answerQuiz(
        seriesId: seriesId,
        lectureId: lectureId,
        quizId: quiz.quizId,
        opId: quiz.opId,
        answerIndex: choice,
        confidence: state.confidence,
        reasoning: state.reasoning.trim().isEmpty ? null : state.reasoning,
      );
      state.retrying = false;
      for (final title in state.result!.closedGaps) {
        app.toast('Gap closed: $title.');
      }
    }, 'Your answer could not be saved.');
    state.busy = false;
    notify();
    if (onStep && id == step.segmentId) {
      final now = anchorStep;
      if (!now.done &&
          now.kind == StepKind.quiz &&
          now.quizzes.every((q) => q.attempts > 0)) {
        await setDone(now, true);
      }
    }
  }

  void retry(QuizView quiz) {
    final state = quizState(quiz);
    state
      ..retrying = true
      ..result = null
      ..selected = null;
    notify();
  }

  GateDraft gate(String segmentId) =>
      gates.putIfAbsent(segmentId, GateDraft.new);

  Future<void> resolveGate(StepView step, {required bool skip}) async {
    final draft = gate(step.segmentId);
    if (!skip && draft.text.trim().isEmpty) return;
    final ok = await act(
      () => studio.resolvePrediction(
        seriesId: seriesId,
        lectureId: lectureId,
        segmentId: step.segmentId,
        text: skip ? null : draft.text.trim(),
        confidence: skip ? null : draft.confidence,
      ),
      'Your prediction could not be saved.',
    );
    if (ok) unawaited(_fetchMedia(anchorStep));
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

  // ------------------------------------------------------------ ask

  AskState get askState =>
      asks.putIfAbsent(anchorStep.segmentId, () => AskState(uuidV4()));

  void openAsk([String? prefill]) {
    final step = anchorStep;
    final state = askState;
    if (state.result != null) {
      if (prefill != null) another();
    }
    final fresh = asks[step.segmentId]!;
    final player = item is TimelineItem_Step ? playerFor(step) : null;
    player?.pause();
    final time = player?.position;
    final playhead = time != null && time > Duration.zero;
    fresh
      ..segmentId = step.segmentId
      ..mediaId = playhead ? step.media!.mediaId : null
      ..mediaTimeS = playhead ? (time.inMilliseconds / 100).round() / 10 : null
      ..pinLabel = 'Step ${step.number} · ${step.title}';
    if (prefill != null) fresh.draft = prefill;
    askOpen = true;
    noteOpen = false;
    outlineSheet = false;
    notify();
  }

  void closeAsk() {
    askOpen = false;
    notify();
  }

  void another() {
    final old = askState;
    asks[anchorStep.segmentId] = AskState(uuidV4())
      ..segmentId = old.segmentId
      ..mediaId = old.mediaId
      ..mediaTimeS = old.mediaTimeS
      ..pinLabel = old.pinLabel;
    notify();
  }

  Future<void> send() async {
    final state = askState;
    final question = state.draft.trim();
    if (question.isEmpty || state.sending) return;
    state.sending = true;
    notify();
    final ok = await act(() async {
      state.result = await studio.ask(
        request: AskRequest(
          requestId: state.requestId,
          seriesId: seriesId,
          lectureId: lectureId,
          segmentId: state.segmentId,
          mediaId: state.mediaId,
          mediaTimeS: state.mediaTimeS,
          questionText: question,
        ),
      );
      state.question = question;
    }, 'Your question could not be saved. It is still in the box.');
    state.sending = false;
    if (ok) {
      state.draft = '';
      if (app.apiKey != null) unawaited(askTutor(state));
    }
    notify();
  }

  Future<void> chooseConcept(AskState state, String conceptId) => act(() async {
    state.result = await studio.chooseConcept(
      seriesId: seriesId,
      questionId: state.result!.questionId,
      conceptId: conceptId,
    );
  });

  Future<void> askTutor(AskState state) async {
    final key = app.apiKey;
    if (key == null || state.tutorRunning) return;
    state
      ..tutorRunning = true
      ..tutorText = ''
      ..tutorError = null
      ..outcome = null;
    notify();
    try {
      await for (final event in studio.askTutor(
        seriesId: seriesId,
        questionId: state.result!.questionId,
        apiKey: key,
      )) {
        switch (event) {
          case TutorEvent_Text(:final field0):
            state.tutorText += field0;
          case TutorEvent_Done(:final field0):
            state.outcome = field0;
        }
        notify();
      }
    } on StudioError catch (e) {
      state.tutorError = e.kind;
    }
    state.tutorRunning = false;
    if (!_disposed) {
      await reload();
      await app.refresh();
    }
  }

  // ------------------------------------------------------------ notes

  List<NoteView> get stepNotes => [
    for (final n in notes)
      if (n.segmentId == anchorStep.segmentId) n,
  ];

  void openNote([NoteView? note]) {
    editingNote = note;
    noteOpen = true;
    askOpen = false;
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

  Future<void> deleteNote(NoteView note) async {
    final ok = await act(
      () => studio.deleteNote(seriesId: seriesId, noteId: note.noteId),
    );
    if (ok) closeNote();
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
    _disposed = true;
    for (final player in _players.values) {
      player?.dispose();
    }
    for (final state in breaks.values) {
      state.timer?.cancel();
    }
    super.dispose();
  }
}
