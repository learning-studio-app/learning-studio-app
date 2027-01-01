import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../src/rust/api/types.dart';
import 'copy.dart';

/// A label and what it does; disabled when the action is null.
typedef MenuEntry = (String, VoidCallback?);

/// The paper's menus: the top bar's ⋮, a row's ⋯ and the status.
class PaperMenu extends StatelessWidget {
  const PaperMenu({
    super.key,
    required this.label,
    required this.entries,
    this.icon = Icons.more_vert,
    this.child,
    this.selected,
  });

  final String label;
  final List<MenuEntry> entries;
  final IconData icon;

  /// Shown in place of the icon.
  final Widget? child;

  /// The entry marked as current.
  final String? selected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    tooltip: label,
    icon: child == null ? Icon(icon, color: context.colors.ink2) : null,
    onSelected: (run) => run(),
    itemBuilder: (_) => [
      for (final (text, run) in entries)
        selected == null
            ? PopupMenuItem<VoidCallback>(
                value: run,
                enabled: run != null,
                child: Text(text),
              )
            : CheckedPopupMenuItem<VoidCallback>(
                value: run,
                checked: text == selected,
                child: Text(text),
              ),
    ],
    child: child,
  );
}

/// **Set status**: the words always shown (UX §7.9.4).
Future<ReadingStatus?> pickStatus(BuildContext context) =>
    showDialog<ReadingStatus>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Set status', style: context.text.heading),
        children: [
          for (final status in ReadingStatus.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, status),
              child: Text(statusLabel(status), style: context.text.body),
            ),
        ],
      ),
    );
