// A key stays with the server it was entered for; the provider page, Today's
// end of lesson, the Course card and the privacy copy.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/keys.dart';
import 'package:learning_studio/settings/providers.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/widgets/controls.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';
import 'providers_test.dart' show claude, enabled, field, openSettings, type;

const _mine = 'https://models.example.net';
const _key = 'sk-ant-private-7777';

Future<void> _address(Harness h, String url) async {
  if (field('Address').evaluate().isEmpty) await h.tap('Advanced');
  await type(h, 'Address', url);
}

/// Saved for a private server, tested, not taken into use.
Future<Harness> _privateKey(
  WidgetTester tester, {
  FakeStudio? studio,
  FakeSecrets? store,
}) async {
  final h = await openSettings(tester, studio: studio, store: store);
  await h.tap(claude);
  await _address(h, _mine);
  await type(h, 'Key', _key);
  await h.tap('Save key');
  await type(h, 'Model', 'my-model');
  await h.tap('Test');
  return h;
}

Future<Harness> _relaunch(
  WidgetTester tester,
  FakeStudio studio,
  FakeSecrets store,
) async {
  await tester.pumpWidget(const SizedBox());
  final h = await openSettings(tester, studio: studio, store: store);
  await h.tap(claude);
  return h;
}

void main() {
  testWidgets('the address is kept with the key across a relaunch', (
    tester,
  ) async {
    final studio = FakeStudio();
    final store = FakeSecrets();
    await _privateKey(tester, studio: studio, store: store);
    final h = await _relaunch(tester, studio, store);
    expect(h.app.settings.activeProvider, isNull);
    await h.tap('Advanced');
    expect(find.text(_mine), findsOneWidget);
    expect(find.text('Key saved, ending 7777'), findsOneWidget);
    // The draft is not a model to use.
    expect(containing('Use '), findsOneWidget);
    studio.keysSent.clear();
    await h.tap('Load models');
    expect(studio.keysSent, [_key]);
  });

  testWidgets('another server never gets the key', (tester) async {
    final h = await _privateKey(tester);
    h.studio.keysSent.clear();
    await _address(h, 'https://api.anthropic.com');
    expect(containing('was entered for models.example.net'), findsOneWidget);
    expect(find.text('Key saved, ending 7777'), findsNothing);
    expect(enabled(tester, 'Load models'), isFalse);
    expect(enabled(tester, 'Test'), isFalse);
    // The same server, another path: the key still belongs.
    await _address(h, '$_mine/v2');
    expect(find.text('Key saved, ending 7777'), findsOneWidget);
    expect(enabled(tester, 'Test'), isTrue);
    // Another port is another server.
    await _address(h, '$_mine:8443');
    expect(enabled(tester, 'Test'), isFalse);
    expect(h.studio.keysSent, isEmpty);
  });

  testWidgets('activeKey holds to the address of the model in use', (
    tester,
  ) async {
    final h = await _privateKey(tester);
    await h.tap('Use this model');
    expect(await h.app.activeKey(), _key);
    await h.app.saveSettings(
      providers: const [
        ProviderProfile(
          kind: ProviderKind.claude,
          baseUrl: 'https://api.anthropic.com',
          model: 'my-model',
        ),
      ],
    );
    expect(await h.app.activeKey(), isNull);
  });

  testWidgets('stored bare keys: bound to their profile, else asked again', (
    tester,
  ) async {
    final studio = FakeStudio();
    await studio.saveSettings(
      settings: AppSettings(
        theme: studio.appSettings.theme,
        readingSize: studio.appSettings.readingSize,
        pace: studio.appSettings.pace,
        providers: const [
          ProviderProfile(
            kind: ProviderKind.openAi,
            baseUrl: _mine,
            model: 'm',
          ),
        ],
      ),
    );
    final store = FakeSecrets()
      ..values['teacher.openai'] = 'sk-bare-1111'
      ..values['teacher.gemini'] = 'sk-bare-2222';
    final h = await openSettings(tester, studio: studio, store: store);
    expect(jsonDecode(store.values['teacher.openai']!), {
      'key': 'sk-bare-1111',
      'origin': originOf(_mine),
    });
    expect(store.values['teacher.gemini'], 'sk-bare-2222');
    await h.tap('Gemini');
    expect(containing('not the address it was entered for'), findsOneWidget);
    expect(enabled(tester, 'Load models'), isFalse);
    await h.tap('Remove key');
    await h.tap('Remove');
    expect(store.values.containsKey('teacher.gemini'), isFalse);
  });

  testWidgets('a typed key is tried without being saved, and saved on Use', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await h.tap(claude);
    await type(h, 'Key', _key);
    await type(h, 'Model', 'my-model');
    await h.tap('Load models');
    await h.tap('Test');
    expect(h.studio.keysSent, [_key, _key]);
    expect(h.secrets.values, isEmpty);
    // Another key: the outcome no longer speaks for it.
    await type(h, 'Key', 'sk-ant-other-0000');
    expect(enabled(tester, 'Use this model'), isFalse);
    await h.tap('Test');
    await h.tap('Use this model');
    expect(await h.app.activeKey(), 'sk-ant-other-0000');
  });

  testWidgets('one outcome line, one button per model, room between', (
    tester,
  ) async {
    final h = await openSettings(tester);
    await h.tap(claude);
    await type(h, 'Key', _key);
    await h.tap('Save key');
    await type(h, 'Model', 'my-model');
    h.studio.modelListFails = ErrorKind.offline;
    await h.tap('Load models');
    expect(containing('Type the model id.'), findsOneWidget);
    await h.tap('Test');
    expect(containing('Type the model id.'), findsNothing);
    await h.tap('Use this model');
    expect(find.bySemanticsLabel('Claude, in use'), findsOneWidget);
    await type(h, 'Model', 'another');
    expect(
      tester.getTopLeft(find.widgetWithText(AppButton, 'Use this model')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.widgetWithText(AppButton, 'Stop using')).dy +
            8,
      ),
    );
    await type(h, 'Model', 'my-model');
    await h.tap('Stop using');
    expect(find.text('Use my-model'), findsOneWidget);
    expect(find.text('Use this model'), findsNothing);
  });

  testWidgets('end of a lesson: Course agrees with Today', (tester) async {
    final studio = FakeStudio()..todayAt(TodayStage.midLesson);
    studio.reachedEnd = true;
    final h = await pumpApp(tester, studio: studio);
    expect(find.text('Start L02'), findsOneWidget);
    expect(find.text('Do the 4 checks · 8 min'), findsOneWidget);
    h.app.go(Screen.course);
    await h.settle();
    expect(find.text('Start L02'), findsOneWidget);
    expect(containing('Continue ·'), findsNothing);
    expect(containing('Start L02 ·'), findsOneWidget);
  });

  testWidgets('with no check open there is no reply for the rest', (
    tester,
  ) async {
    final studio = FakeStudio()..todayAt(TodayStage.midLesson);
    studio
      ..reachedEnd = true
      ..done.addAll([
        for (final s in studio.segments)
          if (s['kind'] == 'quiz') s['segment_id'] as String,
      ]);
    await pumpApp(tester, studio: studio);
    expect(find.text('Start L02'), findsOneWidget);
    expect(containing('Do the'), findsNothing);
    expect(containing('open steps'), findsNothing);
  });

  testWidgets('several open reviews are counted together', (tester) async {
    final studio = _TwoGaps()..todayAt(TodayStage.midLesson);
    await studio.ask(
      request: const AskRequest(
        seriesId: seriesId,
        lectureId: 'L01',
        segmentId: 'L01.S09',
        questionText: 'what is a jacobian?',
        requestId: 'r1',
      ),
    );
    final one = (await studio.reviewOverview(seriesId: seriesId))
        .suggested
        .first;
    final h = await pumpApp(tester, studio: studio);
    final total = (one.minutesLeft * 2).round();
    await h.tap('2 reviews are open · $total min in all');
    expect(h.app.route.screen, Screen.review);
  });

  test('privacy copy is true where devices back up', () {
    expect(privacyStatement, isNot(contains('this device only')));
    expect(privacyStatement, contains('in your own device backups'));
    expect(
      privacyLine(
        FakeStudio(),
        const ProviderProfile(
          kind: ProviderKind.local,
          baseUrl: ollamaUrl,
          model: 'm',
        ),
      ),
      isNot(contains('computer')),
    );
  });
}

Finder containing(String text) => find.textContaining(text, findRichText: true);

/// The one gap, listed twice.
class _TwoGaps extends FakeStudio {
  @override
  Future<ReviewOverview> reviewOverview({required String seriesId}) async {
    final o = await super.reviewOverview(seriesId: seriesId);
    return ReviewOverview(
      suggested: [...o.suggested, ...o.suggested],
      dueCount: o.dueCount,
      cardCount: o.cardCount,
      upcoming: o.upcoming,
      closed: o.closed,
    );
  }
}
