import 'package:material_ui/material_ui.dart';

import '../knowledge/sharing_sheet.dart';
import '../src/rust/api/types.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/parser.dart';
import '../widgets/teacher_line.dart';
import 'panel_thread.dart';

/// What the model said under one of the page's own lines: the greeting, the
/// word on a prediction, the close. The same words are in the thread.
class PageReply extends StatelessWidget {
  const PageReply(this.messages, {super.key});
  final List<ThreadMessage> messages;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, m) in messages.where((m) => m.textMd.isNotEmpty).indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: TeacherVoice(
            tag: messageSource(m),
            onTag: m.model?.readPages ?? false
                ? () => showWhatIsSent(context)
                : null,
            child: MarkdownView(
              m.stopped ? dropOpenMarks(m.textMd) : m.textMd,
              style: voiceStyle(context),
            ),
          ),
        ),
    ],
  );
}
