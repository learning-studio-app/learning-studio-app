import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../app/media_player.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import '../widgets/format.dart';
import '../widgets/markdown/markdown_view.dart';
import '../widgets/track_slider.dart';
import '../widgets/markdown/maths.dart';
import 'study_controller.dart';

bool _unavailable(StudyController study, MediaView media) =>
    media.localPath == null &&
    (study.phase(media.mediaId) == MediaPhase.offline ||
        study.phase(media.mediaId) == MediaPhase.failed);

/// Diagram or animation frame in each of its download states (UX §5.5).
class MediaFrame extends StatelessWidget {
  const MediaFrame({
    super.key,
    required this.study,
    required this.step,
    required this.bleed,
  });

  final StudyController study;
  final StepView step;
  final bool bleed;

  @override
  Widget build(BuildContext context) {
    final media = step.media!;
    final path = media.localPath;
    if (path == null) return _Missing(study: study, step: step);
    if (step.kind == StepKind.manim) {
      final player = study.playerFor(step);
      if (player == null) {
        return _Message(
          icon: Icons.videocam_off_outlined,
          title: media.title,
          text:
              'This animation cannot play here. The description and '
              'transcript below are available.',
        );
      }
      return PlayerView(player: player, title: media.title);
    }
    return Tappable(
      onTap: () => openZoom(context, media),
      label: '${media.alt} Opens zoom view.',
      radius: 0,
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: context.colors.sunken,
          child: Image.file(
            File(path),
            fit: BoxFit.contain,
            excludeFromSemantics: true,
            errorBuilder: (context, _, _) => _Message(
              icon: Icons.broken_image_outlined,
              title: media.title,
              text: media.alt,
            ),
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.text,
    this.extra,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? extra;

  @override
  // The frame can be shorter than the message, in a 16:9 box or a short window
  // at large text, so the message scrolls inside it.
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: context.colors.sunken,
    child: SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: context.colors.ink3, size: 32),
          const SizedBox(height: 8),
          Text(title, textAlign: TextAlign.center, style: context.text.label),
          const SizedBox(height: 4),
          Text(
            text,
            textAlign: TextAlign.center,
            style: context.text.small.copyWith(color: context.colors.ink2),
          ),
          ?extra,
        ],
      ),
    ),
  );
}

class _Missing extends StatelessWidget {
  const _Missing({required this.study, required this.step});
  final StudyController study;
  final StepView step;

  @override
  Widget build(BuildContext context) {
    final media = step.media!;
    final size = megabytes(media.bytes.toInt());
    final what = step.kind == StepKind.manim ? 'animation' : 'diagram';
    switch (study.phase(media.mediaId)) {
      case MediaPhase.offline:
        return _Message(
          icon: Icons.cloud_off_outlined,
          title: 'Not downloaded',
          text:
              'Connect once to download this $what ($size). The description'
              '${step.kind == StepKind.manim ? ' and transcript' : ''} below '
              'are available now.',
          extra: AppButton(
            'Try again',
            onPressed: () => study.retryMedia(step),
          ),
        );
      case MediaPhase.failed:
        return _Message(
          icon: Icons.error_outline,
          title: 'Could not download.',
          text: media.title,
          extra: AppButton(
            'Try again',
            onPressed: () => study.retryMedia(step),
          ),
        );
      case MediaPhase.idle || MediaPhase.downloading:
        final app = AppScope.of(context);
        final progress = app.downloads[study.mediaKey(media.mediaId)]?.progress;
        final total = progress?.bytesTotal.toInt() ?? 0;
        return _Message(
          icon: Icons.download_outlined,
          title: media.title,
          text: 'Downloading · $size',
          extra: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: total == 0 ? 0 : progress!.bytesDone.toInt() / total,
                semanticsLabel: 'Download progress',
              ),
              AppButton('Cancel', onPressed: study.cancelMedia),
            ],
          ),
        );
    }
  }
}

class PlayerView extends StatelessWidget {
  const PlayerView({super.key, required this.player, required this.title});
  final PlayerHandle player;
  final String title;

  static const _rates = [0.75, 1.0, 1.25, 1.5];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final total = player.duration.inMilliseconds / 1000;
      final at = player.position.inMilliseconds / 1000;
      final rate = player.rate;
      final time = '${timecode(at)} / ${timecode(total)}';
      final controls = Row(
        children: [
          AppIconButton(
            player.playing ? Icons.pause : Icons.play_arrow_outlined,
            label: player.playing ? 'Pause animation' : 'Play animation',
            shortcut: 'Space',
            size: 56,
            onPressed: player.playing ? player.pause : player.play,
          ),
          Expanded(
            child: TrackSlider(
              label: 'Position',
              value: total <= 0 ? 0 : at.clamp(0, total),
              max: total <= 0 ? 1 : total,
              format: timecode,
              onChanged: total <= 0
                  ? null
                  : (v) =>
                        player.seek(Duration(milliseconds: (v * 1000).round())),
            ),
          ),
          Text(time, style: context.text.meta),
          Tappable(
            onTap: () {
              final next = _rates[(_rates.indexOf(rate) + 1) % _rates.length];
              player.setRate(next);
            },
            label: 'Playback speed $rate times',
            alignment: Alignment.center,
            child: Text(
              '$rate×'.replaceAll('.0×', '×'),
              style: context.text.meta,
            ),
          ),
        ],
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          final video = AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: context.colors.sunken,
              child: Semantics(
                label: '$title. Animation; the transcript is available.',
                child: player.view(context),
              ),
            ),
          );
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (constraints.hasBoundedHeight)
                Flexible(child: video)
              else
                video,
              controls,
            ],
          );
        },
      );
    },
  );
}

class ChapterList extends StatelessWidget {
  const ChapterList({super.key, required this.study, required this.step});
  final StudyController study;
  final StepView step;

  @override
  Widget build(BuildContext context) {
    final player = study.playerFor(step);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Chapters', top: 24),
        for (final chapter in step.media!.chapters) ...[
          Tappable(
            onTap: player == null
                ? null
                : () => player.seek(
                    Duration(milliseconds: (chapter.tS * 1000).round()),
                  ),
            minHeight: 56,
            label: '${timecode(chapter.tS)}, ${chapter.title}',
            child: Row(
              children: [
                SizedBox(
                  width: 56,
                  child: Text(timecode(chapter.tS), style: context.text.meta),
                ),
                Expanded(
                  child: Text(
                    plainLabel(context, chapter.title),
                    style: context.text.label,
                  ),
                ),
              ],
            ),
          ),
          const Rule(),
        ],
      ],
    );
  }
}

/// Description and transcript, open by default when the file is missing.
class TextAlternative extends StatelessWidget {
  const TextAlternative({super.key, required this.study, required this.step});
  final StudyController study;
  final StepView step;

  @override
  Widget build(BuildContext context) {
    final media = step.media!;
    final openByDefault =
        _unavailable(study, media) ||
        (step.kind == StepKind.manim &&
            media.localPath != null &&
            study.playerFor(step) == null);
    Widget part(String title, String key, String text) {
      final toggled = study.open.contains('$key:${media.mediaId}');
      return Disclosure(
        title: title,
        open: openByDefault != toggled,
        onToggle: () => study.toggle('$key:${media.mediaId}'),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: MarkdownView(text, style: context.text.bodySmall),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          part('Description', 'alt', media.alt),
          if (media.transcriptMd != null)
            part('Transcript', 'transcript', media.transcriptMd!),
        ],
      ),
    );
  }
}

/// A YouTube clip: opened outside the app (R3.8).
class ClipBlock extends StatelessWidget {
  const ClipBlock({super.key, required this.study, required this.step});
  final StudyController study;
  final StepView step;

  @override
  Widget build(BuildContext context) {
    final media = step.media!;
    final clip = media.clip!;
    final end = clip.endS;
    final window = end == null
        ? 'Watch from ${timecode(clip.startS)}'
        : 'Watch ${timecode(clip.startS)}–${timecode(end)} · '
              '${((end - clip.startS) / 60).ceil()} min';
    final key = 'watched:${media.mediaId}';
    return Container(
      width: double.infinity,
      color: context.colors.sunken,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(plainLabel(context, media.title), style: context.text.heading),
          const SizedBox(height: 4),
          Text(clip.credit, style: context.text.label),
          const SizedBox(height: 4),
          Text(window, style: context.text.meta),
          const SizedBox(height: 12),
          AppButton(
            'Open on YouTube',
            kind: ButtonKind.outlined,
            trailingIcon: Icons.open_in_new,
            onPressed: () async {
              await AppScope.of(context).services.openUrl(clip.url);
              study.open.add(key);
              study.notify();
            },
          ),
          if (study.open.contains(key))
            Text(
              'Back from the video? Carry on below.',
              style: context.text.label,
            ),
        ],
      ),
    );
  }
}

void openZoom(BuildContext context, MediaView media) {
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _Zoom(media: media),
    ),
  );
}

class _Zoom extends StatefulWidget {
  const _Zoom({required this.media});
  final MediaView media;

  @override
  State<_Zoom> createState() => _ZoomState();
}

class _ZoomState extends State<_Zoom> {
  final _transform = TransformationController();
  Size _size = Size.zero;

  void _scaleTo(double scale) {
    final s = scale.clamp(1.0, 5.0);
    final centre = _size.center(Offset.zero);
    _transform.value = Matrix4.identity()
      ..translateByDouble(centre.dx * (1 - s), centre.dy * (1 - s), 0, 1)
      ..scaleByDouble(s, s, 1, 1);
    setState(() {});
  }

  double get _scale => _transform.value.getMaxScaleOnAxis();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): () =>
          Navigator.pop(context),
    },
    child: Focus(
      autofocus: true,
      child: Scaffold(
        // The buttons have their own row: over the picture they would cover
        // its title, which diagrams carry at the top.
        body: SafeArea(
          child: Column(
            children: [
              ColoredBox(
                color: context.colors.surface,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    AppIconButton(
                      Icons.remove,
                      label: 'Zoom out',
                      onPressed: () => _scaleTo(_scale / 1.5),
                    ),
                    AppIconButton(
                      Icons.add,
                      label: 'Zoom in',
                      onPressed: () => _scaleTo(_scale * 1.5),
                    ),
                    AppIconButton(
                      Icons.close,
                      label: 'Close zoom view',
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    _size = constraints.biggest;
                    return GestureDetector(
                      onDoubleTap: () => _scaleTo(_scale > 1.5 ? 1 : 2.5),
                      child: InteractiveViewer(
                        transformationController: _transform,
                        minScale: 1,
                        maxScale: 5,
                        child: Image.file(
                          File(widget.media.localPath!),
                          fit: BoxFit.contain,
                          width: _size.width,
                          height: _size.height,
                          semanticLabel: widget.media.alt,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
