import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../theme/theme.dart';

/// The teacher speaking: UI sans beside a 2 px accent rule, tagged with where
/// the words came from (UX §1). Announced as one turn, with its source.
class TeacherVoice extends StatelessWidget {
  const TeacherVoice(
    this.text, {
    super.key,
    this.source = 'from the course',
    this.large = false,
  });

  final String text;
  final String source;

  /// The greeting on Today, 18/28 instead of 16/24.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Follows the reading-size setting by the same step as course prose.
    final step = context.text.r - (context.layout.compact ? 17 : 18);
    final size = (large ? 18 : 16) + step;
    final style = weighted(
      context.text.label.copyWith(
        fontSize: size,
        height: large ? 28 / 18 : 24 / 16,
      ),
      FontWeight.w400,
    );
    return Semantics(
      container: true,
      label: 'Teacher, $source: $text',
      child: ExcludeSemantics(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.only(left: 16),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: c.accent, width: 2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: style),
              const SizedBox(height: 8),
              Text(source, style: context.text.small),
            ],
          ),
        ),
      ),
    );
  }
}
