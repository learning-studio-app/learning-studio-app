/// Whether speech becomes text here (R27.2).
enum Recognition {
  none,

  /// The OS promises that audio stays on the device.
  onDevice,

  /// The device's speech service may send audio to its maker.
  service,
}

enum SpeechProblem { denied, unavailable, needsConnection, busy, other }

class SpeechError implements Exception {
  const SpeechError(this.problem);
  final SpeechProblem problem;
}

class SpeechVoice {
  const SpeechVoice(this.id, this.name);
  final String id;
  final String name;
}

/// The words recognised so far in one listen.
typedef Heard = ({String text, bool last});

/// Speech in and out of the device (R27.15). One object for the app's life.
abstract class SpeechIo {
  /// Can speak at all. False on Linux, where no voice control is shown.
  bool get canSpeak;
  Recognition get recognition;

  /// Recognition may run while the app speaks (Apple platforms).
  bool get canInterrupt;

  /// Reads what the device offers; asks the learner for nothing.
  Future<void> prepare();

  /// Shows the system prompts the first time. False when refused.
  Future<bool> askPermission();

  /// One listen: partial texts, then a last one, then done. Each text is the
  /// whole utterance so far. Errors are [SpeechError]. Cancelling releases
  /// the microphone.
  Stream<Heard> listen();

  /// Done when [sentence] was spoken, or [stopSpeaking] ended it.
  Future<void> speak(String sentence, {String? voiceId, double speed = 1});
  Future<void> stopSpeaking();
  Future<List<SpeechVoice>> voices();
}

/// Provider speech to speech, for later. Nothing implements it yet (R27.15).
abstract class LiveVoice {
  Future<void> start();
  Future<void> stop();
}
