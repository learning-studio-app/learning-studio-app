import 'dart:async';

import 'package:learning_studio/voice/speech_io.dart';

/// A device whose ears and mouth a test drives.
///
/// [speak] completes at once unless [holdSpeech] is set, in which case
/// [finishSpeaking] or [stopSpeaking] completes it. Each [listen] is a
/// [FakeListen] in [listens]; [hear], [fail] and [silence] act on the open one.
class FakeSpeechIo implements SpeechIo {
  FakeSpeechIo({
    this.canSpeak = true,
    this.recognition = Recognition.service,
    this.canInterrupt = false,
    this.permission = true,
    this.available = const [
      SpeechVoice('en-us-1', 'Samantha (en-US)'),
      SpeechVoice('en-gb-1', 'Daniel (en-GB)'),
    ],
  });

  @override
  bool canSpeak;
  @override
  Recognition recognition;
  @override
  bool canInterrupt;

  /// What [askPermission] answers.
  bool permission;
  List<SpeechVoice> available;

  int prepared = 0;
  int permissionAsked = 0;

  /// Every sentence given to [speak], in order.
  final List<String> spoken = [];

  /// The voice and speed of each of [spoken].
  final List<({String? voiceId, double speed})> spokenWith = [];
  int stops = 0;

  bool holdSpeech = false;

  /// Thrown by the next [speak].
  SpeechProblem? speakProblem;

  Completer<void>? _speaking;
  bool get speaking => _speaking != null;

  final List<FakeListen> listens = [];

  /// The listen that still holds the microphone, if any.
  FakeListen? get listening {
    final last = listens.isEmpty ? null : listens.last;
    return last != null && last.open ? last : null;
  }

  @override
  Future<void> prepare() async => prepared++;

  @override
  Future<bool> askPermission() async {
    permissionAsked++;
    return permission;
  }

  @override
  Stream<Heard> listen() {
    final listen = FakeListen._();
    listens.add(listen);
    return listen._controller.stream;
  }

  /// Recognised words so far; with [last], the utterance is over.
  void hear(String text, {bool last = true}) {
    final listen = listening!;
    listen._controller.add((text: text, last: last));
    if (last) listen._end();
  }

  /// The listen ends with nothing more, as after silence.
  void silence() => listening!._end();

  void fail(SpeechProblem problem) {
    final listen = listening!;
    listen._controller.addError(SpeechError(problem));
    listen._end();
  }

  @override
  Future<void> speak(String sentence, {String? voiceId, double speed = 1}) {
    spoken.add(sentence);
    spokenWith.add((voiceId: voiceId, speed: speed));
    _finish();
    final problem = speakProblem;
    if (problem != null) {
      speakProblem = null;
      return Future.error(SpeechError(problem));
    }
    if (!holdSpeech) return Future.value();
    return (_speaking = Completer<void>()).future;
  }

  void finishSpeaking() => _finish();

  void _finish() {
    final speaking = _speaking;
    _speaking = null;
    speaking?.complete();
  }

  @override
  Future<void> stopSpeaking() async {
    stops++;
    _finish();
  }

  @override
  Future<List<SpeechVoice>> voices() async => available;
}

class FakeListen {
  FakeListen._() {
    _controller = StreamController<Heard>(
      onCancel: () {
        cancelled = !_ended;
        _ended = true;
      },
    );
  }

  late final StreamController<Heard> _controller;
  bool _ended = false;

  /// The listener let go before the utterance ended.
  bool cancelled = false;
  bool get open => !_ended;

  void _end() {
    _ended = true;
    _controller.close();
  }
}
