import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/marks.dart';
import 'ask_text.dart';

/// Composer, then result, in the same container (UX §6.2, §6.3).
class AskPanel extends StatelessWidget {
  const AskPanel({super.key, required this.study, this.tight = false});
  final StudyController study;

  /// The keyboard is up: header, field and Send only.
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final state = study.askState;
    return FocusTraversalGroup(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text('Ask about this', style: context.text.button),
                  ),
                ),
                AppIconButton(
                  Icons.close,
                  label: 'Close Ask',
                  shortcut: 'Esc',
                  onPressed: study.closeAsk,
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              key: ValueKey(state.requestId),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: state.result == null
                  ? _Composer(
                      key: ValueKey(state.requestId),
                      study: study,
                      state: state,
                      tight: tight,
                    )
                  : _Result(study: study, state: state),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin(this.state);
  final AskState state;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      border: Border.all(color: context.colors.mark),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      '◈ ${state.pinLabel}'
      '${state.mediaTimeS == null ? '' : ' · ${timecode(state.mediaTimeS!)}'}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: context.text.small.copyWith(color: context.colors.mark),
    ),
  );
}

class _Composer extends StatefulWidget {
  const _Composer({
    super.key,
    required this.study,
    required this.state,
    required this.tight,
  });

  final StudyController study;
  final AskState state;
  final bool tight;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  late final _text = TextEditingController(text: widget.state.draft);
  final _focus = FocusNode(debugLabel: 'question');

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final study = widget.study;
    final tutor = AppScope.of(context).apiKey != null;
    final canSend = state.draft.trim().isNotEmpty && !state.sending;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            study.send,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): study.send,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.tight) ...[
            Align(alignment: Alignment.centerLeft, child: _Pin(state)),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _text,
            focusNode: _focus,
            autofocus: true,
            minLines: 3,
            maxLines: widget.tight ? 3 : 8,
            maxLength: 4000,
            style: context.text.bodySmall,
            decoration: const InputDecoration(
              hintText: 'What is unclear?',
              counterText: '',
            ),
            onChanged: (v) => setState(() => state.draft = v),
          ),
          const SizedBox(height: 8),
          if (!widget.tight)
            Text(
              tutor
                  ? 'Checked on this device, then sent to Claude with this '
                        "step's context."
                  : 'Checked on this device. Nothing is sent.',
              style: context.text.small,
            ),
          if (tutor && !widget.tight)
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText(
                'What is sent?',
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    content: Text(tutorDisclosure, style: context.text.body),
                    actions: [
                      AppButton(
                        'Close',
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: AppButton(
              'Ask',
              kind: ButtonKind.filled,
              tooltip: context.layout.keys ? 'Send  Ctrl+Enter' : null,
              onPressed: canSend ? study.send : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.study, required this.state});
  final StudyController study;
  final AskState state;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final result = state.result!;
    final classification = result.classification;
    final matched = classification != null && !result.lowConfidence;
    final severity = matched ? classification.severity : null;
    final (concept, rest) = verdictLine(result);
    final gap = const [
      Severity.minor,
      Severity.moderate,
      Severity.severe,
    ].contains(severity);
    final explanation = result.shortExplanationMd;
    final compact = context.layout.compact;
    final more = state.moreExplanation || !compact;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OwnBlock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(state.question ?? '', style: context.text.bodySmall),
              const SizedBox(height: 4),
              Text(state.pinLabel, style: context.text.small),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: SeverityMark(severity ?? Severity.tangent),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      if (concept != null)
                        TextSpan(
                          text: concept,
                          style: weighted(context.text.label, FontWeight.w700),
                        ),
                      TextSpan(text: rest),
                    ],
                  ),
                  style: context.text.label,
                ),
              ),
            ],
          ),
        ),
        if (explanation != null && explanation.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Short explanation', style: context.text.small),
          const SizedBox(height: 4),
          if (more)
            MarkdownView(explanation)
          else ...[
            Text(
              explanation,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: context.text.body,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText(
                'More',
                onTap: () {
                  state.moreExplanation = true;
                  study.notify();
                },
              ),
            ),
          ],
        ],
        const SizedBox(height: 16),
        for (final line in changeLines(result, study.lectureId))
          Text(line, style: context.text.label.copyWith(color: c.ink2)),
        if (!matched)
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              'Choose a concept',
              onPressed: () => _choose(context),
            ),
          ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (gap && result.stopId != null) ...[
              AppButton(
                'Go to review',
                kind: ButtonKind.filled,
                onPressed: () {
                  study.closeAsk();
                  study.goToId(result.stopId!);
                },
              ),
              AppButton('Keep reading', onPressed: study.closeAsk),
            ] else
              AppButton(
                'Done',
                kind: ButtonKind.outlined,
                onPressed: study.closeAsk,
              ),
            AppButton('Ask another', onPressed: study.another),
          ],
        ),
        if (AppScope.of(context).apiKey != null ||
            state.tutorText.isNotEmpty) ...[
          const Rule(space: 16),
          _Tutor(study: study, state: state),
        ],
      ],
    );
  }

  Future<void> _choose(BuildContext context) async {
    final app = AppScope.of(context);
    final rows = await app.studio.concepts(seriesId: study.seriesId);
    if (!context.mounted) return;
    final here = {for (final ref in study.anchorStep.concepts) ref.conceptId};
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) {
        var query = '';
        return StatefulBuilder(
          builder: (context, set) {
            final matches = [
              for (final r in rows)
                if (query.isEmpty
                    ? here.contains(r.conceptId)
                    : r.title.toLowerCase().contains(query))
                  r,
            ];
            return Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 420,
                  maxHeight: 480,
                ),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search concepts',
                        ),
                        onChanged: (v) => set(() => query = v.toLowerCase()),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        children: [
                          for (final r in matches)
                            Tappable(
                              onTap: () => Navigator.pop(context, r.conceptId),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                child: Text(r.title, style: context.text.label),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (chosen != null) await study.chooseConcept(state, chosen);
  }
}

class _Tutor extends StatelessWidget {
  const _Tutor({required this.study, required this.state});
  final StudyController study;
  final AskState state;

  @override
  Widget build(BuildContext context) {
    final error = state.tutorError == null
        ? null
        : tutorError(state.tutorError!);
    final waiting = state.tutorRunning && state.tutorText.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Tutor', style: context.text.small),
        const SizedBox(height: 4),
        if (waiting)
          Text('Tutor is reading your question…', style: context.text.label),
        if (state.tutorText.isNotEmpty)
          MarkdownView(
            state.tutorRunning && !context.layout.reduceMotion
                ? '${state.tutorText}▍'
                : state.tutorText,
          ),
        if (state.outcome != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              tutorStatus(state.outcome!, study.lectureId),
              style: context.text.small.copyWith(color: context.colors.ink2),
            ),
          ),
        if (error != null) ...[
          Text(error.$1, style: context.text.label),
          if (error.$2)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                'Try again',
                onPressed: () => study.askTutor(state),
              ),
            ),
        ],
      ],
    );
  }
}
