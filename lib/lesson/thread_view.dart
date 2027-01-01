import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/parser.dart';
import '../widgets/teacher_line.dart';
import 'ask_result.dart';
import 'ask_text.dart';
import 'turn_text.dart';
import 'turns.dart';

/// One page's conversation, oldest first (UX §6.2).
class ThreadView extends StatelessWidget {
  const ThreadView({
    super.key,
    required this.study,
    required this.messages,
    this.latestKey,
    this.offers = false,
    this.live,
    this.liveAt,
  });

  /// A reply still coming, placed before message [liveAt] (else at the end).
  final Widget? live;
  final int? liveAt;

  /// Offer **Explain it differently** after the model's newest answer.
  final bool offers;

  final StudyController study;
  final List<ThreadMessage> messages;

  /// Put on the newest exchange, so that it can be scrolled into view.
  final Key? latestKey;

  @override
  Widget build(BuildContext context) {
    final lastTeacher = messages.lastIndexWhere(
      (m) => m.role == MessageRole.teacher,
    );
    var latest = messages.lastIndexWhere((m) => m.role == MessageRole.learner);
    if (latest < 0) latest = messages.length - 1;
    final asked = messages.lastIndexWhere((m) => m.role == MessageRole.learner);
    final answered = messages.lastIndexWhere((m) => m.model != null) > asked;
    // One that matched nothing shows nothing beside a model's answer, and is
    // gone once that answer is stored: it takes no buttons from an older one.
    bool hidden(int i) =>
        messages[i].planUpdated == null &&
        resultLine(messages[i].askResult!) == null &&
        _answerFirst(i);
    var lastResult = messages.length - 1;
    while (lastResult >= 0 &&
        (messages[lastResult].askResult == null || hidden(lastResult))) {
      lastResult--;
    }
    // A later question that added nothing leaves the way to the review.
    final toReview = messages.lastIndexWhere(
      (m) => m.askResult != null && leadsToReview(m.askResult!),
    );
    bool acts(int i) => i == lastResult || i == toReview;

    final children = <Widget>[];
    void add(Widget child, {Key? key, double gap = 16}) => children.add(
      Padding(
        key: key,
        padding: EdgeInsets.only(top: children.isEmpty ? 0 : gap),
        child: child,
      ),
    );
    // Results held back to go under the model's answer (R23.10).
    final held = <Widget>[];
    void flush() {
      for (final line in held) {
        add(line, gap: 4);
      }
      held.clear();
    }

    final slot = study.turns.at(study.id, TurnPlace.drawer);
    final liveIndex = live == null
        ? -1
        : math.min(liveAt ?? messages.length, messages.length);
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      if (i == liveIndex) add(live!);
      if (m.role == MessageRole.learner) flush();
      final result = m.askResult;
      if (result != null && m.planUpdated == null && _answerFirst(i)) {
        if (resultLine(result) != null) {
          held.add(
            CollapsedResult(
              study: study,
              result: result,
              msgId: m.msgId,
              newest: acts(i),
            ),
          );
        }
        continue;
      }
      add(
        _turn(context, i, i == lastTeacher, acts(i)),
        key: i == latest ? latestKey : null,
      );
      final retry = m.retryQuestionId;
      if (retry != null &&
          !_picked(i) &&
          study.turns.reading &&
          !study.turns.answering(retry) &&
          slot?.questionId != retry) {
        // It keeps its place while a reply runs, so the text does not move
        // under someone reading back.
        add(
          Align(
            alignment: Alignment.centerRight,
            child: AppButton(
              'Try again',
              onPressed: study.turns.busy || slot != null
                  ? null
                  : () => study.turns.answerAgain(m.pageId, retry, m.textMd),
            ),
          ),
          gap: 4,
        );
      }
      // Under the model's own words, once they are all here.
      if (m.model != null) flush();
      if (study.turns.afterMiss.contains(m.msgId)) {
        add(const TeacherVoice(tag: fromCourse, child: Text(answerKeyLine)));
      }
    }
    if (liveIndex == messages.length) add(live!);
    flush();
    if (offers && answered && study.turns.reading && !study.turns.busy) {
      add(
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            'Explain it differently',
            kind: ButtonKind.outlined,
            onPressed: study.reexplain,
          ),
        ),
        gap: 12,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  /// A model has answered, or is answering, the result at [i].
  bool _answerFirst(int i) {
    final question = messages[i].askResult!.questionId;
    final answered = messages
        .skip(i + 1)
        .takeWhile((m) => m.role != MessageRole.learner)
        .any((m) => m.model != null);
    // A concept the learner picked is not free text (R23.10).
    return !_picked(i - 1) && (answered || study.turns.answering(question));
  }

  /// The message at [i] is a concept the learner picked: it arrives as the
  /// learner turn `<Concept>`, and no model was asked about it.
  bool _picked(int i) {
    if (i < 0 || i + 1 >= messages.length) return false;
    final concept = messages[i + 1].askResult?.classification?.concept.title;
    return messages[i].role == MessageRole.learner &&
        messages[i].textMd == concept;
  }

  Widget _turn(BuildContext context, int i, bool newest, bool actions) {
    final m = messages[i];
    if (m.role == MessageRole.learner) {
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'You',
        child: OwnBlock(child: Text(m.textMd, style: voiceStyle(context))),
      );
    }
    final result = m.askResult;
    if (result != null) {
      final before = i == 0 ? null : messages[i - 1];
      return TeacherVoice(
        tag: onDeviceTag,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (m.planUpdated != null)
              Text(
                m.planUpdated! ? 'Plan updated' : 'No change',
                style: context.text.button,
              ),
            OnDeviceResult(
              study: study,
              result: result,
              msgId: m.msgId,
              // A picked concept arrives as the learner turn "<Concept>".
              typed:
                  before?.role == MessageRole.learner &&
                  before!.textMd != result.classification?.concept.title,
              newest: actions,
              announce: newest,
            ),
          ],
        ),
      );
    }
    final model = m.model;
    final check = m.check;
    final link = m.stepLink;
    return TeacherVoice(
      footnote: model == null ? null : usageLine(model),
      tag: switch (m.source) {
        MessageSource.model when model != null => sourceTag(
          model.model,
          model.host,
        ),
        MessageSource.onDeviceCheck => onDeviceTag,
        _ => fromCourse,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MarkdownView(
            m.stopped ? dropOpenMarks(m.textMd) : m.textMd,
            style: voiceStyle(context),
          ),
          if (check != null) ...[
            const SizedBox(height: 12),
            QuizQuestion(
              study: study,
              quiz: check,
              heading: 'Check from the lesson',
            ),
          ],
          if (link != null)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Go to step ${link.number} · ${link.title}',
                onPressed: () => study.goToId(link.segmentId),
              ),
            ),
          if (m.stopped) Text('stopped', style: context.text.small),
        ],
      ),
    );
  }
}
