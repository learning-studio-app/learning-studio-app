/// The model's turns in one lesson (R23): streaming, Stop, the queue, failures
/// and the reply limit. Nothing here runs without an active model.
library;

import '../knowledge/sharing_sheet.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import 'turn_text.dart';

/// Where a turn's words appear.
enum TurnPlace {
  /// The lesson's conversation.
  thread,

  /// Under the prediction comparison.
  feedback,

  /// Under the scripted opening line.
  opening,

  /// Under the recap facts.
  closing,
}

/// The learner's line the core writes for a **reexplain** turn.
const explainLine = 'Explain it differently';

class Turn {
  Turn(
    this.kind, {
    required this.pageId,
    this.questionId,
    this.quizId,
    this.opId,
    this.reasoning,
    this.asked,
  });

  final TurnKind kind;

  /// Segment id or stop id.
  final String pageId;
  final String? questionId;
  final String? quizId;
  final String? opId;
  final String? reasoning;

  /// The learner's words this turn answers.
  final String? asked;

  /// How often [explainLine] had been said when the turn began: the core
  /// stores this one only with the reply.
  int said = 0;

  String id = uuidV4();
  String text = '';
  bool running = false;
  bool stopped = false;

  /// Held while the learner is asked what may be sent: no wait shows yet.
  bool asking = false;
  TurnFailure? failure;

  /// Set when nothing was sent because of the reply limit.
  int? limit;

  /// The id the reply will be stored under, once it has begun.
  String? msgId;

  /// The stored messages, once the turn has finished.
  List<ThreadMessage> messages = const [];

  TurnPlace get place => switch (kind) {
    TurnKind.predictionFeedback => TurnPlace.feedback,
    TurnKind.lessonOpen => TurnPlace.opening,
    TurnKind.lessonClose => TurnPlace.closing,
    _ => TurnPlace.thread,
  };

  /// The greeting and the close say nothing when they cannot be had.
  bool get silent =>
      kind == TurnKind.lessonOpen || kind == TurnKind.lessonClose;
}

/// A message written while the teacher was still speaking.
class Outgoing {
  Outgoing({
    required this.pageId,
    required this.requestId,
    required this.segmentId,
    required this.text,
    this.mediaId,
    this.mediaTimeS,
    this.about,
  });

  /// The figure or demo asked about.
  final String? about;

  final String pageId;
  final String requestId;

  /// The pin.
  final String? segmentId;
  final String text;
  final String? mediaId;
  final double? mediaTimeS;
}

class TeacherTurns {
  TeacherTurns(this.study);
  final StudyController study;

  Turn? active;
  final List<Turn> _waiting = [];

  /// Saved messages still waiting for the model's answer.
  List<Turn> get queued => [
    for (final t in _waiting)
      if (t.asked != null) t,
  ];

  /// The newest turn for each (page, place) in this visit of the lesson.
  final Map<(String, TurnPlace), Turn> _slots = {};

  /// Messages that explain a missed check the learner had reasoned about; the
  /// course's line about its answer key follows each.
  final Set<String> afterMiss = {};

  /// Three errors in a row: the teacher carries on from the course.
  bool fellBack = false;

  /// The learner chose **Course only for now** at the reply limit.
  bool courseOnly = false;

  /// The learner chose **Keep going** at the reply limit.
  bool _pastLimit = false;
  bool _disposed = false;

  bool get modelActive => study.app.settings.activeProvider != null;

  /// A model takes turns in this lesson.
  bool get on => modelActive && !courseOnly;

  /// A model will read what the learner writes next.
  bool get reading => on && !fellBack;

  bool get busy => active != null;

  /// A reply is streaming, on whichever page, so **Stop** is offered.
  bool get speaking => active != null && !active!.silent;

  ProviderProfile? get profile {
    final kind = study.app.settings.activeProvider;
    return study.app.settings.providers
        .where((p) => p.kind == kind)
        .firstOrNull;
  }

  HostClass get hostClass {
    final p = profile;
    return p == null
        ? HostClass.internet
        : study.studio.hostClass(baseUrl: p.baseUrl);
  }

  Turn? at(String pageId, TurnPlace place) => _slots[(pageId, place)];

  /// The turns the thread shows before they are stored messages.
  List<Turn> get inThread => [
    for (final t in _slots.values)
      if (t.place == TurnPlace.thread) t,
  ];

  /// The learner's message for [questionId] still waits for the model.
  Turn? waitingFor(String questionId) =>
      _waiting.where((t) => t.questionId == questionId).firstOrNull;

  /// The model's answer to [questionId] is on its way.
  bool answering(String questionId) =>
      (active?.questionId == questionId &&
          active!.failure == null &&
          active!.limit == null) ||
      _waiting.any((t) => t.questionId == questionId);

  /// **Try again** on a saved question whose answer never came (R23.9).
  void answerAgain(String pageId, String questionId, String asked) => request(
    Turn(TurnKind.answer, pageId: pageId, questionId: questionId, asked: asked),
  );

  void request(Turn turn) {
    if (!on) return;
    if (fellBack) {
      if (turn.silent) return;
      turn.failure = const TurnFailure(
        kind: FailureKind.server,
        host: '',
        fellBack: true,
      );
      _slots[(turn.pageId, turn.place)] = turn;
      study.notify();
      return;
    }
    if (busy) {
      _waiting.add(turn);
      study.notify();
      return;
    }
    _run(turn);
  }

  Future<void> _run(Turn turn) async {
    active = turn;
    // One left without an answer is the line this turn goes on from.
    final last = study.pageThread.lastOrNull;
    final pending =
        last?.role == MessageRole.learner && last?.textMd == explainLine;
    turn.said = study.timesSaid(explainLine) - (pending ? 1 : 0);
    _slots[(turn.pageId, turn.place)] = turn;
    turn
      ..running = true
      ..text = ''
      ..msgId = null
      ..messages = const []
      ..failure = null
      ..limit = null;
    study.notify();
    try {
      // A server is asked about once before it may read pages and notes
      // (R30.14). The turn goes whatever the answer; the question is saved.
      final screen = study.app.navigatorKey.currentState?.overlay?.context;
      if (hostClass != HostClass.thisDevice &&
          screen != null &&
          screen.mounted) {
        turn.asking = true;
        study.notify();
        await askSharing(screen, study);
        turn.asking = false;
        study.notify();
      }
      final key = await study.app.activeKey();
      // Stop may have been pressed while the key was being read.
      if (!turn.stopped && !_disposed) {
        await for (final event in study.studio.teacherTurn(
          request: TurnRequest(
            turnId: turn.id,
            seriesId: study.seriesId,
            lectureId: study.lectureId,
            pageId: turn.pageId,
            kind: turn.kind,
            questionId: turn.questionId,
            quizId: turn.quizId,
            opId: turn.opId,
            reasoning: turn.reasoning,
            pastLimit: _pastLimit,
          ),
          apiKey: key,
        )) {
          switch (event) {
            case TurnEvent_Started(:final msgId):
              turn.msgId = msgId;
            // Done follows with the stored messages, which carry both.
            case TurnEvent_Cards() || TurnEvent_Plan():
              break;
            case TurnEvent_Text(:final field0):
              turn.text += field0;
            case TurnEvent_Done(:final messages):
              turn.messages = messages;
            case TurnEvent_Failed(:final field0):
              turn.failure = field0;
              if (field0.fellBack) fellBack = true;
            case TurnEvent_LimitReached(:final replies):
              turn.limit = replies;
          }
          study.notify();
        }
      }
    } on Object catch (e) {
      // The core reports failures as events; anything else is still one line.
      if (e is StudioError) study.app.handle(e);
      turn.failure = const TurnFailure(
        kind: FailureKind.server,
        host: '',
        fellBack: false,
      );
    }
    if (_disposed) return;
    if (turn.kind == TurnKind.reasoningFollowup && turn.messages.isNotEmpty) {
      afterMiss.add(turn.messages.first.msgId);
    }
    // Re-read before the stream is replaced, so nothing flickers away.
    await study.afterTurn();
    // The close may have written on a topic page; the recap lists what it added.
    if (turn.kind == TurnKind.lessonClose && !_disposed) {
      await study.knowledge.readAdded();
    }
    if (_disposed) return;
    turn.running = false;
    active = null;
    final keep =
        turn.failure != null && !turn.silent ||
        turn.limit != null && !turn.silent ||
        turn.place != TurnPlace.thread && turn.messages.isNotEmpty;
    if (!keep && _slots[(turn.pageId, turn.place)] == turn) {
      _slots.remove((turn.pageId, turn.place));
    }
    study.notify();
    if (keep && turn.place == TurnPlace.thread && turn.pageId == study.id) {
      study.teacherNeeds(
        turn.limit != null
            ? limitLine(turn.limit!)
            : failureLine(turn.failure!, profile),
      );
    } else if (turn.place == TurnPlace.thread && !study.panelVisible) {
      study
        ..unread = true
        ..notify();
    }
    await _next();
  }

  Future<void> _next() async {
    if (busy || _disposed) return;
    if (_waiting.isNotEmpty) await _run(_waiting.removeAt(0));
  }

  /// Ends the stream; the turn keeps what arrived.
  Future<void> stop() async {
    final turn = active;
    if (turn == null || turn.stopped) return;
    turn.stopped = true;
    study.notify();
    await study.studio.stopTurn(turnId: turn.id);
  }

  /// The message stays saved; only the model's answer to it is dropped.
  void withdraw(Turn turn) {
    _waiting.remove(turn);
    study.notify();
  }

  void retry(Turn turn) {
    turn
      ..id = uuidV4()
      ..stopped = false
      ..failure = null
      ..limit = null;
    _slots.remove((turn.pageId, turn.place));
    request(turn);
    study.notify();
  }

  /// **Try the model again**.
  Future<void> tryModelAgain(Turn turn) async {
    await study.studio.retryModel();
    fellBack = false;
    retry(turn);
  }

  /// **Keep going** past the reply limit.
  void keepGoing(Turn turn) {
    _pastLimit = true;
    retry(turn);
  }

  /// **Course only for now**.
  void stayWithCourse() {
    courseOnly = true;
    _waiting.clear();
    _slots.removeWhere((_, t) => !t.running && t.limit != null);
    study.notify();
  }

  /// The lesson's conversation was cleared.
  void forget() {
    _slots.removeWhere((_, t) => !t.running);
  }

  void dispose() {
    _disposed = true;
    final turn = active;
    if (turn != null) {
      study.studio.stopTurn(turnId: turn.id).catchError((_) {});
    }
  }
}
