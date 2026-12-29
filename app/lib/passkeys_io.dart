import 'dart:io';

import 'package:flutter/services.dart';

import 'passkeys.dart';

/// Android: siehe Passkeys.kt.
const _channel = MethodChannel('tarnolink/passkeys');

bool get passkeysSupported => Platform.isAndroid;

Future<String> create(String options) => _call('create', options);

Future<String> get(String options) => _call('get', options);

Future<String> _call(String method, String options) async {
  try {
    return (await _channel.invokeMethod<String>(method, options))!;
  } on PlatformException catch (e) {
    if (e.code == 'cancelled') throw const PasskeyCancelled();
    rethrow;
  }
}
