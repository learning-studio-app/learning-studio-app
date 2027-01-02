import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart' hide Card;
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/loader.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/marks.dart';
import '../widgets/markdown/maths.dart';
import 'note_places.dart';
import 'page.dart';
import 'refresher_run.dart';
import 'topic_actions.dart' as actions;
import 'topic_editor.dart';

/// The id of the page about the learner.
const aboutMeId = 'about-me';

const aboutPrompt =
    'Tell me anything that would help me teach you: what you do, what you '
    'already know, how much time you have.';

/// A topic's page as its own screen (UX §7.10.4). [why] opens its reasons.
Future<void> openTopic(
  BuildContext context,
  String seriesId,
  String topicId, {
  bool why = false,
}) => openScreen<void>(
  context,
  Builder(
    builder: (context) => TopicView(
      seriesId: seriesId,
      topicId: topicId,
      why: why,
      onGone: () => Navigator.of(context).maybePop(),
    ),
  ),
);

/// A check or an answer under a sentence or a reason.
class EvidenceRow extends StatelessWidget {
  const EvidenceRow(this.e, {super.key});
  final Evidence e;

  @override
  Widget build(BuildContext context) {
    final quiet = context.text.small.copyWith(color: context.colors.ink2);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            inlineSpan(context, e.text, context.text.small),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            [
              date(e.at),
              if (e.lectureId.isNotEmpty) e.lectureId,
              if (e.correct case final right?) right ? 'right' : 'wrong',
              if (e.confidence case final sure?)
                'marked ${sure.name} confidence',
            ].join(' · '),
            style: quiet,
          ),
          if (e.reasoning case final reason?)
            Text('You said: $reason', style: quiet),
        ],
      ),
    );
  }
}

String _superscript(int n) =>
    [for (final d in '$n'.split('')) '⁰¹²³⁴⁵⁶⁷⁸⁹'[int.parse(d)]].join();

/// "1 Jan 2027 · L03 · 2 answers" under the page.
String _footnote(List<Evidence> evidence) => [
  {for (final e in evidence) date(e.at)}.join(' and '),
  {for (final e in evidence) e.lectureId}.where((l) => l.isNotEmpty).join(', '),
  plural(evidence.length, 'answer'),
].where((s) => s.isNotEmpty).join(' · ');

String _label(PageLabel l) {
  final key = l.key.replaceAll('_', ' ').replaceAll('-', ' ');
  return '$key: ${l.values.join(', ')}';
}

/// A topic's page or About you: on its own screen, or beside the list when
/// [embedded].
class TopicView extends StatefulWidget {
  const TopicView({
    super.key,
    required this.seriesId,
    required this.topicId,
    required this.onGone,
    this.why = false,
    this.embedded = false,
    this.dirty,
  });

  final String seriesId;
  final String topicId;

  /// The page is gone: erased, or no longer there.
  final VoidCallback onGone;
  final bool why;
  final bool embedded;

  /// Set while the editor holds changes not yet saved.
  final ValueNotifier<bool>? dirty;

  @override
  State<TopicView> createState() => _TopicViewState();
}

class _TopicViewState extends State<TopicView> {
  late bool _why = widget.why;

  /// The editor, and the text it opened with.
  TextEditingController? _editor;
  String _base = '';

  /// Sentences whose evidence shows.
  final _open = <int>{};

  /// Sentences removed on screen while **Undo** can still bring them back.
  final _removed = <String>{};
  bool _gone = false;

  bool get _about => widget.topicId == aboutMeId;
  bool get _changed => _editor != null && _editor!.text != _base;

  @override
  void dispose() {
    _editor?.dispose();
    super.dispose();
  }

  void _leave() {
    if (_gone) return;
    _gone = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onGone();
    });
  }

  void _edit(TopicPage page) => setState(() {
    _base = page.text;
    _editor = TextEditingController(text: page.text)
      ..addListener(() {
        final changed = _changed;
        widget.dirty?.value = changed;
        // For the pop guard.
        setState(() {});
      });
  });

  void _closeEditor() {
    final editor = _editor;
    setState(() => _editor = null);
    widget.dirty?.value = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => editor?.dispose());
  }

  Future<bool> _discard() async {
    if (!_changed) return true;
    return confirm(
      context,
      message: 'Discard what you wrote?',
      action: 'Discard',
      cancel: 'Keep writing',
    );
  }

  Future<void> _cancel() async {
    if (await _discard() && mounted) _closeEditor();
  }

  Future<void> _done() async {
    final app = AppScope.of(context);
    final text = _editor!.text;
    if (text != _base) {
      final saved = await app.mutate(
        () => app.studio.saveTopicPage(
          seriesId: widget.seriesId,
          topicId: widget.topicId,
          base: _base,
          text: text,
        ),
        'The page could not be saved.',
      );
      if (!saved) return;
    }
    if (mounted) _closeEditor();
  }

  Future<void> _remove(PageSentence s) async {
    final key = '${s.section}\n${s.text}';
    setState(() => _removed.add(key));
    final removed = await actions.removeSentence(
      context,
      seriesId: widget.seriesId,
      topicId: widget.topicId,
      section: s.section,
      text: s.text,
    );
    if (!removed && mounted) setState(() => _removed.remove(key));
  }

  Future<void> _notRight(TopicPage page) => actions.thatsNotRight(
    context,
    seriesId: widget.seriesId,
    topicId: widget.topicId,
    title: page.title,
  );

  Future<void> _menu(String choice, TopicPage page) async {
    final app = AppScope.of(context);
    switch (choice) {
      case 'delete':
        await actions.deletePage(
          context,
          topicId: widget.topicId,
          title: _about ? 'you' : page.title,
        );
      case 'erase':
        final erased = await actions.eraseTopic(
          context,
          topicId: widget.topicId,
          title: page.title,
        );
        if (erased && mounted) _leave();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: page.text));
        app.toast('Copied.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        final navigator = Navigator.of(context);
        if (await _discard() && mounted) {
          _closeEditor();
          WidgetsBinding.instance.addPostFrameCallback((_) => navigator.pop());
        }
      },
      child: Loader<TopicPage?>(
        id: widget.topicId,
        version: app.version,
        load: () async {
          try {
            return await app.studio.topicPage(
              seriesId: widget.seriesId,
              topicId: widget.topicId,
            );
          } on StudioError catch (e) {
            if (e.kind != ErrorKind.notFound) rethrow;
            return null;
          }
        },
        errorBuilder: (context) => _frame('', const [], [
          Text('This page could not be loaded.', style: context.text.label),
        ]),
        builder: (context, page) {
          if (page == null) {
            _leave();
            return _frame('', const [], const []);
          }
          final title = _about ? 'About you' : page.title;
          final editor = _editor;
          if (editor != null) {
            return _frame(title, const [], [
              TopicEditor(
                controller: editor,
                onDone: _done,
                onCancel: _cancel,
                prompt: _about ? aboutPrompt : null,
              ),
            ]);
          }
          return _frame(title, [
            AppButton(
              'Edit',
              semanticLabel: 'Edit the page',
              onPressed: () => _edit(page),
            ),
            TooltipVisibility(
              visible: false,
              child: PopupMenuButton<String>(
                tooltip: 'More for $title',
                icon: Icon(
                  Icons.more_vert,
                  color: context.colors.ink2,
                  semanticLabel: 'More for $title',
                ),
                onSelected: (choice) => _menu(choice, page),
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete this page'),
                  ),
                  if (!_about)
                    const PopupMenuItem(
                      value: 'erase',
                      child: Text('Erase this topic…'),
                    ),
                  const PopupMenuItem(
                    value: 'copy',
                    child: Text('Copy as Markdown'),
                  ),
                ],
              ),
            ),
          ], _content(context, page));
        },
      ),
    );
  }

  Widget _frame(String title, List<Widget> buttons, List<Widget> children) {
    if (!widget.embedded) {
      return KnowledgePage(title: title, actions: buttons, children: children);
    }
    return Builder(
      builder: (context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 4, 24, 24 + context.bottomInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      plainLabel(context, title),
                      style: context.text.heading,
                    ),
                  ),
                ),
                ...buttons,
              ],
            ),
            const Rule(space: 4),
            ...children,
          ],
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context, TopicPage page) {
    final text = context.text;
    final quiet = text.small.copyWith(color: context.colors.ink2);
    final header = [
      if (page.areaTitle.isNotEmpty) page.areaTitle.toLowerCase(),
      ...page.labels.map(_label),
      if (page.courses.isNotEmpty) page.courses.join(', '),
    ].join(' · ');
    final state = [
      if (page.stateWords.isNotEmpty) page.stateWords,
      if (page.mixUp) 'has caught you more than once',
      if (page.lastUsed case final used?) 'last used $used',
      if (page.expectedText case final next?)
        next.startsWith('refresher') ? 'expected to need a $next' : next,
    ].join(' · ');
    final empty =
        _about &&
        page.blocks.every(
          (b) => b.sentence == null && b.markdown.trim().isEmpty,
        );
    final notes = [
      for (final b in page.blocks)
        if (b.sentence case final s?)
          if (s.evidence.isNotEmpty &&
              !_removed.contains('${s.section}\n${s.text}'))
            s,
    ];
    return [
      if (header.isNotEmpty || page.status != null)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (page.status case final status?) ...[
              Ladder.mastery(status),
              const SizedBox(width: 8),
            ],
            Expanded(child: Text(header, style: quiet)),
          ],
        ),
      if (state.isNotEmpty) ...[
        const Rule(space: 8),
        Text(state, style: text.label),
      ],
      if (!_about) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (page.refresher case final r?)
              AppButton(
                'Refresh · ${r.minutes} min',
                kind: ButtonKind.filled,
                onPressed: () => RefresherRunScreen.open(
                  context,
                  seriesId: widget.seriesId,
                  refresherId: r.refresherId,
                ),
              ),
            AppButton("That's not right", onPressed: () => _notRight(page)),
          ],
        ),
      ],
      if (page.why.isNotEmpty || page.whySummary.isNotEmpty)
        Disclosure(
          title: [
            'Why I think so',
            if (page.whySummary.isNotEmpty) page.whySummary,
          ].join(' · '),
          open: _why,
          onToggle: () => setState(() => _why = !_why),
          child: Padding(
            padding: const EdgeInsets.only(left: 24, bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final reason in page.why) ...[
                  const SizedBox(height: 8),
                  InlineText(reason.text, style: text.label),
                  for (final e in reason.evidence) EvidenceRow(e),
                ],
              ],
            ),
          ),
        ),
      const SizedBox(height: 8),
      if (empty) ...[
        Text(aboutPrompt, style: text.body),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: AppButton(
            'Write',
            kind: ButtonKind.filled,
            onPressed: () => _edit(page),
          ),
        ),
      ],
      for (final block in page.blocks) ..._block(context, page, block),
      if (page.myNotes.isNotEmpty) ...[
        SectionTitle(
          page.myNotes.any((n) => n.paperId != null)
              ? 'Your notes'
              : 'Notes from lessons',
          top: 16,
        ),
        for (final note in page.myNotes)
          Tappable(
            onTap: note.paperId != null
                ? () => _openPaper(note.paperId!, note.page, note.noteId)
                : note.lectureId == null
                ? null
                : () => _openNote(note.lectureId!, note.segmentId),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                [
                  '› ${noteName(note)} · ${date(note.updatedAt)}',
                  if (note.paperId != null) 'p. ${note.page}',
                  if (note.placeLost) placeNotFound,
                ].join(' · '),
                style: text.label,
              ),
            ),
          ),
      ],
      if (page.highlights.isNotEmpty) ...[
        const SectionTitle('Highlights', top: 16),
        for (final mark in page.highlights)
          Tappable(
            onTap: () => _openHighlight(mark),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '› Highlight in "${mark.paperTitle}", p. ${mark.page}',
                      style: text.label,
                    ),
                    if (mark.quote.isNotEmpty)
                      Text(
                        mark.quote,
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
      if (notes.isNotEmpty) ...[
        const Rule(space: 8),
        for (final s in notes)
          Tappable(
            onTap: () => _toggle(s.number),
            expandedState: _open.contains(s.number),
            child: Text(
              '${_superscript(s.number)} ${_footnote(s.evidence)}',
              style: quiet,
            ),
          ),
      ],
    ];
  }

  void _openNote(String lectureId, String? segmentId) {
    final app = AppScope.of(context);
    Navigator.of(context).popUntil((route) => route.isFirst);
    openNotePlace(app, lectureId, segmentId);
  }

  void _openHighlight(TopicHighlight mark) =>
      _openPaper(mark.paperId, mark.page);

  void _openPaper(String paperId, int? page, [String? noteId]) {
    final app = AppScope.of(context);
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(
      app.openPaper(
        paperId,
        page: page,
        note: noteId == null
            ? null
            : (notes) => notes.where((n) => n.noteId == noteId).firstOrNull,
      ),
    );
  }

  void _toggle(int number) => setState(
    () => _open.contains(number) ? _open.remove(number) : _open.add(number),
  );

  List<Widget> _block(BuildContext context, TopicPage page, PageBlock block) {
    final c = context.colors;
    final style = context.text.bodySmall;
    Widget markdown() => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: MarkdownView(block.markdown, style: style),
    );
    switch (block.kind) {
      case PageBlockKind.markdown:
        return [if (block.markdown.trim().isNotEmpty) markdown()];
      case PageBlockKind.bothKept:
        return [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              "Both kept. Delete the one you don't want.",
              style: context.text.small.copyWith(color: c.ink2),
            ),
          ),
          if (block.markdown.trim().isNotEmpty) markdown(),
        ];
      case PageBlockKind.teacher:
        final s = block.sentence;
        if (s == null || _removed.contains('${s.section}\n${s.text}')) {
          return const [];
        }
        return [
          _Sentence(
            sentence: s,
            open: _open.contains(s.number),
            onToggle: () => _toggle(s.number),
            onRemove: () => _remove(s),
            onNotRight: _about ? null : () => _notRight(page),
          ),
        ];
    }
  }
}

/// One of the teacher's sentences: the rule at the left, its number, its
/// evidence in place, and ⋯ or a long press.
class _Sentence extends StatefulWidget {
  const _Sentence({
    required this.sentence,
    required this.open,
    required this.onToggle,
    required this.onRemove,
    required this.onNotRight,
  });

  final PageSentence sentence;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback onRemove;
  final VoidCallback? onNotRight;

  @override
  State<_Sentence> createState() => _SentenceState();
}

class _SentenceState extends State<_Sentence> {
  final _menu = GlobalKey<PopupMenuButtonState<VoidCallback>>();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final s = widget.sentence;
    final style = context.text.bodySmall;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: c.ink3, width: 2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Tappable(
                  onTap: widget.onToggle,
                  onMenu: () => _menu.currentState?.showButtonMenu(),
                  expandedState: widget.open,
                  label:
                      "Teacher's note, ${s.text}, evidence: "
                      '${plural(s.evidence.length, 'answer')}',
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
                    child: Text.rich(
                      TextSpan(
                        children: [
                          inlineSpan(context, s.text, style),
                          TextSpan(
                            text: ' ${_superscript(s.number)}',
                            style: style.copyWith(color: c.accent),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (widget.open)
                  Padding(
                    padding: const EdgeInsets.only(left: 24, bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [for (final e in s.evidence) EvidenceRow(e)],
                    ),
                  ),
              ],
            ),
          ),
          SizedBox.square(
            dimension: 48,
            child: TooltipVisibility(
              visible: false,
              child: PopupMenuButton<VoidCallback>(
                key: _menu,
                tooltip: 'More for this sentence',
                icon: Icon(
                  Icons.more_vert,
                  size: 20,
                  color: c.ink2,
                  semanticLabel: 'More for this sentence',
                ),
                onSelected: (action) => action(),
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: widget.onRemove,
                    child: const Text('Remove'),
                  ),
                  if (widget.onNotRight case final notRight?)
                    PopupMenuItem(
                      value: notRight,
                      child: const Text("That's not right"),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
