import 'package:learning_studio/app/media_player.dart';
import 'package:learning_studio/app/services.dart';
import 'package:material_ui/material_ui.dart';

class FakeSecrets implements SecretStore {
  String? key;
  @override
  Future<String?> readKey() async => key;
  @override
  Future<void> writeKey(String? value) async => key = value;
}

class FakeFiles implements DataFiles {
  @override
  Future<bool> export(Future<void> Function(String path) write) async {
    await write('/tmp/export.zip');
    return true;
  }

  @override
  Future<String?> pickImport() async => '/tmp/export.zip';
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
