import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../knowledge/backlog_screen.dart';
import '../knowledge/belief_line.dart';
import '../knowledge/fluency_question.dart';
import '../knowledge/topics_screen.dart';
import '../knowledge/refresher_run.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../theme/theme.dart';
import '../sync/sync_widgets.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/review_minutes.dart';
import '../widgets/spine.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/teacher_line.dart';
import '../widgets/markdown/maths.dart';

/// The screen the app opens on (R25, UX §7.0).
class TodayPage extends StatelessWidget {
  const TodayPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final id = app.seriesId;
    if (id == null) return const SizedBox.expand();
    return Loader<(TodayView, _Known)>(
      id: id,
      version: app.version,
      load: () async {
        final today = await app.studio.today(seriesId: id);
        return (today, await _Known.read(app, today));
      },
      builder: (context, read) => _Today(today: read.$1, known: read.$2),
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

/// The checks left open in a lesson whose end was reached (R25.5): how many,
/// how long by their `duration_min`, and the first of them.
class SkippedChecks {
  const SkippedChecks(this.count, this.minutes, this.segmentId);
  final int count;
  final double minutes;
  final String segmentId;

  String get label =>
      'Do the ${count == 1 ? 'check' : plural(count, 'check')} · ${mins(minutes)}';

  /// Null when none are open; labs and other steps get no reply.
  static SkippedChecks? of(TodayView today) {
    final open = today.leftOpen;
    final first = open?.firstCheckSegmentId;
    if (today.next == null || open == null || first == null) return null;
    return SkippedChecks(open.checks, open.checkMin, first);
  }
}

/// What the teacher knows that Today shows (R30.U1, R30.4).
class _Known {
  const _Known(this.facts, this.subjects);
  final TodayKnowledge? facts;

  /// For the first run only.
  final List<SubjectFluency> subjects;

  /// Today stands without it: only a corrupt record is passed on.
  static Future<_Known> read(AppController app, TodayView today) async {
    try {
      final id = today.seriesId;
      return _Known(
        await app.studio.todayKnowledge(seriesId: id),
        today.stage == TodayStage.firstRun
            ? await app.studio.fluencySubjects(seriesId: id)
            : const [],
      );
    } on StudioError catch (e) {
      if (e.kind == ErrorKind.corruptState) rethrow;
      return const _Known(null, []);
    }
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
        child: Semantics(
          container: true,
          header: true,
          child: Text(plainLabel(context, title), style: style),
        ),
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
        SyncDot(
          child: AppIconButton(
            Icons.settings_outlined,
            label: 'Settings',
            onPressed: () => app.push(Screen.settings),
          ),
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
  const _Today({required this.today, required this.known});
  final TodayView today;
  final _Known known;

  /// The usual replies with the refresher, first when it is the filled one,
  /// and on the first run the question about what is known, last.
  List<_Reply> _all(BuildContext context, AppController app) {
    final facts = known.facts;
    // A refresher that leads, or the one thing named, is a nudge (R30.13).
    final nudge = facts?.nudge;
    void answered(NudgeReply reply) {
      if (nudge == null) return;
      app.studio.answerNudge(
        seriesId: today.seriesId,
        kind: nudge,
        reply: reply,
      );
    }

    final replies = [
      for (final reply in _replies(app))
        _Reply(reply.label, () {
          answered(NudgeReply.ignored);
          reply.onPressed();
        }),
    ];
    final refresher = facts?.refresher;
    if (refresher != null) {
      replies.insert(
        facts!.refresherFilled ? 0 : math.min(1, replies.length),
        _Reply('Refresh ${refresher.title} · ${refresher.minutes} min', () {
          answered(NudgeReply.taken);
          RefresherRunScreen.open(
            context,
            seriesId: today.seriesId,
            refresherId: refresher.refresherId,
          );
        }),
      );
    }
    final tell = known.subjects.isEmpty
        ? null
        : _Reply(
            'Tell me what you already know · 1 min',
            () => showFluencySheet(context, today.seriesId, known.subjects),
          );
    return [...replies.take(tell == null ? 3 : 2), ?tell];
  }

  /// At most three, the first being the move on (R25.2).
  List<_Reply> _replies(AppController app) {
    final lesson = today.lesson;
    final due = today.dueCount;
    final minutes = math.max(1, today.dueMin.round());
    final gap = today.topGap;
    final target = gap?.target;
    final next = today.next;
    final skipped = SkippedChecks.of(today);
    return [
      // The end was reached with steps open: skipped work never holds the
      // learner back (the skipped checks stay one tap away).
      if (next != null) ...[
        _Reply('Start ${next.lectureId}', () => app.openStudy(next.lectureId)),
        if (skipped != null)
          _Reply(
            skipped.label,
            () => app.openStudy(
              today.lesson!.lectureId,
              segmentId: skipped.segmentId,
            ),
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
          'Do the ${today.reviewTitle ?? gap.classification.concept.title} review · '
          '${mins(gap.minutesLeft)}',
          () => app.openStudy(target.lectureId, stopId: target.stopId),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final layout = context.layout;
    // After weeks away (A1) there is one thing to read, the refresher to do
    // and a quiet way past it.
    final away =
        known.facts?.line?.id == LineId.a1 &&
        known.facts?.refresher != null &&
        known.facts!.refresherFilled;
    final replies = _all(context, app).take(away ? 2 : 4).toList();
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
        if (!away)
          TeacherVoice(
            child: MarkdownView(
              rest.isEmpty ? opening : '$opening\n\n$rest',
              style: greetingStyle(context),
            ),
          ),
        if (known.facts?.line case final line?) ...[
          if (!away) const SizedBox(height: 16),
          BeliefLineView(line, seriesId: today.seriesId),
        ],
        const SizedBox(height: 8),
        SyncOnToday(
          seriesId: today.seriesId,
          offer:
              !away &&
              (AppScope.of(context).overview?.lecturesCompleted ?? 0) == 1,
        ),
        const SizedBox(height: 16),
        if (stacked)
          for (final (i, button) in buttons.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: button,
            )
        else
          Wrap(spacing: 8, runSpacing: 8, children: buttons),
        if (!away) _OpenReviews(seriesId: today.seriesId),
        if (known.facts case final facts? when facts.waiting > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinkText(
                'Refreshers · ${facts.waiting}',
                onTap: () => BacklogScreen.open(context, today.seriesId),
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: LinkText(
            'Your topics',
            onTap: () => TopicsScreen.open(context, today.seriesId),
          ),
        ),
        const SizedBox(height: 24),
        if (today.lesson case final lesson?) ...[
          const Rule(),
          Warmups(
            builder: (context, warmups) => _Lesson(
              lesson: lesson,
              today: today,
              added: addedLabel(lesson, warmups),
            ),
          ),
        ],
        const Rule(),
        const SizedBox(height: 8),
        const _WhoTeaches(),
      ],
    );
  }
}

/// The greeting and the replies name one review. With more open, their number
/// and their minutes together are said too.
class _OpenReviews extends StatelessWidget {
  const _OpenReviews({required this.seriesId});
  final String seriesId;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<ReviewOverview>(
      id: seriesId,
      version: app.version,
      load: () => app.studio.reviewOverview(seriesId: seriesId),
      // The way to the reviews is still in the navigation.
      errorBuilder: (context) => const SizedBox.shrink(),
      builder: (context, reviews) {
        // Only what can be started here.
        final open = [
          for (final g in reviews.suggested)
            if (g.target != null) g,
        ];
        if (open.length < 2) return const SizedBox.shrink();
        final minutes = open.fold(0.0, (sum, g) => sum + g.minutesLeft);
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: LinkText(
            '${open.length} reviews are open · ${mins(minutes)} in all',
            onTap: () => app.go(Screen.review),
          ),
        );
      },
    );
  }
}

/// The current lesson drawn as its spine; tapping it enters the lesson.
class _Lesson extends StatelessWidget {
  const _Lesson({required this.lesson, required this.today, this.added});
  final String? added;
  final LectureRow lesson;
  final TodayView today;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.colors;
    final resume = today.stage == TodayStage.midLesson ? today.resume : null;
    // How much is done, as the recap counts it, not where the learner stands.
    final done = lesson.spine.where((s) => s.done).length;
    final position = resume == null
        ? '${plural(lesson.spine.length, 'step')} · ${clock(lesson.durationMin)}'
        : '$done of ${resume.stepCount} done';
    final heading = '${lesson.lectureId} · ${lesson.shortTitle}';
    final spoken = resume == null
        ? '${plural(lesson.spine.length, 'step')}, '
              '${mins(lesson.durationMin)}'
        : 'step ${resume.stepNumber} of ${resume.stepCount}, $done done';
    return Tappable(
      onTap: () => app.openStudy(lesson.lectureId),
      label:
          '$heading, $spoken'
          '${added == null ? '' : ', plus ${added!.substring(1)}'}. '
          'Opens the lesson.',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              plainLabel(context, heading),
              style: weighted(context.text.label, FontWeight.w600),
            ),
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
                  Text(
                    added!,
                    style: context.text.meta.copyWith(color: c.mark),
                  ),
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
        Semantics(
          container: true,
          child: Text(
            line,
            style: context.text.label.copyWith(color: context.colors.ink2),
          ),
        ),
        LinkText(
          active == null ? 'Set up a model' : 'Change',
          onTap: () => app.push(Screen.settings, 'tutor'),
        ),
      ],
    );
  }
}
