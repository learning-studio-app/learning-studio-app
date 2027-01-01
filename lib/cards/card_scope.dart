import 'package:material_ui/material_ui.dart' hide Card;

import '../src/rust/api/types.dart';
import '../study/study_controller.dart';

/// What a catalog builder needs besides its component's JSON: the controller
/// its actions go through, and the core's typed records.
class CardScope extends InheritedWidget {
  const CardScope({
    super.key,
    required this.study,
    required this.message,
    required this.card,
    required super.child,
  });

  final StudyController study;
  final ThreadMessage message;
  final Card card;

  static CardScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardScope>()!;

  /// The study notifies in place, so there is nothing to compare.
  @override
  bool updateShouldNotify(CardScope old) => true;
}
