import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import 'controls.dart';
import 'markdown/markdown_view.dart';
import 'teacher_line.dart';

/// The recap page (R22.6, UX §5.5): the lesson's facts in the teacher's voice,
/// then [body], then the hand-off under "Next time".
class RecapFactsBlock extends StatelessWidget {
  const RecapFactsBlock({super.key, required this.facts, this.body});

  final RecapFacts facts;

  /// The authored recap, when this block composes the whole page.
  final Widget? body;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (facts.sentences.isNotEmpty)
        TeacherVoice(
          child: MarkdownView(
            facts.sentences.join(' '),
            style: voiceStyle(context),
          ),
        ),
      if (body != null) ...[const SizedBox(height: 24), body!],
      if (facts.handoffMd case final next? when next.isNotEmpty) ...[
        const SectionTitle('Next time', top: 24),
        MarkdownView(next, style: context.text.body),
      ],
    ],
  );
}
