import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/connection.dart';
import 'package:learning_studio/app/services.dart';
import 'package:learning_studio/voice/no_speech_io.dart';
import 'package:learning_studio/voice/speech_io.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';

const phone = Size(360, 780);
const tablet = Size(820, 1180);
const laptop = Size(1440, 900);
const sizes = [phone, tablet, laptop];

class Harness {
  Harness(this.tester, this.app, this.studio, this.secrets, this.opened);
  final WidgetTester tester;
  final AppController app;
  final FakeStudio studio;
  final FakeSecrets secrets;
  final List<String> opened;
  final List<FakePlayer> players = [];
  bool playerFails = false;

  Future<void> settle() => tester.pumpAndSettle();

  Future<void> resize(Size size) async {
    tester.view.physicalSize = size;
    await settle();
  }

  Future<void> tap(String text) async {
    final finder = find.text(text).hitTestable();
    if (finder.evaluate().isEmpty) {
      await tester.ensureVisible(find.text(text).first);
      await settle();
    }
    await tester.tap(find.text(text).hitTestable().first);
    await settle();
  }

  Future<void> tapLabel(Pattern label) async {
    await tester.tap(find.bySemanticsLabel(label).first);
    await settle();
  }

  /// Opens L01 as a learner arriving from [from]: Today starts the lesson with
  /// the teacher, Course does not.
  Future<void> arrive(Screen from, [int step = 1, String? stopId]) async {
    app.go(from);
    await settle();
    await study(step, stopId);
  }

  /// Opens L01 at [step] (1-based), optionally at a review stop.
  Future<void> study([int step = 1, String? stopId]) async {
    unawaited(
      app.openStudy(
        'L01',
        segmentId: 'L01.S${'$step'.padLeft(2, '0')}',
        stopId: stopId,
      ),
    );
    await settle();
  }
}

Future<Harness> pumpApp(
  WidgetTester tester, {
  Size size = phone,
  FakeStudio? studio,
  double textScale = 1,
  FakeSecrets? secureStore,
  SpeechIo speech = const NoSpeechIo(),
  FakeFiles? files,
  Connection connection = const NoConnection(),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final fake = studio ?? FakeStudio();
  final secrets = secureStore ?? FakeSecrets();
  final opened = <String>[];
  late final Harness harness;
  final app = AppController(
    fake,
    Services(
      openUrl: (url) async {
        opened.add(url);
        return true;
      },
      secrets: secrets,
      files: files ?? FakeFiles(),
      speech: speech,
      connection: connection,
      players: (path) {
        if (harness.playerFails) return null;
        final player = FakePlayer();
        harness.players.add(player);
        return player;
      },
    ),
  );
  harness = Harness(tester, app, fake, secrets, opened);
  unawaited(app.start());
  await tester.pumpWidget(LearningStudioApp(controller: app));
  await tester.pumpAndSettle();
  return harness;
}
