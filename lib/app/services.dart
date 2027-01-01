import 'dart:io';
import 'dart:ui';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'media_player.dart';

abstract class SecretStore {
  Future<String?> readKey();
  Future<void> writeKey(String? key);
}

abstract class DataFiles {
  /// Lets the learner save the zip that [write] creates. False when cancelled.
  Future<bool> export(Future<void> Function(String path) write);

  /// Path of a zip the learner picked, or null.
  Future<String?> pickImport();
}

/// Everything the shell needs from the platform, replaceable in tests.
class Services {
  const Services({
    required this.openUrl,
    required this.secrets,
    required this.files,
    required this.players,
    this.version = '0.1.0',
  });

  final Future<bool> Function(String url) openUrl;
  final SecretStore secrets;
  final DataFiles files;
  final MediaPlayerFactory players;
  final String version;

  factory Services.platform() => Services(
    openUrl: (url) =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    secrets: _SecureStore(),
    files: _PlatformFiles(),
    players: createMediaKitPlayer,
  );
}

class _SecureStore implements SecretStore {
  static const _name = 'claude_api_key';
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> readKey() async {
    try {
      return await _storage.read(key: _name);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeKey(String? key) => key == null
      ? _storage.delete(key: _name)
      : _storage.write(key: _name, value: key);
}

class _PlatformFiles implements DataFiles {
  static const _zip = XTypeGroup(
    label: 'Zip',
    extensions: ['zip'],
    mimeTypes: ['application/zip'],
    uniformTypeIdentifiers: ['public.zip-archive'],
  );

  @override
  Future<bool> export(Future<void> Function(String path) write) async {
    const name = 'learning-studio-data.zip';
    final mobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    if (mobile) {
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
  Future<String?> pickImport() async =>
      (await openFile(acceptedTypeGroups: const [_zip]))?.path;
}
