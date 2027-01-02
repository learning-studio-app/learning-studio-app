import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../material/material_list.dart';
import '../app/shell.dart';
import '../knowledge/note_places.dart';
import '../lesson/transcript_page.dart';
import '../review/outcome.dart';
import '../src/rust/api/types.dart';
import '../study/step_view.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/maths.dart';

class LectureDetailPage extends StatelessWidget {
  const LectureDetailPage({super.key, required this.lectureId});
  final String lectureId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId!;
    return Column(
      children: [
        PageBar(title: lectureId),
        const Rule(),
        Expanded(
          child: Loader<LectureDetail>(
            id: '$id/$lectureId',
            version: app.version,
            load: () =>
                app.studio.lectureDetail(seriesId: id, lectureId: lectureId),
            builder: (context, detail) => _Detail(detail: detail),
          ),
        ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.detail});
  final LectureDetail detail;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final row = detail.row;
    final deleting = AppScope.of(context).deletingNotes;
    final notes = [
      for (final n in detail.notes)
        if (!deleting.contains(n.noteId)) n,
    ];
    final (label, segment) = switch (row.status) {
      LectureStatus.completed => (
        'Review again',
        row.spine.firstOrNull?.segmentId,
      ),
      LectureStatus.inProgress => (
        'Continue · Step ${detail.resumeStepNumber}',
        detail.resumeSegmentId,
      ),
      _ => ('Start', null),
    };
    return SingleChildScrollView(
      padding: EdgeInsets.all(context.layout.compact ? 16 : 24)
          .add(EdgeInsets.only(bottom: context.bottomInset)),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  plainLabel(context, detail.title),
                  style: context.text.stepTitle,
                ),
              ),
              const SizedBox(height: 12),
              MarkdownView(detail.summary, style: context.text.body),
              const SizedBox(height: 16),
              if (row.status == LectureStatus.completed)
                Text('Completed', style: context.text.label),
              Align(
                alignment: Alignment.centerLeft,
                child: AppButton(
                  label,
                  kind: ButtonKind.filled,
                  onPressed: () =>
                      app.openStudy(row.lectureId, segmentId: segment),
                ),
              ),
              const SectionTitle('Objectives', top: 24),
              MarkdownView(
                [
                  for (var i = 0; i < detail.objectives.length; i++)
                    '${i + 1}. ${detail.objectives[i].text}',
                ].join('\n'),
                style: context.text.bodySmall,
              ),
              if (detail.buildsOnMath != null ||
                  detail.buildsOnMentalModel != null) ...[
                const SectionTitle('Builds on', top: 24),
                for (final text in [
                  detail.buildsOnMath,
                  detail.buildsOnMentalModel,
                ])
                  if (text != null)
                    MarkdownView(text, style: context.text.bodySmall),
              ],
              if (detail.teaches.isNotEmpty) ...[
                const SectionTitle('Concepts taught', top: 24),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final ref in detail.teaches)
                      Tappable(
                        onTap: () => app.push(Screen.concept, ref.conceptId),
                        alignment: Alignment.center,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: c.ruleStrong),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            plainLabel(context, ref.title),
                            style: context.text.label,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (detail.mediaBytes > BigInt.zero) ...[
                const SectionTitle('Offline', top: 24),
                _Offline(detail: detail),
              ],
              if (detail.questions.isNotEmpty) ...[
                const SectionTitle('Your questions', top: 24),
                for (final q in detail.questions) QuestionTile(q),
              ],
              const SectionTitle('Conversation', top: 24),
              _Conversation(lectureId: row.lectureId),
              const SectionTitle('Your material', top: 24),
              LectureMaterial(
                lectureId: row.lectureId,
                stepId: detail.resumeSegmentId ?? '${row.lectureId}.S01',
              ),
              if (notes.isNotEmpty) ...[
                const SectionTitle('Notes', top: 24),
                for (final note in notes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OwnBlock(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (note.title.isNotEmpty)
                            Text(
                              plainLabel(context, note.title),
                              style: context.text.button,
                            ),
                          MarkdownView(
                            note.bodyMd,
                            style: context.text.bodySmall,
                          ),
                          if (note.placeLost)
                            LostNoteActions(
                              note: note,
                              segmentId:
                                  detail.resumeSegmentId ??
                                  '${row.lectureId}.S01',
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
              if (detail.resources.isNotEmpty) ...[
                const SectionTitle('Resources', top: 24),
                ResourceList(detail.resources, lectureId: row.lectureId),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The way to the lesson's transcript (UX §7.8).
class _Conversation extends StatelessWidget {
  const _Conversation({required this.lectureId});
  final String lectureId;

  Future<void> _open(BuildContext context, AppController app) async {
    // A lesson open underneath: its headings can go back into it.
    final study =
        app.study?.lectureId == lectureId &&
            app.stack.any((r) => r.screen == Screen.study)
        ? app.study
        : null;
    final page = study?.id;
    await openTranscript(
      context,
      seriesId: app.seriesId!,
      lectureId: lectureId,
      study: study,
    );
    if (study != null && study.id != page) {
      app.back();
    } else {
      await app.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<List<ThreadMessage>>(
      id: '${app.seriesId}/$lectureId',
      version: app.version,
      load: () => app.studio.lessonTranscript(
        seriesId: app.seriesId!,
        lectureId: lectureId,
      ),
      builder: (context, messages) {
        final replies = messages
            .where((m) => m.role == MessageRole.teacher)
            .length;
        return Align(
          alignment: Alignment.centerLeft,
          child: LinkText(switch (replies) {
            0 => 'No replies yet',
            1 => '1 reply',
            _ => '$replies replies',
          }, onTap: () => _open(context, app)),
        );
      },
    );
  }
}

class _Offline extends StatelessWidget {
  const _Offline({required this.detail});
  final LectureDetail detail;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final seriesId = app.seriesId!;
    final lectureId = detail.row.lectureId;
    final key = 'lecture:$seriesId:$lectureId';
    final download = app.downloads[key];
    final progress = download?.progress;
    final size = megabytes(detail.mediaBytes.toInt());
    final done = detail.mediaBytesCached >= detail.mediaBytes;
    void start() => app.download(
      key,
      app.studio.downloadMedia(seriesId: seriesId, lectureId: lectureId),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Animations and diagrams · $size', style: context.text.label),
        if (download != null && download.running) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: progress == null || progress.bytesTotal == BigInt.zero
                ? 0
                : progress.bytesDone.toInt() / progress.bytesTotal.toInt(),
            semanticsLabel: 'Download progress',
          ),
          AppButton('Cancel', onPressed: () => app.cancelDownloads(seriesId)),
        ] else if (done)
          // Media is removed per course, from Settings → Storage.
          Semantics(
            liveRegion: true,
            child: Text('Downloaded ✓', style: context.text.label),
          )
        else ...[
          if (download?.error != null)
            Text('Could not download.', style: context.text.label),
          AppButton(
            download?.error != null ? 'Try again' : 'Download',
            semanticLabel: 'Download for offline, $size',
            kind: ButtonKind.outlined,
            onPressed: start,
          ),
        ],
      ],
    );
  }
}
