/// **Add your own material**: a file, a photo from the library or a new one, on
/// its way into a lesson's step (UX §7.12).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app/app_controller.dart';
import '../app/context.dart';
import '../src/rust/api/types.dart';
import '../widgets/controls.dart';
import 'crop_screen.dart';
import 'rename_material.dart';
import 'heic.dart';
import 'material_copy.dart';

enum _From { file, photos, camera }

/// Asks where from, then adds what is picked and opens it.
Future<void> showAddMaterial(
  BuildContext context,
  AppController app,
  MaterialStep? step,
) async {
  final files = app.services.files;
  final rows = [
    (_From.file, 'A file', 'PDF or picture', Icons.insert_drive_file_outlined),
    if (files.hasPhotos)
      (_From.photos, 'From your photos', null, Icons.photo_outlined),
    if (files.hasCamera)
      (_From.camera, 'Take a photo', null, Icons.photo_camera_outlined),
  ];
  final from = await showDialog<_From>(
    context: context,
    barrierColor: const Color(0x66000000),
    builder: (context) => SimpleDialog(
      title: Text('Add your own material', style: context.text.heading),
      children: [
        for (final (from, label, sub, icon) in rows)
          ListTile(
            leading: Icon(icon, color: context.colors.ink2),
            title: Text(label, style: context.text.label),
            subtitle: sub == null ? null : Text(sub, style: context.text.meta),
            onTap: () => Navigator.pop(context, from),
          ),
      ],
    ),
  );
  if (from == null || !context.mounted) return;
  await _add(context, app, step, from);
}

Future<String?> _pick(AppController app, _From from) async {
  final files = app.services.files;
  try {
    return await switch (from) {
      _From.file => files.pickMaterial(),
      _From.photos => files.pickPhoto(),
      _From.camera => files.takePhoto(),
    };
  } catch (_) {
    app.toast(
      from == _From.camera
          ? "The camera didn't open. Check that the app is allowed to use it."
          : "That couldn't be opened.",
    );
    return null;
  }
}

Future<void> _add(
  BuildContext context,
  AppController app,
  MaterialStep? step,
  _From from,
) async {
  // Android may end the app while the camera or the photos are open: the step
  // is kept, for what comes back to the next run.
  final away = from != _From.file && step != null;
  if (away) await _keepPending(app, jsonEncode(_stepJson(step, from)));
  final path = await _pick(app, from);
  if (away) await _keepPending(app, null);
  if (path == null || !context.mounted) return;
  await _addPicked(context, app, step, from, path);
}

const _pending = 'material.pendingStep';

Map<String, Object?> _stepJson(MaterialStep step, _From from) => {
  'series': step.seriesId,
  'lecture': step.lectureId,
  'step': step.stepId,
  'number': step.stepNumber,
  'camera': from == _From.camera,
};

Future<void> _keepPending(AppController app, String? value) async {
  try {
    await app.services.secrets.write(_pending, value);
  } on Object {
    // Without a store a lost photo stays lost.
  }
}

/// At startup: a photo picked while Android had ended the app goes to the step
/// it was meant for.
Future<void> recoverLostPhoto(BuildContext context, AppController app) async {
  final MaterialStep step;
  final _From from;
  final String path;
  try {
    // Asked first, so that a start with nothing lost leaves the keyring alone.
    final lost = await app.services.files.lostPhoto();
    if (lost == null) return;
    final kept = await app.services.secrets.read(_pending);
    if (kept == null) return;
    await _keepPending(app, null);
    final json = jsonDecode(kept) as Map<String, Object?>;
    step = MaterialStep(
      seriesId: json['series']! as String,
      lectureId: json['lecture']! as String,
      stepId: json['step']! as String,
      stepNumber: json['number'] as int?,
    );
    from = json['camera'] == true ? _From.camera : _From.photos;
    path = lost;
  } on Object {
    return;
  }
  if (context.mounted) await _addPicked(context, app, step, from, path);
}

Future<void> _addPicked(
  BuildContext context,
  AppController app,
  MaterialStep? step,
  _From from,
  String path,
) async {
  final name = path.split(Platform.pathSeparator).last;

  final Uint8List head;
  try {
    final file = File(path);
    head = await file
        .openRead(0, 16)
        .fold(<int>[], (all, part) => all..addAll(part))
        .then(Uint8List.fromList);
  } on FileSystemException {
    app.toast("That file couldn't be read.");
    return;
  }
  if (!context.mounted) return;

  var source = MaterialSource.path(path: path);
  var turns = 0;
  PageRect? crop;
  var called = '';
  // A HEIC picture as a PNG, which the core gets as a file too.
  Uint8List? converted;
  final kind = fileKind(name, head);
  if (kind == FileKind.slides) {
    await _say(context, slidesLine);
    return;
  }
  if (kind == FileKind.picture || kind == FileKind.heic) {
    Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException {
      app.toast("That file couldn't be read.");
      return;
    }
    if (kind == FileKind.heic) {
      final png = await asPng(bytes);
      if (!context.mounted) return;
      if (png == null) {
        await _say(context, heicLine);
        return;
      }
      bytes = png;
      converted = png;
    }
    if (!context.mounted) return;
    final chosen = await cropPicture(
      context,
      bytes,
      again: from == _From.camera ? 'Retake' : 'Choose another',
      name: _suggestedName(name, from),
    );
    if (chosen == null || !context.mounted) return;
    if (chosen.another) return _add(context, app, step, from);
    turns = chosen.turns;
    crop = chosen.crop;
    called = chosen.name;
  }

  Directory? scratch;
  final PaperAddEvent event;
  try {
    if (converted != null) {
      scratch = await Directory.systemTemp.createTemp('material');
      final copy = File(
        '${scratch.path}${Platform.pathSeparator}${_asPngName(name)}',
      );
      await copy.writeAsBytes(converted);
      source = MaterialSource.path(path: copy.path);
    }
    event = await app.studio.addMaterial(
      source: source,
      step: step,
      crop: crop,
      quarterTurns: turns,
    );
  } on StudioError catch (e) {
    app.handle(e, "That couldn't be added.");
    return;
  } on FileSystemException {
    app.toast("That couldn't be added.");
    return;
  } finally {
    try {
      await scratch?.delete(recursive: true);
    } on FileSystemException {
      // The system clears its temporary folder.
    }
  }
  switch (event) {
    case PaperAddEvent_Done(:final paperId, :final alreadySaved):
      // A picture kept already keeps the name it has.
      if (!alreadySaved && called.isNotEmpty) {
        await renameMaterial(app, paperId, called);
      }
      await app.refresh();
      if (alreadySaved) app.toast('You already have this. It is here too now.');
      await app.openPaper(paperId, from: step);
    case PaperAddEvent_Failed(:final problem):
      if (context.mounted) await _say(context, materialProblemLine(problem));
    default:
      break;
  }
}

/// The file's name without its ending. A photo just taken, and one the picker
/// copied, have names that say nothing.
String _suggestedName(String file, _From from) {
  final dot = file.lastIndexOf('.');
  final stem = (dot > 0 ? file.substring(0, dot) : file).trim();
  final made = from == _From.camera || stem.contains('image_picker');
  return made || stem.isEmpty ? 'Photo' : stem;
}

String _asPngName(String name) {
  final dot = name.lastIndexOf('.');
  return '${dot > 0 ? name.substring(0, dot) : name}.png';
}

/// A line that stays until it has been read.
Future<void> _say(BuildContext context, String line) => showDialog<void>(
  context: context,
  barrierColor: const Color(0x66000000),
  builder: (context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(line, style: context.text.body),
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: AppButton(
                'Close',
                autofocus: true,
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);
