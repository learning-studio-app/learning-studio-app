import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';

String severityWord(Severity s) => switch (s) {
  Severity.minor => 'Small gap',
  Severity.moderate => 'Gap',
  Severity.severe => 'Deep gap',
  Severity.stretch => 'Ahead of the course',
  Severity.tangent => 'Outside this lecture',
  Severity.onLevel => 'On level',
};

Color severityColor(AppColors c, Severity s) => switch (s) {
  Severity.minor => c.sevMinor,
  Severity.moderate => c.sevModerate,
  Severity.severe => c.sevSevere,
  Severity.stretch => c.stretch,
  Severity.tangent => c.ink3,
  Severity.onLevel => c.success,
};

String probeWords(Probe p) => switch (p) {
  Probe.definitional => 'asked what it is',
  Probe.procedural => 'asked how to do it',
  Probe.conceptual => 'asked why',
  Probe.analytical => 'asked for analysis',
};

String relationWords(Relation r, String? taughtIn) => switch (r) {
  Relation.taught => 'taught in this lecture',
  Relation.reviewed => 'reviewed in this lecture',
  Relation.assumed => 'assumed by this lecture',
  Relation.ancestor => 'a prerequisite further back',
  Relation.future => 'taught later, in ${taughtIn ?? 'a later lecture'}',
  Relation.unrelated => "not on this lecture's path",
};

String conceptStatusWord(ConceptStatus s) => switch (s) {
  ConceptStatus.unknown => 'No observations yet',
  ConceptStatus.developing => 'Developing',
  ConceptStatus.proficient => 'Proficient',
  ConceptStatus.mastered => 'Mastered',
  ConceptStatus.gapOpen => 'Open gap',
  ConceptStatus.remediating => 'In review',
};

String kindName(StepKind k) => switch (k) {
  StepKind.reading => 'Reading',
  StepKind.video => 'Video',
  StepKind.manim => 'Animation',
  StepKind.diagram => 'Diagram',
  StepKind.paper => 'Paper',
  StepKind.exercise => 'Exercise',
  StepKind.quiz => 'Check',
  StepKind.break_ => 'Break',
  StepKind.recap => 'Recap',
};

IconData kindIcon(StepKind k) => switch (k) {
  StepKind.reading => Icons.article_outlined,
  StepKind.video => Icons.smart_display_outlined,
  StepKind.manim => Icons.animation_outlined,
  StepKind.diagram => Icons.account_tree_outlined,
  StepKind.paper => Icons.description_outlined,
  StepKind.exercise => Icons.code_outlined,
  StepKind.quiz => Icons.checklist_outlined,
  StepKind.break_ => Icons.coffee_outlined,
  StepKind.recap => Icons.flag_outlined,
};

/// ◔ ◑ ● for gaps, ✓ / ↗ / dashed circle for the rest (UX §9.3).
class SeverityMark extends StatelessWidget {
  const SeverityMark(this.severity, {super.key, this.size = 12});
  final Severity severity;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: severityWord(severity),
    child: CustomPaint(
      size: Size.square(size),
      painter: _SeverityPainter(
        severity,
        severityColor(context.colors, severity),
      ),
    ),
  );
}

class _SeverityPainter extends CustomPainter {
  _SeverityPainter(this.severity, this.color);
  final Severity severity;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(0.75);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color;
    switch (severity) {
      case Severity.minor || Severity.moderate || Severity.severe:
        final sweep = switch (severity) {
          Severity.minor => math.pi / 2,
          Severity.moderate => math.pi,
          _ => math.pi * 2,
        };
        canvas.drawOval(rect, stroke);
        canvas.drawArc(rect, -math.pi / 2, sweep, true, Paint()..color = color);
      case Severity.tangent:
        for (var i = 0; i < 6; i++) {
          canvas.drawArc(rect, i * math.pi / 3, math.pi / 6, false, stroke);
        }
      case Severity.onLevel:
        canvas.drawPath(
          Path()
            ..moveTo(size.width * .1, size.height * .55)
            ..lineTo(size.width * .4, size.height * .85)
            ..lineTo(size.width * .9, size.height * .2),
          stroke,
        );
      case Severity.stretch:
        canvas.drawPath(
          Path()
            ..moveTo(size.width * .15, size.height * .85)
            ..lineTo(size.width * .85, size.height * .15)
            ..moveTo(size.width * .3, size.height * .15)
            ..lineTo(size.width * .85, size.height * .15)
            ..lineTo(size.width * .85, size.height * .7),
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_SeverityPainter old) =>
      old.severity != severity || old.color != color;
}

class Ladder extends StatelessWidget {
  const Ladder({
    super.key,
    required this.filled,
    required this.total,
    required this.label,
  });

  factory Ladder.mastery(ConceptStatus status, {Key? key}) => Ladder(
    key: key,
    total: 3,
    filled: switch (status) {
      ConceptStatus.developing => 1,
      ConceptStatus.proficient => 2,
      ConceptStatus.mastered => 3,
      _ => 0,
    },
    label: conceptStatusWord(status),
  );

  final int filled;
  final int total;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < total; i++)
          Container(
            width: 4,
            height: 6 + i * (total > 3 ? 2 : 3),
            margin: const EdgeInsets.only(right: 2),
            decoration: BoxDecoration(
              color: i < filled ? context.colors.ink2 : null,
              border: Border.all(
                color: i < filled
                    ? context.colors.ink2
                    : context.colors.ruleStrong,
              ),
            ),
          ),
      ],
    ),
  );
}
