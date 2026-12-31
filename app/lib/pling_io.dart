import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('tarnolink/pling');

void playPling() {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  unawaited(_channel.invokeMethod<void>('play').catchError(
      (Object e) => debugPrint('Ton nicht abgespielt: $e')));
}
