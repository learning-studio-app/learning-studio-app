import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/parser.dart';
import '../widgets/teacher_line.dart';
import 'panel_thread.dart';
import 'turn_text.dart';
import 'turns.dart';

/// A turn that is not yet a stored message: waiting, streaming, failed or held
/// at the reply limit.
class LiveTurn extends StatelessWidget {
  const LiveTurn({super.key, required this.study, required this.turn});
  final StudyController study;
  final Turn turn;

  @override
  Widget build(BuildContext context) {
    final reply = _reply(context);
    if (turn.kind != TurnKind.reexplain ||
        study.timesSaid(explainLine) > turn.said) {
      return reply;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          explicitChildNodes: true,
          label: 'You',
          child: const LearnerBubble(explainLine),
        ),
        const SizedBox(height: 16),
        reply,
      ],
    );
  }

  Widget _reply(BuildContext context) {
    final turns = study.turns;
    return TurnBody(
      turn: turn,
      profile: turns.profile,
      limitWords: turn.limit == null ? '' : limitLine(turn.limit!),
      limitActions: [
        AppButton(
          'Keep going',
          kind: ButtonKind.outlined,
          onPressed: () => turns.keepGoing(turn),
        ),
        AppButton('Course only for now', onPressed: turns.stayWithCourse),
      ],
      onRetry: () => turns.retry(turn),
      onTryModel: () => turns.tryModelAgain(turn),
    );
  }
}

/// A turn's words as they arrive, its failure or the reply limit.
class TurnBody extends StatelessWidget {
  const TurnBody({
    super.key,
    required this.turn,
    required this.profile,
    required this.limitWords,
    this.limitActions = const [],
    required this.onRetry,
    required this.onTryModel,
    this.note,
  });

  final Turn turn;
  final ProviderProfile? profile;
  final String limitWords;
  final List<Widget> limitActions;
  final VoidCallback onRetry;
  final VoidCallback onTryModel;

  /// Added to the name row, such as "Practice · not graded".
  final String? note;

  @override
  Widget build(BuildContext context) {
    final failure = turn.failure;
    if (turn.limit != null) {
      return Semantics(
        liveRegion: true,
        child: _said(context, null, _withActions(limitWords, limitActions)),
      );
    }
    if (failure != null) {
      return Semantics(
        liveRegion: true,
        child: _said(
          context,
          null,
          _withActions(failureLine(failure, profile), [
            failure.fellBack
                ? AppButton(
                    'Try the model again',
                    kind: ButtonKind.outlined,
                    onPressed: onTryModel,
                  )
                : AppButton(
                    'Try again',
                    kind: ButtonKind.outlined,
                    onPressed: onRetry,
                  ),
          ]),
        ),
      );
    }
    if (turn.silent && turn.text.isEmpty) return const SizedBox.shrink();
    return _said(
      context,
      [?profile?.model, ?note].join(' · '),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (turn.asking)
            const SizedBox.shrink()
          else if (turn.text.isEmpty && turn.running)
            const Align(alignment: Alignment.centerLeft, child: _Waiting())
          else
            MarkdownView(
              turn.running || turn.stopped
                  ? dropOpenMarks(turn.text)
                  : turn.text,
              style: voiceStyle(context),
            ),
          if (turn.stopped && turn.running)
            Text('stopping…', style: context.text.small),
        ],
      ),
    );
  }

  Widget _said(BuildContext context, String? source, Widget child) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: source == null || source.isEmpty ? 'Teacher' : 'Teacher, $source',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TeacherName(source == '' ? null : source),
        DefaultTextStyle.merge(style: voiceStyle(context), child: child),
      ],
    ),
  );

  Widget _withActions(String line, List<Widget> actions) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(line),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: actions),
    ],
  );
}

/// The wait for a first token: three dots, still when motion is reduced.
class _Waiting extends StatefulWidget {
  const _Waiting();

  @override
  State<_Waiting> createState() => _WaitingState();
}

class _WaitingState extends State<_Waiting>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.layout.reduceMotion ? _pulse.stop() : _pulse.repeat();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Waiting for the model',
    child: ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) {
          if (context.layout.reduceMotion) return const Text('Thinking…');
          return Text('•' * ((_pulse.value * 3).floor() + 1).clamp(1, 3));
        },
      ),
    ),
  );
}

/// What one slot of a page shows for the model: the stream, the failure or the
/// stored reply. Nothing at all without a turn.
class PageTurn extends StatelessWidget {
  const PageTurn({
    super.key,
    required this.study,
    required this.place,
    required this.stored,
    this.top = 16,
    this.bottom = 0,
  });

  final StudyController study;
  final TurnPlace place;

  /// Draws the stored messages once the turn has finished.
  final Widget Function(List<ThreadMessage>) stored;
  final double top;

  /// Room under the words; none is taken when there are none.
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final turn = study.turns.at(study.id, place);
    if (turn == null || (turn.silent && turn.running && turn.text.isEmpty)) {
      return const SizedBox.shrink();
    }
    final done = !turn.running && turn.failure == null && turn.limit == null;
    if (done && turn.messages.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: bottom),
      child: done ? stored(turn.messages) : LiveTurn(study: study, turn: turn),
    );
  }
}
