/// What the connection is, as far as the platform says (R32.10): only whether a
/// phone or tablet is on mobile data. A phone's hotspot looks like Wi-Fi.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

abstract class Connection {
  /// A phone or tablet, which has mobile data to save.
  bool get handheld;

  /// False whenever it can't be told.
  Future<bool> onMobileData();

  /// [onMobileData], each time the connection changes.
  Stream<bool> get changes;
}

/// A laptop, and the web: never counted as mobile data.
class NoConnection implements Connection {
  const NoConnection();

  @override
  bool get handheld => false;

  @override
  Future<bool> onMobileData() async => false;

  @override
  Stream<bool> get changes => const Stream.empty();
}

/// Whether [results] mean mobile data: on it, and on nothing that isn't.
bool isMobileData(List<ConnectivityResult> results) =>
    // A VPN or an unnamed connection on a phone may run over mobile data.
    (results.contains(ConnectivityResult.mobile) ||
        results.contains(ConnectivityResult.vpn) ||
        results.contains(ConnectivityResult.other)) &&
    !results.contains(ConnectivityResult.wifi) &&
    !results.contains(ConnectivityResult.ethernet);

class _Handheld implements Connection {
  final _connectivity = Connectivity();

  @override
  bool get handheld => true;

  @override
  Future<bool> onMobileData() async {
    try {
      return isMobileData(await _connectivity.checkConnectivity());
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<bool> get changes => _connectivity.onConnectivityChanged
      .map(isMobileData)
      .handleError((Object _) {});
}

Connection platformConnection() =>
    !kIsWeb &&
        const {
          TargetPlatform.iOS,
          TargetPlatform.android,
        }.contains(defaultTargetPlatform)
    ? _Handheld()
    : const NoConnection();
