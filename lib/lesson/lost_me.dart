import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/marks.dart';
import '../widgets/teacher_line.dart';

const lostQuestion =
    'This step leans on a few earlier ideas. Which one feels shaky?';
const lostQuestionOne =
    'This step leans on one earlier idea. Is that the shaky part?';
const lostOwnWords = 'Then tell me what is unclear, in your own words.';

/// **That lost me** (UX §6.4): a teacher turn with the concepts the step leans
/// on.
class LostMePicker extends StatelessWidget {
  const LostMePicker({super.key, required this.study, required this.state});
  final StudyController study;
  final LostState state;

  @override
  Widget build(BuildContext context) {
    final rows = state.rows;
    return Semantics(
      liveRegion: true,
      child: TeacherVoice(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rows.isNotEmpty) ...[
              Text(rows.length == 1 ? lostQuestionOne : lostQuestion),
              const SizedBox(height: 8),
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _Concept(study: study, row: row),
                ),
              Wrap(
                spacing: 8,
                children: [
                  AppButton('None of these', onPressed: study.noneOfThese),
                  // Once something is answered below, the button moves there.
                  if (study.turns.reading && study.thread.length <= state.at)
                    AppButton(
                      'Explain it differently',
                      onPressed: study.reexplain,
                    ),
                ],
              ),
            ],
            if (rows.isEmpty || state.none)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: const Text(lostOwnWords),
              ),
          ],
        ),
      ),
    );
  }
}

class _Concept extends StatelessWidget {
  const _Concept({required this.study, required this.row});
  final StudyController study;
  final ConceptRow row;

  @override
  Widget build(BuildContext context) {
    final gap = row.openGapSeverity;
    final state = gap == null
        ? conceptStatusWord(row.status)
        : severityWord(gap);
    return Tappable(
      onTap: () => study.chooseLost(row.conceptId),
      label: '${row.title}, $state',
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: context.colors.ruleStrong),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            Expanded(child: Text(row.title, style: voiceStyle(context))),
            const SizedBox(width: 12),
            gap == null ? Ladder.mastery(row.status) : SeverityMark(gap),
          ],
        ),
      ),
    );
  }
}
