import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/voice/speech_io.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_speech_io.dart';
import 'helpers.dart';

void main() {
  Future<Harness> open(
    WidgetTester tester,
    FakeSpeechIo speech, {
    Size size = phone,
  }) async {
    final h = await pumpApp(tester, size: size, speech: speech);
    await h.tapLabel('Settings');
    if (size != phone) await h.tap('Voice');
    return h;
  }

  testWidgets('absent where nothing can speak', (tester) async {
    final h = await pumpApp(tester, size: tablet);
    await h.tapLabel('Settings');
    expect(find.text('Voice'), findsNothing);
    expect(find.text('Read aloud'), findsNothing);
  });

  for (final size in [phone, tablet]) {
    testWidgets('choices are saved at ${size.width.round()}', (tester) async {
      final speech = FakeSpeechIo(canInterrupt: true);
      final h = await open(tester, speech, size: size);
      await h.tap('1.5×');
      await h.tap('Read aloud');
      await h.tap('Keep listening');
      await h.tap('Interrupt by voice');
      await h.tap('Device default');
      await h.tap('Daniel (en-GB)');
      final saved = h.studio.appSettings;
      expect(saved.speed, 1.5);
      expect(saved.readAloud, isTrue);
      expect(saved.keepListening, isFalse);
      expect(saved.interrupt, isFalse);
      expect(saved.voiceId, 'en-gb-1');

      await h.tap('Test voice');
      expect(speech.spoken, ['This is how I sound.']);
      expect(speech.spokenWith.single, (voiceId: 'en-gb-1', speed: 1.5));
      // Looking at the settings asks for nothing.
      expect(speech.permissionAsked, 0);
      expect(speech.listens, isEmpty);
    });
  }

  testWidgets('says where the audio goes', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await open(tester, FakeSpeechIo());
    expect(find.textContaining('may send audio to Apple'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('without a recogniser only speaking is offered', (tester) async {
    await open(
      tester,
      FakeSpeechIo(recognition: Recognition.none, canInterrupt: true),
    );
    expect(find.text("This device can't turn speech into text."), findsOne);
    expect(find.text('Read aloud'), findsOne);
    expect(find.text('Keep listening'), findsNothing);
    expect(find.text('Interrupt by voice'), findsNothing);
  });

  testWidgets('a screen reader does the speaking', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester, FakeSpeechIo());
    expect(
      find.text('Your screen reader does the speaking. Talk becomes Dictate.'),
      findsOne,
    );
    expect(find.text('Read aloud'), findsNothing);
    expect(find.text('Keep listening'), findsNothing);
  });

  testWidgets('fits large text on a phone', (tester) async {
    final speech = FakeSpeechIo(canInterrupt: true);
    final h = await pumpApp(tester, textScale: 2, speech: speech);
    await h.tapLabel('Settings');
    expect(tester.takeException(), isNull);
  });
}
