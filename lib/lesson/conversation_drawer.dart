import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../settings/providers.dart';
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
  });

  final StudyController study;

  /// The dock has no reply field here, so the drawer carries it.
  final bool footer;

  /// A trailing side sheet on short windows, with the quick replies too.
  final bool side;

  /// The keyboard is up: as much thread as fits.
  final bool tight;

  @override
  State<ConversationDrawer> createState() => _ConversationDrawerState();
}

class _ConversationDrawerState extends State<ConversationDrawer> {
  final _scroll = ScrollController();
  final _latest = GlobalKey();
  final _picker = GlobalKey();
  int _shown = -1;
  int _streamed = 0;
  double _drag = 0;

  /// Follows a streaming reply until the learner scrolls up.
  bool _follow = true;

  StudyController get study => widget.study;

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

  /// Keeps the end of a streaming reply in view.
  void _followStream(Turn? live) {
    final length = live == null || !live.running ? 0 : live.text.length + 1;
    if (length == _streamed) return;
    if (_streamed == 0) _follow = true;
    _streamed = length;
    if (length <= 1 || !_follow) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  void _showNewest() {
    final count = study.thread.length + (study.lost == null ? 0 : 1);
    if (count == _shown) return;
    _shown = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      // The picker is read from its question; a thread from its last exchange.
      final latest = study.lost == null
          ? _latest.currentContext
          : _picker.currentContext;
      if (latest == null) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      } else {
        _scroll.position.ensureVisible(latest.findRenderObject()!);
      }
    });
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
    final c = context.colors;
    final layout = context.layout;
    final lost = study.lost;
    final state = study.askState;
    final turns = study.turns;
    final live = turns.at(study.id, TurnPlace.drawer);
    _followStream(live);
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
                child: NotificationListener<UserScrollNotification>(
                  onNotification: (n) {
                    _follow = n.metrics.extentAfter < 24;
                    return false;
                  },
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: EdgeInsets.all(slim ? 8 : 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (study.thread.isEmpty &&
                            lost == null &&
                            live == null)
                          Text(
                            'Nothing said on this step yet.',
                            style: context.text.label.copyWith(color: c.ink3),
                          ),
                        ThreadView(
                          study: study,
                          messages: study.thread,
                          latestKey: _latest,
                          offers: lost == null,
                        ),
                        if (live != null) ...[
                          const SizedBox(height: 16),
                          LiveTurn(study: study, turn: live),
                        ],
                        if (lost != null) ...[
                          const SizedBox(height: 16),
                          LostMePicker(key: _picker, study: study, state: lost),
                        ],
                        if (pin && !widget.tight) ...[
                          const SizedBox(height: 16),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: _Pin(state),
                          ),
                        ],
                        if (lost == null &&
                            (study.thread.isEmpty || turns.reading) &&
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
