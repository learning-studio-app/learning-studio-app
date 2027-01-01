import 'package:material_ui/material_ui.dart';

import '../app/keys.dart';
import '../src/rust/api/types.dart';
import 'providers.dart';

enum LocalPreset { ollama, mlx, custom }

LocalPreset presetFor(String url) => switch (url.trim()) {
  ollamaUrl => LocalPreset.ollama,
  mlxUrl => LocalPreset.mlx,
  _ => LocalPreset.custom,
};

/// What one provider's form holds. A typed key stays here, in memory, until it
/// is saved to the secure store.
class ProviderDraft extends ChangeNotifier {
  ProviderDraft(this.kind, ProviderProfile? saved)
    : url = TextEditingController(text: saved?.baseUrl ?? defaultBaseUrl(kind)),
      model = TextEditingController(text: saved?.model ?? '') {
    preset = presetFor(url.text);
  }

  final ProviderKind kind;
  final TextEditingController url;
  final TextEditingController model;
  final key = TextEditingController();
  late LocalPreset preset;
  bool advanced = false;
  bool phoneHelp = false;
  bool replacingKey = false;

  /// The end of the saved key; null when none is saved.
  String? last4;

  /// The server the saved key was entered for; null for one never bound.
  String? keyOrigin;
  String? keyError;

  /// Moves when the key does, so that an earlier test no longer counts.
  int keyRevision = 0;

  List<ModelInfo>? models;
  String? listError;
  bool loading = false;

  bool testing = false;
  ProviderTest? result;
  String? testError;
  ProviderProfile? _tested;
  int _testedRevision = 0;

  /// Whether the saved key may be sent to [url].
  bool keyOpens(String url) => last4 != null && keyOrigin == originOf(url);

  /// Whether the saved key belongs to the address on screen.
  bool get keySaved => keyOpens(url.text);

  /// A key typed into the field on screen and not yet saved.
  String get typedKey => !keySaved || replacingKey ? key.text.trim() : '';

  ProviderProfile get profile => ProviderProfile(
    kind: kind,
    baseUrl: url.text.trim(),
    model: model.text.trim(),
  );

  /// The outcome, while it still speaks for what is on screen.
  bool get resultIsCurrent =>
      _tested == profile && _testedRevision == keyRevision;
  bool get passed =>
      resultIsCurrent && result != null && result!.failure == null;

  void startTest() {
    testing = true;
    listError = null;
    result = null;
    testError = null;
    _tested = profile;
    _testedRevision = keyRevision;
    changed();
  }

  void changed() {
    if (!_gone) notifyListeners();
  }

  bool _gone = false;

  @override
  void dispose() {
    _gone = true;
    url.dispose();
    model.dispose();
    key.dispose();
    super.dispose();
  }
}
