/// The one control and the one state row of voice (UX §6.6): nothing here is
/// built where the device has no speech service.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app/context.dart';
import '../settings/providers.dart';
import '../study/study_controller.dart';
import '../voice/privacy.dart';
import '../voice/voice_session.dart';
import '../widgets/controls.dart';
import '../widgets/teacher_line.dart';

const talkLabel = 'Talk with the teacher';

String stateWord(VoiceState state) => switch (state) {
  VoiceState.idle => 'Talk',
  VoiceState.listening => 'Listening…',
  VoiceState.sending => 'Sending',
  VoiceState.thinking => 'Thinking',
  VoiceState.speaking => 'Speaking',
  VoiceState.paused => 'Paused',
};

/// **Talk**, and `M`: asks once what to expect, then starts; ends a session
/// that runs, or stops the teacher mid-sentence.
Future<void> talk(BuildContext context, StudyController study) async {
  final voice = study.voice;
  if (!voice.canTalk) return;
  if (voice.live) {
    return voice.speaking ? voice.interrupt() : voice.end();
  }
  if (voice.dictating) return voice.end();
  if (!study.app.settings.introSeen) {
    final yes = await _introduce(context, study);
    if (yes != true) return;
    await study.app.saveSettings(introSeen: true);
  }
  await voice.start();
}

Future<bool?> _introduce(BuildContext context, StudyController study) {
  final profile = study.turns.profile;
  final model = study.turns.on && profile != null
      ? privacyLine(study.studio, profile)
      : null;
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text('Talk with the teacher', style: context.text.heading),
          ),
          const SizedBox(height: 12),
          Text(
            voicePrivacyLine(study.app.services.speech.recognition),
            style: context.text.body,
          ),
          const SizedBox(height: 8),
          Text(
            'The text is then handled like anything you type.',
            style: context.text.body,
          ),
          if (model != null) ...[
            const SizedBox(height: 8),
            Text(model, style: context.text.body),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppButton(
                'Use voice',
                kind: ButtonKind.filled,
                onPressed: () => Navigator.pop(context, true),
              ),
              AppButton('Not now', onPressed: () => Navigator.pop(context)),
            ],
          ),
        ],
      ),
    ),
  );
}

/// The Talk control. With [wide] it carries its name, or the state's.
class TalkButton extends StatelessWidget {
  const TalkButton({
    super.key,
    required this.study,
    this.wide = false,
    this.size = 48,
  });

  final StudyController study;
  final bool wide;
  final double size;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: study.voice,
    builder: (context, _) {
      final voice = study.voice;
      if (!voice.canTalk) return const SizedBox.shrink();
      final c = context.colors;
      final on = voice.live || voice.dictating;
      // With a screen reader it takes one utterance, and does not send.
      final dictate = MediaQuery.accessibleNavigationOf(context);
      final label = dictate ? 'Dictate' : talkLabel;
      void press() => talk(context, study);
      final icon = on ? Icons.mic : Icons.mic_none;
      return Semantics(
        container: true,
        value: on ? stateWord(voice.state) : null,
        child: wide
            ? AppButton(
                on
                    ? stateWord(voice.state)
                    : dictate
                    ? 'Dictate'
                    : 'Talk',
                icon: icon,
                maxLines: 1,
                kind: on ? ButtonKind.mark : ButtonKind.outlined,
                semanticLabel: label,
                tooltip: context.layout.keys ? '$label  M' : null,
                onPressed: press,
              )
            : AppIconButton(
                icon,
                label: label,
                shortcut: 'M',
                size: size,
                selected: on,
                color: on ? c.mark : c.accent,
                onPressed: press,
              ),
      );
    },
  );
}

/// The speaker button at the end of the teacher's line.
class SpeakerButton extends StatelessWidget {
  const SpeakerButton({super.key, required this.study, required this.textMd});

  final StudyController study;
  final String textMd;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: study.voice,
    builder: (context, _) {
      final voice = study.voice;
      // A screen reader does the reading.
      if (!voice.canRead || MediaQuery.accessibleNavigationOf(context)) {
        return const SizedBox.shrink();
      }
      final reading = voice.reading == textMd;
      return AppIconButton(
        reading ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
        label: reading ? 'Stop reading' : 'Read this line aloud',
        onPressed: () => voice.readLine(textMd),
      );
    },
  );
}

/// What the session is doing and hearing: inside the top of the message box,
/// or, with [compact], on the one line of the **Ask** bar and the pill.
class VoiceRow extends StatelessWidget {
  const VoiceRow({
    super.key,
    required this.study,
    this.compact = false,
    this.wordsBelow = true,
  });
  final StudyController study;
  final bool compact;

  /// The learner's words show under the state, where no text field has room
  /// for them.
  final bool wordsBelow;

  /// Where the learner can allow the microphone again.
  static String? get _settingsUrl => switch (defaultTargetPlatform) {
    TargetPlatform.iOS => 'app-settings:',
    TargetPlatform.macOS => 'x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone',
    TargetPlatform.windows => 'ms-settings:privacy-microphone',
    _ => null,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: study.voice,
    builder: (context, _) {
      final voice = study.voice;
      if (!voice.showStrip) return const SizedBox.shrink();
      final c = context.colors;
      final live = voice.live || voice.dictating;
      final state = voice.state;
      final (mark, word) = !live
          ? ('', voice.notice ?? '')
          : switch (state) {
              VoiceState.speaking => ('▸', 'Speaking'),
              VoiceState.paused => ('‖', voice.pausedBy ?? 'Paused'),
              VoiceState.thinking => ('…', voice.ack ?? 'Thinking'),
              VoiceState.sending => ('●', 'Sending'),
              _ => ('●', voice.ack ?? 'Listening…'),
            };
      // The teacher's words are the sentence being said; the learner's are
      // what has been heard of them.
      final words = state == VoiceState.speaking
          ? voice.caption ?? ''
          : compact || wordsBelow
          ? heardWords(voice)
          : '';
      final actions = [
        if (state == VoiceState.sending && voice.pending != null)
          AppButton('Cancel', onPressed: voice.cancel),
        if (state == VoiceState.paused)
          AppButton('Resume', onPressed: voice.resume),
        if (live) AppButton('End', onPressed: voice.end),
        if (!live && voice.denied && _settingsUrl != null)
          AppButton(
            'Open Settings',
            onPressed: () => study.app.services.openUrl(_settingsUrl!),
          ),
      ];
      final large = context.layout.largeText;
      final status = Text(
        mark.isEmpty ? word : '$mark $word',
        maxLines: compact && !large ? 1 : null,
        overflow: compact && !large ? TextOverflow.ellipsis : null,
        style: context.text.label.copyWith(color: live ? c.mark : c.ink),
      );
      final said = words.isEmpty
          ? null
          : state == VoiceState.speaking
          ? Text(
              words,
              maxLines: compact
                  ? 1
                  : large
                  ? 3
                  : 2,
              overflow: TextOverflow.ellipsis,
              style: voiceStyle(context),
            )
          : HeardWords(words, style: voiceStyle(context));
      final text = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          status,
          ?said,
          if (state == VoiceState.sending && !context.layout.reduceMotion)
            const _SendingBar(),
        ],
      );
      final body = Semantics(
        liveRegion: true,
        label: state == VoiceState.speaking ? 'Tap to interrupt' : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: state == VoiceState.speaking ? voice.interrupt : null,
          child: Padding(padding: const EdgeInsets.only(left: 14), child: text),
        ),
      );
      if (large) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            body,
            Wrap(alignment: WrapAlignment.end, spacing: 8, children: actions),
          ],
        );
      }
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Expanded(child: body),
            ...actions,
          ],
        ),
      );
    },
  );
}

/// What the learner has said so far, or nothing while the teacher speaks.
String heardWords(VoiceSession voice) {
  final own = voice.pending ?? voice.heard;
  return voice.state == VoiceState.speaking || own.isEmpty ? '' : '"$own"';
}

/// One line that keeps its end: the newest words matter.
class HeardWords extends StatelessWidget {
  const HeardWords(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      );
      var from = 0;
      var shown = text;
      while (true) {
        painter
          ..text = TextSpan(text: shown, style: style)
          ..layout(maxWidth: room.maxWidth);
        final next = text.indexOf(' ', from + 1);
        if (!painter.didExceedMaxLines || next < 0) break;
        from = next;
        shown = '…${text.substring(from)}';
      }
      painter.dispose();
      return Text(
        shown,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
        semanticsLabel: text,
      );
    },
  );
}

/// The second in which a message can still be taken back.
class _SendingBar extends StatefulWidget {
  const _SendingBar();

  @override
  State<_SendingBar> createState() => _SendingBarState();
}

class _SendingBarState extends State<_SendingBar>
    with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: sendDelay,
    animationBehavior: AnimationBehavior.preserve,
  )..forward();

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AnimatedBuilder(
      animation: _run,
      builder: (context, _) =>
          LinearProgressIndicator(value: _run.value, minHeight: 2),
    ),
  );
}
