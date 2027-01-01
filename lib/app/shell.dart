import 'package:material_ui/material_ui.dart';

import '../concepts/concepts_page.dart';
import '../course/course_page.dart';
import '../library/library_page.dart';
import '../library/recovery_page.dart';
import '../review/review_page.dart';
import '../review/review_session.dart';
import '../settings/settings_page.dart';
import '../study/study_page.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import 'app_controller.dart';
import 'context.dart';
import 'shortcuts.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _content = GlobalKey();
  late AppController _app;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    super.dispose();
  }

  KeyEventResult _key(KeyEvent event) {
    // Dialogs and viewers pushed above the shell keep their own keys.
    if (!mounted || (ModalRoute.of(context)?.isCurrent == false)) {
      return KeyEventResult.ignored;
    }
    return handleShortcut(context, _app, event)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// Closes the topmost overlay before leaving a screen.
  bool _closeOverlay() {
    final study = _app.study;
    if (_app.route.screen != Screen.study || study == null) return false;
    if (study.askOpen) {
      study.closeAsk();
    } else if (study.noteOpen) {
      study.closeNote();
    } else if (study.outlineSheet) {
      study
        ..outlineSheet = false
        ..notify();
    } else {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final app = _app = AppScope.of(context);
    final layout = context.layout;
    if (!app.ready) return const Scaffold();
    final route = app.route;
    final content = KeyedSubtree(
      key: _content,
      child: switch (route.screen) {
        Screen.library => const LibraryPage(),
        Screen.recovery => const RecoveryPage(),
        Screen.course || Screen.lecture => const CoursePage(),
        Screen.study => StudyPage(controller: app.study!),
        Screen.review => const ReviewPage(),
        Screen.session => const ReviewSession(),
        Screen.concepts || Screen.concept => const ConceptsPage(),
        Screen.settings => const SettingsPage(),
      },
    );

    final study = route.screen == Screen.study ? app.study : null;
    return PopScope(
      canPop: !app.canBack,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (!_closeOverlay()) app.back();
      },
      child: ListenableBuilder(
        listenable: study ?? app,
        builder: (context, _) {
          final chrome =
              app.seriesId != null && route.screen != Screen.recovery;
          final rail =
              chrome &&
              layout.rail &&
              !(study != null && (layout.short || study.focus));
          final primary = const {
            Screen.course,
            Screen.lecture,
            Screen.review,
            Screen.concepts,
            Screen.concept,
          }.contains(route.screen);
          final bar = chrome && !layout.rail && primary;
          return Scaffold(
            body: SafeArea(
              bottom: !bar,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (rail) _Rail(app: app),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          child: Semantics(
                            container: true,
                            explicitChildNodes: true,
                            child: FocusTraversalGroup(child: content),
                          ),
                        ),
                        if (bar) ...[
                          if (app.overview?.resume != null)
                            _ResumeBar(app: app),
                          _BottomBar(app: app),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

const _destinations = [
  (Screen.course, 'Course', Icons.school_outlined),
  (Screen.review, 'Review', Icons.autorenew_outlined),
  (Screen.concepts, 'Concepts', Icons.hub_outlined),
];

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.showLabel,
    required this.selected,
    required this.onTap,
    this.badge = 0,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final bool showLabel;
  final bool selected;
  final VoidCallback onTap;
  final int badge;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = selected ? c.accent : c.ink2;
    final count = badge > 99 ? '99+' : '$badge';
    return Tappable(
      onTap: onTap,
      selected: selected,
      label:
          '${semanticLabel ?? label}${badge > 0 ? ', $count to review' : ''}',
      tooltip: showLabel ? null : label,
      alignment: Alignment.center,
      minHeight: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: color),
                if (badge > 0)
                  Positioned(
                    left: 16,
                    top: -6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: c.mark,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        count,
                        textScaler: TextScaler.noScaling,
                        style: context.text.small.copyWith(color: c.paper),
                      ),
                    ),
                  ),
              ],
            ),
            if (showLabel)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(context)
                      .clamp(maxScaleFactor: 1.4),
                  style: context.text.small.copyWith(color: color),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    child: Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(top: BorderSide(color: context.colors.rule)),
      ),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Row(
            children: [
              for (final (screen, label, icon) in _destinations)
                Expanded(
                  child: _NavItem(
                    icon: icon,
                    label: label,
                    showLabel: true,
                    selected: app.destination == screen,
                    badge: screen == Screen.review
                        ? app.overview?.reviewBadge ?? 0
                        : 0,
                    onTap: () => app.go(screen),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ResumeBar extends StatelessWidget {
  const _ResumeBar({required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final point = app.overview!.resume!;
    final text =
        '${point.lectureId} · Step ${point.stepNumber} of '
        '${point.stepCount} · ${mins(point.minutesLeft)} left';
    return Container(
      decoration: BoxDecoration(
        color: context.colors.accentTint,
        border: Border(top: BorderSide(color: context.colors.rule)),
      ),
      child: Tappable(
        onTap: app.resume,
        label: 'Resume $text',
        minHeight: 56,
        background: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(Icons.play_arrow_outlined, color: context.colors.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.label,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final labels = layout.expanded && !layout.largeText;
    final point = app.overview?.resume;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        width: layout.expanded ? 80 : 72,
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: context.colors.rule)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    if (point != null)
                      _NavItem(
                        icon: Icons.play_arrow_outlined,
                        label: point.lectureId,
                        semanticLabel: 'Resume lecture ${point.lectureId}',
                        showLabel: true,
                        selected: app.route.screen == Screen.study,
                        onTap: app.resume,
                      ),
                    for (final (screen, label, icon) in _destinations)
                      _NavItem(
                        icon: icon,
                        label: label,
                        showLabel:
                            !layout.largeText &&
                            (layout.expanded || app.destination == screen),
                        selected:
                            app.route.screen != Screen.study &&
                            app.destination == screen,
                        badge: screen == Screen.review
                            ? app.overview?.reviewBadge ?? 0
                            : 0,
                        onTap: () => app.go(screen),
                      ),
                    const Spacer(),
                    _NavItem(
                      icon: Icons.local_library_outlined,
                      label: 'Library',
                      showLabel: labels,
                      selected: app.route.screen == Screen.library,
                      onTap: () => app.push(Screen.library),
                    ),
                    _NavItem(
                      icon: Icons.settings_outlined,
                      label: 'Settings',
                      showLabel: labels,
                      selected: app.route.screen == Screen.settings,
                      onTap: () => app.push(Screen.settings),
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Title row of a pushed page.
class PageBar extends StatelessWidget {
  const PageBar({super.key, required this.title, this.actions = const []});
  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          if (app.canBack)
            AppIconButton(
              Icons.chevron_left,
              label: 'Back',
              onPressed: app.back,
            )
          else
            const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.label,
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}
