/// The teacher's actions on a passage, shared by the page, the Text view and
/// the reader's foot.
library;

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../lesson/ask_bar.dart';
import '../lesson/teacher_panel.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import 'menu.dart';
import 'paper_chat.dart';
import 'paper_controller.dart';
import 'panel_place.dart';

/// The **⋯** of a passage. What only a model can do is there, but off.
List<MenuEntry> moreEntries(PaperChat chat, void Function(PaperFocus) run) => [
  for (final (label, focus) in const [
    ('Derive it', PaperFocus.deriveMath),
    ('Quiz me', PaperFocus.quizSection),
    ('What does this assume?', PaperFocus.hiddenAssumptions),
    ('What do I need first?', PaperFocus.checkPrereqs),
    ('Compare with related work', PaperFocus.compareRelated),
  ])
    (
      label,
      chat.hasModel || focus == PaperFocus.checkPrereqs
          ? () => run(focus)
          : null,
    ),
];

/// Why some of the actions are off.
class NeedsModel extends StatelessWidget {
  const NeedsModel({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Explaining needs a model. ', style: context.text.small),
        LinkText(
          'Set up a model',
          onTap: () => AppScope.of(context).push(Screen.settings),
        ),
      ],
    ),
  );
}

/// The way back to a closed panel where there is no **Ask** bar: over the
/// page, at its trailing corner.
class TeacherPill extends StatelessWidget {
  const TeacherPill({super.key, required this.paper});
  final PaperController paper;

  @override
  Widget build(BuildContext context) {
    if (paperPanelPlace(context.layout) == PanelPlace.bottom) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: Listenable.merge([paper.chat, paper.app]),
      builder: (context, _) {
        final chat = paper.chat;
        if (chat.open) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (chat.app.services.speech.canSpeak)
                  Flexible(child: VoicePill(study: chat)),
                const SizedBox(width: 8),
                Material(
                  color: context.colors.surface,
                  elevation: 3,
                  shape: const CircleBorder(),
                  child: TeacherButton(study: chat),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
