import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import 'dock_state.dart';
import 'lost_me.dart';
import 'reply_dock.dart';
import 'reply_field.dart';
import 'thread_view.dart';
import 'turn_view.dart';
import 'turns.dart';

/// The page's conversation, rising from the dock (UX §6.1). Non-modal.
class ConversationDrawer extends StatefulWidget {
  const ConversationDrawer({
    super.key,
    required this.study,
    this.footer = false,
    this.side = false,
    this.tight = false,
    this.onWanted,
  });

  final StudyController study;

  /// The dock has no reply field here, so the drawer carries it.
  final bool footer;

  /// A trailing side sheet on short windows, with the quick replies too.
  final bool side;

  /// The keyboard is up: as much thread as fits.
  final bool tight;

  /// How tall the drawer would show the newest exchange whole (UX §6.1).
  final ValueChanged<double>? onWanted;

  @override
  State<ConversationDrawer> createState() => _ConversationDrawerState();
}

class _ConversationDrawerState extends State<ConversationDrawer> {
  final _scroll = ScrollController();
  final _latest = GlobalKey();
  final _picker = GlobalKey();
  final _underPicker = GlobalKey();
  final _live = GlobalKey();
  final _column = GlobalKey();
  final _viewport = GlobalKey();
  int _shown = -1;
  int _asked = -1;
  int _streamed = 0;
  int _opened = 0;
  double _wanted = 0;
  double _drag = 0;

  /// Follows the reply until the learner scrolls up.
  bool _follow = true;

  /// Fingers on the conversation. A jump would end their drag, so the view
  /// keeps still under them.
  int _touching = 0;
  bool _up = false;

  /// A reply has streamed into this exchange: its end stays in view.
  bool _pinEnd = false;

  /// The newest exchange is held at the top while the drawer settles to its
  /// height, until the learner scrolls.
  bool _anchor = false;

  StudyController get study => widget.study;

  LostState? _lostShown;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool get _sideReplies {
    final replies = dockModel(study).replies;
    return replies.contains(DockReplyKind.lostMe) ||
        replies.contains(DockReplyKind.notNow);
  }

  void _toEnd() {
    if (_scroll.hasClients) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
  }

  /// Keeps the end of a streaming reply in view.
  void _followStream(Turn? live, {required bool last}) {
    final length = live == null || !live.running ? 0 : live.text.length + 1;
    if (length == _streamed) return;
    final started = _streamed == 0;
    if (started) {
      _follow = true;
      _up = false;
    }
    _streamed = length;
    if (length == 0 || !_follow) return;
    _pinEnd = last;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_follow || _touching > 0) return;
      final box = _live.currentContext?.findRenderObject();
      // A reply to an earlier question streams above the later ones.
      if (last || box == null) {
        _toEnd();
      } else {
        _scroll.position.ensureVisible(box, alignment: 1);
      }
    });
  }

  /// A new exchange is read from its top; one whose reply was followed keeps
  /// its end, so finishing or stopping never jumps back to the question.
  void _showNewest() {
    // Opening a result is reading it, not following the reply.
    if (study.open.length != _opened) {
      _opened = study.open.length;
      _pinEnd = false;
      _anchor = false;
    }
    final asked = study.thread
        .where((m) => m.role == MessageRole.learner)
        .length;
    if (asked != _asked) {
      _asked = asked;
      // A finished reply may bring the learner's own line with it.
      if (_streamed == 0) _pinEnd = false;
    }
    // A question just asked of the learner is read from its start, whatever
    // was being followed before it.
    if (!identical(study.lost, _lostShown)) {
      _lostShown = study.lost;
      _pinEnd = false;
      _shown = -1;
    }
    final count = study.thread.length + (study.lost == null ? 0 : 1);
    if (count == _shown) return;
    _shown = count;
    // Someone reading back while the reply came in stays where they are.
    _anchor = _streamed == 0 || _follow;
    WidgetsBinding.instance.addPostFrameCallback((_) => _settle());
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
      final held = study.turns.at(study.id, TurnPlace.drawer);
      final latest = held != null && !held.running && held.questionId == null
          ? _live.currentContext?.findRenderObject()
          : _exchange;
      if (latest == null || !latest.attached) {
        _toEnd();
      } else {
        _scroll.position.ensureVisible(latest);
      }
    }
  }

  /// Where the newest exchange begins: what came after the picker, else the
  /// picker, else the last thing the learner said.
  RenderObject? get _exchange =>
      (study.lost == null
              ? _latest.currentContext
              : _underPicker.currentContext ?? _picker.currentContext)
          ?.findRenderObject();

  /// Reports the height that shows the newest exchange whole.
  void _measure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.onWanted == null) return;
      final all = context.findRenderObject() as RenderBox?;
      final view = _viewport.currentContext?.findRenderObject() as RenderBox?;
      final column = _column.currentContext?.findRenderObject() as RenderBox?;
      if (all == null || view == null || column == null) return;
      final latest = _exchange as RenderBox?;
      final top = latest == null || !latest.attached
          ? 0.0
          : latest.localToGlobal(Offset.zero, ancestor: column).dy;
      final wanted =
          all.size.height - view.size.height + column.size.height - top + 28;
      if ((wanted - _wanted).abs() < 1) return;
      _wanted = wanted;
      widget.onWanted!(wanted);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _endDrag() {
    final down = _drag > 40;
    final up = _drag < -40;
    _drag = 0;
    if (up) study.setDrawerFull(true);
    if (down) {
      study.drawerFull ? study.setDrawerFull(false) : study.closeAsk();
    }
  }

  @override
  Widget build(BuildContext context) {
    _showNewest();
    _measure();
    final c = context.colors;
    final layout = context.layout;
    final lost = study.lost;
    final state = study.askState;
    final turns = study.turns;
    final live = turns.at(study.id, TurnPlace.drawer);
    final thread = study.thread;
    final split = lost == null
        ? thread.length
        : math.min(lost.at, thread.length);
    final question = live?.questionId;
    final liveAt = question == null || lost != null
        ? thread.length
        : study.questionEnd(thread, question);
    _followStream(live, last: liveAt >= thread.length);
    final reply = live == null
        ? null
        : KeyedSubtree(
            key: _live,
            child: LiveTurn(study: study, turn: live),
          );
    // A side sheet under the keyboard gives the thread everything but the
    // field, which carries ✕ meanwhile.
    final slim = widget.side && widget.tight;
    final close = AppIconButton(
      Icons.close,
      label: 'Close conversation',
      shortcut: 'Esc',
      onPressed: study.closeAsk,
    );
    final header = Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                'Step ${study.anchorStep.number} · conversation',
                style: context.text.button,
              ),
            ),
          ),
          if (!widget.side)
            AppIconButton(
              study.drawerFull ? Icons.expand_more : Icons.expand_less,
              label: study.drawerFull
                  ? 'Shrink conversation'
                  : 'Expand conversation',
              shortcut: 'Shift+Esc',
              onPressed: () => study.setDrawerFull(!study.drawerFull),
            ),
          close,
        ],
      ),
    );
    final pin =
        lost == null &&
        state.pinLabel.isNotEmpty &&
        (study.thread.isEmpty || state.draft.isNotEmpty);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Conversation',
      child: Material(
        color: c.surface,
        shape: widget.side
            ? Border(left: BorderSide(color: c.rule))
            : RoundedRectangleBorder(
                side: BorderSide(color: c.ruleStrong),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(12),
                ),
              ),
        clipBehavior: Clip.antiAlias,
        child: FocusTraversalGroup(
          child: SafeArea(
            // A side sheet reaches the screen's edges.
            left: false,
            top: widget.side,
            right: widget.side,
            bottom: widget.side,
            child: Column(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onVerticalDragUpdate: widget.side
                      ? null
                      : (d) => _drag += d.delta.dy,
                  onVerticalDragEnd: widget.side ? null : (_) => _endDrag(),
                  child: Column(
                    children: [
                      if (!layout.pointer && !widget.side)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Container(
                            width: 32,
                            height: 4,
                            color: c.ruleStrong,
                          ),
                        ),
                      Visibility(visible: !slim, child: header),
                    ],
                  ),
                ),
                Visibility(visible: !slim, child: const Rule()),
                Expanded(
                  key: _viewport,
                  child: Listener(
                    onPointerDown: (_) => _touching++,
                    onPointerUp: (_) => _lift(),
                    onPointerCancel: (_) => _lift(),
                    child: NotificationListener<ScrollMetricsNotification>(
                      // The drawer or its words changed size.
                      onNotification: (n) {
                        _measure();
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _settle(),
                        );
                        return false;
                      },
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          if (n is UserScrollNotification) {
                            _anchor = false;
                            // Coming to rest after a scroll up is not a
                            // return to the end.
                            if (n.direction != ScrollDirection.idle) {
                              _up = n.direction == ScrollDirection.forward;
                              _follow = false;
                            }
                          }
                          // At the end again, even if only in passing: more
                          // words may arrive before the scroll comes to rest.
                          if (!_up && n.metrics.extentAfter < 24) {
                            _follow = true;
                          }
                          return false;
                        },
                        child: SingleChildScrollView(
                          controller: _scroll,
                          padding: EdgeInsets.all(slim ? 8 : 16),
                          child: Column(
                            key: _column,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (study.thread.isEmpty &&
                                  lost == null &&
                                  live == null)
                                Text(
                                  'Nothing said on this step yet.',
                                  style: context.text.label.copyWith(
                                    color: c.ink3,
                                  ),
                                ),
                              ThreadView(
                                study: study,
                                messages: thread.sublist(0, split),
                                latestKey: _latest,
                                offers: lost == null,
                                live: lost == null ? reply : null,
                                liveAt: liveAt,
                              ),
                              if (lost != null) ...[
                                const SizedBox(height: 16),
                                LostMePicker(
                                  key: _picker,
                                  study: study,
                                  state: lost,
                                ),
                                // Anything asked of the teacher since goes below.
                                if (thread.length > split) ...[
                                  const SizedBox(height: 16),
                                  ThreadView(
                                    key: _underPicker,
                                    study: study,
                                    messages: thread.sublist(split),
                                    offers: true,
                                  ),
                                ],
                                if (reply != null) ...[
                                  const SizedBox(height: 16),
                                  reply,
                                ],
                              ],
                              if (pin && !widget.tight) ...[
                                const SizedBox(height: 16),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: _Pin(state),
                                ),
                              ],
                              // Said before anything is sent; the link stays in
                              // Settings after that.
                              if (lost == null &&
                                  !study.thread.any(
                                    (m) => m.role == MessageRole.learner,
                                  ) &&
                                  !widget.tight)
                                _Privacy(study: study),
                              // Short windows have no dock prompt; these replies
                              // live here.
                              if (widget.side && lost == null && _sideReplies)
                                Padding(
                                  padding: const EdgeInsets.only(top: 16),
                                  child: DockPrompt(
                                    study: study,
                                    model: dockModel(study),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.footer)
                  Padding(
                    key: const ValueKey('drawer field'),
                    padding: EdgeInsets.all(slim ? 4 : 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: ReplyField(
                            study: study,
                            maxLines: slim
                                ? 1
                                : widget.side || widget.tight
                                ? 2
                                : 5,
                          ),
                        ),
                        if (slim) close,
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin(this.state);
  final AskState state;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      border: Border.all(color: context.colors.mark),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      '◈ ${state.pinLabel}'
      '${state.mediaTimeS == null ? '' : ' · ${timecode(state.mediaTimeS!)}'}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: context.text.small.copyWith(color: context.colors.mark),
    ),
  );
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        if (line != null) Text(line, style: context.text.small),
        if (model)
          LinkText(
            'What is sent?',
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                scrollable: true,
                content: Text(whatIsSent, style: context.text.body),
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
