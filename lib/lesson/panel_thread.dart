import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../app/app_controller.dart';
import '../app/context.dart';
import '../cards/card_view.dart';
import '../knowledge/sharing_sheet.dart';
import '../knowledge/why_this.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../theme/theme.dart';
import '../widgets/follow.dart';
import '../widgets/controls.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/markdown/parser.dart';
import '../widgets/teacher_line.dart';
import '../widgets/teacher_mark.dart';
import 'ask_text.dart';
import 'turn_text.dart';
import 'teacher_host.dart';
import 'turn_view.dart';
import 'turns.dart';
import 'voice_widgets.dart';
import '../widgets/markdown/inline.dart';
import '../widgets/markdown/maths.dart';

/// Which side of the model's words a message is on, for its name row.
String messageSource(ThreadMessage m) => switch (m.source) {
  MessageSource.model when m.model != null =>
    m.model!.readPages
        ? '${m.model!.model} · read your pages for this lesson'
        : m.model!.model,
  MessageSource.onDeviceCheck => onDeviceTag,
  _ => fromCourse,
};

/// The lesson's conversation, oldest first, with its own scrolling (UX §6.2).
/// It follows a reply while the learner is at the end, and holds still while
/// they read back.
class PanelThread extends StatefulWidget {
  const PanelThread({super.key, required this.study});
  final StudyController study;

  @override
  State<PanelThread> createState() => _PanelThreadState();
}

/// A message or a turn still on its way, in thread order.
typedef _Entry = ({String pageId, ThreadMessage? message, Turn? turn});

class _PanelThreadState extends State<PanelThread> {
  late final ScrollController _scroll;

  /// One key per row, so that any can be scrolled into view.
  final Map<String, GlobalKey> _keys = {};

  /// Follows the reply until the learner scrolls up.
  bool _follow = true;

  /// Fingers on the conversation. A jump would end their drag, so the view
  /// keeps still under them.
  int _touching = 0;
  bool _up = false;

  /// A reply has streamed into this exchange: its end stays in view.
  bool _pinEnd = false;

  /// The row in [_target] is held at the top while the panel settles to its
  /// height, until the learner scrolls.
  bool _anchor = false;
  String? _target;

  int _streamed = 0;
  int _asked = -1;
  int _opened = 0;
  String? _seen;
  String? _first;
  String? _lostShown;

  /// The turn whose words are followed, and whether something was asked under
  /// it since: then the end is what stays in view.
  String? _liveId;
  bool _below = false;
  int _waiting = 0;

  /// A **Try again** on an earlier question: its reply is brought into view.
  Turn? _retried;

  /// Away from the end, and whether something arrived there meanwhile.
  final _away = ValueNotifier((false, false));

  StudyController get study => widget.study;

  @override
  void initState() {
    super.initState();
    final at = study.threadAt;
    final restore = at != null && at.page == study.id;
    _scroll = ScrollController(initialScrollOffset: restore ? at.offset : 0);
    _asked = _learnerLines;
    _waiting = study.turns.queued.length;
    _opened = study.open.length;
    _lostShown = study.lost?.msgId;
    if (restore) {
      _follow = at.following;
      _pinEnd = at.following;
      _seen = _signature;
      _first = study.thread.firstOrNull?.msgId;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _away.dispose();
    super.dispose();
  }

  int get _learnerLines =>
      study.thread.where((m) => m.role == MessageRole.learner).length;

  String get _signature =>
      '${study.id}/${study.thread.length}/${study.thread.lastOrNull?.msgId}'
      '/${study.lost?.msgId}';

  // ------------------------------------------------------------ scrolling

  void _toEnd() {
    if (_scroll.hasClients) {
      _scroll.jumpTo(followTo(_scroll.position, _figuredReply(), figure: true));
    }
  }

  /// The newest reply, once it has come, when it has a figure in it. It is here
  /// as soon as it is stored, which is before its turn is over: the turn still
  /// has its usage and the lesson to read.
  RenderObject? _figuredReply() {
    final m = study.thread.lastOrNull;
    return m == null ||
            m.role != MessageRole.teacher ||
            study.turns.inThread.any(
              (t) =>
                  t.running &&
                  t.msgId != m.msgId &&
                  t.messages.every((s) => s.msgId != m.msgId),
            ) ||
            !hasFigure(m.cards)
        ? null
        : _box('message:${m.msgId}');
  }

  RenderObject? _box(String? id) {
    final box = _keys[id]?.currentContext?.findRenderObject();
    return box != null && box.attached ? box : null;
  }

  /// Keeps the end of a streaming reply in view.
  void _followStream(Turn? live, {required bool last}) {
    if (live != null && live.running && live.id != _liveId) {
      _liveId = live.id;
      _below = false;
    }
    final length = live == null || !live.running ? 0 : live.text.length + 1;
    if (length == _streamed) return;
    if (_streamed == 0) {
      _follow = true;
      _up = false;
    }
    _streamed = length;
    if (length == 0 || !_follow) return;
    _pinEnd = last || _below;
    final id = 'turn:${live!.id}';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_follow || _touching > 0) return;
      final box = _box(id);
      // A reply to an earlier question streams above the later ones.
      if (last || _below || box == null) {
        _toEnd();
      } else {
        _scroll.position.ensureVisible(box, alignment: 1);
      }
    });
  }

  /// A new exchange is read from its top; one whose reply was followed keeps
  /// its end, so finishing or stopping never jumps back to the question.
  /// Opening the panel starts at this step's divider.
  void _showNewest(String? newest, String? here) {
    // Opening a result is reading it, not following the reply.
    if (study.open.length != _opened) {
      _opened = study.open.length;
      _pinEnd = false;
      _anchor = false;
    }
    if (_learnerLines != _asked) {
      _asked = _learnerLines;
      _retried = null;
      // A finished reply may bring the learner's own line with it.
      if (_streamed == 0) _pinEnd = false;
    }
    // Asked under a reply that is still coming: show what was asked.
    final waiting = study.turns.queued.length;
    if (waiting > _waiting) {
      _below = true;
      _follow = true;
      _up = false;
      _retried = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _touching == 0) _toEnd();
      });
    }
    _waiting = waiting;
    // A question just asked of the learner is read from its start, whatever
    // was being followed before it.
    final lost = study.lost?.msgId;
    if (lost != _lostShown) {
      _lostShown = lost;
      if (lost != null) _pinEnd = false;
    }
    _keepPlace();
    final signature = _signature;
    if (signature == _seen) return;
    final opening = _seen == null;
    final turned = !opening && !_seen!.startsWith('${study.id}/');
    _seen = signature;
    if (turned) {
      _follow = true;
      _pinEnd = false;
    }
    // Someone reading back while the reply came in stays where they are.
    _anchor = _streamed == 0 || _follow;
    _target = opening ? here ?? newest : newest;
    final retried = _retried;
    if (retried != null) {
      final stored = retried.msgId;
      _target = stored != null && _keys.containsKey('message:$stored')
          ? 'message:$stored'
          : 'turn:${retried.id}';
      _anchor = true;
      _pinEnd = false;
    }
    if (!opening && _away.value.$1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _away.value.$1) _away.value = (true, true);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
  }

  /// Earlier messages came in above: what was being read stays put.
  void _keepPlace() {
    final first = study.thread.firstOrNull?.msgId;
    final was = _first;
    _first = first;
    if (was == null || first == was || !_scroll.hasClients) return;
    if (!study.thread.any((m) => m.msgId == was)) return;
    _seen = _signature;
    final from = _scroll.position.maxScrollExtent;
    final at = _scroll.offset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(at + _scroll.position.maxScrollExtent - from);
    });
  }

  void _lift() {
    _touching--;
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
    WidgetsBinding.instance.scheduleFrame();
  }

  void _settle() {
    if (!mounted || !_scroll.hasClients || _touching > 0) return;
    if (_pinEnd && _follow) {
      _toEnd();
    } else if (_anchor) {
      // A request that is not saved yet, such as one waiting at the reply
      // limit, is newer than every saved message.
      final held = study.turns.at(study.id, TurnPlace.thread);
      final box = held != null && !held.running && held.questionId == null
          ? _box('turn:${held.id}')
          : _box(_target);
      if (box == null) {
        _toEnd();
      } else {
        _scroll.position.ensureVisible(box);
      }
    }
    _measure();
  }

  void _measure() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final away = _scroll.position.extentAfter > 120;
    if (away != _away.value.$1) _away.value = (away, false);
    study.threadAt = (
      page: study.id,
      offset: _scroll.offset,
      following: _scroll.position.extentAfter < 24,
    );
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0) return false;
    if (n is UserScrollNotification) {
      _anchor = false;
      _retried = null;
      // Coming to rest after a scroll up is not a return to the end.
      if (n.direction != ScrollDirection.idle) {
        _up = n.direction == ScrollDirection.forward;
        _follow = false;
      }
    }
    // At the end again, even if only in passing: more words may arrive before
    // the scroll comes to rest.
    if (!_up && n.metrics.extentAfter < 24) _follow = true;
    if (n is ScrollUpdateNotification && n.metrics.pixels < 200 && !_anchor) {
      study.loadEarlier();
    }
    _measure();
    return false;
  }

  void _jumpToNewest() {
    _follow = true;
    _up = false;
    _anchor = false;
    _pinEnd = true;
    final motion = context.layout.motion(200);
    if (motion == Duration.zero) {
      _toEnd();
    } else {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: motion,
        curve: Curves.easeOut,
      );
    }
  }

  // ------------------------------------------------------------ rows

  /// The messages with the turns still on their way put where they will be
  /// stored.
  List<_Entry> _entries() {
    final messages = study.thread;
    final stored = {for (final m in messages) m.msgId};
    final live = <int, List<Turn>>{};
    for (final turn in study.turns.inThread) {
      // A dropped reply is stored as far as it came; its failure still shows.
      if (turn.failure == null &&
          (stored.contains(turn.msgId) ||
              stored.contains(turn.messages.firstOrNull?.msgId))) {
        continue;
      }
      var at = messages.length;
      final question = turn.questionId;
      if (question != null) {
        at = study.questionEnd(messages, question);
      } else {
        final last = messages.lastIndexWhere((m) => m.pageId == turn.pageId);
        if (last >= 0) at = last + 1;
      }
      (live[at] ??= []).add(turn);
    }
    return [
      for (var i = 0; i <= messages.length; i++) ...[
        for (final turn in live[i] ?? const <Turn>[])
          (pageId: turn.pageId, message: null, turn: turn),
        if (i < messages.length)
          (pageId: messages[i].pageId, message: messages[i], turn: null),
      ],
    ];
  }

  /// The message at [i] is a concept the learner picked: it arrives as the
  /// learner turn `<Concept>`, and no model was asked about it.
  bool _picked(int i) {
    final messages = study.thread;
    if (i < 0 || i + 1 >= messages.length) return false;
    final concept = messages[i + 1].askResult?.classification?.concept.title;
    return messages[i].role == MessageRole.learner &&
        messages[i].textMd == concept;
  }

  /// A model has answered, or is answering, the result at [i].
  bool _answerFirst(int i) {
    final messages = study.thread;
    final question = messages[i].askResult!.questionId;
    final answered = messages
        .skip(i + 1)
        .takeWhile((m) => m.role != MessageRole.learner)
        .any((m) => m.model != null);
    // A concept the learner picked is not free text (R23.10).
    return !_picked(i - 1) && (answered || study.turns.answering(question));
  }

  @override
  Widget build(BuildContext context) {
    final messages = study.thread;
    final entries = _entries();
    final rows = <Widget>[];
    final ids = <String>{};
    void add(String id, Widget child, {double gap = 16}) {
      ids.add(id);
      rows.add(
        KeyedSubtree(
          key: _keys.putIfAbsent(id, () => GlobalKey(debugLabel: id)),
          child: Padding(
            padding: EdgeInsets.only(top: rows.isEmpty ? 0 : gap),
            child: child,
          ),
        ),
      );
    }

    // Who spoke last, so that a run of teacher messages is named once.
    String? speaker;
    String? page;
    DateTime? day;
    String? newest;
    String? here;

    void divider(String pageId) {
      page = pageId;
      speaker = null;
      final id = 'page:$pageId:${rows.length}';
      add(id, _StepDivider(study: study, pageId: pageId), gap: 20);
      if (pageId == study.id) newest = here = id;
    }

    // Results held back to go under the model's answer (R23.10).
    final held = <(String, Widget)>[];
    void flush() {
      for (final (id, card) in held) {
        add(id, card, gap: 8);
      }
      held.clear();
    }

    final newestTeacher = messages.lastIndexWhere(
      (m) => m.role == MessageRole.teacher,
    );
    final pageMessages = study.pageThread;
    final asked = pageMessages.lastIndexWhere(
      (m) => m.role == MessageRole.learner,
    );
    // **Explain it differently** goes with the model's newest answer here.
    final answer = pageMessages.lastIndexWhere((m) => m.model != null);
    final again =
        answer > asked &&
            study.turns.reading &&
            !study.turns.busy &&
            study.turns.at(study.id, TurnPlace.thread) == null &&
            (study.lost == null || messages.last.msgId != study.lost!.msgId)
        ? pageMessages[answer].msgId
        : null;
    // A queued message is saved already; it waits for the model.
    final queued = <String, Turn>{};
    for (final turn in study.turns.queued) {
      final m = messages.lastWhere(
        (m) => m.role == MessageRole.learner && m.textMd == turn.asked,
        orElse: () => const ThreadMessage(
          msgId: '',
          at: '',
          pageId: '',
          role: MessageRole.learner,
          source: MessageSource.learner,
          textMd: '',
          stopped: false,
        ),
      );
      queued[m.msgId] = turn;
    }

    var index = -1;
    Turn? streaming;
    var streamingLast = false;
    for (final (n, entry) in entries.indexed) {
      final m = entry.message;
      if (m != null) index++;
      final at = m == null ? null : DateTime.tryParse(m.at)?.toLocal();
      if (at != null) {
        final date = DateTime(at.year, at.month, at.day);
        if (date != day) {
          day = date;
          speaker = null;
          add('day:${date.toIso8601String()}', _DayDivider(date), gap: 20);
        }
      }
      if (m?.role == MessageRole.learner) flush();
      if (entry.pageId != page && entry.pageId.isNotEmpty) {
        divider(entry.pageId);
      }
      final turn = entry.turn;
      if (turn != null) {
        final id = 'turn:${turn.id}';
        final gap = speaker == 'teacher' ? 4.0 : 16.0;
        add(
          id,
          LiveTurn(study: study, turn: turn),
          gap: gap,
        );
        speaker = 'teacher';
        newest ??= id;
        if (turn.running) {
          streaming = turn;
          streamingLast = n == entries.length - 1;
        }
        continue;
      }
      if (m!.role == MessageRole.learner) {
        final id = 'message:${m.msgId}';
        speaker = 'learner';
        newest = id;
        final retry = m.retryQuestionId;
        add(id, _Bubble(study: study, message: m, queued: queued[m.msgId]));
        final slot = study.turns.at(m.pageId, TurnPlace.thread);
        if (retry != null &&
            !_picked(index) &&
            study.turns.reading &&
            !study.turns.answering(retry) &&
            !study.saving.contains(m.textMd) &&
            slot?.questionId != retry) {
          // It keeps its place while a reply runs, so the text does not move
          // under someone reading back.
          add(
            'retry:${m.msgId}',
            Align(
              alignment: Alignment.centerRight,
              child: AppButton(
                'Try again',
                onPressed: study.turns.busy || slot != null
                    ? null
                    : () {
                        _follow = true;
                        study.turns.answerAgain(m.pageId, retry, m.textMd);
                        _retried = study.turns.at(m.pageId, TurnPlace.thread);
                      },
              ),
            ),
            gap: 4,
          );
        }
        continue;
      }
      final result = m.askResult;
      if (result != null && m.planUpdated == null && _answerFirst(index)) {
        // A no-match is not shown beside an answer.
        if (resultLine(result) != null) {
          held.add((
            'message:${m.msgId}',
            _TeacherMessage(
              study: study,
              message: m,
              named: false,
              actions: false,
            ),
          ));
        }
        continue;
      }
      final source = messageSource(m);
      final id = 'message:${m.msgId}';
      // What was tapped to get this reply, said before it (UX §7.10.1).
      if (study.knowledge.chosen[(m.pageId, m.textMd)] case final said?) {
        add('chip:${m.msgId}', LearnerBubble(said));
        speaker = 'learner';
      }
      // Each reply of a model is a turn of its own, such as a welcome after an
      // answer, and is named.
      final named = m.model != null || speaker != 'teacher:$source';
      add(
        id,
        _TeacherMessage(
          study: study,
          message: m,
          named: named,
          actions: index == newestTeacher || m.msgId == again,
          again: m.msgId == again,
        ),
        gap: !named && (speaker?.startsWith('teacher') ?? false) ? 4 : 16,
      );
      speaker = 'teacher:$source';
      if (m.cards.any((c) => c is Card_LostMe)) newest = id;
      if (m.model != null) flush();
      if (study.turns.afterMiss.contains(m.msgId)) {
        add(
          'miss:${m.msgId}',
          const _Said(source: fromCourse, textMd: answerKeyLine),
          gap: 4,
        );
      }
    }
    flush();
    // A step with nothing said shows its divider.
    if (page != study.id) divider(study.id);
    _keys.removeWhere((id, _) => !ids.contains(id));

    if (messages.isEmpty && entries.isEmpty) {
      add('empty', _Empty(study: study), gap: 24);
    }
    // Said before anything is sent; the link stays in Settings after that.
    if (!messages.any((m) => m.role == MessageRole.learner)) {
      add('privacy', _Privacy(study: study), gap: 16);
    }

    // In this order: a reply that has just finished is still counted as
    // streamed when the newest is placed, so its end stays in view.
    _showNewest(newest, here);
    _followStream(streaming, last: streamingLast);

    final narrow = context.layout.size.width < 360;
    final side = narrow ? 12.0 : 16.0;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Conversation log',
      child: Stack(
        children: [
          Positioned.fill(
            child: Listener(
              onPointerDown: (_) => _touching++,
              onPointerUp: (_) => _lift(),
              onPointerCancel: (_) => _lift(),
              child: NotificationListener<ScrollMetricsNotification>(
                // The panel or its words changed size.
                onNotification: (n) {
                  if (n.depth == 0) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _settle(),
                    );
                  }
                  return false;
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    // The end of the thread stays clear of the jump button.
                    padding: EdgeInsets.fromLTRB(side, 12, side, 56),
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
            ),
          ),
          Positioned(
            right: 4,
            bottom: 4,
            child: ValueListenableBuilder(
              valueListenable: _away,
              builder: (context, away, _) => away.$1
                  ? JumpButton(dot: away.$2, onTap: _jumpToNewest)
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}

class JumpButton extends StatelessWidget {
  const JumpButton({super.key, required this.dot, required this.onTap});
  final bool dot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tappable(
      onTap: onTap,
      label: 'Jump to newest',
      tooltip: 'Jump to newest',
      radius: 24,
      alignment: Alignment.center,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: c.surface,
              shape: BoxShape.circle,
              border: Border.all(color: c.ruleStrong),
            ),
            child: Icon(Icons.arrow_downward, size: 20, color: c.ink2),
          ),
          if (dot)
            Positioned(
              top: 0,
              right: 0,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StepDivider extends StatelessWidget {
  const _StepDivider({required this.study, required this.pageId});
  final StudyController study;
  final String pageId;

  String? get _label {
    for (var i = 0; i < study.items.length; i++) {
      if (itemId(study.items[i]) != pageId) continue;
      final current = pageId == study.id;
      switch (study.items[i]) {
        case TimelineItem_Step(:final field0):
          return current
              ? 'Step ${field0.number} · here'
              : 'Step ${field0.number} · ${field0.title}';
        case TimelineItem_Stop(:final field0):
          final after = 'Review after step ${field0.afterStepNumber}';
          final name = field0.place == StopPlace.start
              ? 'Review before step 1'
              : after;
          return current ? '$name · here' : name;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final label = _label;
    if (label == null) return const Rule();
    final current = pageId == study.id;
    return ThreadDivider(
      label,
      current: current,
      onTap: current ? null : () => study.goToId(pageId),
    );
  }
}

/// A rule with the step or the page the words below it were said on.
class ThreadDivider extends StatelessWidget {
  const ThreadDivider(
    this.label, {
    super.key,
    this.current = false,
    required this.onTap,
  });

  final String label;
  final bool current;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: context.text.small.copyWith(color: current ? c.ink2 : c.ink3),
    );
    return Semantics(
      header: true,
      headingLevel: 2,
      child: Row(
        children: [
          const Expanded(child: Rule()),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.min(260, context.layout.size.width - 96),
            ),
            child: Tappable(
              onTap: onTap,
              minHeight: 32,
              alignment: Alignment.center,
              child: text,
            ),
          ),
          const SizedBox(width: 8),
          const Expanded(child: Rule()),
        ],
      ),
    );
  }
}

class _DayDivider extends StatelessWidget {
  const _DayDivider(this.date);
  final DateTime date;

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String get _label {
    final now = clock.now();
    final today = DateTime(now.year, now.month, now.day);
    final ago = today.difference(date).inDays;
    if (ago == 0) return 'Today';
    if (ago == 1) return 'Yesterday';
    return '${_days[date.weekday - 1]} ${date.day} ${_months[date.month - 1]}';
  }

  @override
  Widget build(BuildContext context) =>
      Text(_label, textAlign: TextAlign.center, style: context.text.small);
}

/// The learner's words: a bubble at the trailing side.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.study, required this.message, this.queued});
  final StudyController study;
  final ThreadMessage message;
  final Turn? queued;

  @override
  Widget build(BuildContext context) {
    final waiting = queued;
    final bubble = LearnerBubble(
      message.textMd,
      faded: waiting != null,
      above: message.about == null ? null : AboutLine(message.about!),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'You',
      child: waiting == null
          ? bubble
          : Row(
              children: [
                Expanded(child: bubble),
                AppIconButton(
                  Icons.close,
                  label: 'Withdraw queued message',
                  onPressed: () => study.turns.withdraw(waiting),
                ),
              ],
            ),
    );
  }
}

/// "About: softmax demo · temperature 0.5", over the learner's words.
class AboutLine extends StatelessWidget {
  const AboutLine(this.about, {super.key});
  final String about;

  @override
  Widget build(BuildContext context) => Text(
    'About: ${plainLabel(context, about)}',
    style: context.text.small.copyWith(color: context.colors.ink2),
  );
}

class LearnerBubble extends StatelessWidget {
  const LearnerBubble(this.text, {super.key, this.faded = false, this.above});
  final String text;
  final bool faded;

  /// What the words are about, over them.
  final Widget? above;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: LayoutBuilder(
      builder: (context, room) => Opacity(
        opacity: faded ? .6 : 1,
        child: Container(
          constraints: BoxConstraints(maxWidth: room.maxWidth * .82),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: context.colors.markTint,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomLeft: Radius.circular(16),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: _under(
            above,
            Text.rich(
              inlineSpan(context, text, voiceStyle(context)),
              semanticsLabel: faded
                  ? 'Queued: ${spokenLabel(context, text)}'
                  : null,
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _under(Widget? above, Widget words) => above == null
    ? words
    : Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [above, const SizedBox(height: 4), words],
      );

/// The name row over a run of the teacher's messages.
class TeacherName extends StatelessWidget {
  const TeacherName(this.source, {super.key, this.onTap});
  final String? source;

  /// Opens **What is sent?**, on a reply that read pages or notes.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        const TeacherMark(),
        const SizedBox(width: 8),
        Flexible(
          child: Text.rich(
            TextSpan(
              text: 'Teacher',
              style: context.text.small.copyWith(color: context.colors.ink2),
              children: [
                if (source != null)
                  TextSpan(text: ' · $source', style: context.text.small),
              ],
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: onTap == null ? row : Tappable(onTap: onTap, child: row),
    );
  }
}

/// A line of the teacher's that is not a stored message.
class _Said extends StatelessWidget {
  const _Said({required this.source, required this.textMd});
  final String source;
  final String textMd;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: 'Teacher, $source',
    child: MarkdownView(textMd, style: voiceStyle(context)),
  );
}

class _TeacherMessage extends StatefulWidget {
  const _TeacherMessage({
    required this.study,
    required this.message,
    required this.named,
    required this.actions,
    this.again = false,
  });

  final StudyController study;
  final ThreadMessage message;
  final bool named;

  /// Its actions show without being asked for.
  final bool actions;
  final bool again;

  @override
  State<_TeacherMessage> createState() => _TeacherMessageState();
}

class _TeacherMessageState extends State<_TeacherMessage> {
  bool _hover = false;
  bool _held = false;

  @override
  Widget build(BuildContext context) {
    final study = widget.study;
    final m = widget.message;
    // A card that says it all stands without the stored sentence.
    final said =
        m.textMd.isNotEmpty &&
        !m.cards.any((c) => c is Card_Result || c is Card_LostMe);
    final show = widget.actions || _hover || _held;
    // The newest message is announced once, when it is whole.
    final news =
        m.msgId == study.thread.lastOrNull?.msgId && m.pageId == study.id;
    final body = Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: news,
      label: 'Teacher, ${messageSource(m)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.named)
            TeacherName(
              messageSource(m),
              onTap: m.model?.readPages ?? false
                  ? () => showWhatIsSent(context, study: widget.study)
                  : null,
            ),
          if (said)
            MarkdownView(
              m.stopped ? dropOpenMarks(m.textMd) : m.textMd,
              style: voiceStyle(context),
            ),
          for (final (i, card) in m.cards.indexed)
            Padding(
              padding: EdgeInsets.only(top: i > 0 || said ? 8 : 0),
              child: CardView(
                key: ValueKey('card:${m.msgId}:$i'),
                study: study,
                message: m,
                card: card,
              ),
            ),
          if (m.whyConceptId case final concept?)
            Align(
              alignment: Alignment.centerLeft,
              child: LinkText(
                'Why this?',
                onTap: () => showWhyThis(context, study.seriesId, concept),
              ),
            ),
          if (m.stopped) Text('stopped', style: context.text.small),
          if (show && (said || widget.again || m.model != null))
            ReplyActions(
              study: study,
              message: m,
              copy: said,
              again: widget.again,
              onAgain: study.reexplain,
            ),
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

class ReplyActions extends StatelessWidget {
  const ReplyActions({
    super.key,
    required this.study,
    required this.message,
    required this.copy,
    this.again = false,
    this.onAgain,
  });

  final TeacherHost study;
  final ThreadMessage message;
  final bool copy;
  final bool again;
  final VoidCallback? onAgain;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final model = message.model;
    // A 32 glyph button on a 48 target.
    Widget icon(IconData data, String label, VoidCallback onTap) => Tappable(
      onTap: onTap,
      label: label,
      tooltip: label,
      radius: 24,
      minWidth: 40,
      minHeight: 48,
      alignment: Alignment.center,
      child: Icon(data, size: 18, color: c.ink3),
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (copy)
          icon(
            Icons.copy_outlined,
            'Copy',
            () => Clipboard.setData(
              ClipboardData(text: copyText(context, message.textMd)),
            ),
          ),
        if (copy && study.app.services.speech.canSpeak)
          SpeakerButton(study: study, textMd: message.textMd),
        if (again)
          Tappable(
            onTap: onAgain,
            radius: 24,
            alignment: Alignment.center,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.refresh, size: 18, color: c.ink3),
                  const SizedBox(width: 6),
                  Flexible(child: Text(explainLine, style: context.text.small)),
                ],
              ),
            ),
          ),
        if (model != null)
          icon(
            Icons.more_horiz,
            'Details',
            () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                scrollable: true,
                content: Text(
                  '${sourceTag(model.model, model.host)}\n${usageLine(model)}',
                  style: context.text.label,
                ),
                actions: [
                  AppButton('Close', onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Nothing has been said in this lesson yet.
class _Empty extends StatelessWidget {
  const _Empty({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) {
    final style = context.text.small.copyWith(color: context.colors.ink2);
    return Column(
      children: [
        const TeacherMark(size: 40),
        const SizedBox(height: 12),
        Text(
          'Ask me about this page.',
          textAlign: TextAlign.center,
          style: weighted(
            context.text.button.copyWith(fontSize: 17),
            FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          study.turns.reading
              ? "I'll answer from the page you're on."
              : 'Without a model I match your words to course ideas.',
          textAlign: TextAlign.center,
          style: style,
        ),
        if (!study.turns.modelActive)
          LinkText(
            'Set up a model',
            onTap: () => study.app.push(Screen.settings),
          ),
      ],
    );
  }
}

class _Privacy extends StatelessWidget {
  const _Privacy({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) {
    final turns = study.turns;
    final profile = turns.profile;
    final model = turns.reading && profile != null;
    // Null for an address the rules refuse, which is then never sent to.
    final line = model ? privacyLine(study.studio, profile) : courseOnlyPrivacy;
    return Column(
      children: [
        if (line != null)
          Text(line, textAlign: TextAlign.center, style: context.text.small),
        if (model)
          LinkText(
            'What is sent?',
            onTap: () => showWhatIsSent(context, study: study),
          ),
      ],
    );
  }
}
