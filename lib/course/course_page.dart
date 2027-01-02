import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/review_minutes.dart';
import '../widgets/spine.dart';
import '../widgets/markdown/maths.dart';
import 'lecture_detail.dart';

class CoursePage extends StatelessWidget {
  const CoursePage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final overview = app.overview;
    if (overview == null) return const SizedBox.expand();
    final lecture = app.route.screen == Screen.lecture ? app.route.id : null;
    final layout = context.layout;
    if (!layout.expanded) {
      return lecture == null
          ? _CourseList(overview: overview)
          : LectureDetailPage(lectureId: lecture);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _CourseList(overview: overview, selected: lecture),
        ),
        if (lecture != null)
          Container(
            width: 420,
            decoration: BoxDecoration(
              color: context.colors.surface,
              border: Border(left: BorderSide(color: context.colors.rule)),
            ),
            child: LectureDetailPage(lectureId: lecture),
          ),
      ],
    );
  }
}

class _CourseList extends StatelessWidget {
  const _CourseList({required this.overview, this.selected});
  final CourseOverview overview;
  final String? selected;

  void _seed(AppController app) {
    if (app.phasesSeeded) return;
    app.phasesSeeded = true;
    final target = app.highlightLecture ?? overview.resume?.lectureId;
    final phase = overview.phases
        .where((p) => p.lectures.any((l) => l.lectureId == target))
        .firstOrNull;
    final open = phase ?? overview.phases.firstOrNull;
    if (open != null) app.openPhases.add(open.phaseId);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    _seed(app);
    final layout = context.layout;
    final c = context.colors;
    // Each line of the header is read on its own.
    final title = Semantics(
      container: true,
      header: true,
      child: Text(
        plainLabel(context, overview.title),
        style: context.text.display,
      ),
    );
    return ListView(
      key: const PageStorageKey('course'),
      padding: EdgeInsets.symmetric(vertical: layout.compact ? 8 : 24)
          .add(EdgeInsets.only(bottom: context.bottomInset)),
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: layout.margin),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  title,
                  const SizedBox(height: 4),
                  Semantics(
                    container: true,
                    child: InlineText(
                      overview.subtitle,
                      style: context.text.bodySmall.copyWith(color: c.ink2),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Semantics(
                    container: true,
                    child: Text(
                      '${overview.lecturesCompleted} of '
                      '${overview.lecturesTotal} lectures · '
                      '${overview.hoursDone.round()} h of '
                      '${overview.coreHours.round()} h',
                      style: context.text.meta,
                    ),
                  ),
                  if (overview.remedialPace)
                    Semantics(
                      container: true,
                      child: Text(
                        'Taking it slower while a deep gap is open.',
                        style: context.text.label.copyWith(color: c.mark),
                      ),
                    ),
                  const SizedBox(height: 16),
                  // Today's view says where to go next, so the two agree.
                  Loader<TodayView>(
                    id: overview.seriesId,
                    version: app.version,
                    load: () => app.studio.today(seriesId: overview.seriesId),
                    builder: (context, today) =>
                        _Continue(overview: overview, today: today),
                    errorBuilder: (context) => _Continue(overview: overview),
                  ),
                  const SizedBox(height: 16),
                  for (final phase in overview.phases)
                    ..._phase(context, app, phase),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _phase(
    BuildContext context,
    AppController app,
    PhaseView phase,
  ) {
    final open = app.openPhases.contains(phase.phaseId);
    final done = phase.lectures
        .where((l) => l.status == LectureStatus.completed)
        .length;
    final index = overview.phases.indexOf(phase) + 1;
    return [
      const Rule(),
      Tappable(
        onTap: () => app.togglePhase(phase.phaseId),
        expandedState: open,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(
                open ? Icons.expand_more : Icons.chevron_right,
                size: 20,
                color: context.colors.ink2,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  plainLabel(context, 'Phase $index · ${phase.title}'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  semanticsLabel: plainLabel(
                    context,
                    'Phase $index, ${phase.title}',
                  ),
                  style: weighted(context.text.label, FontWeight.w700),
                ),
              ),
              const SizedBox(width: 12),
              Text('$done/${phase.lectures.length}', style: context.text.meta),
            ],
          ),
        ),
      ),
      if (open)
        for (final row in phase.lectures) ...[
          const Rule(),
          Warmups(
            builder: (context, warmups) => LectureRowTile(
              row: row,
              added: addedLabel(row, warmups),
              selected: row.lectureId == selected,
              highlighted: row.lectureId == app.highlightLecture,
              onTap: () => app.push(Screen.lecture, row.lectureId),
            ),
          ),
        ],
    ];
  }
}

class _Continue extends StatelessWidget {
  const _Continue({required this.overview, this.today});
  final CourseOverview overview;
  final TodayView? today;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final point = overview.resume;
    final String heading;
    final String? detail;
    final String action;
    final VoidCallback onPressed;
    final next = today?.next;
    if (next != null) {
      heading = 'Start ${next.lectureId} · ${next.shortTitle}';
      detail =
          '${plural(next.spine.length, 'step')} · ${mins(next.durationMin)}';
      action = 'Start ${next.lectureId}';
      onPressed = () => app.openStudy(next.lectureId);
    } else if (point == null) {
      heading = 'Course complete';
      detail = null;
      action = 'Review';
      onPressed = () => app.go(Screen.review);
    } else if (!point.started) {
      heading = 'Start ${point.lectureId} · ${point.lectureShortTitle}';
      detail = '${point.stepCount} steps · ${mins(point.minutesLeft)}';
      action = 'Start ${point.lectureId}';
      onPressed = app.resume;
    } else {
      heading = 'Continue · ${point.lectureId} ${point.lectureShortTitle}';
      detail =
          'Step ${point.stepNumber} of ${point.stepCount} · '
          '${mins(point.minutesLeft)} left';
      action = 'Continue';
      onPressed = app.resume;
    }
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, semanticsLabel: '$heading.', style: context.text.button),
        if (detail != null)
          Text(detail, style: context.text.label.copyWith(color: c.ink2)),
      ],
    );
    final button = AppButton(
      action,
      kind: ButtonKind.filled,
      onPressed: onPressed,
    );
    return OwnBlock(
      color: c.accent,
      tint: c.accentTint,
      child: context.layout.compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [text, const SizedBox(height: 12), button],
            )
          : Row(
              children: [
                Expanded(child: text),
                const SizedBox(width: 16),
                button,
              ],
            ),
    );
  }
}

class LectureRowTile extends StatelessWidget {
  const LectureRowTile({
    super.key,
    required this.row,
    required this.selected,
    required this.highlighted,
    required this.onTap,
    this.added,
  });

  /// See [addedLabel].
  final String? added;
  final LectureRow row;
  final bool selected;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final mark = switch (row.status) {
      LectureStatus.completed => '✓',
      LectureStatus.inProgress => '▸',
      LectureStatus.unreadable => '!',
      LectureStatus.notStarted => '',
    };
    final status = switch (row.status) {
      LectureStatus.completed => 'completed',
      LectureStatus.inProgress => 'in progress',
      LectureStatus.unreadable => 'cannot be read',
      LectureStatus.notStarted => 'not started',
    };
    final done = row.spine.where((s) => s.done).length;
    final unreadable = row.status == LectureStatus.unreadable;
    final spine = SizedBox(
      width: 120,
      child: Spine(
        mini: true,
        height: 10,
        bars: [
          for (final s in row.spine) SpineBar(s.kind, s.durationMin, s.done),
        ],
      ),
    );
    final meta = Wrap(
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          unreadable
              ? 'This lecture needs a newer version of the app.'
              : mins(row.durationMin),
          style: context.text.meta,
        ),
        if (!unreadable) spine,
        if (added != null)
          Text(added!, style: context.text.meta.copyWith(color: c.mark)),
        if (row.mediaCached) Text('↓', style: context.text.meta),
      ],
    );
    return Tappable(
      onTap: unreadable ? null : onTap,
      selected: selected,
      minHeight: 64,
      background: selected || highlighted ? c.accentTint : null,
      label:
          'Lecture ${row.number}, ${row.shortTitle}, '
          '${mins(row.durationMin)}, $status, $done of ${row.spine.length} '
          'steps done'
          '${added == null ? '' : ', plus ${added!.substring(1)}'}'
          '${row.mediaCached ? ', media downloaded' : ''}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 20, child: Text(mark, style: context.text.label)),
            SizedBox(
              width: 32,
              child: Text(
                row.number.toString().padLeft(2, '0'),
                style: context.text.meta,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.shortTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.label,
                  ),
                  const SizedBox(height: 4),
                  meta,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
