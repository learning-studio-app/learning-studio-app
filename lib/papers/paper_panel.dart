/// The teacher panel beside a paper (UX §7.9.5): the lesson's panel, with page
/// dividers, the attached passage and the paper's cards.
library;

import 'package:material_ui/material_ui.dart' hide Card;

import '../app/app_controller.dart';
import '../app/context.dart';
import '../cards/card_view.dart';
import '../knowledge/why_this.dart';
import '../lesson/panel_thread.dart';
import '../lesson/teacher_panel.dart';
import '../lesson/turn_text.dart';
import '../lesson/turn_view.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../material/material_copy.dart';
import '../widgets/follow.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/parser.dart';
import '../widgets/teacher_line.dart';
import 'page_text.dart';
import 'paper_chat.dart';
import 'paper_notes.dart';
import 'paper_controller.dart';
import 'privacy_sheet.dart';

const practiceMark = 'Practice · not graded';
const formulaLine =
    'This looks like a formula. The text I can read from it may be wrong; '
    "I'll say if I can't follow it.";
const pictureLine =
    "This page is a picture of text, so I can't read it. I can still answer "
    "from the paper's abstract, and you can pin the page.";

/// For a paper with no abstract to answer from.
const barePictureLine =
    "This page is a picture of text, so I can't read it. Type the part you "
    'mean.';
const clearPaperQuestion =
    'Clear the conversation for this paper? Your pins and notes are not '
    'affected.';

/// The panel while it is open, else nothing.
Widget? paperPanel(PaperController paper, PanelPlace place) =>
    paper.chat.open ? PaperPanel(chat: paper.chat, place: place) : null;

class PaperPanel extends StatelessWidget {
  const PaperPanel({super.key, required this.chat, required this.place});
  final PaperChat chat;
  final PanelPlace place;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([chat, chat.paper]),
    builder: (context, _) {
      final profile = chat.profile;
      return PanelFrame(
        host: chat,
        place: place,
        full: chat.full,
        onFull: chat.setFull,
        onDismiss: chat.close,
        onClose: chat.close,
        source: profile == null
            ? fromCourse
            : sourceTag(profile.model, chat.hostClass),
        shortSource: profile != null && context.layout.largeText
            ? providerName(profile.kind)
            : null,
        menu: _Menu(chat: chat),
        thread: PaperThread(chat: chat),
        chips: _Chips(chat: chat),
        attached: _Quote(chat: chat),
      );
    },
  );
}

class _Menu extends StatelessWidget {
  const _Menu({required this.chat});
  final PaperChat chat;

  Future<void> _clear(BuildContext context) async {
    final yes = await confirm(
      context,
      message: clearPaperQuestion,
      action: 'Clear',
    );
    if (!yes) return;
    await chat.app.mutate(
      () => chat.app.studio.clearPaperThread(paperId: chat.paperId),
      'The conversation could not be cleared.',
    );
  }

  @override
  Widget build(BuildContext context) => TooltipVisibility(
    visible: false,
    child: PopupMenuButton<VoidCallback>(
      tooltip: 'Conversation menu',
      icon: Icon(
        Icons.more_vert,
        color: context.colors.ink2,
        semanticLabel: 'Conversation menu',
      ),
      onSelected: (run) => run(),
      itemBuilder: (_) {
        PopupMenuItem<VoidCallback> item(String label, VoidCallback run) =>
            PopupMenuItem(value: run, child: Text(label));
        return [
          item('What is sent?', () => showPaperSent(context, chat)),
          item("Clear this paper's conversation", () => _clear(context)),
          item('Teacher model', () => chat.app.push(Screen.settings)),
          if (chat.app.services.speech.canSpeak)
            item('Voice', () => chat.app.push(Screen.settings)),
        ];
      },
    ),
  );
}

/// The quote chip over the words, and what has to be said about it.
class _Quote extends StatelessWidget {
  const _Quote({required this.chat});
  final PaperChat chat;

  @override
  Widget build(BuildContext context) {
    final paper = chat.paper;
    final a = chat.attached;
    if (_cantLook(chat)) {
      return _CantLook(chat: chat);
    }
    if (a == null && (chat.noPage || !paper.readable)) {
      return const SizedBox.shrink();
    }
    final c = context.colors;
    final page = a?.page ?? paper.page;
    final picture = a == null && chat.pageIsImage;
    final words = a?.label != null
        ? 'About: ${a!.label}'
        : a != null
        ? '❝ p. $page · ${a.text}'
        : picture
        ? '❝ p. $page · page image (not readable)'
        : '❝ p. $page · this page';
    final note = context.text.small.copyWith(color: c.ink2);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (picture)
            Text(
              paper.view.abstractMd.isEmpty ? barePictureLine : pictureLine,
              style: note,
            ),
          Container(
            key: const ValueKey('quote chip'),
            padding: const EdgeInsets.only(left: 8),
            decoration: BoxDecoration(
              color: c.markTint,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    words,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.small.copyWith(color: c.ink),
                  ),
                ),
                AppIconButton(
                  Icons.close,
                  label: 'Remove passage',
                  onPressed: chat.detach,
                ),
              ],
            ),
          ),
          if (a?.typed ?? false) Text(typedFromPicture, style: note),
          if (a?.formula ?? false) Text(formulaLine, style: note),
        ],
      ),
    );
  }
}

/// A picture, and a model that cannot look at it: only typed words can be asked
/// about.
bool _cantLook(PaperChat chat) =>
    chat.paper.picture && chat.hasModel && !(chat.attached?.typed ?? false);

/// Under the words, for a picture and a model that cannot look at it.
class _CantLook extends StatelessWidget {
  const _CantLook({required this.chat});
  final PaperChat chat;

  @override
  Widget build(BuildContext context) {
    final style = context.text.small.copyWith(color: context.colors.ink2);
    final a = chat.attached;
    final mark = chat.paper.marks.where((m) => m.id == a?.markId).firstOrNull;
    // Once: the core's own answer may just have said it.
    final said =
        chat.messages.lastOrNull?.textMd.startsWith(cantLookReplyStart) ??
        false;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (a?.label case final label?)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text('About: $label', style: style)),
                AppIconButton(
                  Icons.close,
                  label: 'Remove passage',
                  onPressed: chat.detach,
                ),
              ],
            ),
          if (!said) Text(cantLookLine, style: style),
          if (mark != null)
            AppButton(
              'Type what it says',
              onPressed: () => showPaperNote(
                context,
                chat.paper,
                note: mark.note,
                page: 1,
                area: mark.rect,
                edit: true,
              ),
            ),
        ],
      ),
    );
  }
}

/// What the learner might ask next, three at most.
class _Chips extends StatelessWidget {
  const _Chips({required this.chat});
  final PaperChat chat;

  @override
  Widget build(BuildContext context) {
    final last = chat.messages.lastOrNull;
    final suggested = last != null && last.role == MessageRole.teacher
        ? last.suggestions
        : const <String>[];
    (String, VoidCallback) focus(String label, PaperFocus f) =>
        (label, () => chat.ask(f));
    final model = chat.hasModel;
    final chips = <(String, VoidCallback)>[
      for (final text in suggested)
        (text, () => chat.ask(PaperFocus.general, text)),
      if (suggested.isEmpty)
        if (chat.attached != null) ...[
          // With a picture it can't look at, these would only be refused.
          if (_cantLook(chat))
            ...[]
          else if (model) ...[
            focus('Explain this', PaperFocus.explainAtLevel),
            focus('Derive it', PaperFocus.deriveMath),
            focus('Quiz me', PaperFocus.quizSection),
          ] else
            focus('What do I need first?', PaperFocus.checkPrereqs),
        ] else ...[
          if (model && !chat.paper.picture)
            (
              'What is this page saying?',
              () => chat.ask(PaperFocus.general, 'What is this page saying?'),
            ),
          focus('What do I need first?', PaperFocus.checkPrereqs),
        ],
    ].take(3).toList();
    if (chips.isEmpty) return const SizedBox.shrink();
    final buttons = [
      for (final (label, tap) in chips) ReplyChip(label, onPressed: tap),
    ];
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Suggestions',
      child: Align(
        alignment: Alignment.centerLeft,
        // Beside the paper there is height to spare and little width: none is
        // left cut off at the edge.
        child: chat.beside
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
              )
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(spacing: 8, children: buttons),
              ),
      ),
    );
  }
}

/// The paper's conversation: the brief, then each page's exchanges.
class PaperThread extends StatefulWidget {
  const PaperThread({super.key, required this.chat});
  final PaperChat chat;

  @override
  State<PaperThread> createState() => _PaperThreadState();
}

class _PaperThreadState extends State<PaperThread> {
  final _scroll = ScrollController();

  /// The newest reply, whose start a short view holds.
  final _reply = GlobalKey();

  /// It has a figure: see [followTo].
  bool _figured = false;

  /// New words are kept in view.
  bool _follow = true;
  bool _away = false;
  int _count = 0;

  PaperChat get chat => widget.chat;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    final after = n.metrics.extentAfter;
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _follow = after < 24;
    }
    if (after < 24) _follow = true;
    if (n is ScrollUpdateNotification && n.metrics.pixels < 200) {
      chat.loadEarlier();
    }
    _measure();
    return false;
  }

  void _measure() {
    if (!_scroll.hasClients) return;
    final away = _scroll.position.extentAfter > 120;
    if (away != _away && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _away = away);
      });
    }
  }

  void _toEnd() {
    if (mounted && _scroll.hasClients) {
      _scroll.jumpTo(
        followTo(
          _scroll.position,
          _reply.currentContext?.findRenderObject(),
          figure: _figured,
        ),
      );
      _measure();
    }
  }

  @override
  Widget build(BuildContext context) {
    final messages = chat.messages;
    // A message just sent is shown, wherever the learner had scrolled to.
    if (messages.length > _count) {
      if (messages.lastOrNull?.role == MessageRole.learner) _follow = true;
      _count = messages.length;
    }
    // With nothing said yet, the brief is read from its top.
    if (_follow && (messages.isNotEmpty || chat.turn != null)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toEnd());
    }
    final rows = <Widget>[];
    void add(Widget child, {double gap = 16, Key? key}) => rows.add(
      Padding(
        key: key,
        padding: EdgeInsets.only(top: rows.isEmpty ? 0 : gap),
        child: child,
      ),
    );

    if (chat.brief != null) add(_Brief(chat: chat));
    if (messages.isEmpty) add(_Privacy(chat: chat));
    int? page;
    var named = false;
    void divider(int? at) {
      if (at == null || at == page || chat.paper.picture) return;
      page = at;
      named = false;
      add(
        ThreadDivider(
          'Page $at',
          current: at == chat.paper.page,
          onTap: () => chat.goTo(at),
        ),
        gap: 20,
      );
    }

    final newestTeacher = messages.lastIndexWhere(
      (m) => m.role == MessageRole.teacher,
    );
    // Without a model, one link under the answer to the learner's own words.
    final asked = messages.lastIndexWhere((m) => m.role == MessageRole.learner);
    final typed =
        asked >= 0 && !focusWords.values.contains(messages[asked].textMd);

    // The first of the replies to the last thing asked.
    final answer = asked < 0
        ? -1
        : messages.indexWhere((m) => m.role == MessageRole.teacher, asked);
    // A passage is quoted where it changes, not under every follow-up.
    String? quoted;
    _figured =
        chat.turn == null && answer >= 0 && hasFigure(messages[answer].cards);
    for (final (i, m) in messages.indexed) {
      divider(m.page);
      if (m.role == MessageRole.learner) {
        named = false;
        final quote = quoteText(m.quote ?? '');
        final passage = quote.isEmpty ? '' : '${m.page} $quote';
        add(_Learner(chat: chat, message: m, showQuote: passage != quoted));
        quoted = passage;
      } else {
        final said = _Teacher(
          key: ValueKey(m.msgId),
          chat: chat,
          message: m,
          named: !named || m.practice,
          newest: i == newestTeacher,
        );
        add(
          chat.turn == null && i == answer
              ? KeyedSubtree(key: _reply, child: said)
              : said,
          gap: named ? 8 : 16,
        );
        named = true;
        if (typed &&
            i == newestTeacher &&
            i > asked &&
            !chat.hasModel &&
            m.source != MessageSource.model) {
          add(
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText(
                'Set up a model',
                onTap: () => chat.app.push(Screen.settings),
              ),
            ),
            gap: 4,
          );
        }
      }
    }
    final turn = chat.turn;
    if (turn != null) {
      final practice = chat.focus == PaperFocus.quizSection;
      add(
        key: _reply,
        TurnBody(
          turn: turn,
          profile: chat.profile,
          note: practice ? practiceMark : null,
          limitWords: turn.limit == null
              ? ''
              : 'That is ${turn.limit} model replies on this paper. Keep using '
                    'the model here?',
          limitActions: [
            AppButton(
              'Keep going',
              kind: ButtonKind.outlined,
              onPressed: chat.keepGoing,
            ),
          ],
          onRetry: chat.retry,
          onTryModel: chat.tryModelAgain,
        ),
      );
    }

    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: SelectionArea(
            child: SingleChildScrollView(
              key: const ValueKey('paper thread'),
              controller: _scroll,
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: rows,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_away)
          Positioned(
            right: 8,
            bottom: 8,
            child: JumpButton(
              dot: false,
              onTap: () {
                _follow = true;
                _toEnd();
              },
            ),
          ),
      ],
    );
  }
}

Widget _why(BuildContext context, PaperChat chat, String? conceptId) {
  final series = chat.app.seriesId;
  if (conceptId == null || series == null) return const SizedBox.shrink();
  return Align(
    alignment: Alignment.centerLeft,
    child: LinkText(
      'Why this?',
      onTap: () => showWhyThis(context, series, conceptId),
    ),
  );
}

/// The teacher's first words on the paper.
class _Brief extends StatelessWidget {
  const _Brief({required this.chat});
  final PaperChat chat;

  String get _fallback {
    final view = chat.paper.view;
    final pages = chat.paper.pageCount;
    final count = pages == null ? '' : ', $pages pages';
    return '${view.summary.title}$count. Select any passage and ask me about it.';
  }

  @override
  Widget build(BuildContext context) {
    final brief = chat.brief!;
    const source = fromCourse;
    final words = brief.textMd;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Teacher, $source',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const TeacherName(source),
          MarkdownView(
            words.isEmpty ? _fallback : words,
            style: voiceStyle(context),
          ),
          _why(context, chat, brief.beliefLine?.conceptId),
          if (!chat.hasModel)
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText(
                'Set up a model',
                onTap: () => chat.app.push(Screen.settings),
              ),
            ),
        ],
      ),
    );
  }
}

/// Where the words would go, before any have.
class _Privacy extends StatelessWidget {
  const _Privacy({required this.chat});
  final PaperChat chat;

  @override
  Widget build(BuildContext context) {
    final line = chat.hasModel ? chat.modelPrivacyLine : courseOnlyPrivacy;
    return Column(
      children: [
        if (line != null)
          Text(line, textAlign: TextAlign.center, style: context.text.small),
        LinkText('What is sent?', onTap: () => showPaperSent(context, chat)),
      ],
    );
  }
}

class _Learner extends StatelessWidget {
  const _Learner({
    required this.chat,
    required this.message,
    required this.showQuote,
  });
  final PaperChat chat;
  final ThreadMessage message;
  final bool showQuote;

  @override
  Widget build(BuildContext context) {
    final quote = showQuote ? message.quote : null;
    // A picture has no pages.
    final picture = chat.paper.picture;
    final key = 'quote:${message.msgId}';
    final open = chat.opened.contains(key);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: message.page == null || picture
          ? 'You'
          : 'You, page ${message.page}',
      child: LearnerBubble(
        message.textMd,
        above: quote == null || quote.isEmpty
            ? (message.about == null ? null : AboutLine(message.about!))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (message.about case final about?) AboutLine(about),
                  Text(
                    picture
                        ? '❝ ${plainLabel(context, quote)}'
                        : '❝ p. ${message.page} · $quote',
                    maxLines: open ? null : 2,
                    overflow: open ? null : TextOverflow.ellipsis,
                    style: context.text.small.copyWith(
                      color: context.colors.ink2,
                    ),
                  ),
                  if (quote.length > 80)
                    LinkText(
                      open ? 'Less' : 'More',
                      onTap: () => chat.toggle(key),
                    ),
                ],
              ),
      ),
    );
  }
}

/// A paper's thread shows every card but those that need a lesson's page: one
/// the seam gains is shown without being named here.
bool _belongs(Card card) => switch (card) {
  Card_Check() ||
  Card_StepLink() ||
  Card_Figure() ||
  Card_Result() ||
  Card_LostMe() ||
  Card_ReviewOffer() => false,
  _ => true,
};

class _Teacher extends StatefulWidget {
  const _Teacher({
    super.key,
    required this.chat,
    required this.message,
    required this.named,
    required this.newest,
  });

  final PaperChat chat;
  final ThreadMessage message;
  final bool named;
  final bool newest;

  @override
  State<_Teacher> createState() => _TeacherState();
}

class _TeacherState extends State<_Teacher> {
  bool _hover = false;
  bool _held = false;

  @override
  Widget build(BuildContext context) {
    final chat = widget.chat;
    final m = widget.message;
    final source = m.source == MessageSource.model
        ? messageSource(m)
        : onDeviceTag;
    final name = m.practice ? '$source · $practiceMark' : source;
    final cards = m.cards.where(_belongs).toList();
    final actions = widget.newest || _hover || _held;
    final body = Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: widget.newest,
      label: 'Teacher, $name',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.named)
            TeacherName(
              name,
              onTap: m.model?.readPages ?? false
                  ? () => showPaperSent(context, chat)
                  : null,
            ),
          if (m.textMd.isNotEmpty)
            MarkdownView(
              m.stopped ? dropOpenMarks(m.textMd) : m.textMd,
              style: voiceStyle(context),
            ),
          for (final (i, card) in cards.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: CardView(
                key: ValueKey('card:${m.msgId}:$i'),
                paper: chat,
                message: m,
                card: card,
              ),
            ),
          _why(context, chat, m.whyConceptId),
          if (m.stopped) Text('stopped', style: context.text.small),
          if (actions && m.textMd.isNotEmpty)
            ReplyActions(study: chat, message: m, copy: true),
        ],
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        excludeFromSemantics: true,
        onLongPress: () => setState(() => _held = !_held),
        child: body,
      ),
    );
  }
}
