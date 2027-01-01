import 'package:material_ui/material_ui.dart';

import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'why_this.dart';

/// One of the teacher's lines about what it knows (UX §8.9), with **Why this?**
/// where it is about one topic.
class BeliefLineView extends StatelessWidget {
  const BeliefLineView(this.line, {super.key, required this.seriesId});
  final BeliefLine line;
  final String seriesId;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        liveRegion: true,
        child: TeacherVoice(
          child: MarkdownView(line.text, style: voiceStyle(context)),
        ),
      ),
      if (line.conceptId case final concept?)
        Align(
          alignment: Alignment.centerRight,
          child: LinkText(
            'Why this?',
            onTap: () => showWhyThis(context, seriesId, concept),
          ),
        ),
    ],
  );
}
