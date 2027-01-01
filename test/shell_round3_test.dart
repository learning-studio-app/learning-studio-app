// Replacing data under an open lesson, a second instance, backups, the
// course's size and the desktop window.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/app/app_controller.dart';
import 'package:learning_studio/app/services.dart';
import 'package:learning_studio/app/startup.dart';
import 'package:learning_studio/src/rust/api/types.dart';
import 'package:learning_studio/study/study_page.dart';
import 'package:material_ui/material_ui.dart';

import 'fake/fake_services.dart';
import 'fake/fake_studio.dart';
import 'helpers.dart';

const _title = 'LLM Research Engineer 2027';

Future<Harness> _settingsOverLesson(WidgetTester tester) async {
  final h = await pumpApp(tester, size: tablet);
  await h.study(9);
  h.app.push(Screen.settings);
  await h.settle();
  await h.tap('Data');
  return h;
}

Future<void> _backToToday(Harness h) async {
  while (h.app.canBack) {
    h.app.back();
    await h.settle();
  }
  expect(h.tester.takeException(), isNull);
  expect(h.app.route.screen, Screen.today);
  expect(h.app.study, isNull);
  expect(h.app.stack.any((r) => r.screen == Screen.study), isFalse);
}

AppController _controller(FakeStudio studio) => AppController(
  studio,
  Services(
    openUrl: (_) async => true,
    secrets: FakeSecrets(),
    files: FakeFiles(),
    players: (_) => null,
  ),
);

String _read(String path) => File(path).readAsStringSync();

void main() {
  testWidgets('reset under an open lesson, then Back', (tester) async {
    final h = await _settingsOverLesson(tester);
    await h.tap('Reset progress');
    await tester.enterText(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      ),
      _title,
    );
    await h.settle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Reset progress'),
      ),
    );
    await h.settle();
    await _backToToday(h);
  });

  testWidgets('import under an open lesson, then Back', (tester) async {
    final h = await _settingsOverLesson(tester);
    await h.tap('Import data');
    await h.tap('Import');
    await _backToToday(h);
  });

  testWidgets('a lesson with no controller shows Today', (tester) async {
    final h = await pumpApp(tester, size: tablet);
    await h.study(9);
    h.app.study = null;
    h.app.go(Screen.today);
    h.app.push(Screen.study);
    await h.settle();
    expect(tester.takeException(), isNull);
    expect(find.byType(StudyPage), findsNothing);
    expect(find.text(_title), findsWidgets);
  });

  testWidgets('the same lecture of another course is not reused', (
    tester,
  ) async {
    final h = await pumpApp(tester, size: tablet, studio: _TwoCourses());
    await h.study(9);
    final first = h.app.study!;
    h.app.seriesId = _other;
    await h.study(9);
    expect(h.app.study, isNot(same(first)));
    expect(h.app.study!.seriesId, _other);
  });

  group('opening', () {
    testWidgets('already open: one calm line and Try again', (tester) async {
      var tries = 0;
      await tester.pumpWidget(
        StartGate(
          open: () async {
            if (tries++ == 0) {
              throw const StudioError(kind: ErrorKind.io, message: 'locked');
            }
            return _controller(FakeStudio());
          },
          alreadyOpen: (_) => true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(alreadyOpenLine), findsOneWidget);
      expect(find.textContaining('locked'), findsNothing);
      expect(find.textContaining('resh'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text(alreadyOpenLine), findsNothing);
      expect(find.text(_title), findsWidgets);
    });

    testWidgets('any other failure says so, with its detail', (tester) async {
      await tester.pumpWidget(
        StartGate(
          open: () async =>
              throw const StudioError(kind: ErrorKind.io, message: 'disk full'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(couldNotOpenLine), findsOneWidget);
      expect(find.text('disk full'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('a failed start is retried without opening again', (
      tester,
    ) async {
      var opened = 0;
      final studio = _FailsOnce();
      await tester.pumpWidget(
        StartGate(
          open: () async {
            opened++;
            return _controller(studio);
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(couldNotOpenLine), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text(_title), findsWidgets);
      expect(opened, 1);
    });
  });

  group('Android backups', () {
    String section(String xml, String tag) =>
        RegExp('<$tag>(.*?)</$tag>', dotAll: true).firstMatch(xml)!.group(1)!;
    Set<String?> domains(String xml, String rule) => {
      for (final m in RegExp('<$rule domain="([a-z_]+)"').allMatches(xml))
        m.group(1),
    };
    const all = {'root', 'file', 'database', 'sharedpref', 'external'};
    const res = 'android/app/src/main/res';

    test('12 and later: no cloud, transfer all but the key store', () {
      final xml = _read('$res/xml/data_extraction_rules.xml');
      final cloud = section(xml, 'cloud-backup');
      expect(domains(cloud, 'exclude'), containsAll(all));
      expect(domains(cloud, 'include'), isEmpty);
      final transfer = section(xml, 'device-transfer');
      expect(domains(transfer, 'exclude'), {'sharedpref', 'device_sharedpref'});
    });

    test('older: nothing reaches the cloud', () {
      expect(
        domains(_read('$res/xml/backup_rules.xml'), 'exclude'),
        containsAll(all),
      );
      final v28 = _read('$res/xml-v28/backup_rules.xml');
      final includes = RegExp('<include [^>]*/>').allMatches(v28).toList();
      expect(includes, isNotEmpty);
      for (final m in includes) {
        expect(m.group(0), contains('requireFlags="deviceToDeviceTransfer"'));
        expect(m.group(0), isNot(contains('sharedpref')));
      }
    });
  });

  test('the pinned size is what an install fetches', () {
    final pin =
        (jsonDecode(_read('assets/course_pins.json')) as Map)[seriesId] as Map;
    final dir =
        Platform.environment['LS_COURSE_DIR'] ??
        '../course-llm-research-engineer';
    final index = jsonDecode(_read('$dir/course.json')) as Map;
    final files = index['files'] as Map;
    final paths = <String>{
      'course.json',
      files['concept_graph'] as String,
      if (files['areas'] case final String areas) areas,
      files['source_catalog'] as String,
      ...(files['lectures'] as Map).values.cast<String>(),
      for (final l in index['lectures'] as List)
        (l as Map)['file'] as String? ?? 'lectures/${l['lecture_id']}.json',
    };
    final bytes = paths.fold(0, (sum, p) => sum + File('$dir/$p').lengthSync());
    expect(pin['text_bytes'], bytes);
  });

  test('desktop windows open at 1280x800, centred, 360x560 at least', () {
    final gtk = _read('linux/runner/my_application.cc');
    expect(gtk, contains('set_default_size(window, 1280, 800)'));
    expect(gtk, contains('GTK_WIN_POS_CENTER'));
    expect(gtk, contains('min_width = 360'));
    expect(gtk, contains('min_height = 560'));
    expect(gtk, isNot(contains('NON_UNIQUE')));
    expect(gtk, contains('gtk_window_present'));
    final main = _read('windows/runner/main.cpp');
    expect(main, contains('(std::min)(1280, free_width)'));
    expect(main, contains('(std::min)(800, free_height)'));
    expect(main, contains('(free_width - width) / 2'));
    final win = _read('windows/runner/win32_window.cpp');
    expect(win, contains('360 * scale'));
    expect(win, contains('560 * scale'));
    final mac = _read('macos/Runner/MainFlutterWindow.swift');
    expect(mac, contains('NSSize(width: 1280, height: 800)'));
    expect(mac, contains('NSSize(width: 360, height: 560)'));
    expect(mac, contains('self.center()'));
  });

  test('the README names the buttons the setup page has', () {
    final readme = _read('README.md');
    final page = _read('lib/settings/provider_setup.dart');
    for (final label in [
      'Save key',
      'Advanced',
      'Preset',
      'Address',
      'Load models',
      'Test',
      'Use this model',
      'Stop using',
    ]) {
      expect(page, contains("'$label'"), reason: label);
      expect(readme, contains('**$label**'), reason: label);
    }
  });
}

const _other = 'another-course';

class _TwoCourses extends FakeStudio {
  @override
  Future<List<LibraryCourse>> library_() async {
    final courses = await super.library_();
    final c = courses.first;
    return [
      ...courses,
      LibraryCourse(
        seriesId: _other,
        title: c.title,
        subtitle: c.subtitle,
        excerpt: c.excerpt,
        level: c.level,
        lectureCount: c.lectureCount,
        estimatedHours: c.estimatedHours,
        highlights: c.highlights,
        availability: Availability.installed,
        lecturesCompleted: 0,
        updateAvailable: false,
      ),
    ];
  }
}

class _FailsOnce extends FakeStudio {
  var _failed = false;

  @override
  Future<AppSettings> settings() {
    if (!_failed) {
      _failed = true;
      throw const StudioError(kind: ErrorKind.io, message: 'busy');
    }
    return super.settings();
  }
}
