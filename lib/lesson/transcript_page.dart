import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import 'ask_text.dart';
import 'turn_text.dart';
import '../widgets/markdown/maths.dart';

const clearQuestion =
    'Clear the conversation for this lesson? Your questions, reviews and '
    'progress are not affected.';

/// The lesson's conversation, read-only and grouped by step (UX §7.8). Opened
/// from the lesson menu and from lesson details.
Future<void> openTranscript(
  BuildContext context, {
  required String seriesId,
  required String lectureId,
  StudyController? study,
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        TranscriptPage(seriesId: seriesId, lectureId: lectureId, study: study),
  ),
);

class TranscriptPage extends StatefulWidget {
  const TranscriptPage({
    super.key,
    required this.seriesId,
    required this.lectureId,
    this.study,
  });

  final String seriesId;
  final String lectureId;

  /// The open lesson, so that headings can link back and Clear reaches it.
  final StudyController? study;

  @override
  State<TranscriptPage> createState() => _TranscriptPageState();
}

class _Group {
  _Group(this.pageId, this.title);
  final String pageId;
  final String title;
  final List<ThreadMessage> messages = [];
}

class _TranscriptPageState extends State<TranscriptPage> {
  List<_Group>? _groups;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_groups == null) _load();
  }

  Future<void> _load() async {
    final studio = AppScope.of(context).studio;
    final messages = await studio.lessonTranscript(
      seriesId: widget.seriesId,
      lectureId: widget.lectureId,
    );
    final view = await studio.lectureView(
      seriesId: widget.seriesId,
      lectureId: widget.lectureId,
    );
    var last = 'Start of the lesson';
    final titles = <String, String>{};
    final order = <String>[];
    for (final item in view.items) {
      switch (item) {
        case TimelineItem_Step(:final field0):
          last = 'Step ${field0.number} · ${field0.title}';
          titles[field0.segmentId] = last;
        case TimelineItem_Stop(:final field0):
          titles[field0.stopId] = field0.place == StopPlace.start
              ? 'Before step 1'
              : 'Review after step ${field0.afterStepNumber}';
      }
      order.add(itemId(item));
    }
    final groups = <String, _Group>{};
    for (final m in messages) {
      (groups[m.pageId] ??= _Group(
        m.pageId,
        titles[m.pageId] ?? 'Earlier review',
      )).messages.add(m);
    }
    int at(_Group g) {
      final i = order.indexOf(g.pageId);
      return i < 0 ? order.length : i;
    }

    if (!mounted) return;
    setState(
      () =>
          _groups = groups.values.toList()
            ..sort((a, b) => at(a).compareTo(at(b))),
    );
  }

  Future<void> _clear() async {
    final app = AppScope.of(context);
    final yes = await confirm(context, message: clearQuestion, action: 'Clear');
    if (!yes) return;
    final done = await app.mutate(
      () => app.studio.clearConversation(
        seriesId: widget.seriesId,
        lectureId: widget.lectureId,
      ),
      'The conversation could not be cleared.',
    );
    if (!done) return;
    await widget.study?.forgetConversation();
    await _load();
  }

  void _jump(String pageId) {
    Navigator.pop(context);
    widget.study!.goToId(pageId);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return Scaffold(
      body: SafeArea(
        // The words scroll under the home indicator and end above it.
        bottom: false,
        child: Column(
          children: [
            Row(
              children: [
                AppIconButton(
                  Icons.close,
                  label: 'Close conversation history',
                  onPressed: () => Navigator.pop(context),
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      '${widget.lectureId} · Conversation',
                      style: context.text.button,
                    ),
                  ),
                ),
              ],
            ),
            const Rule(),
            Expanded(
              child: groups == null
                  ? const SizedBox.shrink()
                  : SelectionArea(
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          16,
                          16,
                          16 + MediaQuery.paddingOf(context).bottom,
                        ),
                        children: [
                          for (final group in groups) _section(context, group),
                          Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 680),
                              child: groups.isEmpty
                                  ? Text(
                                      'No conversation in this lesson yet.',
                                      style: context.text.label,
                                    )
                                  : Align(
                                      alignment: Alignment.centerLeft,
                                      child: AppButton(
                                        "Clear this lesson's conversation",
                                        kind: ButtonKind.outlined,
                                        onPressed: _clear,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(BuildContext context, _Group group) {
    final heading = Text(
      plainLabel(context, group.title),
      style: context.text.heading,
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: widget.study == null
                    ? heading
                    : Tappable(
                        onTap: () => _jump(group.pageId),
                        child: heading,
                      ),
              ),
              for (var i = 0; i < group.messages.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: _turn(
                    context,
                    group.messages[i],
                    // A model answered, so nothing says none read it.
                    answered: group.messages
                        .skip(i + 1)
                        .takeWhile((m) => m.role != MessageRole.learner)
                        .any((m) => m.model != null),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// A thread as it was said, without quick replies or anything to do.
  Widget _turn(
    BuildContext context,
    ThreadMessage m, {
    required bool answered,
  }) {
    if (m.role == MessageRole.learner) {
      return Semantics(
        container: true,
        explicitChildNodes: true,
        label: 'You',
        child: OwnBlock(
          child: InlineText(m.textMd, style: voiceStyle(context)),
        ),
      );
    }
    final result = m.askResult;
    final model = m.model;
    final text = result == null
        ? m.textMd
        : () {
            final (concept, rest) = verdictLine(result);
            return [
              if (m.planUpdated != null)
                m.planUpdated! ? 'Plan updated' : 'No change',
              if (concept != null || !answered) '${concept ?? ''}$rest',
              ...changeLines(result, widget.lectureId),
            ].join('\n\n');
          }();
    return TeacherVoice(
      footnote: model == null ? null : usageLine(model),
      tag: result != null
          ? onDeviceTag
          : model != null
          ? sourceTag(model.model, model.host)
          : fromCourse,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MarkdownView(text, style: voiceStyle(context)),
          if (m.check != null)
            Text(
              plainLabel(context, 'Check from the lesson: ${m.check!.prompt}'),
              style: context.text.small,
            ),
          if (m.stepLink != null)
            Text(
              plainLabel(
                context,
                'Step ${m.stepLink!.number} · ${m.stepLink!.title}',
              ),
              style: context.text.small,
            ),
          if (m.stopped) Text('stopped', style: context.text.small),
        ],
      ),
    );
  }
}
