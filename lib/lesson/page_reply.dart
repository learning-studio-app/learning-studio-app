import 'package:material_ui/material_ui.dart' hide Card;

import '../cards/card_view.dart';
import '../knowledge/sharing_sheet.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/parser.dart';
import '../widgets/teacher_line.dart';
import 'panel_thread.dart';

/// What the model said under one of the page's own lines: the greeting, the
/// word on a prediction, the close. The same words and cards are in the thread.
class PageReply extends StatelessWidget {
  const PageReply(this.messages, {super.key, required this.study});
  final List<ThreadMessage> messages;
  final StudyController study;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, m)
          in messages
              .where((m) => m.textMd.isNotEmpty || m.cards.isNotEmpty)
              .indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: TeacherVoice(
            tag: messageSource(m),
            onTag: m.model?.readPages ?? false
                ? () => showWhatIsSent(context)
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (m.textMd.isNotEmpty)
                  MarkdownView(
                    m.stopped ? dropOpenMarks(m.textMd) : m.textMd,
                    style: voiceStyle(context),
                  ),
                for (final (j, card) in m.cards.indexed)
                  Padding(
                    padding: EdgeInsets.only(
                      top: j > 0 || m.textMd.isNotEmpty ? 8 : 0,
                    ),
                    child: CardView(
                      key: ValueKey('card:${m.msgId}:$j'),
                      study: study,
                      message: m,
                      card: card,
                    ),
                  ),
              ],
            ),
          ),
        ),
    ],
  );
}
