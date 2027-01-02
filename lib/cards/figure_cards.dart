/// `Plot`, `Diagram` and `Grid` (R33.2), from a reply or from the course.
library;

import 'package:material_ui/material_ui.dart' hide Card;

import '../figures/figure_card.dart';
import '../lesson/teacher_host.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';
import 'card_scope.dart';

/// A figure under a teacher's message.
Widget figureOf(CardScope scope, Map<String, Object?> data) =>
    _figure(scope.paper ?? scope.study, scope.card);

/// A figure the course put on a step: it needs no model and no network.
Widget courseFigure(StudyController study, Card card) => _figure(study, card);

Widget _figure(TeacherHost host, Card card) {
  final figure = switch (card) {
    Card_Plot(:final figure) => figure as Object,
    Card_Diagram(:final figure) => figure,
    Card_Grid(:final figure) => figure,
    _ => null,
  };
  if (figure == null) return const SizedBox.shrink();
  final title = switch (card) {
    Card_Plot(:final figure) => figure.title,
    Card_Diagram(:final figure) => figure.title,
    Card_Grid(:final figure) => figure.title,
    _ => '',
  };
  return FigureCard(
    figure,
    // Only with a model is there anyone to ask.
    onAsk: host.app.settings.activeProvider == null
        ? null
        : () {
            host.setDraft('About "$title": ');
            host.openAsk();
          },
  );
}
