import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// A local animation player. Never autoplays.
abstract class PlayerHandle extends ChangeNotifier {
  Duration get position;
  Duration get duration;
  bool get playing;
  double get rate;
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration to);
  Future<void> setRate(double rate);
  Widget view(BuildContext context);
}

/// Returns null when no player can be made; the step then shows its text
/// alternative.
typedef MediaPlayerFactory = PlayerHandle? Function(String path);

PlayerHandle? createMediaKitPlayer(String path) {
  try {
    return _MediaKitPlayer(path);
  } catch (_) {
    return null;
  }
}

class _MediaKitPlayer extends PlayerHandle {
  _MediaKitPlayer(String path) {
    _player = Player();
    _video = VideoController(_player);
    _player.stream.position.listen((_) => _changed());
    _player.stream.duration.listen((_) => _changed());
    _player.stream.playing.listen((_) => _changed());
    _player.open(Media(path), play: false).catchError((_) {});
  }

  late final Player _player;
  late final VideoController _video;
  bool _disposed = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  Duration get position => _player.state.position;
  @override
  Duration get duration => _player.state.duration;
  @override
  bool get playing => _player.state.playing;
  @override
  double get rate => _player.state.rate;
  @override
  Future<void> play() async {
    if (_player.state.completed) await _player.seek(Duration.zero);
    await _player.play();
  }

  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration to) => _player.seek(to);
  @override
  Future<void> setRate(double rate) async {
    await _player.setRate(rate);
    _changed();
  }

  @override
  Widget view(BuildContext context) =>
      Video(controller: _video, controls: NoVideoControls);

  @override
  void dispose() {
    _disposed = true;
    _player.dispose();
    super.dispose();
  }
}
