import 'speech_io.dart';

/// Where there is no speech service: nothing can be said or heard, and no
/// voice control is shown (R27.1).
class NoSpeechIo implements SpeechIo {
  const NoSpeechIo();

  @override
  bool get canSpeak => false;
  @override
  Recognition get recognition => Recognition.none;
  @override
  bool get canInterrupt => false;
  @override
  Future<void> prepare() async {}
  @override
  Future<bool> askPermission() async => false;
  @override
  Stream<Heard> listen() =>
      Stream.error(const SpeechError(SpeechProblem.unavailable));
  @override
  Future<void> speak(
    String sentence, {
    String? voiceId,
    double speed = 1,
  }) async {}
  @override
  Future<void> stopSpeaking() async {}
  @override
  Future<List<SpeechVoice>> voices() async => const [];
}
