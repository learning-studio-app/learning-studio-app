import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../voice/privacy.dart';
import '../voice/speech_io.dart';
import '../widgets/controls.dart';
import '../widgets/loader.dart';

/// Settings → Voice (R27.11, UX §6.6.8). Not built where nothing can speak.
class VoiceSettings extends StatelessWidget {
  const VoiceSettings({super.key});

  Future<List<SpeechVoice>> _load(AppController app) async {
    await app.services.speech.prepare();
    return app.services.speech.voices();
  }

  Future<void> _test(AppController app) async {
    final speech = app.services.speech;
    try {
      await speech.speak(
        'This is how I sound.',
        voiceId: app.settings.voiceId,
        speed: app.settings.speed,
      );
    } on SpeechError {
      // Speaking that fails says nothing (UX §6.6.9).
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Loader<List<SpeechVoice>>(
      id: 'voices',
      version: 0,
      load: () => _load(app),
      builder: (context, voices) => _section(context, app, voices),
    );
  }

  Widget _section(
    BuildContext context,
    AppController app,
    List<SpeechVoice> voices,
  ) {
    final settings = app.settings;
    final speech = app.services.speech;
    final recognises = speech.recognition != Recognition.none;
    final screenReader = MediaQuery.accessibleNavigationOf(context);
    // A saved voice the device no longer has shows as the default.
    final voice = voices.any((v) => v.id == settings.voiceId)
        ? settings.voiceId
        : null;

    Widget toggle(
      String title,
      String text,
      bool value,
      ValueChanged<bool> onChanged,
    ) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: context.text.label),
      subtitle: Text(text, style: context.text.meta),
      value: value,
      onChanged: onChanged,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Voice', style: context.text.label),
        DropdownButton<String?>(
          isExpanded: true,
          value: voice,
          items: [
            DropdownMenuItem(
              child: Text('Device default', style: context.text.label),
            ),
            for (final v in voices)
              DropdownMenuItem(
                value: v.id,
                child: Text(
                  v.name,
                  style: context.text.label,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (id) => app.saveSettings(voiceId: () => id),
        ),
        AppButton(
          'Test voice',
          kind: ButtonKind.outlined,
          onPressed: () => _test(app),
        ),
        const SizedBox(height: 16),
        Text('Speed', style: context.text.label),
        const SizedBox(height: 8),
        Segmented<double>(
          options: {0.8: '0.8×', 1: '1×', 1.2: '1.2×', 1.5: '1.5×'},
          value: settings.speed,
          onChanged: (v) => app.saveSettings(speed: v),
        ),
        const SizedBox(height: 8),
        if (screenReader)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Your screen reader does the speaking. Talk becomes Dictate.',
              style: context.text.label,
            ),
          )
        else ...[
          toggle(
            'Read aloud',
            "Read the teacher's lines when a page opens.",
            settings.readAloud,
            (v) => app.saveSettings(readAloud: v),
          ),
          if (recognises)
            toggle(
              'Keep listening',
              'After I speak, listen again.',
              settings.keepListening,
              (v) => app.saveSettings(keepListening: v),
            ),
        ],
        if (recognises && speech.canInterrupt)
          toggle(
            'Interrupt by voice',
            'Talk over me to interrupt. Works best with headphones.',
            settings.interrupt,
            (v) => app.saveSettings(interrupt: v),
          ),
        const SizedBox(height: 8),
        Text(
          recognises
              ? voicePrivacyLine(speech.recognition)
              : "This device can't turn speech into text.",
          style: context.text.body,
        ),
      ],
    );
  }
}
