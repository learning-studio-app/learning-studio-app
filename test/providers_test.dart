import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/keys.dart';
import 'package:learning_studio/settings/providers.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import 'a11y_test.dart' show check;
import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';

/// A stored key and the provider's own server it was saved for.
String bound(String key, ProviderKind kind) =>
    jsonEncode({'key': key, 'origin': originOf(defaultBaseUrl(kind))});

const claude = 'Claude';
const local = 'Local server (Ollama, MLX, any OpenAI-compatible)';

Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

/// The button itself, disabled or not.
bool enabled(WidgetTester tester, String label) => tester
    .widget<Semantics>(
      find
          .ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.enabled != null,
            ),
          )
          .first,
    )
    .properties
    .enabled!;

Future<Harness> openSettings(
  WidgetTester tester, {
  Size size = tablet,
  double textScale = 1,
  FakeStudio? studio,
  FakeSecrets? store,
}) async {
  final h = await pumpApp(
    tester,
    size: size,
    textScale: textScale,
    studio: studio,
    secureStore: store,
  );
  h.app.push(Screen.settings, 'tutor');
  await h.settle();
  return h;
}

Future<void> type(Harness h, String label, String text) async {
  await h.tester.ensureVisible(field(label));
  await h.tester.enterText(field(label), text);
  await h.settle();
}

void main() {
  testWidgets('from the course only is the default', (tester) async {
    final h = await openSettings(tester);
    expect(find.text('Teacher model'), findsWidgets);
    expect(find.text('Nothing you write leaves this device.'), findsOneWidget);
    expect(h.app.settings.activeProvider, isNull);
    expect(await h.app.activeKey(), isNull);
  });

  testWidgets('Claude: key, models, test, use, stop', (tester) async {
    final studio = FakeStudio()
      ..models = const [
        ModelInfo(id: 'claude-haiku-5-5'),
        ModelInfo(id: 'claude-opus-5-6'),
      ];
    final h = await openSettings(tester, studio: studio);
    await h.tap(claude);
    expect(enabled(tester, 'Load models'), isFalse);
    expect(enabled(tester, 'Test'), isFalse);

    await type(h, 'Key', 'sk-ant-secret-1234');
    await h.tap('Save key');
    expect(find.text('Key saved, ending 1234'), findsOneWidget);
    expect(find.textContaining('sk-ant'), findsNothing);
    expect(h.secrets.values, {
      'teacher.anthropic': bound('sk-ant-secret-1234', ProviderKind.claude),
    });

    await h.tap('Load models');
    expect(find.text('claude-opus-5-6'), findsOneWidget);
    expect(enabled(tester, 'Use this model'), isFalse);
    await h.tap('Test');
    expect(find.text('Works · 840 ms · claude-opus-5-6'), findsOneWidget);
    await h.tap('Use this model');

    expect(studio.appSettings.activeProvider, ProviderKind.claude);
    expect(studio.appSettings.providers.single.model, 'claude-opus-5-6');
    expect(
      studio.appSettings.providers.single.baseUrl,
      'https://api.anthropic.com',
    );
    expect(studio.keysSent.toSet(), {'sk-ant-secret-1234'});
    expect(await h.app.activeKey(), 'sk-ant-secret-1234');
    expect(find.text('In use · claude-opus-5-6'), findsOneWidget);
    expect(
      find.text(
        'What you write in a lesson or a paper, with the page you are on, is sent to '
        'Anthropic using your key.',
      ),
      findsOneWidget,
    );
    await h.tap('What is sent?');
    expect(
      find.textContaining('Never sent: the wording, choices, answer keys'),
      findsOneWidget,
    );
    await h.tap('Close');

    h.app.go(Screen.today);
    await h.settle();
    expect(
      find.text('Teacher: claude-opus-5-6 · run by Anthropic'),
      findsOneWidget,
    );

    h.app.push(Screen.settings);
    await h.settle();
    await h.tap('Stop using');
    expect(studio.appSettings.activeProvider, isNull);
    // The saved model can be taken up again, or removed with its key.
    await h.tap('Use claude-opus-5-6');
    expect(studio.appSettings.activeProvider, ProviderKind.claude);
    await h.tap('From the course only');
    expect(studio.appSettings.activeProvider, isNull);
    await h.tap(claude);
    await h.tap('Remove');
    expect(h.secrets.values, isNotEmpty, reason: 'asks first');
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Remove')),
    );
    await h.settle();
    expect(h.secrets.values, isEmpty);
    expect(studio.appSettings.providers, isEmpty);
  });

  testWidgets('removing the key of the model in use turns it off', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await h.tap('OpenAI');
    await type(h, 'Key', 'sk-openai-9876');
    await h.tap('Save key');
    await type(h, 'Model', 'gpt-x');
    await h.tap('Test');
    await h.tap('Use this model');
    await h.tap('Remove key');
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Cancel')),
    );
    await h.settle();
    expect(
      h.secrets.values['teacher.openai'],
      bound('sk-openai-9876', ProviderKind.openAi),
    );
    await h.tap('Remove key');
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Remove')),
    );
    await h.settle();
    expect(h.secrets.values, isEmpty);
    expect(h.studio.appSettings.activeProvider, isNull);
    expect(h.studio.appSettings.providers, isEmpty);
  });

  testWidgets('each test outcome has its line and leaves Use disabled', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await h.tap(local);
    await type(h, 'Model', 'llama3.2:3b');
    for (final (kind, status, line) in [
      (FailureKind.keyRejected, 401, 'Key rejected.'),
      (FailureKind.modelNotFound, 404, 'Model not found on this server.'),
      (
        FailureKind.unreachable,
        null,
        "Can't reach localhost:11434. Is the server running?",
      ),
      (
        FailureKind.timeout,
        null,
        "Can't reach localhost:11434. Is the server running?",
      ),
      (FailureKind.server, 503, 'Server error (503).'),
      (FailureKind.rateLimited, 429, 'Rate-limited. Try again in a moment.'),
    ]) {
      h.studio
        ..providerFails = kind
        ..providerStatus = status;
      await h.tap('Test');
      expect(find.text(line), findsOneWidget, reason: '$kind');
      expect(enabled(tester, 'Use this model'), isFalse);
    }
    h.studio.providerFails = null;
    await h.tap('Test');
    expect(find.text('Works · 840 ms · llama3.2:3b'), findsOneWidget);
    expect(enabled(tester, 'Use this model'), isTrue);
    // A passing test speaks only for the values it tested.
    await type(h, 'Model', 'other');
    expect(find.textContaining('Works ·'), findsNothing);
    expect(enabled(tester, 'Use this model'), isFalse);
  });

  testWidgets('local server: presets, host class, privacy line', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await h.tap(local);
    expect(find.text('this device'), findsOneWidget);
    expect(
      find.text('Stays on this device. Nothing you write leaves this device.'),
      findsOneWidget,
    );
    await h.tap('MLX');
    expect(find.text('http://localhost:8080/v1'), findsOneWidget);

    await type(h, 'Model', 'm');
    await type(h, 'Address', 'http://example.com/v1');
    expect(
      find.text('Use https for servers outside your network.'),
      findsOneWidget,
    );
    expect(enabled(tester, 'Test'), isFalse);
    expect(enabled(tester, 'Load models'), isFalse);

    await type(h, 'Address', 'http://192.168.1.20:11434/v1');
    expect(find.text('your network'), findsOneWidget);
    expect(
      find.text(
        'What you write in a lesson or a paper, with the page you are on, is '
        'sent to 192.168.1.20 on your network and nowhere else. The '
        'connection is not encrypted.',
      ),
      findsOneWidget,
    );
    await type(h, 'Address', 'https://box.local/v1');
    expect(
      find.text(
        'What you write in a lesson or a paper, with the page you are on, is '
        'sent to box.local on your network and nowhere else.',
      ),
      findsOneWidget,
    );
    await type(h, 'Address', 'https://host.example/v1');
    expect(find.text('internet'), findsOneWidget);
    expect(
      find.text(
        'Sent to host.example. Learning Studio does not know who runs that '
        'server.',
      ),
      findsOneWidget,
    );
    await h.tap('Using a phone or iPad with a model on your computer');
    expect(find.textContaining('OLLAMA_HOST=0.0.0.0'), findsOneWidget);
    await h.tap('Ollama');
    expect(find.text('http://localhost:11434/v1'), findsOneWidget);
    // No key is needed.
    await h.tap('Test');
    await h.tap('Use this model');
    expect(h.studio.appSettings.activeProvider, ProviderKind.local);
    expect(h.studio.keysSent, [null]);
    expect(h.secrets.values, isEmpty);
  });

  testWidgets('Load models fills a searchable picker; typing is the fallback', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await h.tap(local);
    h.studio.modelListFails = ErrorKind.offline;
    await h.tap('Load models');
    expect(
      find.text(
        "Can't reach localhost:11434. Is the server running? Type the model "
        'id.',
      ),
      findsOneWidget,
    );
    await type(h, 'Model', 'typed-by-hand');
    expect(enabled(tester, 'Test'), isTrue);

    h.studio.modelListFails = null;
    await type(h, 'Model', '');
    await h.tap('Load models');
    // Nothing is preselected for a local server.
    expect(tester.widget<TextField>(field('Model')).controller!.text, '');
    await h.tap('Choose from 2');
    await tester.enterText(field('Search models'), 'qwen');
    await h.settle();
    expect(find.text('llama3.2:3b'), findsNothing);
    await h.tap('Qwen 3 8B · qwen3:8b');
    expect(
      tester.widget<TextField>(field('Model')).controller!.text,
      'qwen3:8b',
    );
  });

  testWidgets('what is typed survives a resize', (tester) async {
    final h = await openSettings(tester);
    await h.tap(local);
    await type(h, 'Model', 'half-typed');
    await h.resize(phone);
    await h.tap(local);
    expect(find.text('half-typed'), findsOneWidget);
  });

  testWidgets('a secure store that is not there is said so', (tester) async {
    final store = FakeSecrets()..unavailable = true;
    final h = await openSettings(tester, store: store);
    await h.tap('Gemini');
    expect(
      find.textContaining("This device's secure storage is not available"),
      findsOneWidget,
    );
    await type(h, 'Key', 'key-123456');
    await h.tap('Save key');
    expect(
      find.text('The key could not be stored securely on this device.'),
      findsOneWidget,
    );
    expect(h.app.settings.providers, isEmpty);
    expect(tester.takeException(), isNull);
    // A keyless local server still works.
    await h.tap(local);
    await type(h, 'Model', 'm');
    expect(enabled(tester, 'Test'), isTrue);
  });

  testWidgets('the single Claude key of earlier builds is moved', (
    tester,
  ) async {
    final store = FakeSecrets()..values['claude_api_key'] = 'sk-ant-old-4321';
    final h = await openSettings(tester, store: store);
    expect(h.secrets.values, {
      'teacher.anthropic': bound('sk-ant-old-4321', ProviderKind.claude),
    });
    expect(h.app.settings.activeProvider, isNull);
    await h.tap(claude);
    expect(find.text('Key saved, ending 4321'), findsOneWidget);
  });

  testWidgets('the reply limit steps and turns off', (tester) async {
    final h = await openSettings(tester);
    expect(
      find.text('Ask before more than 40 model replies in one lesson'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.bySemanticsLabel('More replies'));
    await h.tapLabel('More replies');
    expect(h.studio.appSettings.replyLimit, 50);
    await h.tap('Off');
    expect(h.studio.appSettings.replyLimit, isNull);
    // An unrelated change leaves it off.
    unawaited(h.app.saveSettings(readingSize: 3));
    await h.settle();
    expect(h.studio.appSettings.replyLimit, isNull);
    await h.tap('Turn on');
    expect(h.studio.appSettings.replyLimit, 40);
  });

  for (final size in [
    const Size(320, 640),
    phone,
    const Size(600, 900),
    tablet,
    laptop,
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('setup fits ${size.width.toInt()} at $scale×', (
        tester,
      ) async {
        final h = await openSettings(tester, size: size, textScale: scale);
        for (final name in [claude, local]) {
          await h.tap(name);
          if (name == local) {
            await type(h, 'Model', 'a-rather-long-model-identifier:70b-q4');
            await h.tap('Load models');
            await h.tap('Test');
            await h.tap('Use this model');
          }
          expect(tester.takeException(), isNull, reason: name);
        }
      });
    }
  }

  testWidgets('setup meets the accessibility guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await openSettings(tester, size: phone);
    await h.tap(local);
    await check(h, 'local server');
    await h.tap(claude);
    await check(h, 'Claude');
    semantics.dispose();
  });
}
