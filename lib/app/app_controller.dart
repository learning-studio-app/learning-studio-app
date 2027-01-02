import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/provider_draft.dart';
import '../widgets/markdown/maths.dart';
import '../src/rust/api/studio.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../papers/paper_controller.dart';
import '../study/study_controller.dart';
import 'keys.dart';
import 'services.dart';
import '../sync/sync_controller.dart';

enum Screen {
  library,
  today,
  course,
  lecture,
  study,
  review,
  session,
  concepts,
  concept,
  settings,
  paper,
  recovery,
}

@immutable
class AppRoute {
  const AppRoute(this.screen, [this.id]);
  final Screen screen;
  final String? id;

  @override
  bool operator ==(Object other) =>
      other is AppRoute && other.screen == screen && other.id == id;
  @override
  int get hashCode => Object.hash(screen, id);
}

/// The single key of earlier builds, which was always a Claude key.
const _oldKeyName = 'claude_api_key';

/// A review session, kept while pages are opened on top of it.
class ReviewRun {
  List<DueCard>? cards;
  int index = 0;
  int correct = 0;
  QuizState quiz = QuizState();
}

/// A running download, shown in place wherever it was started.
class Download {
  DownloadProgress? progress;
  StudioError? error;
  bool running = true;
}

class AppController extends ChangeNotifier {
  AppController(this.studio, this.services);

  final Studio studio;
  final Services services;
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  final navigatorKey = GlobalKey<NavigatorState>();

  /// The message boxes on screen, for messages that must not cover them.
  final composers = <BuildContext>{};

  /// What was typed and not sent, by lesson or paper, while the app runs.
  final drafts = <String, String>{};

  /// Puts a floating message above the highest message box.
  EdgeInsets? get toastMargin {
    double? top;
    BuildContext? by;
    for (final c in composers) {
      final box = c.mounted ? c.findRenderObject() : null;
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final y = box.localToGlobal(Offset.zero).dy;
      if (top == null || y < top) (top, by) = (y, c);
    }
    if (top == null) return null;
    final window = MediaQueryData.fromView(View.of(by!));
    final under = window.size.height - top - window.viewPadding.bottom;
    // Near the top of a short window there is nowhere above.
    if (under <= 0 || top < 96) return null;
    return EdgeInsets.fromLTRB(16, 0, 16, under + 8);
  }

  AppSettings settings = const AppSettings(
    theme: ThemeChoice.system,
    readingSize: 2,
    pace: Pace.withTeacher,
    providers: [],
    replyLimit: 40,
  );
  List<LibraryCourse> library = const [];
  CourseOverview? overview;
  String? seriesId;

  ReviewRun? reviewRun;

  /// What is typed on the provider setup page, kept across resizes and visits.
  final Map<ProviderKind, ProviderDraft> providerDrafts = {};

  StudyController? study;

  /// The paper being read, while its reader is in the stack or was last.
  PaperController? paper;
  bool ready = false;

  /// Bumped after every mutation; views re-read the core when it changes.
  int version = 0;

  /// What each step's material was when last read, so that the row is there
  /// from a lesson's first frame and the page comes back where it was.
  final materialSeen = <String, List<MaterialItem>>{};

  List<AppRoute> stack = const [AppRoute(Screen.library)];
  AppRoute get route => stack.last;

  final Map<String, Download> downloads = {};
  final Set<String> openPhases = {};

  /// Where the learning is kept besides this device (R31).
  late final sync = SyncController(this);
  bool _inLesson = false;

  /// A lesson finished or left is one of the times to sync.
  @override
  void notifyListeners() {
    super.notifyListeners();
    final inLesson = stack.any((r) => r.screen == Screen.study);
    if (_inLesson && !inLesson) unawaited(sync.run());
    _inLesson = inLesson;
  }

  void syncChanged() => notifyListeners();

  bool phasesSeeded = false;
  final Map<String, String> conceptQueries = {};
  String? highlightLecture;
  FocusNode? conceptSearch;

  Future<void> start() async {
    settings = await studio.settings();
    // Which address each bare key of an earlier build was saved with. Keys
    // are not read here: a locked keyring would hold the app blank.
    _atStart = settings.providers;
    await _readCourseSizes();
    await _reload();
    final last = settings.lastSeriesId;
    final installed = library.where(
      (c) => c.availability == Availability.installed,
    );
    final course =
        installed.where((c) => c.seriesId == last).firstOrNull ??
        installed.firstOrNull;
    if (course != null) await openCourse(course.seriesId);
    ready = true;
    notifyListeners();
    // After Today is drawn, never before it.
    unawaited(sync.start());
  }

  /// Lets go of the open lesson, for when its data is about to be replaced.
  /// A lesson left under another screen takes the stack back to Today.
  void dropStudy() {
    if (stack.any((r) => r.screen == Screen.study)) {
      stack = [AppRoute(seriesId == null ? Screen.library : Screen.today)];
    }
    study?.dispose();
    study = null;
    notifyListeners();
  }

  Future<void> _reload() async {
    library = await studio.library_();
    final id = seriesId;
    if (id == null) return;
    if (!library.any(
      (c) => c.seriesId == id && c.availability == Availability.installed,
    )) {
      seriesId = null;
      overview = null;
      dropStudy();
      return;
    }
    overview = await studio.courseOverview(seriesId: id);
  }

  /// The text a course install fetches, from `assets/course_pins.json`.
  final Map<String, int> courseBytes = {};

  Future<void> _readCourseSizes() async {
    try {
      // Uncached: a cached future would outlive the zone that made it.
      final pins = jsonDecode(
        await rootBundle.loadString('assets/course_pins.json', cache: false),
      ) as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in pins.entries) {
        if (value case {'text_bytes': final int bytes}) {
          courseBytes[key] = bytes;
        }
      }
    } catch (_) {
      // The button then names no size.
    }
  }

  /// Moves the single Claude key of earlier builds, and binds bare keys to the
  /// address of the profile they were saved with. A key with no profile stays
  /// unbound, so it is asked for again: which server it was for is not known.
  List<ProviderProfile> _atStart = const [];
  Future<bool>? _migration;

  static const localKeyWait = Duration(seconds: 2);

  /// Done before the first key is read or written; a store that was not
  /// available is tried again next time.
  Future<void> keysReady() async {
    final done = await (_migration ??= _migrateKey());
    if (!done) _migration = null;
  }

  Future<bool> _migrateKey() async {
    final secrets = services.secrets;
    try {
      final old = await secrets.read(_oldKeyName);
      if (old != null) {
        // That build only ever talked to Anthropic's own address.
        if (await secrets.readKey(ProviderKind.claude) == null) {
          await secrets.writeKey(
            ProviderKind.claude,
            old,
            defaultBaseUrl(ProviderKind.claude),
          );
        }
        await secrets.write(_oldKeyName, null);
      }
      for (final profile in _atStart) {
        final stored = await secrets.readKey(profile.kind);
        if (stored != null && stored.origin == null) {
          await secrets.writeKey(profile.kind, stored.key, profile.baseUrl);
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The active teacher's key, for the model calls, and only if it was entered
  /// for the address in use. Never stored or logged.
  Future<String?> activeKey() async {
    final profile = activeProfile(settings);
    if (profile == null) return null;
    try {
      final read = keysReady().then(
        (_) => services.secrets.readKey(profile.kind),
      );
      // A local server needs no key, so its turn does not wait on a keyring.
      final stored = await (profile.kind == ProviderKind.local
          ? read.timeout(localKeyWait, onTimeout: () => null)
          : read);
      return stored?.keyFor(profile.baseUrl);
    } catch (_) {
      return null;
    }
  }

  Future<void> refresh() async {
    try {
      await _reload();
    } on StudioError catch (e) {
      handle(e);
    }
    version++;
    notifyListeners();
    if (sync.connected) unawaited(sync.loadFiles());
  }

  void togglePhase(String phaseId) {
    openPhases.contains(phaseId)
        ? openPhases.remove(phaseId)
        : openPhases.add(phaseId);
    notifyListeners();
  }

  void handle(StudioError error, [String? message]) {
    if (error.kind == ErrorKind.corruptState) {
      stack = const [AppRoute(Screen.recovery)];
      notifyListeners();
    } else {
      toast(message ?? 'That did not work. Your data is unchanged.');
    }
  }

  void toast(String message) => messengerKey.currentState
    ?..clearSnackBars()
    ..showSnackBar(
      SnackBar(content: Text(plainMaths(studio, message)), margin: toastMargin),
    );

  /// Runs a mutation and re-reads. False when the core refused it.
  Future<bool> mutate(Future<void> Function() action, [String? message]) async {
    try {
      await action();
    } on StudioError catch (e) {
      handle(e, message);
      return false;
    }
    await refresh();
    return true;
  }

  /// [mutate], for a [delete] of [paperId]: the reader last opened on it is
  /// kept, and stops asking about it.
  Future<bool> delete(
    String paperId,
    Future<void> Function() delete, [
    String? message,
  ]) async {
    final open = paper?.paperId == paperId ? paper : null;
    open?.gone = true;
    final done = await mutate(delete, message);
    if (!done) open?.gone = false;
    return done;
  }

  /// Notes whose **Undo** is still open: out of sight, not yet deleted.
  final deletingNotes = <String>{};

  /// A note can't be put back once deleted, so [delete] waits until the five
  /// seconds of **Undo** are over. [changed] redraws what listens elsewhere.
  void deleteNoteWithUndo(
    String noteId,
    Future<bool> Function() delete, {
    VoidCallback? changed,
  }) {
    void redraw() {
      notifyListeners();
      changed?.call();
    }

    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? bar;
    deletingNotes.add(noteId);
    final timer = Timer(const Duration(seconds: 5), () async {
      bar?.close();
      await delete();
      deletingNotes.remove(noteId);
      redraw();
    });
    bar = (messengerKey.currentState?..clearSnackBars())?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
        margin: toastMargin,
        content: const Text('Note deleted.'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (!timer.isActive) return;
            timer.cancel();
            deletingNotes.remove(noteId);
            redraw();
          },
        ),
      ),
    );
    bar?.closed.then((_) => bar = null);
    redraw();
  }

  Future<void> openCourse(String id) async {
    seriesId = id;
    phasesSeeded = false;
    openPhases.clear();
    reviewRun = null;
    try {
      overview = await studio.courseOverview(seriesId: id);
    } on StudioError catch (e) {
      handle(e);
      return;
    }
    stack = const [AppRoute(Screen.today)];
    version++;
    notifyListeners();
    if (settings.lastSeriesId != id) {
      await saveSettings(lastSeriesId: id);
    }
  }

  Future<void> saveSettings({
    ThemeChoice? theme,
    int? readingSize,
    String? lastSeriesId,
    Pace? pace,
    List<ProviderProfile>? providers,
    // Functions, so that "none" and "off" can be told from "unchanged".
    ProviderKind? Function()? activeProvider,
    int? Function()? replyLimit,
    String? Function()? voiceId,
    double? speed,
    bool? readAloud,
    bool? keepListening,
    bool? interrupt,
    bool? introSeen,
    bool? panelOpen,
    double? panelWidth,
  }) async {
    settings = AppSettings(
      theme: theme ?? settings.theme,
      readingSize: readingSize ?? settings.readingSize,
      lastSeriesId: lastSeriesId ?? settings.lastSeriesId,
      pace: pace ?? settings.pace,
      providers: providers ?? settings.providers,
      activeProvider: activeProvider == null
          ? settings.activeProvider
          : activeProvider(),
      replyLimit: replyLimit == null ? settings.replyLimit : replyLimit(),
      voiceId: voiceId == null ? settings.voiceId : voiceId(),
      speed: speed ?? settings.speed,
      readAloud: readAloud ?? settings.readAloud,
      keepListening: keepListening ?? settings.keepListening,
      interrupt: interrupt ?? settings.interrupt,
      introSeen: introSeen ?? settings.introSeen,
      panelOpen: panelOpen ?? settings.panelOpen,
      panelWidth: panelWidth ?? settings.panelWidth,
    );
    notifyListeners();
    try {
      await studio.saveSettings(settings: settings);
    } on StudioError catch (e) {
      handle(e, 'Settings could not be saved.');
    }
  }

  // ------------------------------------------------------------ navigation

  static const destinations = [
    Screen.today,
    Screen.course,
    Screen.review,
    Screen.concepts,
  ];

  Screen get destination {
    if (paperFrom case final from? when from != Screen.library) return from;
    for (final r in stack.reversed) {
      switch (r.screen) {
        case Screen.today:
          return Screen.today;
        case Screen.course || Screen.lecture:
          return Screen.course;
        case Screen.review || Screen.session:
          return Screen.review;
        case Screen.concepts || Screen.concept:
          return Screen.concepts;
        default:
          continue;
      }
    }
    return Screen.today;
  }

  /// While a paper is open, what the side menu lights: the destination it was
  /// opened from, else Library.
  Screen? get paperFrom {
    if (route.screen != Screen.paper) return null;
    for (final r in stack.reversed.skip(1)) {
      switch (r.screen) {
        case Screen.today:
          return Screen.today;
        case Screen.course || Screen.lecture:
          return Screen.course;
        case Screen.review || Screen.session:
          return Screen.review;
        case Screen.concepts || Screen.concept:
          return Screen.concepts;
        // A lesson lights nothing of its own, so a paper from one is Library's.
        case Screen.library || Screen.study:
          return Screen.library;
        default:
          continue;
      }
    }
    return Screen.library;
  }

  void go(Screen screen) {
    if (seriesId == null && destinations.contains(screen)) return;
    study?.leave();
    stack = [AppRoute(screen)];
    notifyListeners();
    // Today states what is waiting now, so it reads again on arrival.
    if (screen == Screen.today) unawaited(refresh());
  }

  void push(Screen screen, [String? id]) {
    final next = AppRoute(screen, id);
    if (route == next) return;
    // A session entered afresh starts again; one under the top is resumed.
    if (screen == Screen.session &&
        !stack.any((r) => r.screen == Screen.session)) {
      reviewRun = null;
    }
    // One lecture detail and one Settings at a time; concepts keep their
    // history (R13.4).
    const single = {Screen.lecture, Screen.settings, Screen.paper};
    stack = [
      for (final r in stack)
        if (!single.contains(screen) || r.screen != screen) r,
      next,
    ];
    notifyListeners();
  }

  bool get canBack => stack.length > 1;

  void back() {
    if (route.screen == Screen.study) study?.leave();
    if (!canBack) return;
    stack = stack.sublist(0, stack.length - 1);
    notifyListeners();
    if (route.screen == Screen.today) unawaited(refresh());
  }

  Future<void> openStudy(
    String lectureId, {
    String? stopId,
    String? segmentId,
  }) async {
    final id = seriesId;
    if (id == null) return;
    var controller = study;
    if (controller == null ||
        controller.seriesId != id ||
        controller.lectureId != lectureId) {
      controller = StudyController(this, id, lectureId);
    } else {
      controller.leave();
    }
    try {
      await controller.load(stopId: stopId, segmentId: segmentId);
    } on StudioError catch (e) {
      handle(e, 'Lecture $lectureId could not be opened.');
      return;
    }
    if (controller != study) {
      study?.dispose();
      study = controller;
    }
    // A lesson is left for Today, wherever it was entered from (UX §3).
    stack = [const AppRoute(Screen.today), AppRoute(Screen.study, lectureId)];
    version++;
    notifyListeners();
    await refresh();
  }

  /// [note] picks, from the paper's notes, one to open over it.
  Future<void> openPaper(
    String paperId, {
    int? page,
    NoteView? Function(List<NoteView> notes)? note,
    MaterialStep? from,
  }) async {
    final controller = PaperController(this, paperId, from: from)
      ..openAt = page
      ..openNote = note;
    try {
      await controller.load();
    } on StudioError catch (e) {
      controller.dispose();
      handle(e, 'That paper could not be opened.');
      return;
    }
    study?.leave();
    final old = paper;
    paper = controller;
    push(Screen.paper, paperId);
    notifyListeners();
    if (sync.connected) unawaited(sync.loadFiles());
    if (old != null) {
      // The tree may still hold it until the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void resume() {
    final point = overview?.resume;
    if (point != null) openStudy(point.lectureId);
  }

  void finishLecture(String? nextLectureId) {
    study?.leave();
    highlightLecture = nextLectureId;
    phasesSeeded = false;
    openPhases.clear();
    stack = const [AppRoute(Screen.today)];
    notifyListeners();
    unawaited(refresh());
  }

  // ------------------------------------------------------------ downloads

  Future<void> download(
    String key,
    Stream<DownloadProgress> stream, {
    Future<void> Function()? onDone,
  }) async {
    if (downloads[key]?.running ?? false) return;
    final download = downloads[key] = Download();
    notifyListeners();
    try {
      await for (final progress in stream) {
        download.progress = progress;
        notifyListeners();
      }
      downloads.remove(key);
      await onDone?.call();
    } on StudioError catch (e) {
      if (e.kind == ErrorKind.cancelled) {
        downloads.remove(key);
      } else {
        download
          ..running = false
          ..error = e;
      }
    } catch (e) {
      download
        ..running = false
        ..error = StudioError(kind: ErrorKind.io, message: '$e');
    }
    await refresh();
  }

  Future<void> cancelDownloads(String seriesId) =>
      studio.cancelDownloads(seriesId: seriesId);

  @override
  void dispose() {
    study?.dispose();
    for (final draft in providerDrafts.values) {
      draft.dispose();
    }
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppController> {
  const AppScope({
    super.key,
    required AppController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
