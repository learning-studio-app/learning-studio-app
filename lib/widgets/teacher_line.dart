import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';
import 'markdown/markdown_view.dart';

/// The teacher's and learner's type: UI sans, one step above a label.
TextStyle voiceStyle(BuildContext context) => weighted(
  context.text.label.copyWith(fontSize: 15, height: 22 / 15),
  FontWeight.w400,
);

const fromCourse = 'from the course';
const onDeviceTag = 'on-device check';

/// The teacher's voice (UX §1): a 2 px accent rule and, below, where the words
/// came from.
class TeacherVoice extends StatelessWidget {
  const TeacherVoice({super.key, required this.child, this.tag = fromCourse});
  final Widget child;
  final String? tag;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: 'Teacher',
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.only(left: 12),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: context.colors.accent, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DefaultTextStyle.merge(style: voiceStyle(context), child: child),
          if (tag != null) ...[
            const SizedBox(height: 4),
            Text(tag!, textAlign: TextAlign.end, style: context.text.small),
          ],
        ],
      ),
    ),
  );
}

/// A scripted line at the top of a page.
class TeacherLineView extends StatelessWidget {
  const TeacherLineView(this.textMd, {super.key});
  final String textMd;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: TeacherVoice(
      child: MarkdownView(textMd, style: voiceStyle(context)),
    ),
  );
}
