import 'dart:js_interop';
import 'package:flutter/services.dart';

@JS('tripPrepareOffline')
external JSPromise<JSAny?> _prepare();

Future<void> prepareOfflineShell() async {
  await _prepare().toDart.timeout(const Duration(seconds: 60));
}

Future<String?>? _offlineFont;

Future<String?> loadOfflineFont() async {
  try {
    return await (_offlineFont ??= _loadFont());
  } catch (_) {
    _offlineFont = null;
    return null;
  }
}

Future<String?> _loadFont() async {
  const family = 'TripOfflineNotoCJK';
  final assets = NetworkAssetBundle(Uri.base);
  final font = FontLoader(family)..addFont(assets.load('offline-cjk.otf'));
  await font.load().timeout(const Duration(seconds: 10));
  return family;
}
