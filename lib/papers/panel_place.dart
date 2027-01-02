import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../app/layout.dart';
import '../lesson/teacher_panel.dart';
import '../study/study_page.dart';
import 'paper_chat.dart';
import 'paper_controller.dart';
import 'paper_panel.dart' as panels;
import 'reader_page.dart' show ReaderFloats;

/// Builds the teacher panel for a paper, or null while it is closed: the
/// reader then has the whole window.
typedef PaperPanelBuilder = Widget? Function(
  PaperController paper,
  PanelPlace place,
);

PanelPlace paperPanelPlace(LayoutInfo layout) => layout.short
    ? PanelPlace.side
    : layout.expanded
    ? PanelPlace.beside
    : PanelPlace.bottom;

/// Where the teacher stands beside a paper (UX §7.9.3): a sheet on the right on
/// a wide window, a full-width sheet at the bottom otherwise, the trailing side
/// on a short one. [child] is the rail and the reader.
class PaperPanelPlace extends StatelessWidget {
  const PaperPanelPlace({
    super.key,
    required this.paper,
    required this.child,
    this.panel = panels.paperPanel,
  });

  final PaperController paper;
  final Widget child;
  final PaperPanelBuilder panel;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final place = paperPanelPlace(layout);
    // Before the reader builds: it offers what this window has no panel for.
    paper.chat.beside = place == PanelPlace.beside;
    return ListenableBuilder(
      listenable: Listenable.merge([paper.chat, paper.app]),
      builder: (context, _) {
        final built = panel(paper, place);
        // The same shape with or without a panel, so the reader keeps its
        // state.
        final below = built != null && place == PanelPlace.bottom;
        return Stack(
          fit: StackFit.expand,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: child),
                if (built != null && !below)
                  SizedBox(
                    width: panelWidthFor(
                      layout.size.width,
                      paper.app.settings.panelWidth,
                    ),
                    child: built,
                  ),
              ],
            ),
            if (below) _Sheet(chat: paper.chat, child: built),
          ],
        );
      },
    );
  }
}

/// The height of the sheet at half, in a room [most] high below the status bar.
double halfSheet(LayoutInfo layout, double most) =>
    math.min(math.max(320.0, layout.size.height * .5), most);

/// Half the window, or all of it below the status bar, as in a lesson.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.chat, required this.child});
  final PaperChat chat;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final layout = context.layout;
      final keyboard =
          MediaQueryData.fromView(View.of(context)).viewInsets.bottom > 0;
      final most = room.maxHeight - MediaQuery.paddingOf(context).top;
      final half = halfSheet(layout, most);
      // With too little of the thread left under the keyboard, it takes all.
      final chrome = layout.largeText ? 320.0 : 200.0;
      final full = chat.full || keyboard && half - chrome < 120;
      return Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (!full)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: ReaderFloats(paper: chat.paper),
            ),
          SizedBox(
            width: double.infinity,
            height: full ? most : half,
            child: child,
          ),
        ],
      );
    },
  );
}
