import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart' hide Card;
import '../sync/sync_widgets.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';
import '../widgets/marks.dart';
import '../widgets/markdown/maths.dart';
import 'backlog_screen.dart';
import 'fluency_question.dart';
import 'note_places.dart';
import 'page.dart';
import 'sharing_sheet.dart';
import 'topic_actions.dart' as actions;
import 'topic_page.dart';

const _emptyWords =
    "I don't know anything about you yet. After a few checks this will say "
    "what I've seen, and you can tell me where you're starting from.";
const _pausedWords =
    "Paused. I'm teaching every lesson the same way for everyone and not adding "
    'here. Your progress and reviews continue.';

/// R30.4: the words for a subject's "Shown so far".
const _shownWords = {
  FluencyLevel.new_: 'getting started',
  FluencyLevel.met: 'knows the basics',
  FluencyLevel.uses: 'uses it well',
  FluencyLevel.teaches: 'deep',
};

const _declarations = {...fluencyChoices, FluencyLevel.unsaid: 'Not said'};

/// **Your topics** (UX §7.10.3): by subject, with search. On a wide screen the
/// list and the open page are side by side.
class TopicsScreen extends StatefulWidget {
  const TopicsScreen({super.key, required this.seriesId});
  final String seriesId;

  static Future<void> open(BuildContext context, String seriesId) =>
      openScreen<void>(context, TopicsScreen(seriesId: seriesId));

  @override
  State<TopicsScreen> createState() => _TopicsScreenState();
}

class _TopicsScreenState extends State<TopicsScreen> {
  final _search = TextEditingController();
  bool _searching = false;
  bool _notStarted = false;

  /// The page beside the list, on a wide screen.
  String? _selected;

  /// The editor beside the list holds changes.
  final _dirty = ValueNotifier(false);

  @override
  void dispose() {
    _search.dispose();
    _dirty.dispose();
    super.dispose();
  }

  Future<void> _open(String topicId) async {
    if (!context.layout.expanded) {
      await openTopic(context, widget.seriesId, topicId);
      return;
    }
    if (_selected == topicId) return;
    if (_dirty.value) {
      final discard = await confirm(
        context,
        message: 'Discard what you wrote?',
        action: 'Discard',
        cancel: 'Keep writing',
      );
      if (!discard || !mounted) return;
    }
    _dirty.value = false;
    setState(() => _selected = topicId);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<KnowledgeOverview>(
      id: widget.seriesId,
      version: app.version,
      load: () => app.studio.knowledgeOverview(seriesId: widget.seriesId),
      errorBuilder: (context) => KnowledgePage(
        title: 'Your topics',
        children: [
          Text('This could not be loaded.', style: context.text.label),
        ],
      ),
      builder: _build,
    );
  }

  Widget _build(BuildContext context, KnowledgeOverview overview) {
    final expanded = context.layout.expanded;
    final pause = MergeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Pause', style: context.text.label),
          Switch(
            value: overview.paused,
            onChanged: (on) => actions.setTeacherPaused(context, on),
          ),
        ],
      ),
    );
    final paused = [
      if (overview.paused) ...[
        Semantics(
          liveRegion: true,
          child: Text(_pausedWords, style: context.text.label),
        ),
        const SizedBox(height: 12),
      ],
    ];
    if (!expanded) {
      return KnowledgePage(
        title: 'Your topics',
        actions: [
          AppIconButton(
            Icons.search,
            label: _searching ? 'Close search' : 'Search',
            selected: _searching,
            onPressed: () => setState(() {
              _searching = !_searching;
              _search.clear();
            }),
          ),
          pause,
        ],
        children: [
          ...paused,
          if (_searching) ...[_field(autofocus: true), _results()],
          if (!_searching || _search.text.trim().isEmpty)
            ..._list(context, overview),
        ],
      );
    }
    final c = context.colors;
    void back() => Navigator.of(context).maybePop();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): back},
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  AppIconButton(
                    Icons.chevron_left,
                    label: 'Back',
                    onPressed: back,
                  ),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text('Your topics', style: context.text.label),
                    ),
                  ),
                  pause,
                  const SizedBox(width: 12),
                ],
              ),
            ),
            const Rule(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 360,
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        12,
                        16,
                        24 + context.bottomInset,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ...paused,
                          _field(),
                          if (_search.text.trim().isNotEmpty)
                            _results()
                          else
                            ..._list(context, overview),
                        ],
                      ),
                    ),
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: c.rule),
                  Expanded(
                    child: _selected == null
                        ? Center(
                            child: Text(
                              "Choose a topic to read what I've seen.",
                              style: context.text.label.copyWith(color: c.ink2),
                            ),
                          )
                        : Align(
                            alignment: Alignment.topLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 960),
                              child: TopicView(
                                key: ValueKey(_selected),
                                seriesId: widget.seriesId,
                                topicId: _selected!,
                                embedded: true,
                                dirty: _dirty,
                                onGone: () {
                                  _dirty.value = false;
                                  setState(() => _selected = null);
                                },
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field({bool autofocus = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: TextField(
      controller: _search,
      autofocus: autofocus,
      style: context.text.label,
      decoration: const InputDecoration(
        hintText: 'Search topics, notes and questions',
        prefixIcon: Icon(Icons.search),
      ),
      onChanged: (_) => setState(() {}),
    ),
  );

  Widget _results() {
    final query = _search.text.trim();
    if (query.isEmpty) return const SizedBox.shrink();
    final app = AppScope.of(context);
    return Loader<List<SearchHit>>(
      id: query,
      version: app.version,
      load: () =>
          app.studio.searchKnowledge(seriesId: widget.seriesId, query: query),
      builder: (context, hits) {
        final quiet = context.text.small.copyWith(color: context.colors.ink2);
        if (hits.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('Nothing matches "$query".', style: context.text.label),
          );
        }
        final groups = {
          'Topics': [SearchKind.topic],
          'Notes': [SearchKind.note, SearchKind.highlight],
          'Questions': [SearchKind.question],
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final MapEntry(key: title, value: kinds) in groups.entries)
              if (hits.any((h) => kinds.contains(h.kind))) ...[
                SectionTitle(title, top: 16),
                for (final hit in hits.where((h) => kinds.contains(h.kind)))
                  Tappable(
                    onTap: () => _openHit(hit),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: SizedBox(
                        width: double.infinity,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              plainLabel(context, hit.title),
                              style: context.text.label,
                            ),
                            if (hit.snippet.isNotEmpty)
                              Text(
                                plainLabel(context, hit.snippet),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: quiet,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
          ],
        );
      },
    );
  }

  void _openHit(SearchHit hit) {
    final app = AppScope.of(context);
    if (hit.kind == SearchKind.topic) {
      if (hit.topicId case final id?) unawaited(_open(id));
      return;
    }
    final lecture = hit.lectureId;
    final paper = hit.paperId;
    if (lecture == null && paper == null) {
      if (hit.topicId case final id?) unawaited(_open(id));
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (lecture != null) {
      openNotePlace(app, lecture, hit.stepId);
    } else {
      unawaited(
        app.openPaper(
          paper!,
          page: hit.page,
          // A hit names no note: the one on its page under its title.
          note: hit.kind != SearchKind.note
              ? null
              : (notes) {
                  final there = notes.where((n) => n.page == hit.page);
                  return there
                          .where((n) => noteName(n) == hit.title)
                          .firstOrNull ??
                      there.firstOrNull;
                },
        ),
      );
    }
  }

  List<Widget> _list(BuildContext context, KnowledgeOverview overview) {
    final text = context.text;
    final quiet = text.small.copyWith(color: context.colors.ink2);
    final empty = overview.subjects.isEmpty && overview.aboutMe == null;
    return [
      if (empty) ...[
        Text(_emptyWords, style: text.body),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            'Tell me what you already know',
            kind: ButtonKind.filled,
            onPressed: _tell,
          ),
        ),
        const SizedBox(height: 16),
      ],
      _Row(
        selected: _selected == aboutMeId,
        onTap: () => _open(aboutMeId),
        children: [
          Text('About you', style: text.button),
          if (overview.aboutMe case final words?)
            Text(
              '"$words"',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: quiet,
            ),
        ],
      ),
      if (overview.refreshers > 0)
        _Row(
          onTap: () => BacklogScreen.open(context, widget.seriesId),
          children: [
            Text('Refreshers · ${overview.refreshers}', style: text.button),
            if (overview.nextRefresher case final next?)
              Text('next: $next', style: quiet),
          ],
        ),
      for (final subject in overview.subjects) ..._subject(context, subject),
      if (overview.notStarted.isNotEmpty) ...[
        const SizedBox(height: 16),
        Disclosure(
          title: 'Not started · ${overview.notStarted.length}',
          open: _notStarted,
          onToggle: () => setState(() => _notStarted = !_notStarted),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final topic in overview.notStarted)
                _Row(
                  selected: _selected == topic.topicId,
                  onTap: () => _open(topic.topicId),
                  children: [
                    Text(plainLabel(context, topic.name), style: text.label),
                  ],
                ),
            ],
          ),
        ),
      ],
      const SyncStatusLine(),
      const SharingChoice(),
      if (!empty) ...[
        const Rule(space: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            'Erase everything my teacher knows…',
            onPressed: _erase,
          ),
        ),
      ],
    ];
  }

  Future<void> _erase() async {
    if (await actions.eraseEverything(context) && mounted) {
      _dirty.value = false;
      setState(() => _selected = null);
    }
  }

  Future<void> _tell() async {
    final app = AppScope.of(context);
    List<SubjectFluency> subjects = const [];
    try {
      subjects = await app.studio.fluencySubjects(seriesId: widget.seriesId);
    } on StudioError catch (e) {
      app.handle(e);
    }
    if (!mounted) return;
    if (subjects.isEmpty) {
      await _open(aboutMeId);
    } else {
      await showFluencySheet(context, widget.seriesId, subjects);
    }
  }

  Future<void> _declare(String areaId, FluencyLevel level) async {
    final app = AppScope.of(context);
    BeliefLine? reply;
    final done = await app.mutate(
      () async => reply = await app.studio.declareFluency(
        seriesId: widget.seriesId,
        areaId: areaId,
        level: level,
      ),
      'Your answer could not be saved.',
    );
    if (done && reply != null) app.toast(reply!.text);
  }

  void _why(String title, String reason) => unawaited(
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(plainLabel(context, title), style: context.text.button),
        content: Text(plainLabel(context, reason), style: context.text.label),
        actions: [
          AppButton('Close', onPressed: () => Navigator.of(context).pop()),
        ],
      ),
    ),
  );

  List<Widget> _subject(BuildContext context, OverviewSubject subject) {
    final text = context.text;
    final quiet = text.small.copyWith(color: context.colors.ink2);
    final declared = subject.declared == FluencyLevel.unsaid
        ? 'Not said'
        : 'You said: ${_declarations[subject.declared]}';
    final shown = switch (_shownWords[subject.shown]) {
      final words? => 'Shown so far: $words',
      null => 'Not enough answers yet',
    };
    return [
      Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Semantics(
          header: true,
          child: Text(
            subject.title.toUpperCase(),
            semanticsLabel: subject.title,
            style: text.small.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ),
      Wrap(
        spacing: 16,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          PopupMenuButton<FluencyLevel>(
            tooltip: 'What you know about ${subject.title}',
            initialValue: subject.declared,
            onSelected: (level) => _declare(subject.areaId, level),
            itemBuilder: (context) => [
              for (final MapEntry(:key, :value) in _declarations.entries)
                CheckedPopupMenuItem(
                  value: key,
                  checked: key == subject.declared,
                  child: Text(value),
                ),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      declared,
                      style: text.small.copyWith(color: context.colors.accent),
                    ),
                  ),
                  Icon(Icons.arrow_drop_down, color: context.colors.accent),
                ],
              ),
            ),
          ),
          if (subject.shownReason case final reason?)
            Tappable(
              onTap: () => _why(subject.title, reason),
              hint: 'What this rests on',
              child: Text(shown, style: quiet),
            )
          else
            Text(shown, style: quiet),
        ],
      ),
      if (subject.paceText case final pace?) Text(pace, style: quiet),
      for (final topic in subject.topics) _topic(context, topic),
    ];
  }

  Widget _topic(BuildContext context, OverviewTopic topic) {
    final text = context.text;
    final quiet = text.small.copyWith(color: context.colors.ink2);
    final state = [
      topic.stateWords,
      if (topic.mixUp) 'has caught you more than once',
      if (topic.correctedToday) 'Corrected today',
    ].join(' · ');
    final when = [
      if (topic.lastUsed case final used?) 'last used $used',
      ?topic.expectedText,
    ].join(' · ');
    return _Row(
      label: [topic.name, state, if (when.isNotEmpty) when].join(', '),
      selected: _selected == topic.topicId,
      onTap: () => _open(topic.topicId),
      leading: topic.status == null ? null : Ladder.mastery(topic.status!),
      children: [
        Text(plainLabel(context, topic.name), style: text.label),
        Text(state, style: text.small),
        if (when.isNotEmpty) Text(when, style: quiet),
        if (topic.courses.length > 1)
          Text(topic.courses.join(' · '), style: quiet),
      ],
    );
  }
}

/// A line of the list that opens something.
class _Row extends StatelessWidget {
  const _Row({
    required this.onTap,
    required this.children,
    this.leading,
    this.label,
    this.selected = false,
  });

  final VoidCallback onTap;
  final List<Widget> children;
  final Widget? leading;
  final String? label;
  final bool selected;

  @override
  Widget build(BuildContext context) => Tappable(
    onTap: onTap,
    label: label,
    selected: selected ? true : null,
    background: selected ? context.colors.accentTint : null,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        children: [
          SizedBox(width: 24, child: leading),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
          Icon(Icons.chevron_right, size: 20, color: context.colors.ink2),
        ],
      ),
    ),
  );
}
