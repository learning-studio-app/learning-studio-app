/// A spoken conversation over the lesson (R27, UX §6.6). Speech is a way in and
/// out of the flow that already exists: everything said here is on screen, and
/// everything heard takes the path a tap or typed text takes.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../lesson/ask_text.dart';
import '../lesson/dock_state.dart';
import '../lesson/lost_me.dart';
import '../lesson/reply_dock.dart';
import '../lesson/turn_text.dart';
import '../lesson/turns.dart';
import '../papers/paper_chat.dart';
import '../papers/paper_controller.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import 'commands.dart';
import 'echo.dart';
import 'speech_io.dart';
import 'spoken_form.dart';

part 'paper_voice.dart';

enum VoiceState { idle, listening, sending, thinking, speaking, paused }

const sendDelay = Duration(seconds: 1);
const ackTime = Duration(seconds: 1);
const noticeTime = Duration(seconds: 4);

const nothingHeard = "I didn't hear anything.";
const micOffLine = 'Microphone access is off. You can still type.';
const pausedForClip = 'Paused while the clip plays';
const _screenHint =
    "It's on screen. Say 'read the page' to hear it, or 'next' when you're "
    'ready.';
const _sureHint = 'You can also say how sure you are: low, medium or high.';
const _sureOfThis =
    'You were sure of this one. Compare your reasoning with the explanation, '
    'line by line.';
const _letters = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];

/// The session itself: the microphone, the speaker and their turns. What is
/// said and heard is the lesson's ([LessonVoice]) or the paper's
/// ([PaperVoice]).
abstract class VoiceSession extends ChangeNotifier {
  VoiceSession(this.app, this._host) {
    if (!io.canSpeak) return;
    _host.addListener(_observe);
    app.addListener(_observe);
    // Backgrounded or locked: nothing listens or talks from there.
    _lifecycle = AppLifecycleListener(onHide: _left, onPause: _left);
    unawaited(
      io.prepare().then((_) {
        if (_disposed) return;
        _observe();
        notifyListeners();
      }),
    );
  }

  final AppController app;
  final Listenable _host;
  SpeechIo get io => app.services.speech;
  AppSettings get _settings => app.settings;

  /// What is said of a markdown-lite text, its maths in words.
  List<String> _spoken(String md) =>
      spokenForm(app.studio.mathSpeakable(source: md));

  /// There is something that can read aloud.
  bool get canRead => io.canSpeak && !screenReader;

  /// There is something that can hear.
  bool get canTalk => io.canSpeak && io.recognition != Recognition.none;

  /// VoiceOver or TalkBack does the speaking (R27.13).
  bool get screenReader => WidgetsBinding
      .instance
      .platformDispatcher
      .accessibilityFeatures
      .accessibleNavigation;

  VoiceState state = VoiceState.idle;

  /// A session is running.
  bool get live => _live;
  bool _live = false;

  /// One utterance into the reply field is being taken.
  bool get dictating => _dictating;
  bool _dictating = false;

  /// The sentence being spoken.
  String? caption;

  /// The learner's words so far.
  String heard = '';

  /// A message waiting its second before it is sent.
  String? get pending => _pending;
  String? _pending;

  /// Why the session paused.
  String? pausedBy;

  /// Why the session ended, for a few seconds.
  String? notice;

  /// The microphone was refused; the line offers the system settings.
  bool denied = false;

  /// "Heard: next".
  String? ack;

  /// The one line read by the speaker button, while it is being read.
  String? reading;

  bool get speaking => state == VoiceState.speaking;

  /// The voice strip has something to say.
  bool get showStrip => _live || _dictating || notice != null;

  // Each await checks the one it started under.
  int _session = 0;
  int _speech = 0;
  int _hearing = 0;

  AppLifecycleListener? _lifecycle;
  StreamSubscription<Heard>? _mic;
  Timer? _sendTimer, _ackTimer, _noticeTimer;
  bool _disposed = false;
  bool _observing = false;

  final List<String> _queue = [];
  bool _draining = false;
  String? _before;
  List<String> _last = const [];

  /// Words of a message withdrawn because the learner went on speaking.
  String _kept = '';

  /// The learner has talked over the teacher in this listen.
  bool _barged = false;
  int _silences = 0;
  bool _heardOnce = false;
  bool _sending = false;

  /// The page or paper it speaks about is on screen.
  bool get _onScreen;

  /// A reply is still on its way.
  bool get _turnRunning;

  /// A clip with sound of its own is playing.
  bool get _playing => false;

  void _starting() {}

  /// A reply still streaming goes on as text only.
  void _muteTurns() {}

  /// Something changed on screen: says what is new.
  void _look();
  void _utterance(String text);
  Future<void> _deliver(String message);

  /// A message taken back goes to the reply field.
  void _keepAsDraft(String message);

  /// One dictated utterance, into the reply field.
  void _intoDraft(String text);

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // ------------------------------------------------------------ session

  /// **Talk**, once the learner has seen the first-use sheet.
  Future<void> start() async {
    if (_live || !canTalk) return;
    if (screenReader) return dictate();
    _hush();
    _clearNotice();
    final session = ++_session;
    final allowed = await _permission();
    if (session != _session || _disposed || !_onScreen) return;
    if (!allowed) return _refused();
    _live = true;
    _silences = 0;
    _heardOnce = false;
    _kept = '';
    _last = const [];
    _starting();
    state = VoiceState.thinking;
    _changed();
    _observe();
  }

  Future<bool> _permission() async {
    try {
      return await io.askPermission();
    } on Object {
      return false;
    }
  }

  void _refused() {
    denied = true;
    notice = micOffLine;
    _changed();
  }

  /// Ends the session, or whatever is being read; [reason] stays on screen for
  /// a few seconds.
  void end([String? reason]) {
    final was = _live || _dictating;
    _session++;
    _live = false;
    _dictating = false;
    _hush();
    _stopListening();
    _withdraw();
    _ackTimer?.cancel();
    ack = null;
    heard = '';
    pausedBy = null;
    state = VoiceState.idle;
    _clearNotice();
    if (reason != null && was) {
      notice = reason;
      _noticeTimer = Timer(noticeTime, () {
        notice = null;
        _changed();
      });
    }
    _changed();
  }

  void _left() {
    if (_live || _dictating) {
      end('Voice ended when you left the app.');
    } else {
      _hush();
      _changed();
    }
  }

  void _clearNotice() {
    _noticeTimer?.cancel();
    notice = null;
    denied = false;
  }

  void pause([String why = 'Paused']) {
    if (!_live || state == VoiceState.paused) return;
    _muteTurns();
    _hush();
    _stopListening();
    pausedBy = why;
    state = VoiceState.paused;
    _withdraw();
    heard = '';
    _changed();
  }

  void resume() {
    if (!_live || state != VoiceState.paused) return;
    pausedBy = null;
    _silences = 0;
    state = VoiceState.thinking;
    _listen();
  }

  /// A tap on the strip or on Talk, or Esc, while the teacher speaks.
  void interrupt() {
    if (!speaking) return;
    _muteTurns();
    _hush();
    if (_live) {
      _listen();
    } else {
      state = VoiceState.idle;
      _changed();
    }
  }

  /// With a screen reader: one utterance into the reply field, not sent.
  Future<void> dictate() async {
    if (_dictating || !canTalk) return;
    _clearNotice();
    final session = ++_session;
    final allowed = await _permission();
    if (session != _session || _disposed || !_onScreen) return;
    if (!allowed) return _refused();
    _dictating = true;
    state = VoiceState.listening;
    heard = '';
    _changed();
    _openMic();
  }

  /// The speaker button on the teacher's line.
  void readLine(String textMd) {
    if (!canRead) return;
    final same = reading == textMd;
    _muteTurns();
    _hush();
    if (same) {
      if (_live) {
        _listen();
      } else {
        state = VoiceState.idle;
        _changed();
      }
      return;
    }
    _say(_spoken(textMd));
    reading = textMd;
    _changed();
  }

  // ------------------------------------------------------------ speaking

  void _say(Iterable<String> sentences, {bool teacher = true}) {
    final lines = sentences.where((s) => s.trim().isNotEmpty).toList();
    if (lines.isEmpty || screenReader || _disposed) return;
    if (state == VoiceState.paused || _dictating) return;
    if (teacher) _last = lines;
    _queue.addAll(lines);
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    final speech = _speech;
    _stopListening();
    state = VoiceState.speaking;
    var first = true;
    while (_queue.isNotEmpty) {
      final sentence = _queue.removeAt(0);
      _before = first ? null : caption;
      first = false;
      caption = sentence;
      _changed();
      if (_live && io.canInterrupt && _settings.interrupt && _mic == null) {
        _openMic();
      }
      try {
        await io.speak(
          sentence,
          voiceId: _settings.voiceId,
          speed: _settings.speed,
        );
      } on Object {
        // The words stay on screen.
      }
      if (speech != _speech) return;
    }
    _draining = false;
    caption = null;
    reading = null;
    // What was heard over the teacher was the teacher.
    _stopListening();
    if (!_live) {
      state = VoiceState.idle;
      _changed();
    } else if (_turnRunning || _sending) {
      state = VoiceState.thinking;
      _changed();
    } else {
      _listen(afterTeacher: true);
    }
  }

  /// Drops what is queued and stops what is being said.
  void _hush() {
    final speaking = _draining;
    _speech++;
    _queue.clear();
    _draining = false;
    caption = null;
    reading = null;
    if (speaking) unawaited(io.stopSpeaking().catchError((_) {}));
  }

  // ------------------------------------------------------------ listening

  void _listen({bool afterTeacher = false}) {
    if (!_live || state == VoiceState.paused) return;
    if (_playing) return pause(pausedForClip);
    if (afterTeacher && !_settings.keepListening && _heardOnce) {
      return pause('Paused. Resume to speak.');
    }
    _stopListening();
    heard = _kept;
    state = _pending == null ? VoiceState.listening : VoiceState.sending;
    _changed();
    _openMic();
  }

  void _openMic() {
    final hearing = ++_hearing;
    _barged = false;
    var words = '';
    var done = false;
    bool current() => hearing == _hearing && !_disposed && !done;
    _mic = io.listen().listen(
      (h) {
        if (!current()) return;
        final text = _own(h);
        if (text == null) return;
        words = text;
        if (h.last) done = true;
        _onWords(text, last: h.last);
      },
      onError: (Object e) {
        if (!current()) return;
        done = true;
        _onProblem(e is SpeechError ? e.problem : SpeechProblem.other);
      },
      onDone: () {
        if (!current()) return;
        done = true;
        _mic = null;
        if (words.isNotEmpty) {
          // The OS's time limit cut it off: what was heard stands.
          _onWords(words, last: true);
        } else {
          _onSilence();
        }
      },
    );
  }

  void _stopListening() {
    _hearing++;
    final mic = _mic;
    _mic = null;
    if (mic != null) unawaited(mic.cancel().catchError((_) {}));
  }

  /// The learner's words in [h], or null while it is the teacher's own voice
  /// coming back (R27.9).
  String? _own(Heard h) {
    if (!speaking) {
      if (h.text.trim().isEmpty) return null;
      return _barged ? bargeIn(h.text, _lately) ?? h.text : h.text;
    }
    final lately = _lately;
    var words = bargeIn(h.text, lately);
    // "stop" and "pause" are one word, which an echo filter would drop.
    final command = matchCommand(h.text);
    if (words == null &&
        h.last &&
        (command == VoiceCommand.stop || command == VoiceCommand.pause) &&
        !lately.join(' ').toLowerCase().contains(h.text.trim().toLowerCase())) {
      words = h.text;
    }
    if (words == null) return null;
    _barged = true;
    _bargedLately = lately;
    _muteTurns();
    _hush();
    state = VoiceState.listening;
    return words;
  }

  List<String> _bargedLately = const [];
  List<String> get _lately => speaking ? [?_before, ?caption] : _bargedLately;

  void _onWords(String text, {required bool last}) {
    if (last) _mic = null;
    if (_dictating) {
      heard = text;
      if (last) _dictated(text);
      _changed();
      return;
    }
    _silences = 0;
    var all = text;
    if (_pending != null) {
      // Speaking again keeps what was said and starts over.
      _kept = _pending!;
      _pending = null;
      _sendTimer?.cancel();
      state = VoiceState.listening;
    }
    if (_kept.isNotEmpty) all = '$_kept $text';
    heard = all;
    _changed();
    if (!last) return;
    _kept = '';
    _heardOnce = true;
    _utterance(all.trim());
  }

  void _onSilence() {
    if (_dictating) return end();
    if (!_live) return;
    // Nobody has to speak while a message waits to go.
    if (_pending != null || speaking) return;
    if (_kept.isNotEmpty) {
      final text = _kept;
      _kept = '';
      return _utterance(text);
    }
    if (++_silences >= 2) return end('Voice ended: nobody spoke.');
    _say([nothingHeard], teacher: false);
  }

  void _onProblem(SpeechProblem problem) {
    _mic = null;
    if (problem == SpeechProblem.denied) {
      end();
      return _refused();
    }
    // The listen under the teacher's voice is only for interrupting.
    if (speaking) return;
    end(switch (problem) {
      SpeechProblem.needsConnection =>
        'Speech recognition needs a connection on this device. You can still '
            'type.',
      SpeechProblem.busy => 'Voice ended: the microphone is in use elsewhere.',
      SpeechProblem.unavailable => "This device can't turn speech into text.",
      _ => 'Voice ended: speech recognition failed.',
    });
  }

  void _dictated(String text) {
    _dictating = false;
    state = VoiceState.idle;
    _stopListening();
    _intoDraft(text.trim());
  }

  String _cut(String text, int max) =>
      text.length <= max ? text : text.substring(0, max);

  // ------------------------------------------------------------ utterances

  void _acknowledge(String plain) {
    ack = 'Heard: $plain';
    _ackTimer?.cancel();
    _ackTimer = Timer(ackTime, () {
      ack = null;
      _changed();
    });
    heard = '';
    state = VoiceState.thinking;
    _changed();
  }

  /// A message is shown for a second, then sent (R27.10).
  void _hold(String text) {
    _pending = _cut(text, 4000);
    final session = _session;
    _sendTimer?.cancel();
    _sendTimer = Timer(sendDelay, () {
      final message = _pending;
      if (session != _session || message == null) return;
      _pending = null;
      unawaited(_send(message));
    });
    state = VoiceState.sending;
    _changed();
    // Still listening: saying more takes it back.
    _stopListening();
    _openMic();
  }

  /// **Cancel**: the message goes to the reply field to be edited.
  void cancel() {
    if (_pending == null) return;
    _withdraw();
    _listen();
  }

  void _withdraw() {
    _sendTimer?.cancel();
    final message = _pending ?? (_kept.isEmpty ? null : _kept);
    _pending = null;
    _kept = '';
    if (message == null || _disposed) return;
    _keepAsDraft(message);
  }

  Future<void> _send(String message) async {
    final session = _session;
    _sending = true;
    _stopListening();
    heard = '';
    state = VoiceState.thinking;
    _changed();
    await _deliver(message);
    _sending = false;
    if (session != _session || _disposed) return;
    _observe();
  }

  // ------------------------------------------------------------ watching

  void _observe() {
    if (_disposed || _observing) return;
    _observing = true;
    try {
      _look();
    } finally {
      _observing = false;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _session++;
    _live = false;
    _sendTimer?.cancel();
    _ackTimer?.cancel();
    _noticeTimer?.cancel();
    _hush();
    _stopListening();
    _lifecycle?.dispose();
    _host.removeListener(_observe);
    app.removeListener(_observe);
    super.dispose();
  }
}

/// A spoken conversation over the lesson.
class LessonVoice extends VoiceSession {
  LessonVoice(this.study) : super(study.app, study);

  final StudyController study;

  // What of the page has been dealt with.
  String? _page;
  int _pages = 0;
  final Set<String> _messages = {};
  final Set<QuizResult> _results = Set.identity();
  final Set<String> _asked = {};
  final Set<String> _prompts = {};
  final Set<String> _turnsDone = {};
  final Map<Turn, int> _turns = {};
  final Set<String> _muted = {};
  bool _gateOpen = false;
  SelfRating? _rating;
  LostState? _lost;
  bool _noneSaid = false;
  bool _sureSaid = false;
  String _dictatedGuess = '';
  Listenable? _player;

  @override
  bool get _onScreen => app.study == study && app.route.screen == Screen.study;

  @override
  void _starting() {
    _pages = 0;
    _page = null;
  }

  @override
  void _muteTurns() {
    for (final turn in _turns.keys) {
      _muted.add(turn.id);
    }
  }

  @override
  void _intoDraft(String text) {
    final draft = study.askState.draft.trim();
    study.setDraft(_cut('$draft $text'.trim(), 4000));
  }

  @override
  void _utterance(String text) {
    final plain = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim()
        .replaceFirst(RegExp(r'^(please|okay|ok|the) '), '')
        .replaceFirst(RegExp(r' (please|okay|ok)$'), '');
    var command = matchCommand(text);
    // Letters as a recogniser spells them, only while there is a question.
    if (_question != null) command = matchChoice(text) ?? command;
    // What the teacher is waiting to hear from this learner (UX §7.10.9).
    final answer = _knowledgeAnswer(text, plain, command);
    if (answer != null) {
      _acknowledge(plain);
      unawaited(_answerThen(answer));
      return;
    }
    // Said as the dock and its button name them.
    final dock = const {'skip checks', 'review', 'back'}.contains(plain);
    if (command != null || dock) {
      _acknowledge(plain);
      unawaited(_run(command, plain));
    } else if (_openGate != null) {
      _guess(text);
    } else {
      _hold(text);
    }
  }

  static const _fluency = {
    'new to me': FluencyLevel.new_,
    'i ve met it': FluencyLevel.met,
    'ive met it': FluencyLevel.met,
    'i have met it': FluencyLevel.met,
    'i use it': FluencyLevel.uses,
    'i could teach it': FluencyLevel.teaches,
  };

  /// What [plain] answers: "what makes you sure?", the fluency question or a
  /// refresher offer. `null` when none of them is waiting for it.
  Future<void> Function()? _knowledgeAnswer(
    String text,
    String plain,
    VoiceCommand? command,
  ) {
    final sure = _askedWhy;
    if (sure != null) {
      if (command == VoiceCommand.justShowMe) {
        return () => study.answerCertainty(sure, null);
      }
      if (command == null) {
        return () => study.answerCertainty(sure, _cut(text.trim(), 600));
      }
    }
    final knowledge = study.knowledge;
    if (knowledge.asking != null) {
      if (_fluency[plain] case final level?) {
        return () => knowledge.sayFluency(level);
      }
      if (plain == 'skip') return () => knowledge.sayFluency(null);
    }
    if (knowledge.offering != null) {
      if (plain == 'do it now') {
        return () async {
          final context = app.navigatorKey.currentState?.overlay?.context;
          if (context == null) return;
          // The run is answered on screen.
          end();
          await knowledge.doRefresher(context);
        };
      }
      if (plain == 'later') {
        return () => knowledge.respondRefresher(RefresherChoice.later);
      }
    }
    return null;
  }

  /// The check whose result waits on "what makes you sure?".
  QuizView? get _askedWhy => [
    ..._offered,
    ..._pageQuizzes,
  ].where((q) => study.quizState(q).certainty != null).firstOrNull;

  Future<void> _answerThen(Future<void> Function() answer) async {
    final session = _session;
    await answer();
    if (session != _session || _disposed) return;
    _observe();
  }

  @override
  Future<void> _deliver(String message) => study.sendSpoken(message);

  @override
  void _keepAsDraft(String message) {
    // The draft is the lesson's, whatever page is shown.
    final ask = study.askState;
    ask.draft = '${ask.draft.trim()} $message'.trim();
    if (!_observing) study.notify();
  }

  void _guess(String text) {
    final step = _openGate!;
    final draft = study.gate(step.segmentId);
    // Typed words stay; only earlier dictation is replaced.
    final typed = draft.text == _dictatedGuess ? '' : draft.text.trim();
    draft.text = _cut('$typed $text'.trim(), 600);
    _dictatedGuess = draft.text;
    heard = '';
    study.notify();
    _say(["I have: '${draft.text}'.", 'Say commit, or say it again.']);
  }

  // ------------------------------------------------------------ commands

  Future<void> _run(VoiceCommand? command, String plain) async {
    final session = _session;
    final model = dockModel(study);
    final move = model.move?.label;
    final question = _question;
    final gate = _openGate;
    final lost = study.lost;
    final listing = lost != null && lost.rows.isNotEmpty && !lost.none;
    var applied = true;
    switch (command) {
      case null when plain == 'back':
        applied = study.index > 0;
        if (applied) study.previous();
      case null when plain == 'skip checks':
        applied = move == 'Skip checks';
        if (applied) await study.next();
      case null:
        applied = move?.startsWith('Review') ?? false;
        if (applied) await study.next();
      case VoiceCommand.next:
        applied =
            move != null && move != 'Skip checks' && !move.startsWith('Review');
        if (applied) await study.next();
      case VoiceCommand.notNow:
        applied = model.replies.contains(DockReplyKind.notNow);
        if (applied) await study.skipReview();
      case VoiceCommand.notNeeded:
        // Removing a review asks first, on screen.
        applied = false;
      case VoiceCommand.repeat:
        _say(_last);
      case VoiceCommand.readThePage:
        final page = _pageText();
        applied = page.isNotEmpty;
        if (applied) _say(page);
      case VoiceCommand.stop:
        break;
      case VoiceCommand.pause:
        pause();
      case VoiceCommand.thatLostMe:
        applied = model.replies.contains(DockReplyKind.lostMe);
        if (applied) await study.openLost();
      case VoiceCommand.noneOfThese:
        applied = listing;
        if (applied) {
          study.open.add('none:${lost.msgId}');
          study.notify();
        }
      case VoiceCommand.first ||
          VoiceCommand.second ||
          VoiceCommand.third ||
          VoiceCommand.fourth ||
          VoiceCommand.choiceA ||
          VoiceCommand.choiceB ||
          VoiceCommand.choiceC ||
          VoiceCommand.choiceD:
        final at = command.place!;
        if (listing && at < lost.rows.length) {
          await study.chooseLost(lost.rows[at].conceptId);
        } else if (question != null && at < question.choices.length) {
          _select(question, at);
        } else {
          applied = false;
        }
      case VoiceCommand.low || VoiceCommand.medium || VoiceCommand.high:
        final sure = switch (command) {
          VoiceCommand.low => Confidence.low,
          VoiceCommand.medium => Confidence.medium,
          _ => Confidence.high,
        };
        if (gate != null) {
          study.gate(gate.segmentId).confidence = sure;
        } else if (question != null) {
          study.quizState(question).confidence = sure;
        } else {
          applied = false;
        }
        if (applied) study.notify();
      case VoiceCommand.check:
        if (question == null || study.quizState(question).selected == null) {
          _say(["There's no check selected yet.", 'Say A, B, C or D.']);
        } else {
          await study.check(question);
          // C1 comes before the result: say what is being asked.
          if (study.quizState(question).certainty case final line?) {
            _say([line.text, 'Say why, or say just show me.']);
          }
        }
      case VoiceCommand.commit || VoiceCommand.justShowMe:
        final skip = command == VoiceCommand.justShowMe;
        if (gate == null) {
          applied = false;
        } else if (!skip && study.gate(gate.segmentId).text.trim().isEmpty) {
          _say(['Say your guess first.']);
        } else {
          await study.resolveGate(gate, skip: skip);
        }
      case VoiceCommand.sayItAgain:
        applied = gate != null;
        if (applied) {
          study.gate(gate.segmentId).text = '';
          _dictatedGuess = '';
          study.notify();
          _say(['Go on.']);
        }
      case VoiceCommand.hadIt || VoiceCommand.partly || VoiceCommand.missedIt:
        final step = _step;
        applied = step?.prediction?.status == PredictionStatus.committed;
        if (applied) {
          await study.rate(step!, switch (command) {
            VoiceCommand.hadIt => SelfRating.hadIt,
            VoiceCommand.partly => SelfRating.partly,
            _ => SelfRating.missedIt,
          });
        }
    }
    if (session != _session || _disposed) return;
    if (!applied) _say([_whatApplies()], teacher: false);
    _observe();
  }

  String _whatApplies() {
    if (_openGate != null) {
      return 'Say your guess, then commit, or say just show me.';
    }
    if (_question != null) {
      return "There's no check selected yet. Say A, B, C or D.";
    }
    return "That doesn't apply here. Say next, back, repeat or read the page.";
  }

  void _select(QuizView quiz, int at) {
    study.quizState(quiz).selected = at;
    study.notify();
    final words = _choice(quiz, at);
    _say([
      words == null
          ? '${_letters[at]} is on screen.'
          : '${_letters[at]}: ${words.split(' ').take(8).join(' ')}.',
      'Say check, or pick another.',
    ]);
  }

  /// A choice as said aloud; null when it is code or a formula.
  String? _choice(QuizView quiz, int at) {
    final said = _spoken(quiz.choices[at]).join(' ');
    if (said.isEmpty || said.contains('on screen')) return null;
    return said.replaceFirst(RegExp(r'[.;]$'), '');
  }

  // ------------------------------------------------------------ the page

  StepView? get _step => switch (study.item) {
    TimelineItem_Step(:final field0) => field0,
    TimelineItem_Stop() => null,
  };

  /// The step whose prediction is still to be committed.
  StepView? get _openGate {
    final step = _step;
    return step?.prediction?.status == PredictionStatus.open ? step : null;
  }

  List<QuizView> get _pageQuizzes => switch (study.item) {
    TimelineItem_Step(:final field0) =>
      _openGate == null ? field0.quizzes : const [],
    TimelineItem_Stop(:final field0) => [
      for (final op in field0.items)
        if (op.status == OpStatus.active || op.status == OpStatus.completed)
          ...op.quizzes,
    ],
  };

  /// A check the model put in the open conversation.
  List<QuizView> get _offered => study.panelVisible
      ? [?study.pageThread.map((m) => m.check).nonNulls.lastOrNull]
      : const [];

  /// The one unanswered question a choice word would go to.
  QuizView? get _question => [
    ..._offered,
    ..._pageQuizzes,
  ].where((q) => study.quizState(q).verdictFor(q) == null).firstOrNull;

  String _key(QuizView quiz) => '${quiz.opId ?? ''}/${quiz.quizId}';

  List<String> _questionLines(QuizView quiz) {
    final all = _pageQuizzes;
    final at = all.indexWhere((q) => _key(q) == _key(quiz));
    final hint = !_sureSaid;
    _sureSaid = true;
    return [
      if (quiz.followUp) followUpLine,
      at < 0 ? 'A check from the lesson.' : 'Check ${at + 1} of ${all.length}.',
      ...spokenForm(quiz.prompt),
      for (var i = 0; i < quiz.choices.length; i++)
        switch (_choice(quiz, i)) {
          final words? => '${_letters[i]}: $words.',
          null => '${_letters[i]} is on screen.',
        },
      if (hint) _sureHint,
    ];
  }

  List<String> _gradeLines(QuizView quiz, QuizState answer) {
    final verdict = answer.result!.verdict;
    final right = verdict.correctIndex;
    final words = _choice(quiz, right);
    return [
      if (verdict.correct)
        'Correct.'
      else ...[
        'Not quite.',
        words == null
            ? 'The answer is ${_letters[right]}, on screen.'
            : 'The answer is ${_letters[right]}: $words.',
        if (verdict.highConfidenceMiss) _sureOfThis,
      ],
      ...spokenForm(verdict.explanation),
      for (final title in answer.closed) 'That closes your gap on $title.',
    ];
  }

  /// The page's own text, only when asked for (R27.7).
  List<String> _pageText() {
    // A check's page is not read: its questions already are.
    if (_openGate != null || _step?.kind == StepKind.quiz) return const [];
    return switch (study.item) {
      TimelineItem_Step(:final field0) => [
        if (field0.exercise case final e?) ...[
          ...spokenForm(e.briefMd),
          'Done when:',
          ...spokenForm(e.doneWhenMd),
        ] else
          ...spokenForm(field0.bodyMd),
      ],
      TimelineItem_Stop(:final field0) => [
        for (final op in field0.items)
          if (op.status == OpStatus.active ||
              op.status == OpStatus.completed) ...[
            ...spokenForm(op.title),
            ...spokenForm(op.bodyMd),
          ],
      ],
    };
  }

  /// The teacher's line at the top of this page.
  String? get _line {
    switch (study.item) {
      case TimelineItem_Stop(:final field0):
        return study.withTeacher ? field0.opening?.textMd : null;
      case TimelineItem_Step(:final field0):
        if (!study.withTeacher) return null;
        return field0.prediction?.promptMd ?? field0.opening?.textMd;
    }
  }

  void _leavePage() {
    _hush();
    _stopListening();
    _withdraw();
    _page = null;
    _turns.clear();
    _lost = null;
    _dictatedGuess = '';
    heard = '';
    if (_dictating) {
      _dictating = false;
      state = VoiceState.idle;
    } else if (_live) {
      if (state != VoiceState.paused || pausedBy == pausedForClip) {
        pausedBy = null;
        state = VoiceState.thinking;
      }
    } else {
      state = VoiceState.idle;
      if (denied) _clearNotice();
    }
    _changed();
  }

  /// Nothing that was already on the page is news.
  void _arrived() {
    _page = study.id;
    _messages.addAll(study.pageThread.map((m) => m.msgId));
    for (final quiz in [..._pageQuizzes, ..._offered]) {
      final result = study.quizState(quiz).result;
      if (result != null) _results.add(result);
      _asked.remove(_key(quiz));
    }
    for (final place in TurnPlace.values) {
      final turn = study.turns.at(study.id, place);
      if (turn != null && !turn.running) _turnsDone.add(turn.id);
    }
    _gateOpen = _openGate != null;
    _rating = _step?.prediction?.selfRating;
    _lost = study.lost;
    _noneSaid = study.lost?.none ?? false;
  }

  /// What a page says when a session meets it (UX §6.6.4).
  Future<void> _announce() async {
    if (state == VoiceState.paused) return;
    _silences = 0;
    final page = _page;
    final session = _session;
    final step = _step;
    final lines = <String>[];
    final model = dockModel(study);
    final facts = step?.kind == StepKind.recap && study.withTeacher;
    if (facts) {
      state = VoiceState.thinking;
      try {
        final recap = await study.studio.recapFacts(
          seriesId: study.seriesId,
          lectureId: study.lectureId,
        );
        lines.addAll(_spoken(recap.sentences.join(' ')));
      } on StudioError {
        // The dock line still stands.
      }
      if (session != _session || page != _page || _disposed) return;
    } else {
      lines.addAll(_spoken(_line ?? ''));
    }
    final gated = _openGate != null;
    final question = _question;
    if (gated) {
      lines.add("What's your guess?");
    } else if (step?.kind == StepKind.video || step?.kind == StepKind.manim) {
      lines.add("I'll wait while it plays.");
    }
    _pages++;
    if (!gated && !facts && question == null && _pages <= 2) {
      lines.add(_screenHint);
    }
    final prompt = model.prompt;
    if (!gated && question == null && prompt != null && _prompts.add(prompt)) {
      lines.addAll(_spoken(prompt));
    }
    if (question != null && _asked.add(_key(question))) {
      lines.addAll(_questionLines(question));
    }
    if (lines.isEmpty) {
      _listen();
    } else {
      _say(lines);
    }
  }

  // ------------------------------------------------------------ watching

  @override
  void _look() {
    if (!_onScreen) {
      if (_live || _dictating) {
        end('Voice ended when you left the lesson.');
      } else {
        _hush();
        state = VoiceState.idle;
        _clearNotice();
        _changed();
      }
      _page = null;
      return;
    }
    if (_page != null && _page != study.id) _leavePage();
    // Wait for the page to be read in.
    if (study.loadedPage != study.id) return;
    _watchPlayer();
    if (_page == null) {
      _arrived();
      if (_live) {
        unawaited(_announce());
      } else if (_settings.readAloud && canRead) {
        _say(_spoken(_line ?? ''));
      }
      return;
    }
    if (!_live) return;
    final lines = _news();
    if (lines.isNotEmpty) {
      _say(lines);
    } else if (state == VoiceState.thinking &&
        !_draining &&
        !_sending &&
        _pending == null &&
        !_turnRunning) {
      _listen(afterTeacher: true);
    }
  }

  @override
  bool get _turnRunning =>
      _turns.keys.any((t) => t.running && !t.silent) || study.turns.speaking;

  /// What has appeared on the page since it was last looked at.
  List<String> _news() {
    final lines = <String>[];
    final step = _step;
    final prediction = step?.prediction;
    if (_gateOpen && prediction != null && _openGate == null) {
      _gateOpen = false;
      lines.add('Here is the key idea.');
      lines.addAll(_spoken(prediction.keyIdeaMd ?? ''));
      if (prediction.status == PredictionStatus.committed) {
        lines.add('Had it, partly, or missed it?');
      }
    }
    final rating = prediction?.selfRating;
    if (rating != _rating) {
      _rating = rating;
      if (rating == SelfRating.missedIt && study.withTeacher) {
        lines.add(
          'That is what this step is for. Read on, then try the check.',
        );
      }
    }
    for (final quiz in [..._offered, ..._pageQuizzes]) {
      final answer = study.quizState(quiz);
      final result = answer.result;
      if (result == null) {
        // Asked again after **Try again**.
        if (answer.retrying) _asked.remove(_key(quiz));
        continue;
      }
      if (_results.add(result)) {
        lines.addAll(_gradeLines(quiz, answer));
      }
    }
    final lost = study.lost;
    if (lost != _lost) {
      _lost = lost;
      _noneSaid = false;
      if (lost != null && lost.rows.isNotEmpty) {
        const places = ['One', 'Two', 'Three', 'Four'];
        lines.addAll([
          ...spokenForm(lost.rows.length == 1 ? lostQuestionOne : lostQuestion),
          for (final (i, row) in lost.rows.take(4).indexed)
            '${places[i]}: ${_spoken(row.title).join(' ')}.',
          'Or say none of these.',
        ]);
      } else if (lost != null) {
        lines.add(lostOwnWords);
      }
    }
    if (lost != null && lost.none && !_noneSaid) {
      _noneSaid = true;
      lines.add(lostOwnWords);
    }
    lines.addAll(_newMessages());
    lines.addAll(_newWords());
    if (_sending || _turnRunning) return lines;
    final question = _question;
    if (question != null && _asked.add(_key(question))) {
      lines.addAll(_questionLines(question));
    }
    final prompt = dockModel(study).prompt;
    if (question == null &&
        _openGate == null &&
        prompt != null &&
        _prompts.add(prompt)) {
      lines.addAll(_spoken(prompt));
    }
    return lines;
  }

  /// Stored messages the model did not stream: on-device results.
  List<String> _newMessages() {
    final lines = <String>[];
    final thread = study.pageThread;
    for (final (i, m) in thread.indexed) {
      if (!_messages.add(m.msgId)) continue;
      if (m.role != MessageRole.teacher || m.model != null) continue;
      // Its question is read with the choices.
      if (m.cards.any((c) => c is Card_LostMe)) continue;
      final result = m.askResult;
      if (result == null) {
        lines.addAll(_spoken(m.textMd));
        continue;
      }
      if (m.planUpdated != null) continue;
      final found = result.classification;
      final picked =
          i > 0 &&
          thread[i - 1].role == MessageRole.learner &&
          thread[i - 1].textMd == found?.concept.title;
      // A model answers free text; the line folded under it is not read.
      if (study.turns.reading && !picked) continue;
      if (found == null || result.lowConfidence) {
        lines.addAll(
          _spoken(study.turns.modelActive ? noMatchLine : unreadLine),
        );
      } else {
        lines.add('I matched that to ${found.concept.title}.');
        lines.addAll(_spoken(result.shortExplanationMd ?? ''));
      }
    }
    return lines;
  }

  /// Replies as they stream, a completed sentence at a time.
  List<String> _newWords() {
    for (final place in TurnPlace.values) {
      final turn = study.turns.at(study.id, place);
      if (turn != null && !_turnsDone.contains(turn.id)) {
        _turns.putIfAbsent(turn, () => 0);
      }
    }
    final lines = <String>[];
    for (final turn in _turns.keys.toList()) {
      final failure = turn.failure;
      final limit = turn.limit;
      final muted = _muted.contains(turn.id);
      var over = !turn.running;
      if (failure != null || limit != null) {
        over = true;
        if (!turn.silent && !muted) {
          lines.addAll(
            _spoken(
              limit != null
                  ? limitLine(limit)
                  : failureLine(failure!, study.turns.profile),
            ),
          );
        }
      } else if (!turn.stopped) {
        final text = turn.running ? _sentencesOf(turn.text) : turn.text;
        final said = _spoken(text);
        if (!muted) lines.addAll(said.skip(_turns[turn]!));
        if (said.length > _turns[turn]!) _turns[turn] = said.length;
      }
      if (over) {
        _turnsDone.add(turn.id);
        _turns.remove(turn);
      }
    }
    return lines;
  }

  /// [text] up to the last sentence that is finished.
  String _sentencesOf(String text) {
    var end = 0;
    for (final m in RegExp(r'[.?!:](?=\s)|\n').allMatches(text)) {
      end = m.end;
    }
    return text.substring(0, end);
  }

  // ------------------------------------------------------------ media

  @override
  void dispose() {
    _player?.removeListener(_onPlayer);
    super.dispose();
  }

  @override
  bool get _playing {
    final step = _step;
    return step != null &&
        _openGate == null &&
        (study.playerFor(step)?.playing ?? false);
  }

  void _watchPlayer() {
    final step = _step;
    final player = step == null || _openGate != null
        ? null
        : study.playerFor(step);
    if (player == _player) return;
    _player?.removeListener(_onPlayer);
    _player = player?..addListener(_onPlayer);
  }

  void _onPlayer() {
    if (_disposed || study.loadedPage != study.id) return;
    if (_playing) {
      if (_live) {
        pause(pausedForClip);
      } else if (speaking) {
        _hush();
        state = VoiceState.idle;
        _changed();
      }
    } else if (pausedBy == pausedForClip) {
      resume();
    }
  }
}
