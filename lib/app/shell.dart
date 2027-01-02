import 'dart:async';

import '../sync/sync_widgets.dart';

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../concepts/concepts_page.dart';
import '../course/course_page.dart';
import '../lesson/teacher_panel.dart';
import '../library/library_page.dart';
import '../library/recovery_page.dart';
import '../papers/panel_place.dart';
import '../papers/reader_page.dart';
import '../review/review_page.dart';
import '../review/review_session.dart';
import '../settings/settings_page.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../study/study_page.dart';
import '../today/today_page.dart';
import '../material/add_material.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import '../widgets/recap_facts.dart';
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
  bool _recovered = false;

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

  Widget _recap(BuildContext context, StudyController study, Widget body) =>
      Loader<RecapFacts>(
        id: study.lectureId,
        version: _app.version,
        load: () => _app.studio.recapFacts(
          seriesId: study.seriesId,
          lectureId: study.lectureId,
        ),
        builder: (context, facts) => RecapFactsBlock(facts: facts, body: body),
        // The authored recap stands without them.
        errorBuilder: (context) => body,
      );

  /// Closes the topmost overlay before leaving a screen.
  bool _closeOverlay() {
    // A paper's sheet closes before the paper is left.
    if (_app.route.screen == Screen.paper) {
      final chat = _app.paper?.chat;
      if (chat == null || !chat.askOpen) return false;
      chat.close();
      return true;
    }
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
    if (!_recovered) {
      _recovered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(recoverLostPhoto(context, app));
      });
    }
    final route = app.route;
    final content = KeyedSubtree(
      key: _content,
      child: switch (route.screen) {
        Screen.library => const LibraryPage(),
        Screen.recovery => const RecoveryPage(),
        Screen.today => const TodayPage(),
        Screen.course || Screen.lecture => const CoursePage(),
        // A lesson let go while still in the stack shows Today in its place.
        Screen.study => switch (app.study) {
          final study? => StudyPage(controller: study, recapBuilder: _recap),
          null => const TodayPage(),
        },
        Screen.review => const ReviewPage(),
        Screen.session => const ReviewSession(),
        Screen.concepts || Screen.concept => const ConceptsPage(),
        Screen.settings => const SettingsPage(),
        Screen.paper => switch (app.paper) {
          final paper? => ReaderPage(paper: paper),
          null => const LibraryPage(),
        },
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
            Screen.today,
            Screen.course,
            Screen.lecture,
            Screen.review,
            Screen.concepts,
            Screen.concept,
          }.contains(route.screen);
          final bar = chrome && !layout.rail && primary;
          // Before the lesson builds: where its panel stands in this window.
          study?.place(beside: layout.expanded && !layout.short);
          final sheet =
              study != null &&
              !layout.expanded &&
              !layout.short &&
              study.askOpen;
          final reading = route.screen == Screen.paper ? app.paper : null;
          Widget besides(Widget child) => reading == null
              ? child
              : PaperPanelPlace(paper: reading, child: child);
          return Scaffold(
            body: SafeArea(
              // Pages scroll under the home indicator and pad their own end.
              // A lesson insets itself, so its sheets and scrim reach the
              // edges of the screen.
              left: route.screen != Screen.study,
              right: route.screen != Screen.study,
              top: route.screen != Screen.study,
              bottom: false,
              // The sheet is as wide as the window: over the rail too.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  besides(
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (rail) _Rail(app: app),
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(
                                child: MediaQuery.removePadding(
                                  context: context,
                                  // The bar below already clears the indicator.
                                  removeBottom: bar,
                                  // The rail has taken the leading inset.
                                  removeLeft: rail,
                                  child: Semantics(
                                    container: true,
                                    explicitChildNodes: true,
                                    child: FocusTraversalGroup(child: content),
                                  ),
                                ),
                              ),
                              if (bar) _BottomBar(app: app),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (sheet) _Sheet(study: study),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The teacher panel on narrow windows: half the window, or all of it below
/// the status bar (UX §6.1).
class _Sheet extends StatelessWidget {
  const _Sheet({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final layout = context.layout;
      final keyboard =
          MediaQueryData.fromView(View.of(context)).viewInsets.bottom > 0;
      final most = room.maxHeight - MediaQuery.paddingOf(context).top;
      var half = math.min(math.max(320.0, layout.size.height * .5), most);
      // With too little of the thread left under the keyboard, it takes all.
      final chrome = layout.largeText ? 320.0 : 200.0;
      final full = study.panelFull || keyboard && half - chrome < 120;
      return Align(
        alignment: Alignment.bottomCenter,
        child: TweenAnimationBuilder(
          tween: Tween(begin: 1.0, end: 0.0),
          duration: layout.motion(200),
          curve: Curves.easeOut,
          builder: (context, off, child) =>
              FractionalTranslation(translation: Offset(0, off), child: child),
          child: AnimatedContainer(
            duration: layout.motion(160),
            curve: Curves.easeOut,
            width: double.infinity,
            height: full ? most : half,
            child: TeacherPanel(study: study, place: PanelPlace.bottom),
          ),
        ),
      );
    },
  );
}

const _destinations = [
  (Screen.today, 'Today', Icons.wb_sunny_outlined),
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
  });

  final IconData icon;
  final String label;
  final bool showLabel;
  final bool selected;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = selected ? c.accent : c.ink2;
    final count = badge > 99 ? '99+' : '$badge';
    return Tappable(
      onTap: onTap,
      selected: selected,
      label: '$label${badge > 0 ? ', $count to review' : ''}',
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
                    selected:
                        app.paperFrom != Screen.library &&
                        app.destination == screen,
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

class _Rail extends StatelessWidget {
  const _Rail({required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final labels = layout.expanded && !layout.largeText;
    // Library and Settings are their own places: no destination stays lit.
    final inLibrary =
        app.route.screen == Screen.library || app.paperFrom == Screen.library;
    final elsewhere =
        inLibrary ||
        const {Screen.study, Screen.settings}.contains(app.route.screen);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        // A lesson runs to the screen's edges, so the rail keeps clear of the
        // status bar and a notch itself. Elsewhere these are already used up.
        width: (layout.expanded ? 80 : 72) + MediaQuery.paddingOf(context).left,
        padding: EdgeInsets.only(
          left: MediaQuery.paddingOf(context).left,
          top: MediaQuery.paddingOf(context).top,
        ),
        decoration: BoxDecoration(
          border: Border(right: BorderSide(color: context.colors.rule)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: EdgeInsets.only(bottom: context.bottomInset),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: math.max(
                  0,
                  constraints.maxHeight - context.bottomInset,
                ),
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    for (final (screen, label, icon) in _destinations)
                      _NavItem(
                        icon: icon,
                        label: label,
                        showLabel:
                            !layout.largeText &&
                            (layout.expanded ||
                                (!elsewhere && app.destination == screen)),
                        selected: !elsewhere && app.destination == screen,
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
                      selected: inLibrary,
                      onTap: () => app.push(Screen.library),
                    ),
                    SyncDot(
                      child: _NavItem(
                        icon: Icons.settings_outlined,
                        label: 'Settings',
                        showLabel: labels,
                        selected: app.route.screen == Screen.settings,
                        onTap: () => app.push(Screen.settings),
                      ),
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
