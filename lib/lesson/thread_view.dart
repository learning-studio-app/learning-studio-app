import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/quiz_question.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'ask_result.dart';
import 'turn_text.dart';

/// One page's conversation, oldest first (UX §6.2).
class ThreadView extends StatelessWidget {
  const ThreadView({
    super.key,
    required this.study,
    required this.messages,
    this.latestKey,
    this.offers = false,
  });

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < messages.length; i++) ...[
          Padding(
            key: i == latest ? latestKey : null,
            padding: EdgeInsets.only(top: i == 0 ? 0 : 16),
            child: _turn(context, i, i == lastTeacher),
          ),
          if (study.turns.afterMiss.contains(messages[i].msgId))
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: TeacherVoice(tag: fromCourse, child: Text(answerKeyLine)),
            ),
        ],
        if (offers && answered && study.turns.reading && !study.turns.busy)
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              'Explain it differently',
              kind: ButtonKind.outlined,
              onPressed: study.reexplain,
            ),
          ),
      ],
    );
  }

  Widget _turn(BuildContext context, int i, bool newest) {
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
              newest: newest,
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
          MarkdownView(m.textMd, style: voiceStyle(context)),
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
          if (model != null) Text(usageLine(model), style: context.text.small),
        ],
      ),
    );
  }
}
