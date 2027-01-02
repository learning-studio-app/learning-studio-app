import 'package:material_ui/material_ui.dart' hide Card;

import '../papers/paper_chat.dart';
import '../src/rust/api/types.dart';
import '../study/study_controller.dart';

/// What a catalog builder needs besides its component's JSON: the controller
/// its actions go through, and the core's typed records.
class CardScope extends InheritedWidget {
  const CardScope({
    super.key,
    this._study,
    this.paper,
    required this.message,
    required this.card,
    required super.child,
  });

  final StudyController? _study;

  /// The lesson the card is in. Only for the cards a lesson alone can hold.
  StudyController get study => _study!;

  /// The paper the card is beside, in place of a lesson.
  final PaperChat? paper;
  final ThreadMessage message;
  final Card card;

  static CardScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CardScope>()!;

  /// The study notifies in place, so there is nothing to compare.
  @override
  bool updateShouldNotify(CardScope old) => true;
}
