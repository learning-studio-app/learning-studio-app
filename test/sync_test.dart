// A place of the learner's own (R31, UX §7.11, PLAN 10a).
import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/sync/sync_controller.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';

const _repo = 'learner/my-learning';
const _token = 'github_pat_secret';

const _connected = SyncStatus(
  repository: _repo,
  includeConversations: true,
  syncing: false,
);

SyncResult _result(
  SyncOutcome outcome, {
  SyncProblem? problem,
  SyncSide? device,
  SyncSide? place,
}) => SyncResult(
  outcome: outcome,
  changed: false,
  device: device,
  place: place,
  status: SyncStatus(
    repository: problem == null ? null : _repo,
    includeConversations: true,
    syncing: false,
    problem: problem,
  ),
);

Future<Harness> _open(
  WidgetTester tester, {
  Size size = phone,
  FakeStudio? studio,
  FakeSecrets? secrets,
  double textScale = 1,
}) => pumpApp(
  tester,
  size: size,
  studio: studio ?? FakeStudio(),
  secureStore: secrets ?? FakeSecrets(),
  textScale: textScale,
);

Future<void> _settings(Harness h) async {
  h.app.push(Screen.settings);
  await h.settle();
  await h.tap('Where your learning is kept');
}

Future<void> _toPick(Harness h) async {
  await _settings(h);
  await h.tap('Set up ›');
  await h.tap("I've made it, or have one already");
  await h.tester.enterText(find.byType(TextField), _token);
  await h.settle();
  await h.tap('Continue');
}

FakeSecrets _signedIn() => FakeSecrets()..values[syncTokenName] = _token;

void main() {
  for (final size in [phone, laptop]) {
    testWidgets('three steps to connected ($size)', (tester) async {
      final secrets = FakeSecrets();
      final h = await _open(tester, size: size, secrets: secrets);
      await _settings(h);
      expect(find.text('This device only'), findsOneWidget);
      await h.tap('Set up ›');
      await h.tap('Create it on GitHub');
      expect(h.opened.single, contains('github.com/new?name=my-learning'));
      await h.tap("I've made it, or have one already");
      expect(find.text('Sign in to GitHub'), findsNothing);
      await h.tester.enterText(find.byType(TextField), _token);
      await h.settle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isTrue,
      );
      await h.tap('Continue');
      await h.tap('learner/public-notes');
      expect(find.textContaining('is public, so anyone'), findsOneWidget);
      expect(h.studio.calls, isNot(contains(startsWith('syncSetup'))));
      expect(secrets.values, isEmpty);
      await h.tap(_repo);
      expect(h.studio.calls, contains('syncSetup $_repo'));
      expect(secrets.values, {syncTokenName: _token});
      expect(find.text('Done. In step with GitHub.'), findsOneWidget);
      await h.tap('Back to Today');
      expect(h.app.route.screen, Screen.today);
      await _settings(h);
      expect(find.text(_repo), findsOneWidget);
      expect(find.textContaining('In step · '), findsOneWidget);
    });
  }

  testWidgets('a refusal keeps no token', (tester) async {
    final secrets = FakeSecrets();
    final studio = FakeStudio()
      ..syncAnswer = _result(SyncOutcome.notForLearning);
    final h = await _open(tester, studio: studio, secrets: secrets);
    await _toPick(h);
    await h.tap(_repo);
    expect(find.textContaining('holds other things'), findsOneWidget);
    expect(secrets.values, isEmpty);
  });

  testWidgets('no secure store, no setup', (tester) async {
    final h = await _open(tester, secrets: FakeSecrets()..unavailable = true);
    await _toPick(h);
    await h.tap(_repo);
    expect(find.text(noSecureStore), findsOneWidget);
    expect(h.studio.calls, isNot(contains(startsWith('syncSetup'))));
  });

  testWidgets('both sides have data: join', (tester) async {
    final studio = FakeStudio()
      ..syncAnswer = _result(
        SyncOutcome.needsChoice,
        device: const SyncSide(lessons: 3, topics: 41, notes: 12),
        place: const SyncSide(lessons: 5, topics: 58, notes: 1),
      );
    final h = await _open(tester, studio: studio);
    await _toPick(h);
    await h.tap(_repo);
    expect(
      find.text('This device has 3 lessons, 41 topics and 12 notes.'),
      findsOneWidget,
    );
    expect(
      find.text('GitHub has 5 lessons, 58 topics and 1 note.'),
      findsOneWidget,
    );
    studio.syncAnswer = null;
    await h.tap('Join them');
    expect(studio.calls, contains('syncSetup $_repo join'));
  });

  testWidgets('both sides: the others ask first', (tester) async {
    final studio = FakeStudio()..syncAnswer = _result(SyncOutcome.needsChoice);
    final h = await _open(tester, studio: studio);
    await _toPick(h);
    await h.tap(_repo);
    studio.syncAnswer = null;
    await h.tap('Use what is on this device');
    expect(find.textContaining('stays in its history'), findsOneWidget);
    await h.tap('Cancel');
    expect(studio.calls, isNot(contains('syncSetup $_repo useDevice')));
    await h.tap('Use what is in GitHub');
    await h.tap('Save a copy and use GitHub');
    expect(studio.calls, contains('syncSetup $_repo usePlace'));
  });

  testWidgets('with an app sign-in, a code to type', (tester) async {
    final secrets = FakeSecrets();
    final studio = FakeStudio()..deviceSignIn = true;
    final h = await _open(tester, studio: studio, secrets: secrets);
    await _settings(h);
    await h.tap('Set up ›');
    expect(find.text('WXYZ-1234'), findsOneWidget);
    expect(find.text('Use a token instead'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await h.settle();
    await h.tap(_repo);
    expect(secrets.values, {syncTokenName: 'device-token'});
  });

  testWidgets('connected: switch, stop', (tester) async {
    final secrets = _signedIn();
    final studio = FakeStudio()..syncState = _connected;
    final h = await _open(tester, studio: studio, secrets: secrets);
    // On opening.
    expect(studio.calls, contains('syncNow'));
    await _settings(h);
    await h.tap('What is kept in step, and what never is');
    expect(find.text('Stays on this device'), findsOneWidget);
    await h.tap('Close');
    await tester.tap(find.byType(Switch));
    await h.settle();
    expect(studio.syncState.includeConversations, isFalse);
    await h.tap('Stop syncing');
    await h.tap('Stop');
    expect(studio.calls, contains('syncStop'));
    expect(secrets.values, isEmpty);
    expect(find.text('This device only'), findsOneWidget);
    expect(
      find.text("Remove Learning Studio's access on GitHub"),
      findsOneWidget,
    );
  });

  testWidgets('offline is silent', (tester) async {
    final studio = FakeStudio()..syncState = _connected;
    studio.syncAnswer = const SyncResult(
      outcome: SyncOutcome.offline,
      changed: false,
      status: SyncStatus(
        repository: _repo,
        includeConversations: true,
        syncing: false,
        lastSuccessMs: 0,
      ),
    );
    final h = await _open(tester, studio: studio, secrets: _signedIn());
    expect(find.byType(SnackBar), findsNothing);
    expect(find.bySemanticsLabel('Syncing needs you'), findsNothing);
    await _settings(h);
    await h.tap('Sync now');
    expect(find.textContaining("Will try when you're online."), findsOneWidget);
  });

  for (final (problem, words, button) in [
    (SyncProblem.signInEnded, 'GitHub sign-in has ended.', 'Sign in again'),
    (
      SyncProblem.repositoryPublic,
      'This repository is now public.',
      'Open on GitHub',
    ),
    (
      SyncProblem.repositoryMissing,
      "The repository can't be found.",
      'Choose it again',
    ),
    (SyncProblem.placeFull, 'GitHub is full.', 'Open GitHub'),
  ]) {
    testWidgets('a problem: $problem', (tester) async {
      final studio = FakeStudio()
        ..syncState = _connected
        ..syncAnswer = _result(SyncOutcome.problem, problem: problem);
      final h = await _open(tester, studio: studio, secrets: _signedIn());
      expect(find.bySemanticsLabel(RegExp('Syncing needs you')), findsWidgets);
      await _settings(h);
      expect(find.textContaining(words), findsOneWidget);
      expect(find.text(button), findsOneWidget);
      await h.tap(button);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a token that is gone asks to sign in again', (tester) async {
    final secrets = FakeSecrets();
    final studio = FakeStudio()..syncState = _connected;
    final h = await _open(tester, studio: studio, secrets: secrets);
    await _settings(h);
    await h.tap('Sign in again');
    await tester.enterText(find.byType(TextField), _token);
    await h.settle();
    await h.tap('Continue');
    expect(secrets.values, {syncTokenName: _token});
    expect(find.textContaining('sign-in has ended'), findsNothing);
  });

  testWidgets('runs when a lesson is left and when hidden', (tester) async {
    final studio = FakeStudio()..syncState = _connected;
    final h = await _open(tester, studio: studio, secrets: _signedIn());
    int runs() => studio.calls.where((c) => c == 'syncNow').length;
    final opened = runs();
    await h.study(2);
    expect(runs(), opened);
    h.app.back();
    await h.settle();
    expect(runs(), opened + 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await h.settle();
    expect(runs(), opened + 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('Today says both were kept, once', (tester) async {
    final studio = FakeStudio()
      ..syncState = _connected
      ..notices = const [
        SyncNotice(
          id: 'n1',
          kind: SyncNoticeKind.page,
          title: 'Jacobian matrix',
          topicId: 'math.jacobian',
        ),
      ];
    final h = await _open(tester, studio: studio, secrets: _signedIn());
    expect(
      find.textContaining('paragraph about Jacobian matrix. I kept both.'),
      findsOneWidget,
    );
    expect(find.text('Look'), findsOneWidget);
    h.app.go(Screen.course);
    await h.settle();
    expect(studio.notices, isEmpty);
    h.app.go(Screen.today);
    await h.settle();
    expect(find.textContaining('I kept both'), findsNothing);
  });

  testWidgets('large text fits', (tester) async {
    final h = await _open(tester, textScale: 2);
    await _toPick(h);
    expect(tester.takeException(), isNull);
  });
}
