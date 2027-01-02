import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../widgets/markdown/maths.dart';
import '../widgets/controls.dart';

/// A full screen over whatever was open, a lesson included, so that going back
/// finds it as it was.
Future<T?> openScreen<T>(BuildContext context, Widget screen) =>
    Navigator.of(context).push<T>(
      MaterialPageRoute(
        builder: (context) => Scaffold(body: SafeArea(child: screen)),
      ),
    );

/// A title with **Back** over one scrolling column.
class KnowledgePage extends StatelessWidget {
  const KnowledgePage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
  });
  final String title;

  /// At the right of the title.
  final List<Widget> actions;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final layout = context.layout;
    void back() => Navigator.of(context).maybePop();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): back},
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  AppIconButton(
                    Icons.chevron_left,
                    label: 'Back',
                    onPressed: back,
                  ),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        plainLabel(context, title),
                        style: context.text.label,
                      ),
                    ),
                  ),
                  ...actions,
                ],
              ),
            ),
            const Rule(),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  layout.margin,
                  16,
                  layout.margin,
                  layout.margin + context.bottomInset,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
