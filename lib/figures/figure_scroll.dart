/// A thin bar in the theme's rule colour, there while a figure has more to
/// see.
library;

import 'package:material_ui/material_ui.dart';

import '../app/context.dart';

class FigureScrollbar extends StatelessWidget {
  const FigureScrollbar({
    super.key,
    required this.controller,
    required this.child,
    this.notificationPredicate = defaultScrollNotificationPredicate,
  });

  final ScrollController controller;
  final ScrollNotificationPredicate notificationPredicate;
  final Widget child;

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    // Only this bar: a desktop would add its own beside it.
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: RawScrollbar(
      controller: controller,
      thumbVisibility: true,
      thickness: 3,
      radius: const Radius.circular(2),
      thumbColor: context.colors.ruleStrong,
      notificationPredicate: notificationPredicate,
      child: child,
    ),
  );
}
