import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:stts/stts.dart';

import 'no_speech_io.dart';
import 'speech_io.dart';

/// The device's speech services, or none on Linux and the web, where the
/// plugin is never touched.
SpeechIo createSpeechIo() =>
    !kIsWeb && SttsSpeechIo.supports(defaultTargetPlatform)
    ? SttsSpeechIo()
    : const NoSpeechIo();

/// [SpeechIo] over `stts`.
///
/// The plugin queues utterances and reports "stopped" after the fact, so every
/// call to it runs in turn, and a report counts only for the listen or the
/// utterance that has been seen to start.
class SttsSpeechIo implements SpeechIo {
  SttsSpeechIo({TargetPlatform? platform})
    : _platform = platform ?? defaultTargetPlatform;

  static bool supports(TargetPlatform platform) => switch (platform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.windows => true,
    _ => false,
  };

  /// Apple's recogniser does not always end by itself.
  static const _pause = Duration(milliseconds: 2500);
  static const _nothingHeard = Duration(seconds: 14);

  /// How long the iOS audio session is held after speech or a listen ends on
  /// its own, for the next one to follow.
  static const _linger = Duration(seconds: 1);

  final TargetPlatform _platform;
  late final Stt _stt = Stt();
  late final Tts _tts = Tts();

  Future<void>? _prepared;
  Recognition _recognition = Recognition.none;
  bool _speaks = true;
  Future<void> _chain = Future.value();

  _Listen? _listen;
  _Utterance? _utterance;

  String? _language;
  String? _voice;
  double _rate = 1;

  /// iOS: whether the session may include the microphone, and what is set.
  bool _mayRecord = false;
  bool? _sessionRecords;
  Timer? _release;

  bool get _ios => _platform == TargetPlatform.iOS;

  @override
  bool get canSpeak => supports(_platform) && _speaks;

  @override
  Recognition get recognition => _recognition;

  @override
  bool get canInterrupt => _ios || _platform == TargetPlatform.macOS;

  /// Runs [action] after everything asked of the plugin before it.
  Future<T> _run<T>(Future<T> Function() action) {
    final done = _chain.then((_) => action());
    _chain = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  @override
  Future<void> prepare() =>
      supports(_platform) ? _prepared ??= _run(_prepare) : Future.value();

  Future<void> _prepare() async {
    try {
      _speaks = await _tts.isSupported();
      if (_speaks) {
        _tts.onStateChanged.listen(_onSpeaking, onError: _onSpeakingFailed);
        await _configureSpeaker();
      }
    } catch (_) {
      _speaks = false;
    }
    try {
      if (!await _stt.isSupported()) return;
      final language = _english(await _stt.getLanguages());
      if (language == null) return;
      await _stt.setLanguage(language);
      if (_ios) await _stt.ios?.manageAudioSession(false);
      _stt.onStateChanged.listen(_onListening, onError: _onListeningFailed);
      _stt.onResultChanged.listen(_onResult);
      // Only Windows' in-process recogniser is sure to keep the audio here.
      // Apple and Android are asked for on-device recognition, but stts cannot
      // say whether they will do it.
      _recognition = _platform == TargetPlatform.windows
          ? Recognition.onDevice
          : Recognition.service;
    } catch (_) {
      _recognition = Recognition.none;
    }
  }

  Future<void> _configureSpeaker() async {
    if (_ios) await _tts.ios?.setUseApplicationAudioSession(true);
    final language = _language ??= _english(await _tts.getLanguages());
    if (language != null) await _tts.setLanguage(language);
  }

  /// The English to use: the device's own if it is one, else American.
  static String? _english(List<String> languages) {
    String plain(String tag) => tag.replaceAll('_', '-').toLowerCase();
    final english = languages
        .where((l) => plain(l) == 'en' || plain(l).startsWith('en-'))
        .toList();
    final device = plain(PlatformDispatcher.instance.locale.toLanguageTag());
    return english.where((l) => plain(l) == device).firstOrNull ??
        english.where((l) => plain(l) == 'en-us').firstOrNull ??
        english.firstOrNull;
  }

  @override
  Future<bool> askPermission() async {
    await prepare();
    if (_recognition == Recognition.none) return false;
    try {
      return _mayRecord = await _stt.hasPermission();
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------- listening

  @override
  Stream<Heard> listen() {
    final listen = _Listen();
    listen.controller = StreamController<Heard>(
      onListen: () => unawaited(_start(listen)),
      onCancel: () => _cancel(listen),
    );
    return listen.controller.stream;
  }

  Future<void> _start(_Listen listen) async {
    final before = _listen;
    _listen = listen;
    if (before != null) _finish(before);
    await prepare();
    await _run(() async {
      if (listen.done) return;
      if (_recognition == Recognition.none) {
        _fail(listen, SpeechProblem.unavailable);
        return;
      }
      _mayRecord = true;
      await _openSession();
      if (listen.done) return;
      listen.requested = true;
      try {
        await _stt.start(const SttRecognitionOptions(punctuation: true));
      } on PlatformException catch (e) {
        _fail(listen, _problem(e));
        return;
      } catch (_) {
        _fail(listen, SpeechProblem.other);
        return;
      }
      listen.started = true;
      if (!listen.done) {
        listen.timer ??= Timer(_nothingHeard, () => _finish(listen));
      }
    });
  }

  void _onResult(SttRecognition result) {
    final listen = _listen;
    // A result from before this listen started belongs to the last one.
    if (listen == null || listen.done || !listen.started) return;
    if (result.text.isNotEmpty) listen.text = result.text;
    if (result.isFinal) return _finish(listen);
    if (result.text.isEmpty) return;
    listen.controller.add((text: result.text, last: false));
    listen.timer?.cancel();
    listen.timer = Timer(_pause, () => _finish(listen));
  }

  void _onListening(SttState state) {
    final listen = _listen;
    if (listen == null || listen.done || !listen.requested) return;
    if (state == SttState.start) {
      listen.running = true;
    } else if (listen.running) {
      _finish(listen);
    }
  }

  void _onListeningFailed(Object error) {
    final listen = _listen;
    if (listen == null || listen.done || !listen.requested) return;
    final problem = error is PlatformException
        ? _problem(error)
        : SpeechProblem.other;
    _fail(listen, problem);
  }

  /// What went wrong, or `null` when it only means that nobody spoke.
  SpeechProblem? _problem(PlatformException error) {
    if (_platform == TargetPlatform.android) {
      // SpeechRecognizer.ERROR_*.
      final code = int.tryParse(error.code);
      if (code != null) {
        return switch (code) {
          1 || 2 || 11 => SpeechProblem.needsConnection,
          3 || 8 || 10 => SpeechProblem.busy,
          6 || 7 => null,
          9 => SpeechProblem.denied,
          12 || 13 => SpeechProblem.unavailable,
          _ => SpeechProblem.other,
        };
      }
    }
    // Apple gives only its localised description.
    final text = (error.message ?? '').toLowerCase();
    bool has(List<String> words) => words.any(text.contains);
    if (has(['no speech', 'canceled', 'cancelled'])) return null;
    if (has(['denied', 'not authorized', 'permission'])) {
      return SpeechProblem.denied;
    }
    if (has(['network', 'connection', 'internet', 'offline'])) {
      return SpeechProblem.needsConnection;
    }
    if (has(['busy', 'in use'])) return SpeechProblem.busy;
    if (has(['not available', 'unavailable', 'disabled', 'recognizer'])) {
      return SpeechProblem.unavailable;
    }
    return SpeechProblem.other;
  }

  void _finish(_Listen listen) {
    if (listen.done) return;
    if (listen.text.isNotEmpty) {
      listen.controller.add((text: listen.text, last: true));
    }
    _end(listen, _linger);
  }

  void _fail(_Listen listen, SpeechProblem? problem) {
    if (listen.done) return;
    if (problem == null) return _finish(listen);
    listen.controller.addError(SpeechError(problem));
    _end(listen, _linger);
  }

  void _cancel(_Listen listen) {
    // Also called once a finished stream has been read.
    if (!listen.done) _end(listen, Duration.zero);
  }

  void _end(_Listen listen, Duration release) {
    listen.done = true;
    listen.timer?.cancel();
    unawaited(listen.controller.close());
    if (identical(_listen, listen)) _listen = null;
    if (listen.requested) {
      unawaited(_run(_stt.stop).catchError((_) {}));
    }
    _releaseSession(release);
  }

  // -------------------------------------------------------------- speaking

  @override
  Future<void> speak(
    String sentence, {
    String? voiceId,
    double speed = 1,
  }) async {
    if (sentence.trim().isEmpty || !canSpeak) return;
    unawaited(stopSpeaking());
    // Before any waiting, so a stop asked for meanwhile finds it.
    final utterance = _utterance = _Utterance();
    unawaited(_say(utterance, sentence, voiceId, speed));
    return utterance.done.future;
  }

  Future<void> _say(
    _Utterance utterance,
    String sentence,
    String? voiceId,
    double speed,
  ) async {
    await prepare();
    if (!canSpeak) return _spoken(utterance);
    await _run(() async {
      if (utterance.done.isCompleted) return;
      try {
        await _openSession();
        await _apply(voiceId, speed);
        if (utterance.done.isCompleted) return;
        utterance.requested = true;
        await _tts.start(
          sentence,
          options: const TtsOptions(mode: TtsQueueMode.flush),
        );
        // In case the platform never says that it finished.
        if (!utterance.done.isCompleted) {
          utterance.timer = Timer(
            Duration(
              milliseconds: 5000 + (sentence.length * 120 / speed).round(),
            ),
            () => _spoken(utterance),
          );
        }
      } catch (_) {
        _spoken(utterance, failed: true);
      }
    });
  }

  Future<void> _apply(String? voiceId, double speed) async {
    // There is no call for "the default voice again", and SAPI's normal rate
    // cannot be set, only left alone: both take a fresh synthesizer.
    if ((voiceId == null && _voice != null) ||
        (_platform == TargetPlatform.windows && speed == 1 && _rate != 1)) {
      await _tts.dispose();
      _voice = null;
      _rate = 1;
      await _configureSpeaker();
    }
    if (voiceId != null && voiceId != _voice) {
      await _tts.setVoice(voiceId);
      _voice = voiceId;
    }
    if (speed != _rate) {
      await _tts.setRate(speed);
      _rate = speed;
    }
  }

  void _onSpeaking(TtsState state) {
    final utterance = _utterance;
    if (utterance == null || !utterance.requested) return;
    if (state == TtsState.start) {
      utterance.started = true;
    } else if (state == TtsState.stop && utterance.started) {
      // A "stopped" before this one started is about an earlier one.
      _spoken(utterance);
    }
  }

  void _onSpeakingFailed(Object error) {
    final utterance = _utterance;
    if (utterance != null && utterance.requested) {
      _spoken(utterance, failed: true);
    }
  }

  void _spoken(
    _Utterance utterance, {
    bool failed = false,
    Duration release = _linger,
  }) {
    if (utterance.done.isCompleted) return;
    utterance.timer?.cancel();
    if (identical(_utterance, utterance)) _utterance = null;
    failed
        ? utterance.done.completeError(const SpeechError(SpeechProblem.other))
        : utterance.done.complete();
    _releaseSession(release);
  }

  @override
  Future<void> stopSpeaking() async {
    final utterance = _utterance;
    if (utterance == null) {
      // Nothing to stop, but a session may still be lingering.
      if (_release != null) _releaseSession(Duration.zero);
      return;
    }
    _spoken(utterance, release: Duration.zero);
    if (utterance.requested) {
      await _run(_tts.stop).catchError((_) {});
    }
  }

  @override
  Future<List<SpeechVoice>> voices() async {
    await prepare();
    if (!canSpeak) return const [];
    try {
      final all = await _run(_tts.getVoices);
      return [
        for (final v in all)
          if (v.language.toLowerCase().startsWith('en') &&
              v.languageInstalled &&
              !v.networkRequired)
            SpeechVoice(v.id, '${v.name} (${v.language})'),
      ]..sort((a, b) => a.name.compareTo(b.name));
    } catch (_) {
      return const [];
    }
  }

  // ------------------------------------------------------ iOS audio session

  /// One session for the recogniser and the speaker together, which stts
  /// leaves to the app once `manageAudioSession` is off.
  Future<void> _openSession() async {
    if (!_ios) return;
    _release?.cancel();
    _release = null;
    final records = _mayRecord;
    if (_sessionRecords == records) return;
    try {
      await _stt.ios?.setAudioSessionCategory(
        category: records
            ? IosAudioCategory.playAndRecord
            : IosAudioCategory.playback,
        options: [
          IosAudioCategoryOptions.duckOthers,
          if (records) ...[
            IosAudioCategoryOptions.defaultToSpeaker,
            IosAudioCategoryOptions.allowBluetooth,
            IosAudioCategoryOptions.allowBluetoothA2DP,
          ],
        ],
      );
      await _stt.ios?.setAudioSessionActive(true);
      _sessionRecords = records;
    } catch (_) {
      // The listen or the utterance that needed it reports its own failure.
    }
  }

  /// Gives the audio back once nothing is being said or heard, so course
  /// media and other apps play at full volume.
  void _releaseSession(Duration after) {
    if (!_ios || _listen != null || _utterance != null) return;
    _release?.cancel();
    _release = Timer(after, () {
      _release = null;
      unawaited(
        _run(() async {
          if (_listen != null || _utterance != null) return;
          if (_sessionRecords == null) return;
          _sessionRecords = null;
          try {
            await _stt.ios?.setAudioSessionActive(false);
            await _stt.ios?.setAudioSessionCategory(
              category: IosAudioCategory.playback,
              options: const [],
            );
          } catch (_) {}
        }),
      );
    });
  }
}

class _Listen {
  late final StreamController<Heard> controller;
  String text = '';
  Timer? timer;

  /// Asked of the plugin; its start answered; seen running; over.
  bool requested = false;
  bool started = false;
  bool running = false;
  bool done = false;
}

class _Utterance {
  final done = Completer<void>();
  Timer? timer;
  bool requested = false;
  bool started = false;
}
