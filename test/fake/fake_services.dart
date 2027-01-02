import 'dart:async';

import 'package:learning_studio/app/connection.dart';
import 'package:learning_studio/app/media_player.dart';
import 'package:learning_studio/app/services.dart';
import 'package:material_ui/material_ui.dart';

// dev D: the secure store, by name, and one that is not there.
class FakeSecrets implements SecretStore {
  final Map<String, String> values = {};
  bool unavailable = false;

  void _check() {
    if (unavailable) throw StateError('no secure store');
  }

  @override
  Future<String?> read(String name) async {
    _check();
    return values[name];
  }

  @override
  Future<void> write(String name, String? value) async {
    _check();
    value == null ? values.remove(name) : values[name] = value;
  }
}

/// A phone's or tablet's connection, on mobile data or not.
class FakeConnection implements Connection {
  FakeConnection({this.mobile = false});
  bool mobile;
  final _changes = StreamController<bool>.broadcast(sync: true);

  void become({required bool mobileData}) => _changes.add(mobile = mobileData);

  @override
  bool get handheld => true;

  @override
  Future<bool> onMobileData() async => mobile;

  @override
  Stream<bool> get changes => _changes.stream;
}

class FakeFiles implements DataFiles {
  @override
  Future<bool> export(Future<void> Function(String path) write) async {
    await write('/tmp/export.zip');
    return true;
  }

  @override
  Future<String?> pickImport() async => '/tmp/export.zip';

  @override
  Future<String> backupPath() async => '/tmp/before-sync.zip';

  /// What the file picker returns; null is the learner cancelling.
  String? pdf = '/tmp/paper.pdf';

  @override
  Future<String?> pickPdf() async => pdf;

  /// What each of the material pickers returns.
  String? material;
  String? photo;
  bool phone = false;

  @override
  Future<String?> pickMaterial() async => material;

  @override
  bool get hasPhotos => phone;

  @override
  bool get hasCamera => phone;

  @override
  Future<String?> pickPhoto() async => photo;

  @override
  Future<String?> takePhoto() async => photo;

  /// What Android kept from a pick the app did not live to receive.
  String? lost;

  @override
  Future<String?> lostPhoto() async => lost;
}

class FakePlayer extends PlayerHandle {
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = const Duration(seconds: 70);
  @override
  bool playing = false;
  @override
  double rate = 1;
  bool disposed = false;

  @override
  Future<void> play() async {
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    playing = false;
    if (!disposed) notifyListeners();
  }

  @override
  Future<void> seek(Duration to) async {
    position = to;
    notifyListeners();
  }

  @override
  Future<void> setRate(double value) async {
    rate = value;
    notifyListeners();
  }

  @override
  Widget view(BuildContext context) =>
      const ColoredBox(color: Color(0xFF888888), child: SizedBox.expand());

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}
