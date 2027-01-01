import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../lesson/teacher_panel.dart';
import '../study/study_page.dart';
import 'paper_controller.dart';

/// Builds the teacher panel for a paper, or null while there is nothing to
/// show: the reader then has the whole window (slice 8b fills this in).
typedef PaperPanel = Widget? Function(PaperController paper, PanelPlace place);

Widget? noPaperPanel(PaperController paper, PanelPlace place) => null;

/// Where the teacher stands beside a paper (UX §7.9.3): a sheet on the right on
/// a wide window, a full-width sheet at the bottom otherwise, the trailing side
/// on a short one. [child] is the rail and the reader.
class PaperPanelPlace extends StatelessWidget {
  const PaperPanelPlace({
    super.key,
    required this.paper,
    required this.child,
    this.panel = noPaperPanel,
  });

  final PaperController paper;
  final Widget child;
  final PaperPanel panel;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    final place = layout.short
        ? PanelPlace.side
        : layout.expanded
        ? PanelPlace.beside
        : PanelPlace.bottom;
    final built = panel(paper, place);
    // The same shape with or without a panel, so the reader keeps its state.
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
        if (below)
          Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: double.infinity,
              height: math.max(320, layout.size.height * .5),
              child: built,
            ),
          ),
      ],
    );
  }
}
