/// What the teacher does differently in a lesson because of what it knows of
/// the learner (R30.U2–U9, UX §7.10.6). The core writes every line; this
/// holds what has been shown and answered. Nothing here runs on one's own pace.
library;

import 'package:flutter/widgets.dart';

import '../app/utc_offset.dart';
import '../knowledge/fluency_question.dart';
import '../knowledge/refresher_run.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';

/// One of the core's own questions: the return check or **One more check**.
class ConceptAsk {
  ConceptAsk(this.question);
  ConceptQuestion question;

  /// **Try it** or **One more check** was pressed.
  bool started = false;
  bool skipped = false;
  final state = QuizState();

  /// The answer to [question], once given.
  ConceptCheckResult? result;

  /// Earlier tries, each followed by its short version.
  final List<(ConceptAsk, ConceptCheckResult)> before = [];

  /// It has said all it has to say.
  bool get done => skipped || (result != null && result!.next == null);
}

class StepKnowledge {
  StepKnowledge(this.plan)
    : returned = plan.returnCheck == null
          ? null
          : ConceptAsk(plan.returnCheck!),
      oneMore = plan.oneMoreCheck == null
          ? null
          : ConceptAsk(plan.oneMoreCheck!);
  final StepPlan plan;
  final ConceptAsk? returned;
  final ConceptAsk? oneMore;

  /// Check first: `null` while offered, `true` trying, `false` explained.
  bool? trying;

  /// The explanation is folded under **Show the explanation**.
  bool folded = false;
  bool unfolded = false;
}

class LessonKnowledge {
  LessonKnowledge(this.study);
  final StudyController study;

  LessonOpening? opening;

  /// The page the lesson was opened on, which carries the opening.
  String? openingPage;

  /// The refresher offer was taken up or turned down.
  bool offered = false;

  /// F1 was answered or skipped; [fluencyReply] is what the teacher said back.
  bool fluencyDone = false;
  BeliefLine? fluencyReply;

  final Map<String, StepKnowledge> steps = {};

  /// The chips tapped, by page and the reply to them. The core keeps only the
  /// teacher's line, so the learner's is held here.
  final Map<(String, String), String> chosen = {};

  void choose(String page, String said, BeliefLine reply) =>
      chosen[(page, reply.text)] = said;

  /// N-plan, at the recap.
  BeliefLine? recap;
  bool recapAnswered = false;
  bool _recapAsked = false;
  String? recapPage;

  /// The sentences added to topic pages, shown at the recap.
  List<RecapSentence> added = [];

  /// M1 or M2 was replied to; `changing` asks the four choices again.
  final Set<String> mismatchAnswered = {};
  final Set<String> changing = {};

  /// H1 under **That lost me**, by page.
  final Map<String, HelpNote> help = {};

  /// The core keeps a lesson's lines in its conversation: read them in.
  Future<void> _said([BeliefLine? line]) async {
    if (line != null) await study.reloadThread();
  }

  /// Something was erased, corrected or paused: nothing shown here stands on
  /// what is known any more. The opening is not asked a second time.
  void forget() {
    opening = null;
    fluencyDone = true;
    fluencyReply = null;
    steps.clear();
    recap = null;
    recapAnswered = false;
    added = [];
    help.clear();
    changing.clear();
    chosen.clear();
    for (final state in study.quizzes.values) {
      state
        ..certainty = null
        ..note = null;
    }
  }

  StepKnowledge? of(String segmentId) =>
      study.withTeacher ? steps[segmentId] : null;

  /// **One more check** comes after the step's own checks, not beside them.
  bool checksAnswered(StepView step) =>
      step.quizzes.every((q) => study.quizState(q).verdictFor(q) != null);

  /// **One more check** waits on the page, so Continue is not the filled
  /// button.
  bool get oneMorePending {
    final ask = of(study.id)?.oneMore;
    return ask != null && !ask.done && checksAnswered(study.anchorStep);
  }

  /// Failing to read what is known never stops the lesson.
  Future<T?> _try<T>(Future<T?> Function() call) async {
    try {
      tellUtcOffset(study.studio);
      return await call();
    } on StudioError catch (e) {
      study.app.handle(e);
      return null;
    }
  }

  /// The recap's sentences, as they now stand.
  Future<void> readAdded() async {
    added =
        await _try(
          () => study.studio.recapSentences(
            seriesId: study.seriesId,
            lectureId: study.lectureId,
          ),
        ) ??
        [];
    study.notify();
  }

  Future<void> arrive(StepView step) async {
    if (!study.withTeacher) return;
    // **Pause**: the lesson is the same for everyone (R30.U10).
    if (await _try(study.studio.paused) == true) return;
    final page = step.segmentId;
    final series = study.seriesId, lecture = study.lectureId;
    if (openingPage == null) {
      openingPage = page;
      opening = await _try(
        () => study.studio.lessonOpening(
          seriesId: series,
          lectureId: lecture,
          stepId: page,
        ),
      );
      await _said(opening?.lines.firstOrNull ?? opening?.fluency);
    }
    if (!steps.containsKey(page)) {
      final plan = await _try(
        () => study.studio.stepPlan(
          seriesId: series,
          lectureId: lecture,
          stepId: page,
        ),
      );
      if (plan != null) {
        steps[page] = StepKnowledge(plan);
        await _said(plan.line);
      }
    }
    if (step.kind == StepKind.recap) await readAdded();
    if (step.kind == StepKind.recap && !_recapAsked) {
      _recapAsked = true;
      recap = await _try(
        () => study.studio.recapNudge(seriesId: series, lectureId: lecture),
      );
      recapPage = page;
      await _said(recap);
    }
  }

  /// Moving on: an unanswered fluency question counts as **Skip**, and an
  /// unanswered "what makes you sure?" as ignored.
  void left(String page) {
    final ask = opening?.fluency;
    if (page == openingPage && ask?.areaId != null && !fluencyDone) {
      fluencyDone = true;
      _try(
        () => study.studio.skipFluency(
          seriesId: study.seriesId,
          areaId: ask!.areaId!,
        ),
      );
    }
    for (final state in study.quizzes.values) {
      if (state.certainty == null) continue;
      state
        ..certainty = null
        ..certaintyAsked = false;
      answerNudge(NudgeReply.ignored);
    }
    if (page == recapPage && recap != null && !recapAnswered) {
      recapAnswered = true;
      answerNudge(NudgeReply.ignored, NudgeKind.plan);
    }
  }

  /// The check **Try the check** puts first, as the core named it.
  QuizView? checkFirst(StepPlan plan) {
    for (final item in study.items) {
      if (item case TimelineItem_Step(:final field0)) {
        for (final quiz in field0.quizzes) {
          if (quiz.quizId == plan.checkQuizId) return quiz;
        }
      }
    }
    return null;
  }

  /// F1, while it waits for an answer on the page shown.
  BeliefLine? get asking {
    final ask = opening?.fluency;
    return openingPage == study.id && !fluencyDone && ask?.areaId != null
        ? ask
        : null;
  }

  /// The refresher offered on the page shown, until it is answered.
  RefresherCard? get offering =>
      openingPage == study.id &&
          !offered &&
          (opening?.lines.any((l) => l.id == LineId.o1) ?? false)
      ? opening?.refresher
      : null;

  /// F1 answered aloud; `null` is **Skip**.
  Future<void> sayFluency(FluencyLevel? level) async {
    final area = asking?.areaId;
    if (area == null) return;
    BeliefLine? reply;
    await _try(() async {
      if (level == null) {
        await study.studio.skipFluency(seriesId: study.seriesId, areaId: area);
      } else {
        reply = await study.studio.declareFluency(
          seriesId: study.seriesId,
          areaId: area,
          level: level,
          lectureId: study.lectureId,
          stepId: openingPage,
        );
      }
      fluencyDone = true;
      return true;
    });
    fluencyReply = reply;
    if (reply != null) choose(openingPage!, fluencyChoices[level]!, reply!);
    await _said(reply);
    study.notify();
  }

  /// **Do it now**. Left half way, the offer is still there.
  Future<void> doRefresher(BuildContext context) async {
    final card = opening?.refresher;
    if (card == null) return;
    final done = await RefresherRunScreen.open(
      context,
      seriesId: study.seriesId,
      refresherId: card.refresherId,
    );
    if (!done) return;
    offered = true;
    study.notify();
  }

  Future<void> respondRefresher(RefresherChoice choice) async {
    final card = opening?.refresher;
    if (card == null) return;
    offered = true;
    study.notify();
    await _try(
      () => study.studio.respondRefresher(
        seriesId: study.seriesId,
        refresherId: card.refresherId,
        lectureId: study.lectureId,
        choice: choice,
      ),
    );
  }

  Future<void> answerConcept(ConceptAsk ask) async {
    final choice = ask.state.selected;
    if (choice == null || ask.state.busy) return;
    ask.state.busy = true;
    final result = await _try(
      () => study.studio.answerConceptCheck(
        answer: ConceptCheckAnswer(
          seriesId: study.seriesId,
          lectureId: study.lectureId,
          stepId: study.anchorStep.segmentId,
          conceptId: ask.question.conceptId,
          quizId: ask.question.quizId,
          answerIndex: choice,
          confidence: ask.state.confidence,
        ),
      ),
    );
    ask.state.busy = false;
    if (result != null) {
      ask.result = result;
      ask.state.result = QuizResult(
        verdict: QuizVerdict(
          correct: result.correct,
          answerIndex: choice,
          correctIndex: result.correctIndex,
          explanation: result.explanationMd,
          highConfidenceMiss: false,
        ),
        closedGaps: const [],
        openedGaps: const [],
      );
      await _said(result.line);
    }
    study.notify();
  }

  /// The next try after the short version.
  void nextTry(ConceptAsk ask) {
    final result = ask.result;
    if (result?.next == null) return;
    final old = ConceptAsk(ask.question)..state.result = ask.state.result;
    old.state.selected = ask.state.selected;
    ask.before.add((old, result!));
    ask
      ..question = result.next!
      ..result = null;
    ask.state
      ..selected = null
      ..confidence = null
      ..result = null;
    study.notify();
  }

  /// C1, before a result is shown. `null`: show it at once.
  Future<BeliefLine?> beforeReveal(QuizView quiz, Confidence? confidence) =>
      _try(
        () => study.studio.beforeReveal(
          seriesId: study.seriesId,
          lectureId: study.lectureId,
          stepId: study.anchorStep.segmentId,
          quizId: quiz.quizId,
          confidence: confidence,
        ),
      );

  Future<AnswerNote?> answerNote(String stepId, QuizView quiz) => _try(
    () => study.studio.answerNote(
      seriesId: study.seriesId,
      lectureId: study.lectureId,
      stepId: stepId,
      quizId: quiz.quizId,
      triedFirst: steps[stepId]?.trying == true,
    ),
  );

  Future<void> answerNudge(
    NudgeReply reply, [
    NudgeKind kind = NudgeKind.checkCertainty,
  ]) async {
    await _try(
      () => study.studio.answerNudge(
        seriesId: study.seriesId,
        lectureId: study.lectureId,
        kind: kind,
        reply: reply,
      ),
    );
  }

  Future<void> answerMismatch(BeliefLine line, MismatchReply reply) async {
    final area = line.areaId;
    mismatchAnswered.add(line.text);
    if (reply == MismatchReply.changeIt) changing.add(line.text);
    study.notify();
    if (area == null) return;
    await _try(
      () => study.studio.answerMismatch(
        seriesId: study.seriesId,
        areaId: area,
        // The reply holds for the lesson it was said in.
        lectureId: study.lectureId,
        reply: reply,
      ),
    );
  }

  Future<void> lostMe(String page, String stepId) async {
    if (!study.withTeacher) return;
    final note = await _try(
      () => study.studio.lostMeNote(
        seriesId: study.seriesId,
        lectureId: study.lectureId,
        stepId: stepId,
      ),
    );
    if (note != null) help[page] = note;
  }

  Future<void> planReturn(PlanWhen when) async {
    recapAnswered = true;
    study.notify();
    await _try(
      () => study.studio.planReturn(
        seriesId: study.seriesId,
        lectureId: study.lectureId,
        when: when,
      ),
    );
  }
}
