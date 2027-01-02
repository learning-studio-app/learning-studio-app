import '../knowledge/topics_screen.dart';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../settings/providers.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_line.dart';
import '../widgets/teacher_mark.dart';
import 'message_box.dart';
import 'panel_thread.dart';
import 'dock_state.dart';
import 'reply_dock.dart';
import 'teacher_host.dart';
import 'transcript_page.dart';
import 'turn_text.dart';
import '../widgets/markdown/maths.dart';

const panelName = 'Conversation with your teacher';

/// Where the panel stands: beside the page, as a bottom sheet, or as the side
/// sheet of a short window.
enum PanelPlace { beside, bottom, side }

/// The one place for everything the learner and the teacher say (UX §6.1).
class TeacherPanel extends StatefulWidget {
  const TeacherPanel({super.key, required this.study, required this.place});
  final StudyController study;
  final PanelPlace place;

  @override
  State<TeacherPanel> createState() => _TeacherPanelState();
}

class _TeacherPanelState extends State<TeacherPanel> {
  StudyController get study => widget.study;

  @override
  void initState() {
    super.initState();
    study.unread = false;
  }

  @override
  Widget build(BuildContext context) {
    study.unread = false;
    final turns = study.turns;
    final profile = turns.profile;
    final model = turns.reading && profile != null;
    return PanelFrame(
      host: study,
      place: widget.place,
      full: study.panelFull,
      onFull: study.setPanelFull,
      onDismiss: study.closeAsk,
      onClose: study.collapsePanel,
      source: model ? sourceTag(profile.model, turns.hostClass) : fromCourse,
      // Enlarged text leaves room for one thing: who answers.
      shortSource: model && context.layout.largeText
          ? providerName(profile.kind)
          : null,
      menu: _PanelMenu(study: study),
      thread: PanelThread(study: study),
      chips: _Chips(study: study),
    );
  }
}

/// The teacher panel's surface, header, thread, chips and message box, around
/// a lesson or a paper (R29.12).
class PanelFrame extends StatefulWidget {
  const PanelFrame({
    super.key,
    required this.host,
    required this.place,
    required this.full,
    required this.onFull,
    required this.onDismiss,
    required this.onClose,
    required this.source,
    this.shortSource,
    required this.menu,
    required this.thread,
    required this.chips,
    this.attached,
  });

  final TeacherHost host;
  final PanelPlace place;

  /// The bottom sheet takes the whole window.
  final bool full;
  final ValueChanged<bool> onFull;

  /// The sheet was dragged down from half.
  final VoidCallback onDismiss;
  final VoidCallback onClose;

  /// Who answers, and what is left of it where that would be cut.
  final String source;
  final String? shortSource;
  final Widget menu;
  final Widget thread;
  final Widget chips;

  /// In the message box, above its words.
  final Widget? attached;

  @override
  State<PanelFrame> createState() => _PanelFrameState();
}

class _PanelFrameState extends State<PanelFrame> {
  double _drag = 0;

  bool get _bottom => widget.place == PanelPlace.bottom;

  void _endDrag() {
    final down = _drag > 40;
    final up = _drag < -40;
    _drag = 0;
    if (up) widget.onFull(true);
    if (down) {
      widget.full ? widget.onFull(false) : widget.onDismiss();
    }
  }

  Widget get _close => AppIconButton(
    widget.place == PanelPlace.beside
        ? Icons.keyboard_double_arrow_right
        : Icons.close,
    label: widget.place == PanelPlace.beside
        ? 'Collapse the teacher panel'
        : 'Close conversation',
    shortcut: 'Esc',
    onPressed: widget.onClose,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final beside = widget.place == PanelPlace.beside;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      role: SemanticsRole.complementary,
      label: panelName,
      customSemanticsActions: _bottom
          ? {
              const CustomSemanticsAction(label: 'Half'): () =>
                  widget.onFull(false),
              const CustomSemanticsAction(label: 'Full'): () =>
                  widget.onFull(true),
            }
          : null,
      child: Material(
        color: c.surface,
        elevation: _bottom ? 8 : 0,
        shadowColor: const Color(0x66000000),
        shape: _bottom
            ? const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
              )
            : Border(left: BorderSide(color: c.rule)),
        clipBehavior: Clip.antiAlias,
        child: FocusTraversalGroup(
          child: SafeArea(
            left: false,
            top: !_bottom,
            child: LayoutBuilder(
              builder: (context, room) {
                // Under the keyboard there is room for the words and the box.
                final slim = room.maxHeight < 260;
                // Enlarged text on a phone: the words come before the chrome.
                final tight =
                    context.layout.compact && context.layout.largeText;
                final header = Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_bottom)
                      SizedBox(
                        height: 20,
                        child: Center(
                          child: Container(
                            key: const ValueKey('sheet handle'),
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: c.ruleStrong,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    _Header(widget, close: _close),
                    const Rule(),
                  ],
                );
                return Column(
                  children: [
                    if (!slim)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onVerticalDragUpdate: _bottom
                            ? (d) => _drag += d.delta.dy
                            : null,
                        onVerticalDragEnd: _bottom ? (_) => _endDrag() : null,
                        child: header,
                      ),
                    Expanded(child: widget.thread),
                    // On the same column as the box and the thread.
                    if (!slim)
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 744),
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: tight ? 1.4 : double.infinity,
                            child: widget.chips,
                          ),
                        ),
                      ),
                    Padding(
                      padding: EdgeInsets.all(
                        slim
                            ? 4
                            : tight
                            ? 6
                            : 12,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: Row(
                            children: [
                              Expanded(
                                child: MessageBox(
                                  study: widget.host,
                                  attached: widget.attached,
                                  maxLines: slim
                                      ? 1
                                      : beside || _bottom
                                      ? 6
                                      : 2,
                                ),
                              ),
                              if (slim) _close,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// "llama3.2 · on this device"; where that would be cut, only the second
/// part, which says where the words go. Each reply names its model anyway.
class _Source extends StatelessWidget {
  const _Source(this.source, {this.short});
  final String source;

  /// What is left where the whole tag would be cut: who is answering.
  final String? short;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final style = context.text.small;
      final painter = TextPainter(
        text: TextSpan(text: source, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout(maxWidth: room.maxWidth);
      final cut = painter.didExceedMaxLines;
      painter.dispose();
      return Text(
        cut ? short ?? source.split(' · ').last : source,
        semanticsLabel: source,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    },
  );
}

class _Header extends StatelessWidget {
  const _Header(this.frame, {required this.close});
  final PanelFrame frame;
  final Widget close;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 4),
        child: Row(
          children: [
            const TeacherMark(size: 24),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                header: true,
                // One line, whatever the text size: the words below matter
                // more than their heading.
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.4,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text('Teacher', style: context.text.button),
                      const SizedBox(width: 8),
                      Flexible(
                        child: _Source(frame.source, short: frame.shortSource),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (frame.place == PanelPlace.bottom)
              AppIconButton(
                frame.full ? Icons.expand_more : Icons.expand_less,
                label: frame.full ? 'Half' : 'Full',
                shortcut: 'Shift+Esc',
                onPressed: () => frame.onFull(!frame.full),
              ),
            frame.menu,
            close,
          ],
        ),
      ),
    );
  }
}

class _PanelMenu extends StatelessWidget {
  const _PanelMenu({required this.study});
  final StudyController study;

  Future<void> _clear(BuildContext context) async {
    final app = study.app;
    final yes = await confirm(context, message: clearQuestion, action: 'Clear');
    if (!yes) return;
    final done = await app.mutate(
      () => app.studio.clearConversation(
        seriesId: study.seriesId,
        lectureId: study.lectureId,
      ),
      'The conversation could not be cleared.',
    );
    if (done) await study.forgetConversation();
  }

  @override
  Widget build(BuildContext context) => TooltipVisibility(
    visible: false,
    child: PopupMenuButton<void Function()>(
      tooltip: 'Conversation menu',
      icon: Icon(
        Icons.more_vert,
        color: context.colors.ink2,
        semanticLabel: 'Conversation menu',
      ),
      onSelected: (action) => action(),
      itemBuilder: (_) {
        PopupMenuItem<void Function()> item(
          String label,
          void Function() run,
        ) => PopupMenuItem(value: run, child: Text(label));
        return [
          item(
            'Lesson transcript',
            () => openTranscript(
              context,
              seriesId: study.seriesId,
              lectureId: study.lectureId,
              study: study,
            ),
          ),
          item("Clear this lesson's conversation", () => _clear(context)),
          item('Your topics', () => TopicsScreen.open(context, study.seriesId)),
          item('Teacher model', () => study.app.push(Screen.settings)),
          if (study.app.services.speech.canSpeak)
            item('Voice', () => study.app.push(Screen.settings)),
        ];
      },
    ),
  );
}

/// What the learner might say next: the page's quick replies, then what the
/// model offered, three at most.
class _Chips extends StatelessWidget {
  const _Chips({required this.study});
  final StudyController study;

  @override
  Widget build(BuildContext context) {
    final one = study.recapSuggestion?.oneCheck ?? false;
    final last = study.pageThread.lastOrNull;
    final suggested = last != null && last.role == MessageRole.teacher
        ? last.suggestions
        : const <String>[];
    final chips = <(String, VoidCallback)>[
      // **Not now** stays with the offer it declines, in the dock.
      for (final kind in dockModel(study).replies)
        if (kind != DockReplyKind.notNow)
          (kind.labelFor(one: one), () => runReply(context, study, kind)),
      for (final text in suggested) (text, () => study.sendText(text)),
      if (suggested.isEmpty && study.turns.reading)
        ('Give me an example', () => study.sendText('Give me an example')),
    ].take(3).toList();
    if (chips.isEmpty) return const SizedBox.shrink();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Suggestions',
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              for (final (i, (label, tap)) in chips.indexed)
                Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                  child: ReplyChip(label, onPressed: tap),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReplyChip extends StatelessWidget {
  const ReplyChip(this.label, {super.key, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final height = context.layout.pointer ? 32.0 : 40.0;
    return Tappable(
      onTap: onPressed,
      radius: 24,
      alignment: Alignment.center,
      child: Container(
        constraints: BoxConstraints(minHeight: height),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.ruleStrong),
          borderRadius: BorderRadius.circular(height / 2),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            plainLabel(context, label),
            style: context.text.label.copyWith(color: c.accent),
          ),
        ),
      ),
    );
  }
}
