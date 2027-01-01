import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/studio.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import 'services.dart';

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

  AppSettings settings = const AppSettings(
    theme: ThemeChoice.system,
    readingSize: 2,
    tutorModel: 'claude-opus-5-6',
    pace: Pace.withTeacher,
    providers: [],
    replyLimit: 40,
  );
  List<LibraryCourse> library = const [];
  CourseOverview? overview;
  String? seriesId;
  String? apiKey;
  StudyController? study;
  bool ready = false;

  /// Bumped after every mutation; views re-read the core when it changes.
  int version = 0;

  List<AppRoute> stack = const [AppRoute(Screen.library)];
  AppRoute get route => stack.last;

  final Map<String, Download> downloads = {};
  final Set<String> openPhases = {};
  bool phasesSeeded = false;
  final Map<String, String> conceptQueries = {};
  String? highlightLecture;
  FocusNode? conceptSearch;

  Future<void> start() async {
    settings = await studio.settings();
    apiKey = await services.secrets.readKey();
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
      study?.dispose();
      study = null;
      return;
    }
    overview = await studio.courseOverview(seriesId: id);
  }

  Future<void> refresh() async {
    try {
      await _reload();
    } on StudioError catch (e) {
      handle(e);
    }
    version++;
    notifyListeners();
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
    ..showSnackBar(SnackBar(content: Text(message)));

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

  Future<void> openCourse(String id) async {
    seriesId = id;
    phasesSeeded = false;
    openPhases.clear();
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
    String? tutorModel,
    String? lastSeriesId,
    Pace? pace,
  }) async {
    settings = AppSettings(
      theme: theme ?? settings.theme,
      readingSize: readingSize ?? settings.readingSize,
      tutorModel: tutorModel ?? settings.tutorModel,
      lastSeriesId: lastSeriesId ?? settings.lastSeriesId,
      pace: pace ?? settings.pace,
      providers: settings.providers,
      activeProvider: settings.activeProvider,
      replyLimit: settings.replyLimit,
    );
    notifyListeners();
    try {
      await studio.saveSettings(settings: settings);
    } on StudioError catch (e) {
      handle(e, 'Settings could not be saved.');
    }
  }

  Future<void> setApiKey(String? key) async {
    await services.secrets.writeKey(key);
    apiKey = key;
    notifyListeners();
  }

  // ------------------------------------------------------------ navigation

  static const destinations = [
    Screen.today,
    Screen.course,
    Screen.review,
    Screen.concepts,
  ];

  Screen get destination {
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
    // One lecture detail and one Settings at a time; concepts keep their
    // history (R13.4).
    const single = {Screen.lecture, Screen.settings};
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
    if (controller == null || controller.lectureId != lectureId) {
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
