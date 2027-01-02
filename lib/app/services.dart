import 'dart:io';
import 'dart:ui';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../voice/no_speech_io.dart';
import '../voice/speech_io.dart';
import '../voice/stts_speech_io.dart';
import 'connection.dart';
import 'media_player.dart';

/// The OS secure store. Both calls throw when it is not available.
abstract class SecretStore {
  Future<String?> read(String name);

  /// A null [value] deletes the entry.
  Future<void> write(String name, String? value);
}

abstract class DataFiles {
  /// Lets the learner save the zip that [write] creates. False when cancelled.
  Future<bool> export(Future<void> Function(String path) write);

  /// Path of a zip the learner picked, or null.
  Future<String?> pickImport();

  /// Where the data is put aside before a sync replaces it.
  Future<String> backupPath();

  /// Path of a PDF the learner picked, or null.
  Future<String?> pickPdf();

  /// Path of a file picked as the learner's own material, or null. Slides are
  /// offered too, so that choosing one says what to do instead.
  Future<String?> pickMaterial();

  /// Phones and tablets keep photos apart from files, and have a camera.
  bool get hasPhotos;
  bool get hasCamera;

  /// Path of a picture from the photo library, or a new one; null when cancelled.
  /// Both throw when the platform refuses.
  Future<String?> pickPhoto();
  Future<String?> takePhoto();

  /// On Android, the picture from a pick the app did not live to receive.
  Future<String?> lostPhoto();
}

/// Everything the shell needs from the platform, replaceable in tests.
class Services {
  const Services({
    required this.openUrl,
    required this.secrets,
    required this.files,
    required this.players,
    this.speech = const NoSpeechIo(),
    this.connection = const NoConnection(),
    this.version = '0.1.0',
  });

  final Future<bool> Function(String url) openUrl;
  final SecretStore secrets;
  final DataFiles files;
  final MediaPlayerFactory players;
  final SpeechIo speech;
  final Connection connection;
  final String version;

  factory Services.platform() => Services(
    openUrl: (url) =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    secrets: _SecureStore(),
    files: _PlatformFiles(),
    players: createMediaKitPlayer,
    speech: createSpeechIo(),
    connection: platformConnection(),
  );
}

class _SecureStore implements SecretStore {
  // On macOS the data protection keychain needs a signed provisioning profile;
  // the login keychain works in any build.
  final _storage = const FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );

  @override
  Future<String?> read(String name) => _storage.read(key: name);

  @override
  Future<void> write(String name, String? value) => value == null
      ? _storage.delete(key: name)
      : _storage.write(key: name, value: value);
}

class _PlatformFiles implements DataFiles {
  static bool get _mobile =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static const _zip = XTypeGroup(
    label: 'Zip',
    extensions: ['zip'],
    mimeTypes: ['application/zip'],
    uniformTypeIdentifiers: ['public.zip-archive'],
  );

  @override
  Future<bool> export(Future<void> Function(String path) write) async {
    const name = 'learning-studio-data.zip';
    if (_mobile) {
      final path = '${(await getTemporaryDirectory()).path}/$name';
      await write(path);
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile(path)],
          sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
        ),
      );
      await File(path).delete().catchError((_) => File(path));
      return result.status != ShareResultStatus.dismissed;
    }
    final target = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: const [_zip],
    );
    if (target == null) return false;
    await write(target.path);
    return true;
  }

  @override
  Future<String> backupPath() async =>
      '${(await getApplicationDocumentsDirectory()).path}/'
      'learning-studio-before-sync.zip';

  @override
  Future<String?> pickImport() async =>
      (await openFile(acceptedTypeGroups: const [_zip]))?.path;

  @override
  Future<String?> pickPdf() async => (await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'PDF',
        extensions: ['pdf'],
        mimeTypes: ['application/pdf'],
        uniformTypeIdentifiers: ['com.adobe.pdf'],
      ),
    ],
  ))?.path;

  @override
  Future<String?> pickMaterial() async => (await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'PDF, picture or slides',
        extensions: [
          'pdf',
          'png',
          'jpg',
          'jpeg',
          'webp',
          'heic',
          'heif',
          'ppt',
          'pptx',
          'key',
          'odp',
        ],
        mimeTypes: [
          'application/pdf',
          'image/png',
          'image/jpeg',
          'image/webp',
          'image/heic',
          'image/heif',
          'application/vnd.ms-powerpoint',
          'application/vnd.openxmlformats-officedocument.presentationml.presentation',
          'application/vnd.apple.keynote',
          'application/vnd.oasis.opendocument.presentation',
        ],
        uniformTypeIdentifiers: [
          'com.adobe.pdf',
          'public.png',
          'public.jpeg',
          'org.webmproject.webp',
          'public.heic',
          'public.heif',
          'com.microsoft.powerpoint.ppt',
          'org.openxmlformats.presentationml.presentation',
          'com.apple.iwork.keynote.key',
          'org.oasis-open.opendocument.presentation',
        ],
      ),
    ],
  ))?.path;

  @override
  bool get hasPhotos => _mobile;

  @override
  bool get hasCamera => _mobile;

  @override
  Future<String?> pickPhoto() async =>
      (await ImagePicker().pickImage(source: ImageSource.gallery))?.path;

  @override
  Future<String?> takePhoto() async =>
      (await ImagePicker().pickImage(source: ImageSource.camera))?.path;

  @override
  Future<String?> lostPhoto() async =>
      defaultTargetPlatform == TargetPlatform.android
      ? (await ImagePicker().retrieveLostData()).file?.path
      : null;
}
