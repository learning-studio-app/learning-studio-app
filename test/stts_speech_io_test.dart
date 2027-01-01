import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/voice/speech_io.dart';
import 'package:learning_studio/voice/stts_speech_io.dart';

/// The plugin's channels, answered by the test.
class Plugin {
  Plugin(this.tester) {
    for (final name in ['stt', 'tts']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel('com.llfbandit.$name/methods'),
        (call) async {
          calls.add('$name.${call.method}');
          return switch (call.method) {
            'isSupported' || 'hasPermission' => true,
            'getLanguages' => ['fr-FR', 'en-GB', 'en-US'],
            'getVoices' => [
              _voice('b', 'Zoe', 'en-US'),
              _voice('a', 'Amelie', 'fr-FR'),
              _voice('c', 'Daniel', 'en-GB'),
            ],
            _ => null,
          };
        },
      );
    }
    for (final name in ['stt/states', 'stt/results', 'tts/states']) {
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        EventChannel('com.llfbandit.$name'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            sinks[name] = sink;
          },
        ),
      );
    }
  }

  static Map<String, Object> _voice(String id, String name, String language) =>
      {
        'id': id,
        'name': name,
        'language': language,
        'languageInstalled': true,
        'networkRequired': false,
        'gender': 'unspecified',
      };

  final WidgetTester tester;
  final List<String> calls = [];
  final Map<String, MockStreamHandlerEventSink> sinks = {};

  Future<void> send(String channel, Object event) async {
    sinks[channel]!.success(event);
    await tester.pump();
  }
}

void main() {
  testWidgets('Linux never reaches the plugin', (tester) async {
    final plugin = Plugin(tester);
    final speech = SttsSpeechIo(platform: TargetPlatform.linux);
    await speech.prepare();
    expect(speech.canSpeak, isFalse);
    expect(await speech.askPermission(), isFalse);
    await speech.speak('Hello.');
    await speech.stopSpeaking();
    expect(await speech.voices(), isEmpty);
    await expectLater(speech.listen(), emitsError(isA<SpeechError>()));
    expect(plugin.calls, isEmpty);
  });

  testWidgets('a late "stopped" does not end the next sentence', (
    tester,
  ) async {
    final plugin = Plugin(tester);
    final speech = SttsSpeechIo(platform: TargetPlatform.android);
    await speech.prepare();
    var first = false, second = false;
    unawaited(speech.speak('One.').then((_) => first = true));
    await tester.pump();
    await plugin.send('tts/states', 1);
    unawaited(speech.speak('Two.').then((_) => second = true));
    await tester.pump();
    expect(first, isTrue);
    // About "One.", arriving after "Two." was asked for.
    await plugin.send('tts/states', 0);
    expect(second, isFalse);
    await plugin.send('tts/states', 1);
    await plugin.send('tts/states', 0);
    expect(second, isTrue);
    expect(plugin.calls.where((c) => c.startsWith('tts.st')), [
      'tts.start',
      'tts.stop',
      'tts.start',
    ]);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('a stop before the plugin is ready says nothing', (tester) async {
    final plugin = Plugin(tester);
    final speech = SttsSpeechIo(platform: TargetPlatform.android);
    var done = false;
    unawaited(speech.speak('One.').then((_) => done = true));
    await speech.stopSpeaking();
    await tester.pumpAndSettle();
    expect(done, isTrue);
    expect(plugin.calls, isNot(contains('tts.start')));
  });

  testWidgets('a listen gives partials, then ends on a pause', (tester) async {
    final plugin = Plugin(tester);
    final speech = SttsSpeechIo(platform: TargetPlatform.android);
    final heard = <Heard>[];
    var done = false;
    speech.listen().listen(heard.add, onDone: () => done = true);
    await tester.pump();
    await tester.pump();
    await plugin.send('stt/states', 1);
    await plugin.send('stt/results', {'text': 'why', 'isFinal': false});
    await plugin.send('stt/results', {'text': 'why not', 'isFinal': false});
    await tester.pump(const Duration(seconds: 3));
    expect(heard.map((h) => (h.text, h.last)), [
      ('why', false),
      ('why not', false),
      ('why not', true),
    ]);
    expect(done, isTrue);
    expect(plugin.calls.last, 'stt.stop');
  });

  testWidgets('silence ends a listen; errors say what is wrong', (
    tester,
  ) async {
    final plugin = Plugin(tester);
    final speech = SttsSpeechIo(platform: TargetPlatform.android);
    final errors = <SpeechProblem>[];
    var ended = 0;
    void listen() => speech.listen().listen(
      (_) {},
      onError: (Object e) => errors.add((e as SpeechError).problem),
      onDone: () => ended++,
    );
    for (final code in ['6', '2', '9']) {
      listen();
      await tester.pump();
      await tester.pump();
      plugin.sinks['stt/states']!.error(code: code, message: 'x');
      await tester.pump();
    }
    listen();
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(ended, 4);
    expect(errors, [SpeechProblem.needsConnection, SpeechProblem.denied]);
  });

  testWidgets('English voices only, and what recognition is', (tester) async {
    Plugin(tester);
    final speech = SttsSpeechIo(platform: TargetPlatform.windows);
    expect((await speech.voices()).map((v) => v.name), [
      'Daniel (en-GB)',
      'Zoe (en-US)',
    ]);
    expect(speech.recognition, Recognition.onDevice);
    expect(speech.canInterrupt, isFalse);
  });
}
