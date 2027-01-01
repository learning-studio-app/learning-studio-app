import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/spine.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';

/// The screen the app opens on (R25, UX §7.0).
class TodayPage extends StatelessWidget {
  const TodayPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId;
    if (id == null) return const SizedBox.expand();
    return Loader<TodayView>(
      id: id,
      version: app.version,
      load: () => app.studio.today(seriesId: id),
      builder: (context, today) => _Today(today: today),
      // The ways out (Library, Settings) stay when the greeting cannot load.
      errorBuilder: (context) => _Page(
        title: app.overview?.title ?? '',
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              'Today could not be loaded. Your progress is not affected.',
              style: context.text.body,
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(
              'Try again',
              kind: ButtonKind.outlined,
              onPressed: app.refresh,
            ),
          ),
        ],
      ),
    );
  }
}

/// One centred column under the course title.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final tall = !layout.compact && !layout.short;
    return ListView(
      key: const PageStorageKey('today'),
      padding: EdgeInsets.fromLTRB(
        layout.margin,
        8,
        layout.margin,
        layout.margin + context.bottomInset,
      ),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TopBar(title: title),
                SizedBox(
                  height: tall ? math.min(layout.size.height * .12, 144) : 16,
                ),
                ...children,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final style = weighted(
      context.text.label.copyWith(color: c.ink2),
      FontWeight.w600,
    );
    // Where there is a rail, Library and Settings live at its foot.
    if (context.layout.rail) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Semantics(header: true, child: Text(title, style: style)),
      );
    }
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Tappable(
              onTap: () => app.push(Screen.library),
              label: '$title. Opens library.',
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      title,
                      // At large text the whole title shows.
                      maxLines: context.layout.largeText ? null : 2,
                      overflow: context.layout.largeText
                          ? null
                          : TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more, size: 20, color: c.ink2),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        AppIconButton(
          Icons.settings_outlined,
          label: 'Settings',
          onPressed: () => app.push(Screen.settings),
        ),
      ],
    );
  }
}

class _Reply {
  const _Reply(this.label, this.onPressed);
  final String label;
  final VoidCallback onPressed;
}

class _Today extends StatelessWidget {
  const _Today({required this.today});
  final TodayView today;

  /// At most three, the first being the move on (R25.2).
  List<_Reply> _replies(AppController app) {
    final lesson = today.lesson;
    final due = today.dueCount;
    final minutes = math.max(1, today.dueMin.round());
    final gap = today.topGap;
    final target = gap?.target;
    final next = today.next;
    final open = today.resume;
    return [
      // The end was reached with steps open: skipped work never holds the
      // learner back (the open steps stay one tap away).
      if (next != null) ...[
        _Reply('Start ${next.lectureId}', () => app.openStudy(next.lectureId)),
        if (open != null)
          _Reply(
            'Finish the open steps',
            () => app.openStudy(open.lectureId, segmentId: open.segmentId),
          ),
      ] else if (lesson != null)
        _Reply(
          today.stage == TodayStage.midLesson
              ? 'Continue ${lesson.lectureId}'
              : 'Start ${lesson.lectureId}',
          () => app.openStudy(lesson.lectureId),
        )
      else
        _Reply(
          'Review',
          () => due > 0 ? app.push(Screen.session) : app.go(Screen.review),
        ),
      if (due > 0 && lesson != null)
        _Reply('Review first · $minutes min', () => app.push(Screen.session)),
      if (gap != null && target != null)
        _Reply(
          'Do the ${gap.classification.concept.title} review · '
          '${mins(gap.minutesLeft)}',
          () => app.openStudy(target.lectureId, stopId: target.stopId),
        ),
    ].take(3).toList();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = context.layout;
    final replies = _replies(app);
    final stacked = layout.compact || layout.largeText;
    final buttons = [
      for (final (i, reply) in replies.indexed)
        AppButton(
          reply.label,
          kind: i == 0 ? ButtonKind.filled : ButtonKind.text,
          expand: stacked,
          maxLines: 4,
          onPressed: reply.onPressed,
        ),
    ];
    // Where the learner is, then what comes of it: two thoughts, not one block.
    final said = today.greeting;
    final opening = said.length > 2 ? said.take(2).join(' ') : said.join(' ');
    final rest = said.length > 2 ? said.skip(2).join(' ') : '';
    return _Page(
      title: today.courseTitle,
      children: [
        // May carry a lesson's authored hand-off, which is markdown.
        TeacherVoice(
          child: MarkdownView(
            rest.isEmpty ? opening : '$opening\n\n$rest',
            style: greetingStyle(context),
          ),
        ),
        const SizedBox(height: 24),
        if (stacked)
          for (final (i, button) in buttons.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: button,
            )
        else
          Wrap(spacing: 8, runSpacing: 8, children: buttons),
        const SizedBox(height: 24),
        if (today.lesson case final lesson?) ...[
          const Rule(),
          _Lesson(lesson: lesson, today: today),
        ],
        const Rule(),
        const SizedBox(height: 8),
        const _WhoTeaches(),
      ],
    );
  }
}

/// The current lesson drawn as its spine; tapping it enters the lesson.
class _Lesson extends StatelessWidget {
  const _Lesson({required this.lesson, required this.today});
  final LectureRow lesson;
  final TodayView today;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final resume = today.stage == TodayStage.midLesson ? today.resume : null;
    final position = resume == null
        ? '${plural(lesson.spine.length, 'step')} · ${clock(lesson.durationMin)}'
        : '${resume.stepNumber} of ${resume.stepCount}';
    final added = lesson.addedMin > 0
        ? '+${mins(lesson.addedMin)} review'
        : null;
    final heading = '${lesson.lectureId} · ${lesson.shortTitle}';
    final spoken = resume == null
        ? '${plural(lesson.spine.length, 'step')}, '
              '${mins(lesson.durationMin)}'
        : 'step ${resume.stepNumber} of ${resume.stepCount}';
    return Tappable(
      onTap: () => app.openStudy(lesson.lectureId),
      label:
          '$heading, $spoken'
          '${added == null ? '' : ', plus ${mins(lesson.addedMin)} review'}. '
          'Opens the lesson.',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(heading, style: weighted(context.text.label, FontWeight.w600)),
            const SizedBox(height: 12),
            Spine(
              bars: [
                for (final s in lesson.spine)
                  SpineBar(s.kind, s.durationMin, s.done),
              ],
              current: resume == null ? null : resume.stepNumber - 1,
              height: 14,
              gap: context.layout.compact ? 1 : 2,
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 16,
              children: [
                Text(position, style: context.text.meta),
                if (added != null)
                  Text(added, style: context.text.meta.copyWith(color: c.mark)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Which teacher is active, and the way to change it (R25.3).
class _WhoTeaches extends StatelessWidget {
  const _WhoTeaches();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final active = activeProfile(app.settings);
    final line = active == null
        ? 'Teacher: from the course only.'
        : 'Teacher: ${active.model} · ${whereItRuns(app.studio, active)}';
    return Wrap(
      spacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          line,
          style: context.text.label.copyWith(color: context.colors.ink2),
        ),
        LinkText(
          active == null ? 'Set up a model' : 'Change',
          onTap: () => app.push(Screen.settings, 'tutor'),
        ),
      ],
    );
  }
}
