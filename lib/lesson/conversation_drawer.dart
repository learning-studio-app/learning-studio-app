import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import 'ask_text.dart';
import 'dock_state.dart';
import 'lost_me.dart';
import 'reply_dock.dart';
import 'reply_field.dart';
import 'thread_view.dart';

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
  double _drag = 0;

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
    final tutor = AppScope.of(context).apiKey != null;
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
          if (layout.pointer && !widget.side)
            AppIconButton(
              study.drawerFull ? Icons.expand_more : Icons.expand_less,
              label: study.drawerFull
                  ? 'Shrink conversation'
                  : 'Expand conversation',
              shortcut: 'Shift+Esc',
              onPressed: () => study.setDrawerFull(!study.drawerFull),
            ),
          AppIconButton(
            Icons.close,
            label: 'Close conversation',
            shortcut: 'Esc',
            onPressed: study.closeAsk,
          ),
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
                    header,
                  ],
                ),
              ),
              const Rule(),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (study.thread.isEmpty && lost == null)
                        Text(
                          'Nothing said on this step yet.',
                          style: context.text.label.copyWith(color: c.ink3),
                        ),
                      ThreadView(
                        study: study,
                        messages: study.thread,
                        latestKey: _latest,
                      ),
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
                          (study.thread.isEmpty || tutor) &&
                          !widget.tight)
                        _Privacy(tutor: tutor),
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
              if (widget.footer)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: ReplyField(
                    study: study,
                    maxLines: widget.side || widget.tight ? 2 : 5,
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
  const _Privacy({required this.tutor});
  final bool tutor;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      Text(
        tutor
            ? "Checked on this device, then sent to Claude with this step's "
                  'context.'
            : 'Checked on this device. Nothing is sent.',
        style: context.text.small,
      ),
      if (tutor)
        LinkText(
          'What is sent?',
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              content: Text(tutorDisclosure, style: context.text.body),
              actions: [
                AppButton('Close', onPressed: () => Navigator.pop(context)),
              ],
            ),
          ),
        ),
    ],
  );
}
