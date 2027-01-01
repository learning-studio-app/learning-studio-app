import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';
import 'controls.dart';
import 'markdown/markdown_view.dart';

/// The teacher's and learner's type: UI sans, one step above a label.
TextStyle voiceStyle(BuildContext context) => weighted(
  context.text.label.copyWith(fontSize: 15, height: 22 / 15),
  FontWeight.w400,
);

const fromCourse = 'from the course';
const onDeviceTag = 'on-device check';

/// The greeting on Today: the same voice at 18/28, following the reading size.
TextStyle greetingStyle(BuildContext context) {
  // Large text is already large; a bigger voice would push the replies away.
  if (context.layout.largeText) return voiceStyle(context);
  final step = context.text.r - (context.layout.compact ? 17 : 18);
  return voiceStyle(context).copyWith(fontSize: 18 + step, height: 28 / 18);
}

/// The teacher's voice (UX §1): a 2 px accent rule and, below, where the words
/// came from.
class TeacherVoice extends StatelessWidget {
  const TeacherVoice({
    super.key,
    required this.child,
    this.tag = fromCourse,
    this.onTag,
    this.style,
    this.footnote,
    this.trailing,
  });
  final Widget child;

  /// Beside the attribution, such as the button that reads the words aloud.
  final Widget? trailing;
  final String? tag;

  /// Opens what stands behind the [tag].
  final VoidCallback? onTag;

  /// Under the attribution, such as what the reply cost.
  final String? footnote;

  /// Replaces [voiceStyle] for plain text children.
  final TextStyle? style;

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
          DefaultTextStyle.merge(
            style: style ?? voiceStyle(context),
            child: child,
          ),
          if (tag != null) ...[
            const SizedBox(height: 4),
            if (onTag != null)
              Align(
                alignment: Alignment.centerRight,
                child: Tappable(
                  onTap: onTag,
                  child: Text(tag!, style: context.text.small),
                ),
              )
            else if (trailing == null)
              Text(tag!, textAlign: TextAlign.end, style: context.text.small)
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(child: Text(tag!, style: context.text.small)),
                  trailing!,
                ],
              ),
          ],
          if (footnote != null)
            Text(
              footnote!,
              textAlign: TextAlign.end,
              style: context.text.small,
            ),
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
      trailing: LineReader.maybeOf(context)?.button(textMd),
      child: MarkdownView(textMd, style: voiceStyle(context)),
    ),
  );
}

/// Gives the scripted lines below it a button that reads them aloud; absent
/// where nothing can.
class LineReader extends InheritedWidget {
  const LineReader({super.key, required this.button, required super.child});

  final Widget Function(String textMd) button;

  static LineReader? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LineReader>();

  @override
  bool updateShouldNotify(LineReader old) => false;
}
