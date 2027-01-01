import 'dart:convert';

import '../src/rust/api/types.dart';
import 'services.dart';

String secretName(ProviderKind kind) =>
    'teacher.${kind == ProviderKind.claude ? 'anthropic' : kind.name.toLowerCase()}';

/// `scheme://host:port`, or empty when [url] names no host.
String originOf(String url) {
  final uri = Uri.tryParse(url.trim());
  return uri == null || uri.host.isEmpty
      ? ''
      : '${uri.scheme}://${uri.host.toLowerCase()}:${uri.port}';
}

/// A key and the only server it may be sent to.
class StoredKey {
  const StoredKey(this.key, this.origin);
  final String key;

  /// Null for a key stored before keys were bound, which matches no address.
  final String? origin;

  bool opens(String url) => origin != null && origin == originOf(url);

  /// The key, only if it was entered for [url]'s server.
  String? keyFor(String url) => opens(url) ? key : null;
}

/// Every key in the secure store, read and written with its address. All calls
/// throw when the store is not available.
extension BoundKeys on SecretStore {
  Future<StoredKey?> readKey(ProviderKind kind) async {
    final value = await read(secretName(kind));
    if (value == null) return null;
    try {
      if (jsonDecode(value) case {
        'key': final String key,
        'origin': final String origin,
      }) {
        return StoredKey(key, origin);
      }
    } on FormatException catch (_) {
      // A bare key from an earlier build.
    }
    return StoredKey(value, null);
  }

  Future<void> writeKey(ProviderKind kind, String key, String url) => write(
    secretName(kind),
    jsonEncode({'key': key, 'origin': originOf(url)}),
  );
}
