import 'package:material_ui/material_ui.dart';

import '../app/context.dart';

/// The one sign for "the teacher": an open book in a small circle (UX §6.2).
class TeacherMark extends StatelessWidget {
  const TeacherMark({super.key, this.size = 20, this.unread = false});
  final double size;

  /// Something was said that has not been seen.
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ExcludeSemantics(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: c.accentTint,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.menu_book_outlined,
              size: size * .62,
              color: c.accent,
            ),
          ),
          if (unread)
            Positioned(
              top: -1,
              right: -1,
              child: Container(
                key: const ValueKey('unread'),
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
