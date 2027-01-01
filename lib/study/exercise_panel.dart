import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import 'study_controller.dart';

class ExercisePanel extends StatelessWidget {
  const ExercisePanel({
    super.key,
    required this.study,
    required this.step,
    this.inset = 0,
    this.bleed = false,
  });

  final StudyController study;
  final StepView step;
  final double inset;
  final bool bleed;

  Widget _pad(Widget child) => Padding(
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final layout = context.layout;
    final e = step.exercise!;
    final hintsKey = 'hints:${e.exerciseId}';
    final difficulty = e.difficulty.isEmpty
        ? ''
        : '${e.difficulty[0].toUpperCase()}${e.difficulty.substring(1)}';
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final commands = windows ? e.commandsPowershell : e.commandsPosix;
    final desktop =
        windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
    final status = e.status == ExerciseStatus.testsPassed
        ? ExerciseStatus.selfReportedDone
        : e.status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pad(
          Text(
            [
              difficulty,
              '${mins(e.estMin)} in class',
              if (e.homeworkMin > 0) '${mins(e.homeworkMin)} homework',
            ].where((s) => s.isNotEmpty).join(' · '),
            style: context.text.small,
          ),
        ),
        _pad(const SectionTitle('Task', top: 16)),
        MarkdownView(e.briefMd, inset: inset, bleed: bleed),
        _pad(const SectionTitle('Done when', top: 24)),
        _pad(
          Container(
            color: c.sunken,
            padding: const EdgeInsets.all(12),
            child: MarkdownView(e.doneWhenMd, style: context.text.bodySmall),
          ),
        ),
        if (e.functions.isNotEmpty) ...[
          _pad(const SectionTitle('Functions', top: 24)),
          _pad(
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final f in e.functions)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: c.sunken,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(f, style: context.text.code),
                  ),
              ],
            ),
          ),
        ],
        if (e.hintsMd != null)
          _pad(
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Disclosure(
                title: 'Show hints',
                open: study.open.contains(hintsKey),
                onToggle: () {
                  study.toggle(hintsKey);
                  if (study.open.contains(hintsKey)) {
                    unawaited(study.hintShown(step.segmentId));
                  }
                },
                child: MarkdownView(e.hintsMd!, style: context.text.bodySmall),
              ),
            ),
          ),
        if (!layout.expanded) ...[
          _pad(
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text(
                'Labs run on a computer. Read the task and plan your approach '
                'here; mark it done after you have run the tests.',
                style: context.text.label.copyWith(color: c.ink2),
              ),
            ),
          ),
          if (e.starterFile != null)
            _pad(_CopyLine('Starter file: ', e.starterFile!)),
          if (desktop && commands.isNotEmpty)
            _pad(
              Text(
                'Widen the window to see the commands.',
                style: context.text.small,
              ),
            ),
        ] else ...[
          if (commands.isNotEmpty) ...[
            _pad(const SectionTitle('Run it yourself', top: 24)),
            for (final line in commands) _pad(_CopyLine('', line)),
            _pad(
              Text(
                'Learning Studio does not run code. Run these in your own '
                'terminal.',
                style: context.text.small,
              ),
            ),
          ],
          for (final (label, file) in [
            ('Starter file: ', e.starterFile),
            ('Test file: ', e.testFile),
          ])
            if (file != null) _pad(_CopyLine(label, file)),
        ],
        _pad(const SectionTitle('Status', top: 24)),
        _pad(
          Segmented<ExerciseStatus>(
            options: const {
              ExerciseStatus.notStarted: 'Not started',
              ExerciseStatus.inProgress: 'In progress',
              ExerciseStatus.selfReportedDone: 'Done',
            },
            value: status,
            onChanged: (s) => study.setExercise(step, s),
          ),
        ),
        if (status == ExerciseStatus.selfReportedDone)
          _pad(
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Self-reported', style: context.text.small),
            ),
          ),
      ],
    );
  }
}

class _CopyLine extends StatelessWidget {
  const _CopyLine(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Container(
      color: context.colors.sunken,
      padding: const EdgeInsets.only(left: 12),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: label, style: context.text.label),
                  TextSpan(text: value, style: context.text.code),
                ],
              ),
            ),
          ),
          AppIconButton(
            Icons.copy_outlined,
            label: 'Copy $value',
            onPressed: () => Clipboard.setData(ClipboardData(text: value)),
          ),
        ],
      ),
    ),
  );
}
