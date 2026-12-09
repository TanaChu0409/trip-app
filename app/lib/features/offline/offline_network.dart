import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final offlineNetworkProvider = Provider<OfflineNetwork>((ref) {
  final network = OfflineNetwork();
  ref.onDispose(network.dispose);
  return network;
});

class OfflineNetwork extends ChangeNotifier {
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _offline = false;
  bool get isOffline => _offline;

  Future<void> start() async {
    final connection = Connectivity();
    try {
      _observe(await connection.checkConnectivity());
      _subscription = connection.onConnectivityChanged.listen(_observe);
    } catch (_) {
      // Unknown network state does not prevent opening manual offline reading.
    }
  }

  void _observe(List<ConnectivityResult> states) {
    final value =
        states.length == 1 && states.single == ConnectivityResult.none;
    if (value == _offline) return;
    _offline = value;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
