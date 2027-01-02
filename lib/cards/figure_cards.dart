/// `Plot`, `Diagram` and `Grid` (R33.2), from a reply or from the course.
library;

import 'package:material_ui/material_ui.dart' hide Card;

import '../figures/demo_card.dart';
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
  // Only with a model is there anyone to ask.
  final asks = host.app.settings.activeProvider != null;
  if (card case Card_Demo(:final figure)) {
    return DemoCard(figure, onAsk: asks ? host.askAbout : null);
  }
  final (Object figure, String about) = switch (card) {
    Card_Plot(:final figure) => (figure, figure.about),
    Card_Diagram(:final figure) => (figure, figure.about),
    Card_Grid(:final figure) => (figure, figure.about),
    _ => (Object(), ''),
  };
  return FigureCard(
    figure,
    onAsk: asks && about.isNotEmpty ? () => host.askAbout(about) : null,
  );
}
