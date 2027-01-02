import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/shell.dart';
import '../papers/library_papers.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/maths.dart';

String installError(ErrorKind kind) => switch (kind) {
  ErrorKind.offline => "You're offline. Connect to download this course.",
  ErrorKind.needsNewerApp => 'This course needs a newer version of the app.',
  _ => 'The download did not finish. Nothing was installed.',
};

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = context.layout;
    final courses = [...app.library]
      ..sort((a, b) => a.availability.index.compareTo(b.availability.index));
    final installed = courses.any(
      (c) => c.availability == Availability.installed,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (app.canBack) const PageBar(title: 'Library'),
        Expanded(
          child: ListView(
            padding: EdgeInsets.all(layout.margin)
                .add(EdgeInsets.only(bottom: context.bottomInset)),
            children: [
              Align(
                alignment: layout.expanded
                    ? Alignment.topLeft
                    : Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!app.canBack) ...[
                        Semantics(
                          header: true,
                          child: Text('Library', style: context.text.small),
                        ),
                        const SizedBox(height: 16),
                      ],
                      // Papers stand first until a course is installed
                      // (UX §7.9.1).
                      if (!installed) ...[
                        const LibraryPapers(),
                        const Rule(space: 24),
                      ],
                      for (var i = 0; i < courses.length; i++) ...[
                        if (i > 0) const Rule(space: 24),
                        _Course(courses[i]),
                      ],
                      if (installed) ...[
                        const Rule(space: 24),
                        const LibraryPapers(),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Course extends StatelessWidget {
  const _Course(this.course);
  final LibraryCourse course;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final id = course.seriesId;
    final key = 'install:$id';
    final download = app.downloads[key];
    final progress = download?.progress;
    final bytes = app.courseBytes[id];
    final size = bytes == null
        ? ''
        : ' · ${(bytes / 1e6).toStringAsFixed(1)} MB';
    void install() => app.download(
      key,
      app.studio.installCourse(seriesId: id),
      onDone: () async {
        await app.refresh();
        await app.openCourse(id);
      },
    );

    Widget action;
    if (course.availability == Availability.installed) {
      action = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${course.lecturesCompleted} of ${course.lectureCount} lectures',
            style: context.text.label,
          ),
          const SizedBox(height: 8),
          AppButton(
            'Continue',
            kind: ButtonKind.filled,
            onPressed: () => app.openCourse(id),
          ),
        ],
      );
    } else if (download != null && download.running) {
      final total = progress?.filesTotal ?? 0;
      action = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: total == 0 ? 0 : progress!.filesDone / total,
            semanticsLabel: 'Install progress',
          ),
          const SizedBox(height: 8),
          Text(
            total == 0
                ? 'Starting download'
                : 'Downloading ${progress!.filesDone} of $total',
            style: context.text.label,
          ),
          AppButton('Cancel', onPressed: () => app.cancelDownloads(id)),
        ],
      );
    } else if (course.availability == Availability.available) {
      action = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (download?.error != null) ...[
            Text(
              installError(download!.error!.kind),
              style: context.text.label.copyWith(color: c.sevSevere),
            ),
            const SizedBox(height: 8),
          ],
          AppButton(
            download?.error != null ? 'Try again' : 'Get course$size',
            kind: ButtonKind.filled,
            onPressed: install,
          ),
        ],
      );
    } else {
      action = Text(
        'In development',
        style: context.text.label.copyWith(color: c.ink3),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            plainLabel(context, course.title),
            style: context.text.display,
          ),
        ),
        const SizedBox(height: 4),
        InlineText(course.subtitle, style: context.text.body),
        const SizedBox(height: 8),
        Text(
          '${course.level} · ${course.lectureCount} lectures · '
          '${course.estimatedHours.round()} h',
          style: context.text.meta,
        ),
        const SizedBox(height: 12),
        for (final line in course.highlights.take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InlineText(
              line,
              style: context.text.label.copyWith(color: c.ink2),
            ),
          ),
        const SizedBox(height: 12),
        action,
      ],
    );
  }
}
