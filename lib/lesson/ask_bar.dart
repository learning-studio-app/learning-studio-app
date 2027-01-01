import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_mark.dart';
import 'voice_widgets.dart';

const askBarKey = ValueKey('ask bar');
const askBarLabel = 'Ask your teacher';
const replyingLabel = 'Replying…';

/// The narrow window's way in: it looks like the message box at rest
/// (UX §5.4). While a session runs it says what voice is doing.
class AskBar extends StatefulWidget {
  const AskBar({super.key, required this.study});
  final StudyController study;

  @override
  State<AskBar> createState() => _AskBarState();
}

class _AskBarState extends State<AskBar> {
  double _drag = 0;

  StudyController get study => widget.study;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final speech = study.app.services.speech.canSpeak;
    final own = !study.withTeacher;
    return GestureDetector(
      excludeFromSemantics: true,
      onVerticalDragStart: (_) => _drag = 0,
      onVerticalDragUpdate: (d) => _drag += d.delta.dy,
      // Pulled up, it opens without the keyboard.
      onVerticalDragEnd: (_) {
        if (_drag < -12) {
          study.pinReply();
          study.openPanel();
        }
      },
      child: Container(
        key: askBarKey,
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: c.ruleStrong),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListenableBuilder(
          listenable: Listenable.merge([study, if (speech) study.voice]),
          builder: (context, _) {
            // Under the open sheet it says and offers nothing: the message
            // box has both.
            if (study.askOpen) return const SizedBox(height: 46);
            if (speech && study.voice.showStrip) {
              return Tappable(
                onTap: study.openPanel,
                child: VoiceRow(study: study, compact: true),
              );
            }
            final replying = study.turns.speaking;
            final text = replying
                ? replyingLabel
                : own
                ? 'Ask'
                : askBarLabel;
            return Row(
              children: [
                Expanded(
                  child: Tappable(
                    onTap: study.openAsk,
                    radius: 24,
                    label: study.unread ? '$text, unread' : text,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Row(
                        children: [
                          TeacherMark(unread: study.unread),
                          const SizedBox(width: 8),
                          Flexible(
                            child: _Fitting(
                              text,
                              short: replying ? replyingLabel : 'Ask',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (speech) TalkButton(study: study),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The whole line, or its short form where it would be cut.
class _Fitting extends StatelessWidget {
  const _Fitting(this.text, {required this.short});
  final String text;
  final String short;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final style = context.text.label.copyWith(color: context.colors.ink3);
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout(maxWidth: room.maxWidth);
      final cut = painter.didExceedMaxLines;
      painter.dispose();
      return Text(
        cut ? short : text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    },
  );
}

/// The collapsed panel's button: the teacher mark, with a dot for the unread.
class TeacherButton extends StatelessWidget {
  const TeacherButton({super.key, required this.study, this.size = 48});
  final StudyController study;
  final double size;

  @override
  Widget build(BuildContext context) => Tappable(
    onTap: () {
      study.pinReply();
      study.openPanel();
    },
    label: [
      askBarLabel,
      if (study.turns.speaking) 'replying',
      if (study.unread) 'unread',
    ].join(', '),
    tooltip: context.layout.keys ? '$askBarLabel  /' : askBarLabel,
    minWidth: size,
    minHeight: size,
    radius: size / 2,
    alignment: Alignment.center,
    child: TeacherMark(size: 40, unread: study.unread),
  );
}

/// Voice while the panel beside the page is collapsed: a pill above the dock.
class VoicePill extends StatelessWidget {
  const VoicePill({super.key, required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: study.voice,
    builder: (context, _) {
      if (!study.voice.showStrip) return const SizedBox.shrink();
      final c = context.colors;
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Material(
          key: const ValueKey('voice pill'),
          color: c.surface,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: c.ruleStrong),
            borderRadius: BorderRadius.circular(22),
          ),
          clipBehavior: Clip.antiAlias,
          child: Tappable(
            onTap: study.openPanel,
            child: VoiceRow(study: study, compact: true),
          ),
        ),
      );
    },
  );
}
