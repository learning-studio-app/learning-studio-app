import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../widgets/loader.dart';

/// **Settings → Teacher → Suggestions** (R30.13): all nudges on or off.
class SuggestionsSwitch extends StatefulWidget {
  const SuggestionsSwitch({super.key});

  @override
  State<SuggestionsSwitch> createState() => _SuggestionsSwitchState();
}

class _SuggestionsSwitchState extends State<SuggestionsSwitch> {
  int _read = 0;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<bool>(
      id: 'suggestions',
      version: _read,
      load: () => app.studio.suggestions(),
      errorBuilder: (context) => const SizedBox.shrink(),
      builder: (context, on) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('Suggestions', style: context.text.label),
        subtitle: Text(
          'A nudge now and then, with its reason. At most one per lesson.',
          style: context.text.small.copyWith(color: context.colors.ink2),
        ),
        value: on,
        onChanged: (enabled) async {
          await app.mutate(
            () => app.studio.setSuggestions(enabled: enabled),
            'That could not be saved.',
          );
          if (mounted) setState(() => _read++);
        },
      ),
    );
  }
}
