import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:learning_studio/src/rust/api/studio.dart';
import 'package:learning_studio/src/rust/api/types.dart';

const seriesId = 'llm-research-engineer-2027';
final _courseDir =
    Platform.environment['LS_COURSE_DIR'] ?? '../course-llm-research-engineer';
final _now = DateTime.utc(2027, 1, 12, 9);

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

List<T> _list<T>(Object? v) => (v as List? ?? const []).cast<T>();
double _d(Object? v) => (v as num? ?? 0).toDouble();

class FakeOp {
  FakeOp(
    this.opId,
    this.kind,
    this.lecture,
    this.after, {
    required this.title,
    this.body = '',
    this.est = 1,
    this.conceptId,
    this.quizzes = const [],
    this.gapId,
    this.question,
    this.taughtIn,
  });
  final String opId;
  final OpKind kind;
  final String lecture;

  /// Segment id, or null for the lecture start.
  final String? after;
  final String title;
  final String body;
  final double est;
  final String? conceptId;
  final List<String> quizzes;
  final String? gapId;
  final String? question;
  final String? taughtIn;
  OpStatus status = OpStatus.active;
}

class FakeGap {
  FakeGap(this.id, this.classification, this.question);
  final String id;
  final Classification classification;
  final QuestionView? question;
  String? resolvedAt;
  bool dismissed = false;
}

/// A [Studio] over the real course JSON with switchable states.
class FakeStudio implements Studio {
  FakeStudio({this.installed = true}) {
    for (final c in _list<Map<String, dynamic>>(_graph['concepts'])) {
      _concepts[c['concept_id'] as String] = c;
    }
    for (final q in _list<Map<String, dynamic>>(_l01['quizzes'])) {
      _quizzes[q['quiz_id'] as String] = q;
    }
    for (final c in _concepts.values) {
      for (final q in _list<Map<String, dynamic>>(
        c['remedial_pop_questions'],
      )) {
        _quizzes[q['quiz_id'] as String] = q;
      }
    }
  }

  final Map<String, dynamic> _course = _json('course.json');
  final Map<String, dynamic> _l01 = _json('L01.json');
  final Map<String, dynamic> _graph = _json('concept_graph.json');
  final Map<String, dynamic> _index = _json('lecture_index.json');
  final Map<String, Map<String, dynamic>> _concepts = {};
  final Map<String, Map<String, dynamic>> _quizzes = {};

  // Switchable states.
  bool installed;
  bool offline = false;
  bool corrupt = false;

  /// Downloads emit one progress event and wait for [cancelDownloads].
  bool holdDownloads = false;
  ErrorKind? installFails;
  bool failOpenLecture = false;
  bool emptyReview = false;
  List<String> dueQuizIds = [];
  final Set<String> mediaCached = {};
  final Set<String> done = {};
  final Set<String> completedLectures = {};
  final Map<String, (PredictionStatus, String?, Confidence?)> gates = {};
  final Map<String, QuizVerdict> verdicts = {};
  final Map<String, int> attempts = {};
  final Map<String, ExerciseStatus> exercises = {};
  final Map<String, double> scrolls = {};
  final List<FakeOp> ops = [];
  final List<FakeGap> gaps = [];
  final List<QuestionView> questions = [];
  final List<NoteView> noteList = [];
  final Map<String, ConceptStatus> statuses = {};
  final List<String> calls = [];
  String? position;

  /// The resumed step opens with the core's re-entry line (R22.1).
  bool reentry = false;
  AppSettings appSettings = const AppSettings(
    theme: ThemeChoice.system,
    readingSize: 2,
    pace: Pace.withTeacher,
    providers: [],
    replyLimit: 40,
  );
  final _held = <StreamController<DownloadProgress>>[];

  List<Map<String, dynamic>> get segments => _list(_l01['segments']);

  void _check() {
    if (corrupt) {
      throw const StudioError(kind: ErrorKind.corruptState, message: 'corrupt');
    }
  }

  @override
  void dispose() {}

  /// Where the shell last said the learner is.
  int? utcOffsetMinutes;

  /// The steps whose hint was opened.
  final hints = <String>[];

  @override
  void setUtcOffset({required int utcOffsetMinutes}) =>
      this.utcOffsetMinutes = utcOffsetMinutes;

  @override
  Future<void> hintShown({
    required String seriesId,
    required String lectureId,
    required String segmentId,
  }) async => hints.add(segmentId);

  // 9b and 9c: set the fields to what a test needs; calls are kept in
  // [knowledgeCalls] as "name arguments".
  final List<String> knowledgeCalls = [];
  TodayKnowledge todayFacts = const TodayKnowledge(
    refresherFilled: false,
    waiting: 0,
  );
  LessonOpening opening = const LessonOpening(lines: []);
  RefresherBacklog backlog = const RefresherBacklog(
    waiting: [],
    doneLately: [],
  );
  final Map<String, RefresherRun> refresherRuns = {};
  BeliefLine? refresherClosing;
  ConceptCheckResult checkResult = const ConceptCheckResult(
    correct: true,
    correctIndex: 0,
    explanationMd: 'Because.',
  );
  final Map<String, StepPlan> stepPlans = {};
  BeliefLine? certaintyCheck;
  AnswerNote note = const AnswerNote(foldExplanation: false);
  List<SubjectFluency> subjects = [];
  BeliefLine? fluencyReply;
  BeliefLine? helpNote;
  HelpKind helpKind = HelpKind.shortBridge;
  BeliefLine? recapPlan;
  bool suggestionsOn = true;

  @override
  Future<TodayKnowledge> todayKnowledge({required String seriesId}) async =>
      todayFacts;

  /// Keeps a lesson's line in its conversation, once, as the core does.
  BeliefLine? _kept(String page, BeliefLine? line) {
    if (line == null || _threadOf(page).any((m) => m.textMd == line.text)) {
      return line;
    }
    (threads[page] ??= []).add(
      ThreadMessage(
        msgId: _named(null),
        at: _now.toIso8601String(),
        pageId: page,
        role: MessageRole.teacher,
        source: MessageSource.course,
        textMd: line.text,
        whyConceptId: line.conceptId,
        stopped: false,
      ),
    );
    return line;
  }

  @override
  Future<LessonOpening> lessonOpening({
    required String seriesId,
    required String lectureId,
    required String stepId,
  }) async {
    for (final line in opening.lines) {
      _kept(stepId, line);
    }
    _kept(stepId, opening.fluency);
    return opening;
  }

  @override
  Future<RefresherBacklog> refresherBacklog({required String seriesId}) async =>
      backlog;

  @override
  Future<RefresherRun> refresherRun({
    required String seriesId,
    required String refresherId,
  }) async =>
      refresherRuns[refresherId] ?? (throw StateError('no such refresher'));

  @override
  Future<BeliefLine?> finishRefresher({
    required String seriesId,
    required String refresherId,
  }) async {
    knowledgeCalls.add('finishRefresher $refresherId');
    return refresherClosing;
  }

  @override
  Future<void> respondRefresher({
    required String seriesId,
    required String refresherId,
    String? lectureId,
    required RefresherChoice choice,
  }) async =>
      knowledgeCalls.add('respondRefresher $refresherId ${choice.name}');

  @override
  Future<ConceptCheckResult> answerConceptCheck({
    required ConceptCheckAnswer answer,
  }) async {
    knowledgeCalls.add(
      'answerConceptCheck ${answer.quizId} ${answer.answerIndex}',
    );
    return checkResult;
  }

  @override
  Future<StepPlan> stepPlan({
    required String seriesId,
    required String lectureId,
    required String stepId,
  }) async {
    var plan = stepPlans[stepId] ?? const StepPlan(checkFirst: false);
    // The core names the check to try: the step's own, else the next, and
    // none from a prediction on.
    if (plan.checkFirst && plan.checkQuizId == null) {
      plan = StepPlan(
        line: plan.line,
        returnCheck: plan.returnCheck,
        checkFirst: true,
        checkQuizId: _firstCheck(stepId),
        oneMoreCheck: plan.oneMoreCheck,
        beforeThis: plan.beforeThis,
      );
    }
    _kept(stepId, plan.line);
    return plan;
  }

  String? _firstCheck(String stepId) {
    for (final s in segments.skipWhile((s) => s['segment_id'] != stepId)) {
      final step = _step(s, 1);
      if (step.prediction != null) return null;
      if (step.quizzes.isNotEmpty) return step.quizzes.first.quizId;
    }
    return null;
  }

  @override
  Future<BeliefLine?> beforeReveal({
    required String seriesId,
    required String lectureId,
    required String stepId,
    required String quizId,
    Confidence? confidence,
  }) async => _kept(stepId, certaintyCheck);

  @override
  Future<AnswerNote> answerNote({
    required String seriesId,
    required String lectureId,
    required String stepId,
    required String quizId,
    required bool triedFirst,
  }) async {
    _kept(stepId, note.line);
    return note;
  }

  @override
  Future<void> answerNudge({
    required String seriesId,
    String? lectureId,
    required NudgeKind kind,
    required NudgeReply reply,
  }) async => knowledgeCalls.add('answerNudge ${kind.name} ${reply.name}');

  @override
  Future<List<SubjectFluency>> fluencySubjects({
    required String seriesId,
  }) async => subjects;

  @override
  Future<BeliefLine?> declareFluency({
    required String seriesId,
    required String areaId,
    required FluencyLevel level,
    String? lectureId,
    String? stepId,
  }) async {
    knowledgeCalls.add('declareFluency $areaId ${level.name}');
    if (stepId != null) _kept(stepId, fluencyReply);
    return fluencyReply;
  }

  @override
  Future<void> skipFluency({
    required String seriesId,
    required String areaId,
  }) async => knowledgeCalls.add('skipFluency $areaId');

  @override
  Future<void> answerMismatch({
    required String seriesId,
    required String areaId,
    String? lectureId,
    required MismatchReply reply,
  }) async => knowledgeCalls.add('answerMismatch $areaId ${reply.name}');

  @override
  Future<HelpNote?> lostMeNote({
    required String seriesId,
    required String lectureId,
    required String stepId,
  }) async =>
      helpNote == null ? null : HelpNote(line: helpNote!, kind: helpKind);

  @override
  Future<BeliefLine?> recapNudge({
    required String seriesId,
    required String lectureId,
  }) async => recapPlan;

  @override
  Future<void> planReturn({
    required String seriesId,
    required String lectureId,
    required PlanWhen when,
  }) async => knowledgeCalls.add('planReturn ${when.name}');

  @override
  Future<bool> suggestions() async => suggestionsOn;

  @override
  Future<void> setSuggestions({required bool enabled}) async =>
      suggestionsOn = enabled;

  // 9d: Your topics and topic pages. Set the fields to what a test needs.
  bool isPaused = false;
  KnowledgeOverview overview = const KnowledgeOverview(
    paused: false,
    refreshers: 0,
    subjects: [],
    notStarted: [],
  );
  List<SearchHit> searchHits = [];
  final Map<String, TopicPage> topicPages = {};
  List<ConceptQuestion> topicQuestions = [];
  List<RecapSentence> recapAdded = [];

  TopicPage _page(String topicId) =>
      topicPages[topicId] ??
      TopicPage(
        topicId: topicId,
        title: topicId,
        areaTitle: '',
        courses: const [],
        labels: const [],
        stateWords: '',
        mixUp: false,
        whySummary: '',
        why: const [],
        blocks: const [],
        myNotes: const [],
        text: '---\nid: $topicId\n---\n',
      );

  @override
  Future<KnowledgeOverview> knowledgeOverview({
    required String seriesId,
  }) async => overview;

  @override
  Future<List<SearchHit>> searchKnowledge({
    required String seriesId,
    required String query,
  }) async {
    knowledgeCalls.add('searchKnowledge $query');
    return searchHits;
  }

  @override
  Future<TopicPage> topicPage({
    required String seriesId,
    required String topicId,
  }) async => _page(topicId);

  @override
  Future<TopicPage> saveTopicPage({
    required String seriesId,
    required String topicId,
    required String base,
    required String text,
  }) async {
    knowledgeCalls.add('saveTopicPage $topicId $text');
    return _page(topicId);
  }

  @override
  Future<TopicPage> removePageSentence({
    required String seriesId,
    required String topicId,
    required String section,
    required String text,
  }) async {
    knowledgeCalls.add('removePageSentence $topicId $text');
    return _page(topicId);
  }

  @override
  Future<void> deleteTopicPage({required String topicId}) async =>
      knowledgeCalls.add('deleteTopicPage $topicId');

  /// What an erasure takes out of the conversation.
  void Function()? onErase;

  @override
  Future<EraseOutcome> eraseTopic({required String topicId}) async {
    knowledgeCalls.add('eraseTopic $topicId');
    onErase?.call();
    return const EraseOutcome(notesLeft: 0);
  }

  @override
  Future<EraseOutcome> eraseKnowledge() async {
    knowledgeCalls.add('eraseKnowledge');
    onErase?.call();
    return const EraseOutcome(notesLeft: 0);
  }

  @override
  Future<void> startFreshOn({
    required String seriesId,
    required String topicId,
  }) async => knowledgeCalls.add('startFreshOn $topicId');

  @override
  Future<List<ConceptQuestion>> topicChecks({
    required String seriesId,
    required String topicId,
  }) async => topicQuestions;

  @override
  Future<List<RecapSentence>> recapSentences({
    required String seriesId,
    required String lectureId,
  }) async => recapAdded;

  @override
  Future<bool> paused() async => isPaused;

  @override
  Future<void> setPaused({required bool paused}) async {
    isPaused = paused;
    knowledgeCalls.add('setPaused $paused');
  }

  // 9e: what a model sees.
  TeacherSharing sharing = const TeacherSharing(
    needsChoice: false,
    choice: ShareChoice.notAsked,
  );
  LearnerPreview preview = const LearnerPreview(
    paused: false,
    workedOut: '',
    pagesAndNotes: '',
    pagesSent: false,
  );

  @override
  Future<TeacherSharing> teacherSharing() async => sharing;

  @override
  Future<void> setTeacherSharing({required bool share}) async {
    sharing = TeacherSharing(
      provider: sharing.provider,
      host: sharing.host,
      needsChoice: sharing.needsChoice,
      choice: share ? ShareChoice.yes : ShareChoice.no,
    );
    knowledgeCalls.add('setTeacherSharing $share');
  }

  @override
  Future<LearnerPreview> learnerPreview({
    required String seriesId,
    required String lectureId,
    required String pageId,
  }) async => preview;

  /// What `whyThis` and `topicBeliefs` give.
  List<TopicBelief> beliefs = [];

  @override
  Future<List<TopicBelief>> topicBeliefs() async => beliefs;

  @override
  Future<TopicBelief?> whyThis({
    required String seriesId,
    required String conceptId,
  }) async => beliefs.where((b) => b.topicId == conceptId).firstOrNull;

  // ------------------------------------------------------------ sync (R31)
  // Nothing goes anywhere: a test sets [syncState] and what the next calls answer.
  SyncStatus syncState = const SyncStatus(
    includeConversations: true,
    syncing: false,
  );
  SyncResult? syncAnswer;
  bool deviceSignIn = false;
  List<SyncRepository> syncRepos = const [
    SyncRepository(name: 'learner/my-learning', private: true),
    SyncRepository(name: 'learner/public-notes', private: false),
  ];
  List<SyncNotice> notices = [];

  SyncStatus _syncedTo(String? repository, {bool? conversations}) => SyncStatus(
    repository: repository,
    includeConversations: conversations ?? syncState.includeConversations,
    syncing: false,
    lastSuccessMs: repository == null ? null : _now.millisecondsSinceEpoch,
  );

  SyncResult _syncResult(SyncOutcome outcome) =>
      SyncResult(outcome: outcome, status: syncState, changed: false);

  @override
  SyncInfo syncInfo() => SyncInfo(
    deviceSignIn: deviceSignIn,
    newRepositoryUrl:
        'https://github.com/new?name=my-learning&visibility=private',
    tokenUrl: 'https://github.com/settings/personal-access-tokens/new',
    accessUrl: 'https://github.com/settings/tokens',
  );

  @override
  Future<SyncStatus> syncStatus() async => syncState;

  @override
  Future<List<SyncRepository>> syncRepositories({
    required String token,
  }) async => syncRepos;

  @override
  Future<SyncResult> syncSetup({
    required String repository,
    required String token,
    FirstSync? first,
    String? exportPath,
  }) async {
    calls.add('syncSetup $repository ${first?.name ?? ''}'.trim());
    final answer = syncAnswer;
    if (answer != null) return answer;
    syncState = _syncedTo(repository);
    return _syncResult(SyncOutcome.inStep);
  }

  @override
  Future<SyncResult> syncNow({required String token}) async {
    calls.add('syncNow');
    final answer = syncAnswer;
    if (answer != null) return answer;
    final repository = syncState.repository;
    if (repository == null) return _syncResult(SyncOutcome.notSetUp);
    syncState = _syncedTo(repository);
    return _syncResult(SyncOutcome.inStep);
  }

  // Files in step (R32.10). Set `syncFilesState` to what the screen is to show.
  SyncFiles syncFilesState = const SyncFiles(
    keepFiles: true,
    useMobileData: false,
    onMobileData: false,
    papers: [],
    toDownloadFiles: 0,
    toDownloadBytes: 0,
    toUploadFiles: 0,
    toUploadBytes: 0,
    storedBytes: 0,
    limitBytes: 4000000000,
    deviceBytes: 0,
    full: false,
    largeNotice: false,
  );
  FilesProgress? filesProgress;

  /// What `syncFilesNow` answers; in step when null.
  SyncResult? syncFilesAnswer;

  SyncFiles _files({
    bool? keep,
    bool? mobile,
    bool? onMobile,
    bool answered = false,
    bool? largeNotice,
  }) {
    final f = syncFilesState;
    return syncFilesState = SyncFiles(
      keepFiles: keep ?? f.keepFiles,
      useMobileData: mobile ?? f.useMobileData,
      onMobileData: onMobile ?? f.onMobileData,
      question: answered ? null : f.question,
      papers: f.papers,
      toDownloadFiles: f.toDownloadFiles,
      toDownloadBytes: f.toDownloadBytes,
      toUploadFiles: f.toUploadFiles,
      toUploadBytes: f.toUploadBytes,
      storedBytes: f.storedBytes,
      limitBytes: f.limitBytes,
      deviceBytes: f.deviceBytes,
      full: f.full,
      largeNotice: largeNotice ?? f.largeNotice,
    );
  }

  @override
  void syncSetConnection({required bool mobileData}) {
    calls.add('syncSetConnection $mobileData');
    _files(onMobile: mobileData);
  }

  @override
  Future<SyncFiles> syncFiles() async => syncFilesState;

  @override
  FilesProgress? syncFilesProgress() => filesProgress;

  /// What `syncPending` answers.
  SyncPending syncPendingState = const SyncPending(
    text: false,
    files: 0,
    question: false,
    onlyHere: 0,
    notHere: 0,
  );

  @override
  Future<SyncPending> syncPending() async => syncPendingState;

  @override
  Future<void> syncSetKeepFiles({required bool keep}) async {
    calls.add('syncSetKeepFiles $keep');
    _files(keep: keep, answered: true);
  }

  @override
  Future<void> syncSetFilesOnMobileData({required bool useMobileData}) async {
    calls.add('syncSetFilesOnMobileData $useMobileData');
    _files(mobile: useMobileData);
  }

  @override
  Future<void> syncAnswerFiles({required FilesChoice choice}) async {
    calls.add('syncAnswerFiles ${choice.name}');
    _files(
      keep: choice != FilesChoice.keepOnDevice,
      mobile: choice == FilesChoice.upload,
      answered: true,
    );
  }

  @override
  Future<void> syncFilesNoticeSeen() async {
    calls.add('syncFilesNoticeSeen');
    _files(largeNotice: false);
  }

  @override
  Future<SyncResult> syncFilesNow({
    required String token,
    required bool getNow,
  }) async {
    calls.add(getNow ? 'syncFilesNow getNow' : 'syncFilesNow');
    return syncFilesAnswer ?? _syncResult(SyncOutcome.inStep);
  }

  @override
  Future<void> syncStop() async {
    calls.add('syncStop');
    syncState = _syncedTo(null);
  }

  @override
  Future<void> syncSetIncludeConversations({required bool include}) async =>
      syncState = _syncedTo(syncState.repository, conversations: include);

  @override
  Future<List<SyncNotice>> syncNotices() async => notices;

  @override
  Future<void> syncNoticeSeen({required String id}) async =>
      notices = notices.where((n) => n.id != id).toList();

  @override
  Future<DeviceCode> syncDeviceCode() async => const DeviceCode(
    userCode: 'WXYZ-1234',
    verificationUrl: 'https://github.com/login/device',
    deviceCode: 'device',
    intervalSeconds: 5,
  );

  @override
  Future<String?> syncDeviceToken({required String deviceCode}) async =>
      'device-token';

  // Increment 2 contract members that the fake does not model yet.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');

  @override
  bool get isDisposed => false;

  // ------------------------------------------------------------ today, recap
  // Both are derived from the switchable state above. [todayAt] moves the fake
  // to each stage; [todayFails] makes `today` throw.

  bool todayFails = false;

  /// The end of L01 was reached with steps still open (`TodayView.next`).
  bool reachedEnd = false;
  bool remedialNote = false;

  void todayAt(TodayStage stage) {
    done.clear();
    completedLectures.clear();
    position = null;
    switch (stage) {
      case TodayStage.firstRun:
        break;
      case TodayStage.midLesson:
        done.addAll([for (var i = 1; i <= 8; i++) 'L01.S0$i']);
        position = 'L01.S09';
      case TodayStage.betweenLessons:
        completedLectures.add('L01');
      case TodayStage.complete:
        completedLectures.addAll([
          for (var i = 1; i <= 24; i++) 'L${'$i'.padLeft(2, '0')}',
        ]);
    }
  }

  TodayStage get _stage {
    if (completedLectures.length >= 24) return TodayStage.complete;
    if (_resume().started) return TodayStage.midLesson;
    return completedLectures.isEmpty
        ? TodayStage.firstRun
        : TodayStage.betweenLessons;
  }

  @override
  Future<TodayView> today({required String seriesId}) async {
    _check();
    if (todayFails) {
      throw const StudioError(kind: ErrorKind.io, message: 'today');
    }
    final stage = _stage;
    final complete = stage == TodayStage.complete;
    final resume = complete ? null : _resume();
    final lesson = resume == null ? null : _row(resume.lectureId);
    final due = dueQuizIds.length;
    final gap = (await reviewOverview(seriesId: seriesId))
        .suggested
        .firstOrNull;
    final concept = gap?.classification.concept.title;
    final gapMin = gap?.minutesLeft.round();
    final waiting = [
      if (due > 0 && concept != null)
        'Two things are waiting: $due questions are due (about $due min), and '
            'your review of $concept is still open ($gapMin min).'
      else if (due > 0)
        '$due questions are due (about $due min).'
      else if (concept != null)
        'Your review of $concept is still open ($gapMin min).',
    ];
    final left = resume?.minutesLeft.round();
    final greeting = switch (stage) {
      TodayStage.firstRun => [
        'This course is 24 lessons of about two hours each. I lead; you '
            'predict, read, check and build. We start with L01: '
            '${lesson!.shortTitle}.',
        ...waiting,
      ],
      TodayStage.midLesson => [
        'Welcome back. You stopped at step ${resume!.stepNumber} of '
            '${resume.stepCount} in ${resume.lectureId}, on '
            '"${resume.lectureId == 'L01' ? segments[resume.stepNumber - 1]['title'] : lesson!.shortTitle}".',
        ...waiting,
        waiting.isEmpty
            ? '$left minutes of this lesson remain.'
            : 'After that, $left minutes of this lesson remain.',
      ],
      TodayStage.betweenLessons => [
        'You finished L${'${lesson!.number - 1}'.padLeft(2, '0')}. Next is '
            '${lesson.lectureId}: ${lesson.shortTitle}.',
        ...waiting,
      ],
      TodayStage.complete => [
        'You have finished the course. Reviews will keep what you learned.',
        ...waiting,
      ],
    };
    return TodayView(
      seriesId: seriesId,
      courseTitle: _course['title'] as String,
      stage: stage,
      greeting: [
        ...greeting,
        if (remedialNote) "We're taking it slower while a deep gap is open.",
      ],
      lesson: lesson,
      resume: resume,
      dueCount: due,
      dueMin: due.toDouble(),
      next: reachedEnd ? _row('L02') : null,
      leftOpen: reachedEnd ? _leftOpen('L01') : null,
      topGap: gap,
    );
  }

  /// R25.5: what is left, by kind.
  OpenSteps? _leftOpen(String lecture) {
    final left = [
      for (final s in _spine(lecture))
        if (!s.done && s.kind != StepKind.break_ && s.kind != StepKind.recap) s,
    ];
    if (left.isEmpty) return null;
    final checks = left.where((s) => s.kind == StepKind.quiz);
    final labs = left.where((s) => s.kind == StepKind.exercise).length;
    return OpenSteps(
      checks: checks.length,
      checkMin: checks.fold(0, (a, s) => a + s.durationMin),
      firstCheckSegmentId: checks.firstOrNull?.segmentId,
      labs: labs,
      otherSteps: left.length - checks.length - labs,
    );
  }

  @override
  Future<RecapFacts> recapFacts({
    required String seriesId,
    required String lectureId,
  }) async {
    _check();
    final first = verdicts.entries.where(
      (v) => v.key.startsWith(lectureId) && v.value.correct,
    );
    final checked = verdicts.keys.where((k) => k.startsWith(lectureId)).length;
    final opened = gaps.length;
    final closed = gaps.where((g) => g.resolvedAt != null).length;
    final spine = _spine(lectureId);
    return RecapFacts(
      sentences: [
        'You worked through ${spine.where((s) => s.done).length} of '
            '${spine.length} steps and got ${first.length} of $checked checks '
            'right on the first try.',
        if (opened > 0 || closed > 0) '$opened gap opened, $closed closed.',
        if (dueQuizIds.isNotEmpty)
          '${dueQuizIds.length} reviews are scheduled; the first is due '
              'tomorrow.',
      ],
      handoffMd: (_l01['feeds_into'] as Map?)?['handoff_md'] as String?,
      leftOpen: _leftOpen(lectureId),
    );
  }

  // ------------------------------------------------------------ library

  @override
  Future<List<LibraryCourse>> library_() async {
    final catalog =
        jsonDecode(File('assets/catalog.json').readAsStringSync()) as Map;
    return [
      for (final c in _list<Map<String, dynamic>>(catalog['courses']))
        LibraryCourse(
          seriesId: c['series_id'] as String,
          title: c['title'] as String,
          subtitle: c['subtitle'] as String? ?? '',
          excerpt: c['excerpt'] as String? ?? '',
          level: c['level'] as String? ?? '',
          lectureCount: (c['lecture_count'] as num? ?? 0).toInt(),
          estimatedHours: _d(c['estimated_hours']),
          highlights: _list<String>(c['highlights']),
          availability: c['series_id'] == seriesId && installed
              ? Availability.installed
              : c['status'] == 'available'
              ? Availability.available
              : Availability.inDevelopment,
          lecturesCompleted: completedLectures.length,
          updateAvailable: false,
        ),
    ];
  }

  Stream<DownloadProgress> _download(
    int files,
    int bytes,
    void Function() finish, {
    ErrorKind? fail,
  }) {
    DownloadProgress at(int n, bool end) => DownloadProgress(
      filesDone: n,
      filesTotal: files,
      bytesDone: BigInt.from(bytes * n ~/ files),
      bytesTotal: BigInt.from(bytes),
      done: end,
    );
    final controller = StreamController<DownloadProgress>();
    final error = fail ?? (offline ? ErrorKind.offline : null);
    controller.onListen = () {
      if (error != null) {
        controller
          ..addError(StudioError(kind: error, message: error.name))
          ..close();
      } else if (holdDownloads) {
        controller.add(at(files ~/ 2, false));
        _held.add(controller);
      } else {
        finish();
        controller
          ..add(at(files, true))
          ..close();
      }
    };
    return controller.stream;
  }

  @override
  Stream<DownloadProgress> installCourse({required String seriesId}) =>
      _download(27, 2400000, () => installed = true, fail: installFails);

  List<Map<String, dynamic>> get _media => _list(_l01['media']);

  @override
  Stream<DownloadProgress> downloadMedia({
    required String seriesId,
    String? lectureId,
  }) => _download(5, 7400000, () {
    mediaCached.addAll(_media.map((m) => m['media_id'] as String));
  });

  @override
  Stream<DownloadProgress> downloadStepMedia({
    required String seriesId,
    required String lectureId,
    required String mediaId,
  }) {
    calls.add('downloadStepMedia $mediaId');
    return _download(1, 843505, () => mediaCached.add(mediaId));
  }

  @override
  Future<void> cancelDownloads({required String seriesId}) async {
    for (final c in _held) {
      c.addError(
        const StudioError(kind: ErrorKind.cancelled, message: 'cancelled'),
      );
      unawaited(c.close());
    }
    _held.clear();
  }

  @override
  Future<void> removeMedia({required String seriesId}) async =>
      mediaCached.clear();

  @override
  Future<void> removeCourse({required String seriesId}) async {
    installed = false;
    mediaCached.clear();
  }

  @override
  Future<List<CourseStorage>> storage() async => [
    if (installed)
      CourseStorage(
        seriesId: seriesId,
        title: _course['title'] as String,
        textBytes: BigInt.from(2400000),
        mediaBytesCached: BigInt.from(mediaCached.isEmpty ? 0 : 7400000),
        mediaBytesTotal: BigInt.from(51000000),
      ),
  ];

  // ------------------------------------------------------------ course

  List<SpineStep> _spine(String id) {
    if (id == 'L01') {
      return [
        for (final s in segments)
          SpineStep(
            segmentId: s['segment_id'] as String,
            kind: _kind(s['kind'] as String),
            durationMin: _d(s['duration_min']),
            done:
                completedLectures.contains(id) ||
                done.contains(s['segment_id']),
          ),
      ];
    }
    final steps = _list<List<dynamic>>((_index[id] as Map)['steps']);
    return [
      for (var i = 0; i < steps.length; i++)
        SpineStep(
          segmentId: '$id.S${'${i + 1}'.padLeft(2, '0')}',
          kind: _kind(steps[i][0] as String),
          durationMin: _d(steps[i][1]),
          done: completedLectures.contains(id),
        ),
    ];
  }

  StepKind _kind(String k) =>
      k == 'break' ? StepKind.break_ : StepKind.values.byName(k);

  LectureStatus _status(String id) {
    if (completedLectures.contains(id)) return LectureStatus.completed;
    if (id == 'L01' && (done.isNotEmpty || position != null)) {
      return LectureStatus.inProgress;
    }
    return LectureStatus.notStarted;
  }

  /// `added_min` is what is still to do: finished reviews drop out of it.
  double _added(String id) => ops
      .where((o) => o.lecture == id && o.status == OpStatus.active)
      .fold(0.0, (a, o) => a + o.est);

  LectureRow _row(String id) {
    final entry = _index[id] as Map;
    return LectureRow(
      lectureId: id,
      number: int.parse(id.substring(1)),
      shortTitle: entry['short_title'] as String,
      durationMin: _d(entry['duration_min']),
      status: _status(id),
      addedMin: _added(id),
      mediaCached: id == 'L01' && mediaCached.length >= 4,
      spine: _spine(id),
    );
  }

  ResumePoint _resume() {
    final id = [
      'L01',
      'L02',
      'L03',
    ].firstWhere((l) => !completedLectures.contains(l), orElse: () => 'L04');
    final spine = _spine(id);
    var at = position != null && position!.startsWith(id)
        ? spine.indexWhere((s) => s.segmentId == position)
        : spine.indexWhere((s) => !s.done);
    if (at < 0) at = 0;
    return ResumePoint(
      lectureId: id,
      lectureShortTitle: (_index[id] as Map)['short_title'] as String,
      segmentId: spine[at].segmentId,
      stepNumber: at + 1,
      stepCount: spine.length,
      minutesLeft: spine.skip(at).fold(0.0, (a, s) => a + s.durationMin),
      started: _status(id) != LectureStatus.notStarted,
    );
  }

  @override
  Future<CourseOverview> courseOverview({required String seriesId}) async {
    _check();
    return CourseOverview(
      seriesId: seriesId,
      title: _course['title'] as String,
      subtitle: _course['subtitle'] as String,
      gitUrl: 'https://github.com/learning-studio-app/course-llm-research-engineer.git',
      commit: 'de1856cbb4aade8bed2b589ece027c7602caa27a',
      lecturesCompleted: completedLectures.length,
      lecturesTotal: 24,
      hoursDone: completedLectures.length * 2,
      coreHours: 48,
      resume: _resume(),
      remedialPace: gaps.any(
        (g) => !g.dismissed && g.classification.severity == Severity.severe,
      ),
      reviewBadge: dueQuizIds.length + gaps.where((g) => !g.dismissed).length,
      phases: [
        for (final p in _list<Map<String, dynamic>>(_course['phases']))
          PhaseView(
            phaseId: p['phase_id'] as String,
            title: p['title'] as String,
            summary: p['summary'] as String,
            lectures: [
              for (final id in _list<String>(p['lecture_ids'])) _row(id),
            ],
          ),
      ],
    );
  }

  List<ResourceView> _resources(Iterable<Map<String, dynamic>> list) => [
    for (final r in list)
      ResourceView(
        title: r['title'] as String,
        kind: r['kind'] as String? ?? 'doc',
        authors: r['authors'] as String?,
        year: r['year'] as int?,
        url: r['url'] as String?,
        paper: _paperRef(r),
      ),
  ];

  /// Which paper a course resource has been saved as.
  final Map<String, String> savedResources = {};

  /// `Some` for a row that passes the paper test (R29.4), as the core says.
  PaperRef? _paperRef(Map<String, dynamic> r, {String? section}) {
    final links = [r['url'], r['pdf_url']].whereType<String>();
    final passes =
        r['kind'] == 'paper' ||
        r['arxiv_id'] != null ||
        links.any(
          (u) =>
              u.contains('arxiv.org/') ||
              u.split('?').first.toLowerCase().endsWith('.pdf'),
        );
    if (!passes) return null;
    return PaperRef(
      resourceId: r['resource_id'] as String?,
      title: r['title'] as String,
      url: links.firstOrNull,
      section: section,
      savedPaperId: savedResources[r['resource_id']],
    );
  }

  ConceptRef _ref(String id) => ConceptRef(
    conceptId: id,
    title: _concepts[id]?['title'] as String? ?? id,
  );

  @override
  Future<LectureDetail> lectureDetail({
    required String seriesId,
    required String lectureId,
  }) async {
    _check();
    final resume = _resume();
    final builds = _l01['builds_on'] as Map;
    return LectureDetail(
      row: _row(lectureId),
      title: _l01['title'] as String,
      summary: _l01['summary'] as String,
      objectives: _objectives,
      buildsOnMath: builds['math'] as String?,
      buildsOnMentalModel: builds['mental_model'] as String?,
      teaches: [for (final id in _list<String>(_l01['teaches'])) _ref(id)],
      resources: _resources(_list<Map<String, dynamic>>(_l01['resources'])),
      mediaBytes: BigInt.from(7400000),
      mediaBytesCached: BigInt.from(mediaCached.length >= 4 ? 7400000 : 0),
      resumeSegmentId: resume.segmentId,
      resumeStepNumber: resume.stepNumber,
      questions: questions.reversed.toList(),
      notes: noteList,
    );
  }

  List<Objective> get _objectives => [
    for (final o in _list<Map<String, dynamic>>(_l01['objectives']))
      Objective(
        objectiveId: o['objective_id'] as String,
        text: o['text'] as String,
      ),
  ];

  // ------------------------------------------------------------ player

  QuizView _quiz(String id, [String? opId]) {
    final q = _quizzes[id]!;
    return QuizView(
      quizId: id,
      opId: opId,
      prompt: q['prompt'] as String,
      choices: _list<String>(q['choices']),
      attempts: attempts[id] ?? 0,
      last: verdicts[id],
    );
  }

  String? _mediaPath(Map<String, dynamic> m) {
    final real = File('$_courseDir/media/${m['file']}');
    return real.existsSync() ? real.path : 'test/fixtures/missing.png';
  }

  MediaView _mediaView(Map<String, dynamic> m, Map<String, dynamic> content) {
    final id = m['media_id'] as String;
    final youtube = m['kind'] == 'youtube';
    return MediaView(
      mediaId: id,
      title: m['title'] as String? ?? '',
      alt: m['alt'] as String? ?? '',
      transcriptMd: m['transcript_md'] as String?,
      durationS: m['duration_s'] == null ? null : _d(m['duration_s']),
      chapters: [
        for (final c in _list<Map<String, dynamic>>(m['chapters']))
          Chapter(tS: _d(c['t_s']), title: c['title'] as String),
      ],
      bytes: BigInt.from((m['bytes'] as num? ?? 0).toInt()),
      localPath: youtube || !mediaCached.contains(id) ? null : _mediaPath(m),
      clip: youtube
          ? ClipView(
              url:
                  'https://www.youtube.com/watch?v=${m['youtube_id']}'
                  '&t=${_d(content['start_s']).round()}s',
              credit: 'Percy Liang · Stanford Online',
              startS: _d(content['start_s']),
              endS: content['end_s'] == null ? null : _d(content['end_s']),
            )
          : null,
    );
  }

  StepView _step(Map<String, dynamic> s, int number) {
    final content = s['content'] as Map<String, dynamic>;
    final id = s['segment_id'] as String;
    final kind = _kind(s['kind'] as String);
    final mediaId = content['media_id'] as String?;
    final media = mediaId == null
        ? null
        : _media.firstWhere((m) => m['media_id'] == mediaId);
    final prediction = s['prediction'] as Map<String, dynamic>?;
    final gate = gates[id];
    final exerciseId = content['exercise_id'] as String?;
    final sources = _list<Map<String, dynamic>>(_l01['resources']).where(
      (r) =>
          r['resource_id'] == content['resource_id'] ||
          _list<String>(content['resource_ids']).contains(r['resource_id']),
    );
    return StepView(
      opening: switch (_opening(s, kind)) {
        final line when reentry && s['segment_id'] == position => TeacherLine(
          textMd:
              'Picking up at step ${segments.indexOf(s) + 1} of '
              '${segments.length}: ${s['title']}. ${line?.textMd ?? ''}',
          includesBody: line?.includesBody ?? false,
        ),
        final line => line,
      },
      replyCount: _threadOf(id).length,
      segmentId: id,
      number: number,
      kind: kind,
      title: s['title'] as String,
      startMin: _d(s['start_min']),
      durationMin: _d(s['duration_min']),
      objectiveId: _list<String>(s['objective_ids']).firstOrNull,
      done: done.contains(id),
      bodyMd:
          (content['body_md'] ??
                  content['notes_md'] ??
                  content['excerpt_md'] ??
                  '')
              as String,
      attribution: content['attribution'] as String?,
      paperSection: content['section'] as String?,
      paper: kind == StepKind.paper
          ? _list<Map<String, dynamic>>(_l01['resources'])
                .where((r) => r['resource_id'] == content['resource_id'])
                .map(
                  (r) => _paperRef(r, section: content['section'] as String?),
                )
                .firstOrNull
          : null,
      sources: _resources(sources),
      media: media == null ? null : _mediaView(media, content),
      prediction: prediction == null
          ? null
          : PredictionView(
              promptMd: prediction['prompt_md'] as String,
              hintMd: prediction['hint_md'] as String?,
              status: gate?.$1 ?? PredictionStatus.open,
              text: gate?.$2,
              confidence: gate?.$3,
              keyIdeaMd: gate == null
                  ? null
                  : prediction['expected_key_idea_md'] as String,
              selfRating: ratings[id],
            ),
      quizzes: [for (final q in _list<String>(content['quiz_ids'])) _quiz(q)],
      exercise: exerciseId == null ? null : _exercise(exerciseId),
      concepts: [for (final c in _list<String>(s['concept_ids'])) _ref(c)],
      noteCount: noteList.where((n) => n.segmentId == id).length,
      figures: stepFigures[id] ?? const [],
    );
  }

  ExerciseView _exercise(String id) {
    final e = _list<Map<String, dynamic>>(_l01['exercises'])
        .firstWhere((e) => e['exercise_id'] == id);
    const url =
        'https://github.com/learning-studio-app/course-llm-research-engineer.git';
    const repo = 'course-llm-research-engineer';
    final command = e['test_command'] as String;
    final cwd = e['test_command_cwd'] as String;
    List<String> lines(String test) => [
      'git clone $url',
      'git -C $repo checkout de1856cbb4aade8bed2b589ece027c7602caa27a',
      'cd $repo/$cwd',
      test,
    ];
    return ExerciseView(
      exerciseId: id,
      difficulty: e['difficulty'] as String,
      estMin: _d(e['est_min']),
      homeworkMin: _d(e['homework_min']),
      briefMd: e['brief_md'] as String,
      doneWhenMd: e['done_when_md'] as String,
      hintsMd: e['hints_md'] as String?,
      functions: _list<String>(e['functions']),
      starterFile: e['starter_file'] as String?,
      testFile: e['test_file'] as String?,
      commandsPosix: lines(command),
      commandsPowershell: lines(
        command.replaceFirst('LAB_STARTER=1 ', r'$env:LAB_STARTER="1"; '),
      ),
      status: exercises[id] ?? ExerciseStatus.notStarted,
    );
  }

  ReviewStop _stop(String lecture, String? after, List<FakeOp> list) {
    final number = after == null ? 0 : int.parse(after.split('.S').last);
    final live = list.where((o) => o.status != OpStatus.dismissed).toList();
    final stopId = after == null ? 'start' : 'after:$after';
    return ReviewStop(
      opening: _stopOpening(live),
      replyCount: _threadOf(stopId).length,
      stopId: stopId,
      place: after == null ? StopPlace.start : StopPlace.afterStep,
      afterStepNumber: number,
      estMin: live.fold(0.0, (a, o) => a + o.est),
      complete: live.every((o) => o.status == OpStatus.completed),
      items: [
        for (final o in live)
          OpView(
            opId: o.opId,
            kind: o.kind,
            status: o.status,
            title: o.title,
            bodyMd: o.body,
            estMin: o.est,
            concept: o.conceptId == null ? null : _ref(o.conceptId!),
            resources: o.kind == OpKind.bridge
                ? _resources(
                    _list<Map<String, dynamic>>(
                      _concepts[o.conceptId]?['remedial_resources'],
                    ),
                  )
                : const [],
            quizzes: [for (final q in o.quizzes) _quiz(q, o.opId)],
            diagnostic: false,
            gapId: o.gapId,
            questionText: o.question,
            questionLectureId: 'L01',
            taughtIn: o.taughtIn,
          ),
      ],
    );
  }

  @override
  Future<LectureView> lectureView({
    required String seriesId,
    required String lectureId,
  }) async {
    _check();
    if (failOpenLecture || lectureId != 'L01') {
      throw const StudioError(kind: ErrorKind.invalid, message: 'unreadable');
    }
    final mine = ops.where(
      (o) => o.lecture == lectureId && o.status != OpStatus.dismissed,
    );
    final items = <TimelineItem>[];
    final start = mine.where((o) => o.after == null).toList();
    if (start.isNotEmpty) {
      items.add(TimelineItem.stop(_stop(lectureId, null, start)));
    }
    for (var i = 0; i < segments.length; i++) {
      final step = _step(segments[i], i + 1);
      items.add(TimelineItem.step(step));
      final after = mine.where((o) => o.after == step.segmentId).toList();
      if (after.isNotEmpty) {
        items.add(TimelineItem.stop(_stop(lectureId, step.segmentId, after)));
      }
    }
    var resume = items.indexWhere(
      (i) => i is TimelineItem_Step && i.field0.segmentId == position,
    );
    if (resume < 0) resume = 0;
    return LectureView(
      seriesId: seriesId,
      lectureId: lectureId,
      number: 1,
      title: _l01['title'] as String,
      shortTitle: _l01['short_title'] as String,
      durationMin: 120,
      status: _status(lectureId),
      addedMin: _added(lectureId),
      pendingReviewMin: ops
          .where((o) => o.lecture == lectureId && o.status == OpStatus.active)
          .fold(0.0, (a, o) => a + o.est),
      objectives: _objectives,
      items: items,
      resumeIndex: resume,
      nextLectureId: 'L02',
    );
  }

  @override
  Future<void> setPosition({
    required String seriesId,
    required String lectureId,
    required String segmentId,
    String? mediaId,
    double? mediaTimeS,
  }) async => position = segmentId;

  @override
  Future<double> scrollOffset({
    required String seriesId,
    required String itemId,
  }) async => scrolls[itemId] ?? 0;

  @override
  Future<void> setScrollOffset({
    required String seriesId,
    required String itemId,
    required double offset,
  }) async => scrolls[itemId] = offset;

  @override
  Future<void> setStepDone({
    required String seriesId,
    required String lectureId,
    required String segmentId,
    required bool done,
  }) async => done ? this.done.add(segmentId) : this.done.remove(segmentId);

  @override
  Future<PredictionView> resolvePrediction({
    required String seriesId,
    required String lectureId,
    required String segmentId,
    String? text,
    Confidence? confidence,
  }) async {
    gates[segmentId] = (
      text == null ? PredictionStatus.skipped : PredictionStatus.committed,
      text,
      confidence,
    );
    final s = segments.firstWhere((s) => s['segment_id'] == segmentId);
    return _step(s, 1).prediction!;
  }

  QuizResult _grade(String quizId, int answer, Confidence? confidence) {
    final q = _quizzes[quizId]!;
    final correct = answer == q['answer_index'];
    attempts[quizId] = (attempts[quizId] ?? 0) + 1;
    final verdict = QuizVerdict(
      correct: correct,
      answerIndex: answer,
      correctIndex: q['answer_index'] as int,
      explanation: q['explanation'] as String,
      highConfidenceMiss: !correct && confidence == Confidence.high,
    );
    verdicts[quizId] = verdict;
    for (final op in ops) {
      if (op.quizzes.contains(quizId) &&
          op.quizzes.every(verdicts.containsKey)) {
        op.status = OpStatus.completed;
      }
    }
    return QuizResult(
      verdict: verdict,
      closedGaps: const [],
      openedGaps: const [],
      nextDueAt: _now.add(const Duration(days: 4)).toIso8601String(),
      concept: _ref(
        _list<String>(q['concept_ids']).firstOrNull ?? 'math.jacobian',
      ),
    );
  }

  @override
  Future<QuizResult> answerQuiz({
    required String seriesId,
    required String lectureId,
    required String quizId,
    String? opId,
    required int answerIndex,
    Confidence? confidence,
    String? reasoning,
  }) async => _grade(quizId, answerIndex, confidence);

  @override
  Future<void> setExerciseStatus({
    required String seriesId,
    required String lectureId,
    required String exerciseId,
    required ExerciseStatus status,
  }) async => exercises[exerciseId] = status;

  // ------------------------------------------------------------ ask

  Classification _classify(
    String concept,
    Severity severity,
    Relation relation, {
    String? taughtIn,
  }) => Classification(
    concept: _ref(concept),
    probe: Probe.definitional,
    relation: relation,
    severity: severity,
    depth: 1,
    probeWeight: 1,
    masteryBefore: .3,
    gapScore: .7,
    taughtIn: taughtIn,
  );

  AddedOp _addedOp(FakeOp o) => AddedOp(
    opId: o.opId,
    kind: o.kind,
    lectureId: o.lecture,
    estMin: o.est,
    overflow: false,
    diagnostic: false,
  );

  final Map<String, AskResult> _asked = {};

  @override
  Future<AskResult> ask({required AskRequest request}) async {
    final previous = _asked[request.requestId];
    if (previous != null) return previous;
    final text = request.questionText.toLowerCase();
    final qid = 'Q-${questions.length + 1}';
    Classification? c;
    final added = <FakeOp>[];
    var inPlace = false;
    String? stop;
    if (text.contains('jacobian')) {
      c = _classify('math.jacobian', Severity.moderate, Relation.reviewed);
      inPlace = gaps.any((g) => g.classification.concept == c!.concept);
      if (!inPlace) {
        final gap = 'G-${gaps.length + 1}';
        final after = request.segmentId;
        final title = c.concept.title;
        FakeOp op(
          String id,
          OpKind kind,
          String lecture,
          String? at,
          String name,
          double est, {
          String body = '',
          List<String> quizzes = const [],
        }) => FakeOp(
          '$gap-$id',
          kind,
          lecture,
          at,
          title: name,
          est: est,
          body: body,
          quizzes: quizzes,
          conceptId: 'math.jacobian',
          gapId: gap,
          question: request.questionText,
        );
        final bridge =
            _concepts['math.jacobian']!['remedial_bridge_summary'] as String;
        added.addAll([
          op(
            'b',
            OpKind.bridge,
            'L01',
            after,
            'Bridge: $title',
            4,
            body: bridge,
          ),
          op(
            'c1',
            OpKind.check,
            'L01',
            after,
            'Check',
            1,
            quizzes: ['math.jacobian.RQ1'],
          ),
          op(
            'c2',
            OpKind.check,
            'L01',
            after,
            'Check',
            1,
            quizzes: ['math.jacobian.RQ2'],
          ),
          op('w', OpKind.warmup, 'L04', null, 'Warm-up: $title', 3),
        ]);
        ops.addAll(added);
        gaps.add(
          FakeGap(
            gap,
            c,
            QuestionView(
              questionId: qid,
              askedAt: _now.toIso8601String(),
              lectureId: request.lectureId,
              segmentId: after,
              stepNumber: after == null
                  ? null
                  : int.parse(after.split('.S').last),
              questionText: request.questionText,
              classification: c,
            ),
          ),
        );
        statuses['math.jacobian'] = ConceptStatus.gapOpen;
        stop = 'after:$after';
      }
    } else if (text.contains('shard_map')) {
      c = _classify(
        'dist.gspmd_shard_map',
        Severity.stretch,
        Relation.future,
        taughtIn: 'L14',
      );
      added.add(
        FakeOp(
          'S-1',
          OpKind.stretch,
          'L01',
          request.segmentId,
          title: 'Preview: shard_map',
          est: 2,
          body: 'Explicit per-device programs.',
          taughtIn: 'L14',
        ),
      );
      ops.addAll(added);
    } else if (text.contains('vjp')) {
      c = _classify(
        'autodiff.vjp_reverse_mode',
        Severity.onLevel,
        Relation.taught,
      );
    }
    questions.add(
      QuestionView(
        questionId: qid,
        askedAt: _now.toIso8601String(),
        lectureId: request.lectureId,
        segmentId: request.segmentId,
        stepNumber: request.segmentId == null
            ? null
            : int.parse(request.segmentId!.split('.S').last),
        questionText: request.questionText,
        classification: c,
      ),
    );
    final result = AskResult(
      questionId: qid,
      alsoNamed: [
        if (text.contains('chain rule'))
          _classify(
            'math.chain_rule',
            Severity.onLevel,
            Relation.taught,
          ).concept,
      ],
      classification: c,
      lowConfidence: false,
      shortExplanationMd: c == null
          ? null
          : _concepts[c.concept.conceptId]?['remedial_bridge_summary']
                as String?,
      added: [for (final o in added) _addedOp(o)],
      alreadyInPlace: inPlace,
      stopId: stop,
    );
    if (appSettings.activeProvider != null) _forModel.add(qid);
    _pageOf[qid] = request.pageId ?? request.segmentId ?? '';
    _say(
      _pageOf[qid]!,
      MessageRole.learner,
      request.questionText,
      question: qid,
    );
    _say(_pageOf[qid]!, MessageRole.teacher, '', result: result);
    return _asked[request.requestId] = result;
  }

  @override
  Future<void> completeOp({
    required String seriesId,
    required String lectureId,
    required String opId,
  }) async => ops.firstWhere((o) => o.opId == opId).status = OpStatus.completed;

  @override
  Future<void> dismissOps({
    required String seriesId,
    required String lectureId,
    required List<String> opIds,
  }) async {
    for (final o in ops) {
      if (opIds.contains(o.opId)) o.status = OpStatus.dismissed;
    }
  }

  @override
  Future<void> restoreOp({
    required String seriesId,
    required String lectureId,
    required String opId,
  }) async => ops.firstWhere((o) => o.opId == opId).status = OpStatus.active;

  // ==========================================================================
  // Conversation, lost-me, predictions and teacher lines (increment 2, dev C).
  // ==========================================================================

  /// Threads by page id, oldest first. They outlive the app, like the core's.
  final Map<String, List<ThreadMessage>> threads = {};
  final Map<String, SelfRating> ratings = {};
  final Map<String, String> _pageOf = {};
  int _messages = 0;

  /// The question each stored message belongs to, as the core records it.
  final Map<String, String> _questionOf = {};

  /// Questions asked while a model was set up to answer them.
  final Set<String> _forModel = {};

  /// The core's `retry_question_id`: a learner's message no model answered.
  ThreadMessage _asStored(ThreadMessage m, List<ThreadMessage> all) {
    final question = _questionOf[m.msgId];
    if (question == null ||
        !_forModel.contains(question) ||
        m.role != MessageRole.learner ||
        all.any((n) => n.model != null && _questionOf[n.msgId] == question)) {
      return m;
    }
    return ThreadMessage(
      msgId: m.msgId,
      at: m.at,
      pageId: m.pageId,
      role: m.role,
      source: m.source,
      textMd: m.textMd,
      stopped: false,
      retryQuestionId: question,
    );
  }

  List<ThreadMessage> _threadOf(String page) => threads[page] ?? const [];

  /// The order of the core's one file for the lesson: as stored, with a reply
  /// put under what it answers.
  final List<String> _order = [];

  List<ThreadMessage> _inOrder() {
    final byId = {
      for (final t in threads.values)
        for (final m in t) m.msgId: m,
    };
    _order.removeWhere((id) => !byId.containsKey(id));
    final known = _order.toSet();
    int number(String id) =>
        int.tryParse(id.replaceAll(RegExp(r'\D'), '')) ?? 0;
    final fresh = [
      for (final t in threads.values)
        for (final (i, m) in t.indexed)
          if (!known.contains(m.msgId)) (t, i, m.msgId),
    ]..sort((a, b) => number(a.$3).compareTo(number(b.$3)));
    for (final (thread, i, id) in fresh) {
      final under =
          i > 0 && thread.skip(i + 1).any((m) => known.contains(m.msgId))
          ? _order.indexOf(thread[i - 1].msgId)
          : -1;
      under < 0 ? _order.add(id) : _order.insert(under + 1, id);
      known.add(id);
    }
    return [for (final id in _order) _view(byId[id]!, byId.values)];
  }

  /// What the core fills into a stored message as it is read: its cards, with
  /// their state now.
  ThreadMessage _view(ThreadMessage m, Iterable<ThreadMessage> all) {
    final stored = _asStored(m, _threadOf(m.pageId));
    final check = m.check;
    final link = m.stepLink;
    final result = m.askResult;
    bool has<T extends Card>() => m.cards.any((c) => c is T);
    return ThreadMessage(
      msgId: m.msgId,
      at: m.at,
      pageId: m.pageId,
      role: m.role,
      source: m.source,
      textMd: m.textMd,
      askResult: result,
      planUpdated: m.planUpdated,
      check: check,
      stepLink: link,
      model: m.model,
      stopped: m.stopped,
      retryQuestionId: stored.retryQuestionId,
      suggestions: m.suggestions,
      cards: [
        if (result != null &&
            m.role == MessageRole.teacher &&
            !has<Card_Result>())
          Card.result(result: result, planUpdated: m.planUpdated),
        ...m.cards,
        if (check != null && !has<Card_Check>())
          Card.check(quiz: _quiz(check.quizId), segmentId: m.pageId),
        if (link != null && !has<Card_StepLink>()) _linkCard(link),
      ],
    );
  }

  Card _linkCard(StepLink link) {
    final step = segments[link.number - 1];
    return Card.stepLink(
      segmentId: link.segmentId,
      number: link.number,
      title: link.title,
      kind: _kind(step['kind'] as String),
      minutes: _d(step['duration_min']),
      done: done.contains(link.segmentId),
    );
  }

  void _sayExplain(String page) {
    const line = 'Explain it differently';
    final last = _threadOf(page).lastOrNull;
    if (last?.role == MessageRole.learner && last?.textMd == line) return;
    _say(page, MessageRole.learner, line);
  }

  void _say(
    String page,
    MessageRole role,
    String text, {
    AskResult? result,
    MessageSource? source,
    String? question,
  }) => (threads[page] ??= []).add(
    ThreadMessage(
      msgId: _named(question ?? result?.questionId),
      at: _now.toIso8601String(),
      pageId: page,
      role: role,
      source:
          source ??
          (role == MessageRole.learner
              ? MessageSource.learner
              : MessageSource.onDeviceCheck),
      textMd: text,
      askResult: result,
      stopped: false,
    ),
  );

  String _named(String? question) {
    final id = 'M-${++_messages}';
    if (question != null) _questionOf[id] = question;
    return id;
  }

  @override
  Future<List<ThreadMessage>> thread({
    required String seriesId,
    required String lectureId,
    required String pageId,
  }) async {
    final all = _threadOf(pageId);
    return [for (final m in all) _asStored(m, all)];
  }

  @override
  Future<List<ThreadMessage>> lessonTranscript({
    required String seriesId,
    required String lectureId,
  }) async => _inOrder();

  @override
  Future<ThreadPage> lessonThread({
    required String seriesId,
    required String lectureId,
    String? before,
    required int limit,
  }) async {
    var all = await lessonTranscript(seriesId: seriesId, lectureId: lectureId);
    if (before != null) {
      final at = all.indexWhere((m) => m.msgId == before);
      if (at < 0) throw StateError('unknown message');
      all = all.sublist(0, at);
    }
    final over = all.length - limit.clamp(1, 200);
    final from = over < 0 ? 0 : over;
    return ThreadPage(messages: all.sublist(from), hasMore: from > 0);
  }

  @override
  Future<ThreadMessage> lostMe({
    required String seriesId,
    required String lectureId,
    required String segmentId,
    String? pageId,
  }) async {
    calls.add('lostMe $segmentId');
    final concepts = await lostCandidates(
      seriesId: seriesId,
      lectureId: lectureId,
      segmentId: segmentId,
    );
    final page = pageId ?? segmentId;
    final text = concepts.isEmpty
        ? 'Then tell me what is unclear, in your own words.'
        : 'This step leans on a few earlier ideas. Which one feels shaky?';
    final last = _threadOf(page).lastOrNull;
    if (last != null && last.textMd == text) return last;
    final message = ThreadMessage(
      msgId: 'M-${++_messages}',
      at: _now.toIso8601String(),
      pageId: page,
      role: MessageRole.teacher,
      source: MessageSource.course,
      textMd: text,
      cards: [if (concepts.isNotEmpty) Card.lostMe(concepts: concepts)],
      stopped: false,
    );
    (threads[page] ??= []).add(message);
    return message;
  }

  /// Marks what was picked under a standing `LostMe` card.
  void _picked(String page, String conceptId) {
    final under = threads[page] ?? [];
    for (var i = 0; i < under.length; i++) {
      final m = under[i];
      final card = m.cards.firstOrNull;
      if (card is! Card_LostMe || card.chosenConceptId != null) continue;
      under[i] = ThreadMessage(
        msgId: m.msgId,
        at: m.at,
        pageId: m.pageId,
        role: m.role,
        source: m.source,
        textMd: m.textMd,
        cards: [card.copyWith(chosenConceptId: conceptId)],
        stopped: false,
      );
    }
  }

  @override
  Future<void> clearConversation({
    required String seriesId,
    required String lectureId,
  }) async {
    threads.clear();
    _order.clear();
  }

  @override
  Future<List<ConceptRow>> lostCandidates({
    required String seriesId,
    required String lectureId,
    required String segmentId,
  }) async {
    final step = segments.firstWhere((s) => s['segment_id'] == segmentId);
    final ids = {
      for (final id in _list<String>(step['concept_ids']))
        ..._list<String>(_concepts[id]?['prerequisites']),
    };
    final rows = [
      for (final id in ids)
        if (statuses[id] != ConceptStatus.mastered) _conceptRow(id),
    ];
    int open(ConceptRow r) => r.status == ConceptStatus.gapOpen ? 0 : 1;
    rows.sort((a, b) {
      var by = open(a) - open(b);
      if (by == 0) by = a.tier - b.tier;
      return by != 0 ? by : a.conceptId.compareTo(b.conceptId);
    });
    return rows.take(4).toList();
  }

  AskResult _planned(
    String questionId,
    String conceptId, {
    required String? segmentId,
    required String questionText,
  }) {
    if (conceptId != 'math.jacobian') {
      return AskResult(
        questionId: questionId,
        classification: _classify(
          conceptId,
          Severity.onLevel,
          Relation.assumed,
        ),
        lowConfidence: false,
        added: const [],
        alreadyInPlace: false,
      );
    }
    final c = _classify(conceptId, Severity.moderate, Relation.reviewed);
    final gap = 'G-${gaps.length + 1}';
    final added = [
      FakeOp(
        '$gap-b',
        OpKind.bridge,
        'L01',
        segmentId,
        title: 'Bridge: ${c.concept.title}',
        est: 4,
        body: _concepts[conceptId]!['remedial_bridge_summary'] as String,
        conceptId: conceptId,
        gapId: gap,
        question: questionText,
      ),
      for (final n in [1, 2])
        FakeOp(
          '$gap-c$n',
          OpKind.check,
          'L01',
          segmentId,
          title: 'Check',
          quizzes: ['math.jacobian.RQ$n'],
          conceptId: conceptId,
          gapId: gap,
          question: questionText,
        ),
    ];
    ops.addAll(added);
    gaps.add(FakeGap(gap, c, null));
    statuses[conceptId] = ConceptStatus.gapOpen;
    return AskResult(
      questionId: questionId,
      classification: c,
      lowConfidence: false,
      shortExplanationMd:
          _concepts[conceptId]?['remedial_bridge_summary'] as String?,
      added: [for (final o in added) _addedOp(o)],
      alreadyInPlace: false,
      stopId: 'after:$segmentId',
    );
  }

  @override
  Future<AskResult> lostOn({
    required String requestId,
    required String seriesId,
    required String lectureId,
    required String segmentId,
    required String conceptId,
    String? pageId,
  }) async {
    calls.add('lostOn $segmentId $conceptId');
    _picked(pageId ?? segmentId, conceptId);
    final title = _ref(conceptId).title;
    final result = _planned(
      'Q-lost-${_messages + 1}',
      conceptId,
      segmentId: segmentId,
      questionText: 'What is $title?',
    );
    _say(
      pageId ?? segmentId,
      MessageRole.learner,
      title,
      question: result.questionId,
    );
    _say(pageId ?? segmentId, MessageRole.teacher, '', result: result);
    return result;
  }

  @override
  Future<AskResult> chooseConcept({
    required String seriesId,
    required String questionId,
    required String conceptId,
    String? pageId,
  }) async {
    final result = AskResult(
      questionId: questionId,
      classification: _classify(conceptId, Severity.onLevel, Relation.assumed),
      lowConfidence: false,
      added: const [],
      alreadyInPlace: false,
    );
    _say(
      pageId ?? _pageOf[questionId] ?? '',
      MessageRole.teacher,
      '',
      result: result,
    );
    return result;
  }

  @override
  Future<PredictionView> ratePrediction({
    required String seriesId,
    required String lectureId,
    required String segmentId,
    required SelfRating rating,
  }) async {
    ratings[segmentId] = rating;
    final s = segments.firstWhere((s) => s['segment_id'] == segmentId);
    return _step(s, 1).prediction!;
  }

  /// A small version of R22.1; the exact rules are the core's.
  TeacherLine? _opening(Map<String, dynamic> s, StepKind kind) {
    final id = s['segment_id'] as String;
    final content = s['content'] as Map<String, dynamic>;
    final prediction = s['prediction'] as Map<String, dynamic>?;
    if (prediction != null && !gates.containsKey(id)) {
      return TeacherLine(
        textMd: prediction['prompt_md'] as String,
        includesBody: false,
      );
    }
    TeacherLine line(String text, {bool body = false}) =>
        TeacherLine(textMd: text, includesBody: body);
    final verbatim =
        (content['notes_md'] ?? content['body_md'] ?? '') as String;
    final at = segments.indexOf(s);
    String? objective(Map<String, dynamic> s) =>
        _list<String>(s['objective_ids']).firstOrNull;
    final mine = objective(s);
    final goal =
        mine != null &&
            segments.take(at).every((other) => objective(other) != mine)
        ? 'Next goal: ${_objectives.firstWhere((o) => o.objectiveId == mine).text}'
        : null;
    switch (kind) {
      case StepKind.video ||
          StepKind.manim ||
          StepKind.diagram ||
          StepKind.break_:
        if (verbatim.isEmpty) return goal == null ? null : line(goal);
        return line(goal == null ? verbatim : '$goal $verbatim', body: true);
      case StepKind.quiz:
        final n = _list<String>(content['quiz_ids']).length;
        return line(
          n == 1
              ? 'One quick check on what you just covered.'
              : '$n quick checks on what you just covered.',
        );
      case StepKind.exercise:
        final e = _exercise(content['exercise_id'] as String);
        return line(
          'Lab: ${s['title']}. About ${e.estMin.round()} minutes in class.',
        );
      case StepKind.paper:
        return line(
          'A short excerpt from ${s['title']}. Read it for the claim; the '
          'details can wait.',
        );
      case StepKind.reading:
        if (goal != null) return line(goal);
        final earlier = {
          for (final other in segments.take(at))
            ..._list<String>(other['concept_ids']),
        };
        final teaches = _list<String>(_l01['teaches']);
        final fresh = [
          for (final c in _list<String>(s['concept_ids']))
            if (teaches.contains(c) && !earlier.contains(c))
              '**${_ref(c).title}**',
        ].take(3).toList();
        if (fresh.isEmpty) return null;
        final list = fresh.length == 1
            ? fresh.single
            : '${fresh.sublist(0, fresh.length - 1).join(', ')} and '
                  '${fresh.last}';
        return line(
          'This is where you meet $list. The check right after this covers '
          'what is new here.',
        );
      case StepKind.recap:
        return null;
    }
  }

  TeacherLine? _stopOpening(List<FakeOp> live) {
    final op = live.where((o) => o.question != null).firstOrNull;
    if (op == null || op.conceptId == null) return null;
    return TeacherLine(
      textMd:
          'You asked "${op.question}". Here is the short way back to '
          '${_ref(op.conceptId!).title}.',
      includesBody: false,
    );
  }

  // Model turns: a scripted stream with switches for each outcome.

  /// Makes a model active; call before the app starts.
  void useModel({
    ProviderKind kind = ProviderKind.local,
    String model = 'llama3.2',
    String url = 'http://localhost:11434/v1',
    int? replyLimit = 40,
  }) {
    appSettings = AppSettings(
      theme: appSettings.theme,
      readingSize: appSettings.readingSize,
      pace: appSettings.pace,
      providers: [ProviderProfile(kind: kind, baseUrl: url, model: model)],
      activeProvider: kind,
      replyLimit: replyLimit,
      voiceId: appSettings.voiceId,
      speed: appSettings.speed,
      readAloud: appSettings.readAloud,
      keepListening: appSettings.keepListening,
      interrupt: appSettings.interrupt,
      introSeen: appSettings.introSeen,
      panelOpen: appSettings.panelOpen,
      panelWidth: appSettings.panelWidth,
    );
  }

  final List<TurnRequest> turnRequests = [];
  final Map<TurnKind, String> replies = {
    TurnKind.answer: 'A Jacobian collects every partial derivative.',
    TurnKind.predictionFeedback:
        'You had the direction right; you missed the memory it costs.',
    TurnKind.reasoningFollowup:
        'The step that fails is counting one pass per output.',
    TurnKind.reexplain: 'Take one weight first, then all of them.',
    TurnKind.lessonOpen: 'Good to see you. Keep the Jacobian in mind today.',
    TurnKind.lessonClose: 'The Jacobian was the hard part; it returns in L04.',
  };

  /// The next turns fail this way.
  FailureKind? turnFails;

  /// [turnFails] comes after the first words, which are kept.
  bool dropsMidReply = false;

  /// Failures since the last success or [retryModel]; three fall back.
  int failures = 0;

  /// Turns stream their first words and then wait for [releaseTurn] or Stop.
  bool holdTurns = false;

  /// Turns stream word by word, this far apart.
  Duration? pace;

  /// Nothing is sent until the learner agrees to go past this many.
  int? limitAt;

  /// Directives of the next reply (R23.5).
  String? offerCheck;
  String? offerStep;
  bool? planUpdated;

  /// Cards and suggestion chips of the next reply (UX 6.3). `offerCheck` and
  /// `offerStep` add their own cards.
  List<Card> offerCards = const [];
  List<String> offerSuggestions = const [];

  Completer<void>? _hold;
  bool _halted = false;

  /// Lets a held turn finish.
  void releaseTurn() => _hold?.complete();

  ModelTag _tag() => ModelTag(
    provider: appSettings.activeProvider!,
    model: appSettings.providers.first.model,
    host: hostClass(baseUrl: appSettings.providers.first.baseUrl),
    inputTokens: BigInt.from(1240),
    outputTokens: BigInt.from(182),
    readPages: readPages,
  );

  /// The next replies' tag says pages or notes were sent.
  bool readPages = false;

  @override
  Stream<TurnEvent> teacherTurn({
    required TurnRequest request,
    String? apiKey,
  }) async* {
    turnRequests.add(request);
    _halted = false;
    final limit = limitAt;
    if (limit != null && !request.pastLimit) {
      yield TurnEvent.limitReached(replies: limit);
      return;
    }
    final fail = turnFails;
    if (fail != null) {
      // The core keeps what was asked, once, when the model fails.
      if (request.kind == TurnKind.reexplain) _sayExplain(request.pageId);
      if (dropsMidReply) {
        final id = 'M-${++_messages}';
        yield TurnEvent.started(msgId: id);
        final part = replies[request.kind]!.split(' ').take(3).join(' ');
        yield TurnEvent.text(part);
        // As the core keeps it: a stopped reply that says why, and no answer.
        (threads[request.pageId] ??= []).add(
          ThreadMessage(
            msgId: id,
            at: _now.toIso8601String(),
            pageId: request.pageId,
            role: MessageRole.teacher,
            source: MessageSource.model,
            textMd: '$part\n\n*Interrupted: the reply was cut off.*',
            model: _tag(),
            stopped: false,
          ),
        );
      }
      yield TurnEvent.failed(
        TurnFailure(
          kind: fail,
          status: fail == FailureKind.server ? 500 : null,
          host: 'localhost:11434',
          fellBack: ++failures >= 3,
        ),
      );
      return;
    }
    failures = 0;
    final msgId = 'M-${++_messages}';
    yield TurnEvent.started(msgId: msgId);
    final words = replies[request.kind]!.split(' ');
    var text = words.take(3).join(' ');
    yield TurnEvent.text(text);
    if (holdTurns) {
      final hold = _hold = Completer<void>();
      await hold.future;
      _hold = null;
    }
    final every = pace;
    if (every != null) {
      for (final word in words.skip(3)) {
        await Future<void>.delayed(every);
        if (_halted) break;
        text += ' $word';
        yield TurnEvent.text(' $word');
      }
    } else if (!_halted) {
      final rest = ' ${words.skip(3).join(' ')}';
      text += rest;
      yield TurnEvent.text(rest);
    }
    ThreadMessage message(
      String body, {
      QuizView? check,
      StepLink? link,
      ModelTag? model,
      AskResult? result,
      bool? updated,
      List<Card> cards = const [],
      List<String> suggestions = const [],
    }) => ThreadMessage(
      msgId: model == null ? 'M-${++_messages}' : msgId,
      at: _now.toIso8601String(),
      pageId: request.pageId,
      role: MessageRole.teacher,
      source: model == null ? MessageSource.onDeviceCheck : MessageSource.model,
      textMd: body,
      model: model,
      check: check,
      stepLink: link,
      askResult: result,
      planUpdated: updated,
      cards: cards,
      suggestions: suggestions,
      stopped: model != null && _halted,
    );
    final link = offerStep == null
        ? null
        : segments.indexWhere((s) => s['segment_id'] == offerStep);
    if (request.kind == TurnKind.reexplain) {
      _sayExplain(request.pageId);
    }
    final check = offerCheck == null ? null : _quiz(offerCheck!);
    final stepLink = link == null
        ? null
        : StepLink(
            segmentId: offerStep!,
            number: link + 1,
            title: segments[link]['title'] as String,
          );
    // A stopped reply gets no cards, like the core's.
    final cards = _halted
        ? const <Card>[]
        : [
            ...offerCards,
            if (check != null)
              Card.check(
                quiz: check,
                segmentId: request.pageId,
                stepNumber: null,
              ),
            if (stepLink != null)
              Card.stepLink(
                segmentId: stepLink.segmentId,
                number: stepLink.number,
                title: stepLink.title,
                kind: _kind(segments[link!]['kind'] as String),
                minutes: _d(segments[link]['duration_min']),
                done: false,
              ),
          ];
    final result = planUpdated == null
        ? null
        : _planned(
            request.questionId ?? 'Q-model',
            'math.jacobian',
            segmentId: request.pageId,
            questionText: 'What is a Jacobian?',
          );
    final stored = [
      message(
        text,
        model: _tag(),
        check: check,
        link: stepLink,
        cards: cards,
        suggestions: _halted ? const [] : offerSuggestions,
      ),
      if (result != null)
        message(
          '',
          updated: planUpdated,
          result: result,
          cards: [Card.result(result: result, planUpdated: planUpdated)],
        ),
    ];
    offerCards = const [];
    offerSuggestions = const [];
    offerCheck = offerStep = null;
    planUpdated = null;
    // A reply goes right after what it answers.
    final under = threads[request.pageId] ??= [];
    final question = request.questionId;
    var at = under.length;
    if (question != null) {
      final last = under.lastIndexWhere(
        (m) => _questionOf[m.msgId] == question,
      );
      if (last >= 0) at = last + 1;
      for (final m in stored) {
        _questionOf[m.msgId] = question;
      }
    }
    under.insertAll(at, stored);
    if (cards.isNotEmpty) yield TurnEvent.cards(cards: cards);
    if (result != null) yield TurnEvent.plan(result: result);
    yield TurnEvent.done(messages: stored);
  }

  @override
  Future<void> stopTurn({required String turnId}) async {
    calls.add('stopTurn');
    _halted = true;
    if (!(_hold?.isCompleted ?? true)) _hold!.complete();
  }

  @override
  Future<void> retryModel() async {
    calls.add('retryModel');
    failures = 0;
  }

  @override
  Future<LessonUsage> lessonUsage({
    required String seriesId,
    required String lectureId,
  }) async {
    final tags = [
      for (final thread in threads.values)
        for (final m in thread) ?m.model,
    ];
    BigInt sum(BigInt? Function(ModelTag) of) =>
        tags.fold(BigInt.zero, (a, t) => a + (of(t) ?? BigInt.zero));
    return LessonUsage(
      replies: tags.length,
      inputTokens: sum((t) => t.inputTokens),
      outputTokens: sum((t) => t.outputTokens),
    );
  }

  // ===================================================== end of dev C section

  // ==========================================================================
  // Model providers (increment 3, dev D).
  // ==========================================================================

  /// What `testProvider` ends in; null means the model answered.
  FailureKind? providerFails;
  int? providerStatus;

  /// `listModels` throws this kind.
  ErrorKind? modelListFails;
  List<ModelInfo> models = const [
    ModelInfo(id: 'llama3.2:3b'),
    ModelInfo(id: 'qwen3:8b', name: 'Qwen 3 8B'),
  ];

  /// Keys the provider calls were given, newest last.
  final List<String?> keysSent = [];

  /// The core's rules (R17.3), roughly.
  @override
  HostClass hostClass({required String baseUrl}) {
    StudioError invalid(String message) =>
        StudioError(kind: ErrorKind.invalid, message: message);
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || uri.host.isEmpty || !uri.scheme.startsWith('http')) {
      throw invalid('Enter an address that starts with https:// or http://.');
    }
    if (uri.userInfo.isNotEmpty) {
      throw invalid('The address must not contain a user name or password.');
    }
    final host = uri.host;
    final mine = RegExp(r'^(10|192\.168|169\.254|172\.(1[6-9]|2\d|3[01]))\.');
    final found =
        host == 'localhost' || host.startsWith('127.') || host == '::1'
        ? HostClass.thisDevice
        : mine.hasMatch(host) || host.endsWith('.local')
        ? HostClass.yourNetwork
        : HostClass.internet;
    if (uri.scheme == 'http' && found == HostClass.internet) {
      throw invalid('Use https for servers outside your network.');
    }
    return found;
  }

  @override
  Future<List<ModelInfo>> listModels({
    required ProviderKind kind,
    required String baseUrl,
    String? apiKey,
  }) async {
    keysSent.add(apiKey);
    if (modelListFails case final error?) {
      throw StudioError(kind: error, message: 'list failed');
    }
    return models;
  }

  @override
  Future<ProviderTest> testProvider({
    required ProviderProfile profile,
    String? apiKey,
  }) async {
    keysSent.add(apiKey);
    final uri = Uri.parse(profile.baseUrl);
    return ProviderTest(
      failure: providerFails == null
          ? null
          : TurnFailure(
              kind: providerFails!,
              status: providerStatus,
              host: '${uri.host}:${uri.port}',
              fellBack: false,
            ),
      latencyMs: 840,
      model: profile.model,
    );
  }

  // ===================================================== end of dev D section

  // ------------------------------------------------------------ review

  GapView _gapView(FakeGap g) {
    final mine = ops.where((o) => o.gapId == g.id).toList();
    final target = mine
        .where((o) => o.status == OpStatus.active && o.lecture == 'L01')
        .firstOrNull;
    return GapView(
      gapId: g.id,
      classification: g.classification,
      minutesLeft: mine
          .where((o) => o.status == OpStatus.active)
          .fold(0.0, (a, o) => a + o.est),
      target: target?.after == null
          ? null
          : StopTarget(
              lectureId: target!.lecture,
              stopId: 'after:${target.after}',
              afterStepNumber: int.parse(target.after!.split('.S').last),
            ),
      question: g.question,
      ops: [
        for (final o in mine)
          GapOp(
            opId: o.opId,
            lectureId: o.lecture,
            kind: o.kind,
            status: o.status,
            title: o.title,
            estMin: o.est,
          ),
      ],
      openedAt: _now.toIso8601String(),
      resolvedAt: g.resolvedAt,
    );
  }

  @override
  Future<ReviewOverview> reviewOverview({required String seriesId}) async {
    _check();
    final answered = verdicts.length + dueQuizIds.length;
    return ReviewOverview(
      suggested: [
        for (final g in gaps)
          if (!g.dismissed && g.resolvedAt == null) _gapView(g),
      ],
      dueCount: dueQuizIds.length,
      cardCount: emptyReview ? 0 : answered,
      upcoming: emptyReview || answered == 0
          ? const []
          : [
              UpcomingDue(
                dueAt: DateTime.now()
                    .add(const Duration(days: 1))
                    .toIso8601String(),
                count: 3,
              ),
            ],
      closed: [
        for (final g in gaps)
          if (g.resolvedAt != null) _gapView(g),
      ],
    );
  }

  @override
  Future<void> dismissGap({
    required String seriesId,
    required String gapId,
  }) async {
    gaps.firstWhere((g) => g.id == gapId).dismissed = true;
    for (final o in ops) {
      if (o.gapId == gapId) o.status = OpStatus.dismissed;
    }
  }

  @override
  Future<List<DueCard>> dueCards({required String seriesId}) async => [
    for (final id in dueQuizIds)
      DueCard(cardId: 'card:$id', quiz: _quiz(id).copyBlank()),
  ];

  @override
  Future<QuizResult> answerDueCard({
    required String seriesId,
    required String cardId,
    required int answerIndex,
    Confidence? confidence,
  }) async {
    final id = cardId.substring(5);
    dueQuizIds = [...dueQuizIds]..remove(id);
    return _grade(id, answerIndex, confidence);
  }

  // ------------------------------------------------------------ concepts

  ConceptRow _conceptRow(String id) {
    final c = _concepts[id]!;
    final tier = c['tier'] as int;
    final gap = gaps
        .where((g) => !g.dismissed && g.classification.concept.conceptId == id)
        .firstOrNull;
    final status = statuses[id] ?? ConceptStatus.unknown;
    final lecture = _list<String>(_l01['teaches']).contains(id) ? 'L01' : null;
    return ConceptRow(
      conceptId: id,
      title: c['title'] as String,
      tier: tier,
      tierName:
          _list<Map<String, dynamic>>(_graph['tiers'])
                  .firstWhere((t) => t['tier'] == tier)['name']
              as String,
      status: status,
      openGapSeverity: gap?.classification.severity,
      evidenceCount: status == ConceptStatus.unknown ? 0 : 3,
      taughtIn: lecture,
      keywords: _list<String>(c['keywords']),
    );
  }

  @override
  Future<List<ConceptRow>> concepts({required String seriesId}) async => [
    for (var tier = 1; tier <= 5; tier++)
      for (final c in _concepts.values)
        if (c['tier'] == tier) _conceptRow(c['concept_id'] as String),
  ];

  @override
  Future<ConceptDetail> conceptDetail({
    required String seriesId,
    required String conceptId,
  }) async {
    final c = _concepts[conceptId]!;
    return ConceptDetail(
      row: _conceptRow(conceptId),
      summaryMd: c['remedial_bridge_summary'] as String? ?? '',
      prerequisites: [
        for (final id in _list<String>(c['prerequisites'])) _conceptRow(id),
      ],
      dependents: [
        for (final other in _concepts.values)
          if (_list<String>(other['prerequisites']).contains(conceptId))
            _conceptRow(other['concept_id'] as String),
      ],
      resources: _resources(
        _list<Map<String, dynamic>>(c['remedial_resources']),
      ),
    );
  }

  // ------------------------------------------------------------ notes etc.

  @override
  Future<NoteView> saveNote({
    required String seriesId,
    required String lectureId,
    required String segmentId,
    String? noteId,
    required String title,
    required String bodyMd,
  }) async {
    final note = NoteView(
      noteId: noteId ?? 'N-${noteList.length + 1}',
      lectureId: lectureId,
      segmentId: segmentId,
      title: title,
      bodyMd: bodyMd,
      updatedAt: _now.toIso8601String(),
    );
    noteList
      ..removeWhere((n) => n.noteId == note.noteId)
      ..add(note);
    return note;
  }

  @override
  Future<List<NoteView>> notes({
    required String seriesId,
    required String lectureId,
  }) async => noteList.where((n) => n.paperId == null).toList();

  // Maths (R33.1): by default a text holds none; a test sets what it needs.
  final Map<String, MathText> mathTexts = {};

  /// The softmax demo only, with three words; the core works out the rest.
  @override
  DemoSetting? sampleDemo({
    required String source,
    required List<FormulaParam> values,
  }) {
    if (!source.contains('softmax_temperature')) return null;
    final asked = values.where((v) => v.name == 'temperature').firstOrNull;
    final t = (asked?.value ?? 1).clamp(0.1, 5.0);
    final raised = [
      for (final z in const [3.0, 2.2, 1.5]) math.exp(z / t),
    ];
    final sum = raised.fold(0.0, (a, b) => a + b);
    final weights = [for (final v in raised) v / sum];
    final words = [for (final v in weights) v.toStringAsFixed(2)];
    const labels = ['mat', 'floor', 'sofa'];
    final temperature = t == t.roundToDouble() ? '${t.round()}' : '$t';
    return DemoSetting(
      values: [FormulaParam(name: 'temperature', value: t)],
      words: [temperature],
      sentence:
          'At temperature $temperature the largest weight is ${words.first}, '
          'on “mat”.',
      about: 'Softmax temperature demo · temperature $temperature',
      view: DemoView.bars(
        figure: BarsFigure(
          labels: labels,
          values: Float64List.fromList(weights),
          valueWords: words,
          yMax: 1,
          summary: 'Bar chart, 3 bars',
          table: FigureTable(
            columns: const ['word', 'weight'],
            rows: [
              for (var i = 0; i < 3; i++) [labels[i], words[i]],
            ],
          ),
        ),
      ),
    );
  }

  /// `x`, `tanh(x)`, `sigmoid(x)` and `k * x` (with `k`) only; the core reads the rest.
  @override
  Float64List? sampleFormula({
    required String expr,
    required double xMin,
    required double xMax,
    required int count,
    required List<FormulaParam> params,
  }) {
    final double k = params.where((p) => p.name == 'k').firstOrNull?.value ?? 1;
    final double Function(double)? f = switch (expr.replaceAll(' ', '')) {
      'x' => (x) => x,
      'tanh(x)' => (x) => (math.exp(2 * x) - 1) / (math.exp(2 * x) + 1),
      'sigmoid(x)' => (x) => 1 / (1 + math.exp(-x)),
      'k*x' => (x) => k * x,
      _ => null,
    };
    if (f == null || count < 2 || !(xMin < xMax)) return null;
    final step = (xMax - xMin) / (count - 1);
    return Float64List.fromList([
      for (var i = 0; i < count; i++) f(xMin + step * i),
    ]);
  }

  @override
  MathText mathParse({required String source}) =>
      mathTexts[source] ?? MathText(text: source, spans: const []);

  @override
  String mathPlain({required String source}) => source;

  @override
  String mathSpeakable({required String source}) => source;

  @override
  Future<NoteView> savePaperNote({
    required String paperId,
    String? noteId,
    required String title,
    required String bodyMd,
    required int page,
    String? quote,
    String? section,
    PageRect? area,
  }) async {
    calls.add('savePaperNote $paperId');
    // A change keeps the page it was made on.
    final old = noteList.where((n) => n.noteId == noteId).firstOrNull;
    final note = NoteView(
      noteId: noteId ?? 'N-${noteList.length + 1}',
      title: title,
      bodyMd: bodyMd,
      updatedAt: _now.toIso8601String(),
      paperId: paperId,
      page: old?.page ?? page,
      quote: old == null ? quote : old.quote,
      area: old == null ? area : old.area,
    );
    noteList
      ..removeWhere((n) => n.noteId == note.noteId)
      ..add(note);
    return note;
  }

  /// Numbers as the marks were made, kept by pin and note id as the core does.
  final Map<String, int> markNumbers = {};

  @override
  Future<List<PaperMark>> paperMarks({required String paperId}) async {
    final view = paperRecords[paperId];
    if (view == null || view.summary.kind != MaterialKind.image) return [];
    final marks = <PaperMark>[];
    void add(PageRect rect, {String? pin, String? note}) {
      final i = marks.indexWhere((m) => m.rect == rect);
      final old = i < 0 ? null : marks[i];
      final id = pin ?? note!;
      final number = markNumbers[id] ??=
          old?.number ??
          markNumbers.values.fold(0, (a, b) => a > b ? a : b) + 1;
      final mark = PaperMark(
        number: number,
        rect: rect,
        pinId: old?.pinId ?? pin,
        noteId: old?.noteId ?? note,
      );
      i < 0 ? marks.add(mark) : marks[i] = mark;
    }

    for (final pin in view.pins.reversed) {
      if (pin.rects.isNotEmpty) add(pin.rects.first, pin: pin.pinId);
    }
    for (final note in noteList.where((n) => n.paperId == paperId)) {
      if (note.area case final area?) add(area, note: note.noteId);
    }
    return marks..sort((a, b) => a.number.compareTo(b.number));
  }

  @override
  Future<List<NoteView>> paperNotes({required String paperId}) async =>
      noteList.where((n) => n.paperId == paperId).toList();

  @override
  Future<void> deletePaperNote({
    required String paperId,
    required String noteId,
  }) async =>
      noteList.removeWhere((n) => n.paperId == paperId && n.noteId == noteId);

  @override
  Future<void> deleteNote({
    required String seriesId,
    required String noteId,
  }) async => noteList.removeWhere((n) => n.noteId == noteId);

  @override
  Future<AppSettings> settings() async => appSettings;

  @override
  Future<void> saveSettings({required AppSettings settings}) async =>
      appSettings = settings;

  @override
  Future<void> exportData({required String path}) async =>
      calls.add('export $path');

  @override
  Future<void> importData({required String path}) async {
    calls.add('import $path');
    corrupt = false;
  }

  @override
  Future<void> resetProgress({required String seriesId}) async {
    calls.add('reset');
    done.clear();
    gaps.clear();
    ops.clear();
    position = null;
  }

  @override
  Future<void> startFresh() async {
    calls.add('startFresh');
    corrupt = false;
  }

  // Paper reader (R29), kept in memory. Script an add with [addProblem] (nothing is
  // saved) or [addPdfProblem] (saved without a PDF); [holdAdd] stops mid-download
  // until [releaseAdd] or a cancel.

  final Map<String, PaperView> paperRecords = {};
  PaperProblem? addProblem;
  PaperProblem? addPdfProblem;
  bool holdAdd = false;

  /// The PDF an added paper gets.
  String pdfFixture = 'test/fixtures/papers/two_column.pdf';
  Completer<void>? _addHold;
  bool _addCancelled = false;
  var _pins = 0;

  void releaseAdd() => _addHold?.complete();

  /// A paper as the library would hold it.
  PaperView addTestPaper({
    String paperId = 'arxiv-1706.03762',
    String title = 'Attention Is All You Need',
    bool withPdf = true,
    ReadingStatus status = ReadingStatus.queued,
    List<PaperUse> usedIn = const [],
  }) => paperRecords[paperId] = PaperView(
    summary: PaperSummary(
      paperId: paperId,
      title: title,
      authors: const ['Ashish Vaswani', 'Noam Shazeer'],
      year: 2017,
      status: status,
      currentPage: 1,
      hasPdf: withPdf,
      pdfBytes: withPdf ? 2200000 : 0,
      updatedAt: _now.toIso8601String(),
      unreadable: false,
      hasFile: withPdf,
    ),
    arxivId: paperId.startsWith('arxiv-') ? paperId.substring(6) : null,
    abstractMd: 'The dominant sequence transduction models are based on …',
    sourceUrl: 'https://arxiv.org/abs/1706.03762',
    pdfUrl: 'https://arxiv.org/pdf/1706.03762.pdf',
    pdfPath: withPdf ? File(pdfFixture).absolute.path : null,
    sections: const [],
    pins: const [],
    usedIn: usedIn,
    askedInPlugin: const [],
  );

  PaperView _change(
    String paperId, {
    ReadingStatus? status,
    int? currentPage,
    int? totalPages,
    double? zoom,
    bool? hasPdf,
    List<PaperSection>? sections,
    List<PaperPin>? pins,
    int? turns,
  }) {
    final p = paperRecords[paperId]!;
    final s = p.summary;
    final pdf = hasPdf ?? s.hasPdf;
    return paperRecords[paperId] = PaperView(
      summary: PaperSummary(
        paperId: s.paperId,
        title: s.title,
        authors: s.authors,
        year: s.year,
        status: status ?? s.status,
        currentPage: currentPage ?? s.currentPage,
        totalPages: totalPages ?? s.totalPages,
        hasPdf: pdf,
        pdfBytes: pdf ? 2200000 : 0,
        updatedAt: _now.toIso8601String(),
        unreadable: s.unreadable,
        kind: s.kind,
        yours: s.yours,
        hasFile: s.kind == MaterialKind.pdf ? pdf : s.hasFile,
        turns: turns ?? s.turns,
      ),
      venue: p.venue,
      arxivId: p.arxivId,
      abstractMd: p.abstractMd,
      sourceUrl: p.sourceUrl,
      pdfUrl: p.pdfUrl,
      pdfPath: pdf ? File(pdfFixture).absolute.path : null,
      zoom: zoom ?? p.zoom,
      sections: sections ?? p.sections,
      pins: pins ?? p.pins,
      usedIn: p.usedIn,
      askedInPlugin: p.askedInPlugin,
      imagePath: p.imagePath,
      steps: p.steps,
    );
  }

  // Your material (R32). Set [addProblem] to refuse an add; [pictureFixture] is the
  // file an added picture shows when it came as bytes.
  String? pictureFixture;
  var _material = 0;

  @override
  Future<PaperAddEvent> addMaterial({
    required MaterialSource source,
    MaterialStep? step,
    String? title,
    PageRect? crop,
    required int quarterTurns,
  }) async {
    calls.add('addMaterial $quarterTurns');
    final (name, path, pdf) = switch (source) {
      MaterialSource_Bytes(:final name, :final bytes) => (
        name,
        null,
        String.fromCharCodes(bytes.take(5)) == '%PDF-',
      ),
      MaterialSource_Path(:final path) => (
        path.split('/').last,
        path,
        path.toLowerCase().endsWith('.pdf'),
      ),
    };
    final slides = RegExp(r'\.(pptx?|key|odp)$', caseSensitive: false);
    final problem = slides.hasMatch(name)
        ? const PaperProblem(kind: PaperProblemKind.slides)
        : addProblem;
    if (problem != null) return PaperAddEvent.failed(problem: problem);
    final id = 'material-${++_material}';
    final dot = name.lastIndexOf('.');
    paperRecords[id] = PaperView(
      summary: PaperSummary(
        paperId: id,
        title: title ?? (dot > 0 ? name.substring(0, dot) : 'Photo'),
        authors: const [],
        status: ReadingStatus.queued,
        currentPage: 1,
        totalPages: pdf ? null : 1,
        hasPdf: pdf,
        pdfBytes: pdf ? 2200000 : 0,
        updatedAt: _now.toIso8601String(),
        unreadable: false,
        kind: pdf ? MaterialKind.pdf : MaterialKind.image,
        yours: true,
        hasFile: true,
        turns: pdf ? 0 : quarterTurns % 4,
      ),
      abstractMd: '',
      pdfPath: pdf ? File(pdfFixture).absolute.path : null,
      imagePath: pdf ? null : path ?? pictureFixture,
      sections: const [],
      pins: const [],
      usedIn: const [],
      askedInPlugin: const [],
    );
    if (step != null) await linkMaterial(paperId: id, step: step);
    return PaperAddEvent.done(paperId: id, alreadySaved: false);
  }

  void _setMaterial(
    String paperId, {
    String? title,
    List<MaterialStep>? steps,
  }) {
    final p = paperRecords[paperId]!;
    final s = p.summary;
    paperRecords[paperId] = PaperView(
      summary: PaperSummary(
        paperId: s.paperId,
        title: title ?? s.title,
        authors: s.authors,
        year: s.year,
        status: s.status,
        currentPage: s.currentPage,
        totalPages: s.totalPages,
        hasPdf: s.hasPdf,
        pdfBytes: s.pdfBytes,
        updatedAt: _now.toIso8601String(),
        unreadable: s.unreadable,
        kind: s.kind,
        yours: s.yours || (steps?.isNotEmpty ?? false),
        hasFile: s.hasFile,
        turns: s.turns,
      ),
      venue: p.venue,
      arxivId: p.arxivId,
      abstractMd: p.abstractMd,
      sourceUrl: p.sourceUrl,
      pdfUrl: p.pdfUrl,
      pdfPath: p.pdfPath,
      zoom: p.zoom,
      sections: p.sections,
      pins: p.pins,
      usedIn: p.usedIn,
      askedInPlugin: p.askedInPlugin,
      imagePath: p.imagePath,
      steps: steps ?? p.steps,
    );
  }

  bool _sameStep(MaterialStep a, MaterialStep b) =>
      a.seriesId == b.seriesId &&
      a.lectureId == b.lectureId &&
      a.stepId == b.stepId;

  @override
  Future<void> linkMaterial({
    required String paperId,
    required MaterialStep step,
  }) async {
    final steps = paperRecords[paperId]!.steps;
    if (steps.any((s) => _sameStep(s, step))) return;
    _setMaterial(paperId, steps: [...steps, step]);
  }

  @override
  Future<void> unlinkMaterial({
    required String paperId,
    required MaterialStep step,
  }) async => _setMaterial(
    paperId,
    steps: [
      for (final s in paperRecords[paperId]!.steps)
        if (!_sameStep(s, step)) s,
    ],
  );

  List<MaterialItem> _materialWhere(bool Function(MaterialStep) here) => [
    for (final p in paperRecords.values)
      if (p.steps.any(here))
        MaterialItem(
          paper: p.summary,
          marks:
              p.pins.length +
              noteList.where((n) => n.paperId == p.summary.paperId).length,
          addedAt: p.summary.updatedAt,
          steps: p.steps,
        ),
  ];

  @override
  Future<List<MaterialItem>> stepMaterial({
    required String seriesId,
    required String lectureId,
    required String stepId,
  }) async => _materialWhere(
    (s) =>
        s.seriesId == seriesId &&
        s.lectureId == lectureId &&
        s.stepId == stepId,
  );

  @override
  Future<List<MaterialItem>> lectureMaterial({
    required String seriesId,
    required String lectureId,
  }) async =>
      _materialWhere((s) => s.seriesId == seriesId && s.lectureId == lectureId);

  @override
  Future<PaperView> editPicture({
    required String paperId,
    PageRect? crop,
    int? turns,
  }) async {
    calls.add('editPicture $paperId $turns');
    return _change(paperId, turns: turns);
  }

  @override
  Future<void> deleteMaterial({required String paperId}) async {
    calls.add('deleteMaterial $paperId');
    paperRecords.remove(paperId);
    noteList.removeWhere((n) => n.paperId == paperId);
  }

  @override
  Future<void> renamePaper({
    required String paperId,
    required String title,
  }) async => _setMaterial(paperId, title: title);

  @override
  Future<bool> offerPaperTitle({
    required String paperId,
    required String title,
  }) async {
    calls.add('offerPaperTitle $paperId');
    return false;
  }

  @override
  Future<List<PaperSummary>> papers() async => [
    for (final p in paperRecords.values) p.summary,
  ];

  @override
  Future<PaperView> paper({required String paperId}) async =>
      paperRecords[paperId] ?? (throw StateError('unknown paper'));

  @override
  Future<PaperView> openPaper({required String paperId}) async {
    calls.add('openPaper $paperId');
    final p = await paper(paperId: paperId);
    return p.summary.status == ReadingStatus.queued
        ? _change(paperId, status: ReadingStatus.reading)
        : p;
  }

  @override
  Stream<PaperAddEvent> addPaper({
    required String addId,
    required PaperInput input,
  }) async* {
    calls.add('addPaper ${input.runtimeType}');
    _addCancelled = false;
    final id = switch (input) {
      PaperInput_Attach(:final paperId) ||
      PaperInput_Download(:final paperId) => paperId,
      PaperInput_Course(:final paper) =>
        paper.savedPaperId ?? 'arxiv-1706.03762',
      PaperInput_Link() => 'arxiv-1706.03762',
      PaperInput_File() => 'paper-local-1a2b3c',
    };
    final saved = paperRecords[id];
    if (saved != null && saved.summary.hasPdf) {
      _cite(id, input);
      yield PaperAddEvent.done(paperId: id, alreadySaved: true);
      return;
    }
    if (addProblem case final problem?) {
      yield PaperAddEvent.failed(problem: problem);
      return;
    }
    if (input is PaperInput_Link) yield const PaperAddEvent.details();
    yield const PaperAddEvent.downloading(received: 1200000, total: 2200000);
    if (holdAdd) {
      final hold = _addHold = Completer<void>();
      await hold.future;
      _addHold = null;
    }
    if (_addCancelled) {
      yield const PaperAddEvent.failed(
        problem: PaperProblem(kind: PaperProblemKind.cancelled),
      );
      return;
    }
    final pdf = addPdfProblem == null;
    if (saved == null) {
      addTestPaper(paperId: id, withPdf: pdf);
    } else {
      _change(id, hasPdf: pdf);
    }
    _cite(id, input);
    yield PaperAddEvent.done(
      paperId: id,
      alreadySaved: false,
      pdfProblem: addPdfProblem,
    );
  }

  /// Records where a course add came from (`usedIn`).
  void _cite(String id, PaperInput input) {
    if (input is! PaperInput_Course) return;
    final resource = input.paper.resourceId;
    if (resource != null) savedResources[resource] = id;
    final p = paperRecords[id]!;
    final segments = _list<Map<String, dynamic>>(_l01['segments']);
    final step = segments.indexWhere((s) => s['segment_id'] == input.segmentId);
    final use = PaperUse(
      seriesId: input.seriesId,
      lectureId: input.lectureId,
      segmentId: input.segmentId,
      stepNumber: step < 0 ? null : step + 1,
      recommendedSection: input.paper.section,
    );
    if (p.usedIn.contains(use)) return;
    paperRecords[id] = PaperView(
      summary: p.summary,
      venue: p.venue,
      arxivId: p.arxivId,
      abstractMd: p.abstractMd,
      sourceUrl: p.sourceUrl,
      pdfUrl: p.pdfUrl,
      pdfPath: p.pdfPath,
      zoom: p.zoom,
      sections: p.sections,
      pins: p.pins,
      usedIn: [...p.usedIn, use],
      askedInPlugin: p.askedInPlugin,
      imagePath: p.imagePath,
      steps: p.steps,
    );
  }

  @override
  Future<void> cancelPaperAdd({required String addId}) async {
    calls.add('cancelPaperAdd');
    _addCancelled = true;
    if (!(_addHold?.isCompleted ?? true)) _addHold!.complete();
  }

  @override
  Future<void> savePaperPosition({
    required String paperId,
    required int page,
    required int totalPages,
    double? zoom,
  }) async {
    _change(paperId, currentPage: page, totalPages: totalPages, zoom: zoom);
  }

  @override
  Future<void> setPaperStatus({
    required String paperId,
    required ReadingStatus status,
  }) async {
    _change(paperId, status: status);
  }

  @override
  Future<void> savePaperOutline({
    required String paperId,
    required List<OutlineEntry> entries,
  }) async {
    if (paperRecords[paperId]!.sections.isNotEmpty) return;
    _change(
      paperId,
      sections: [
        for (final (i, e) in entries.indexed)
          PaperSection(
            sectionId: 'sec-${i + 1}',
            title: e.title,
            page: e.page,
            done: false,
          ),
      ],
    );
  }

  @override
  Future<PaperPin> pinPassage({
    required String paperId,
    required int page,
    required String quote,
    required List<PageRect> rects,
  }) async {
    final pin = PaperPin(
      pinId: 'PIN-test-${(++_pins).toString().padLeft(8, '0')}',
      page: page,
      quote: quote,
      rects: rects,
      createdAt: _now.toIso8601String(),
    );
    _change(paperId, pins: [pin, ...paperRecords[paperId]!.pins]);
    return pin;
  }

  @override
  Future<void> removePin({
    required String paperId,
    required String pinId,
  }) async {
    _change(
      paperId,
      pins: [
        for (final p in paperRecords[paperId]!.pins)
          if (p.pinId != pinId) p,
      ],
    );
  }

  @override
  Future<void> removePaperPdf({required String paperId}) async {
    _change(paperId, hasPdf: false);
  }

  @override
  Future<void> deletePaper({required String paperId}) async {
    paperRecords.remove(paperId);
  }

  // ---------------------------------------------------------- beside a paper

  final List<PaperTurnRequest> paperTurnRequests = [];

  /// What the next paper turns say; by default they fail, as the stub does.
  List<TurnEvent> paperEvents = const [
    TurnEvent.failed(
      TurnFailure(kind: FailureKind.server, host: '', fellBack: false),
    ),
  ];
  PaperBrief paperBriefFacts = const PaperBrief(
    textMd: '',
    needs: [],
    hasModel: false,
  );
  PaperNeeds paperNeedsFacts = const PaperNeeds(
    found: [],
    courseInstalled: false,
  );

  /// Each paper's conversation, by paper id.
  final Map<String, List<ThreadMessage>> paperThreads = {};
  PaperSent paperSent = const PaperSent(
    providerLine: '',
    passage: '',
    needsConsent: false,
  );

  @override
  Stream<TurnEvent> paperTurn({
    required PaperTurnRequest request,
    String? apiKey,
  }) {
    paperTurnRequests.add(request);
    return Stream.fromIterable(paperEvents);
  }

  @override
  Future<PaperBrief> paperBrief({
    required String paperId,
    bool? hasText,
  }) async => paperBriefFacts;

  @override
  Future<PaperNeeds> paperNeeds({
    required String paperId,
    PaperPassage? passage,
    String? message,
  }) async {
    calls.add('paperNeeds $paperId');
    return paperNeedsFacts;
  }

  @override
  Future<ThreadPage> paperThread({
    required String paperId,
    String? before,
  }) async {
    final all = paperThreads[paperId] ?? const <ThreadMessage>[];
    final at = before == null ? -1 : all.indexWhere((m) => m.msgId == before);
    return ThreadPage(
      messages: at < 0 ? all : all.sublist(0, at),
      hasMore: false,
    );
  }

  @override
  Future<PaperSent> paperWhatIsSent({
    required PaperTurnRequest request,
  }) async => paperSent;

  @override
  Future<void> clearPaperThread({required String paperId}) async {
    calls.add('clearPaperThread $paperId');
    paperThreads.remove(paperId);
  }

  @override
  Future<String> pageReadingOrder({required List<TextBlock> blocks}) async =>
      blocks.map((b) => b.text).join('\n');

  @override
  Future<bool> looksLikeFormula({required String text}) async => false;

  // ---------------------------------------------------------- slice 12b: figures

  /// The figures the course put on a step, by segment id.
  final Map<String, List<Card>> stepFigures = {};
}

extension on QuizView {
  QuizView copyBlank() => QuizView(
    quizId: quizId,
    prompt: prompt,
    choices: choices,
    attempts: attempts,
  );
}
