import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/marks.dart';
import '../widgets/markdown/maths.dart';

/// A saved question with what came of it (R9.7).
class QuestionTile extends StatelessWidget {
  const QuestionTile(this.question, {super.key});
  final QuestionView question;

  @override
  Widget build(BuildContext context) {
    final c = question.classification;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(question.questionText, style: context.text.bodySmall),
          Text(
            [
              if (question.stepNumber != null) 'Step ${question.stepNumber}',
              date(question.askedAt),
              if (c != null)
                plainLabel(
                  context,
                  '${c.concept.title}: ${severityWord(c.severity)}',
                ),
              if (c == null) 'No concept matched',
            ].join(' · '),
            style: context.text.small,
          ),
          if (question.answerMd != null)
            MarkdownView(question.answerMd!, style: context.text.bodySmall),
        ],
      ),
    );
  }
}
