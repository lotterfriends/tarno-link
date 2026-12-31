import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

web.AudioContext? _context;
Future<web.AudioBuffer>? _sound;

void playPling() => unawaited(_play().catchError(
    (Object e) => debugPrint('Ton nicht abgespielt: $e')));

Future<void> _play() async {
  // Erst beim Antippen anlegen und fortsetzen: Vorher lassen Browser keinen
  // Ton zu.
  final context = _context ??= web.AudioContext();
  if (context.state != 'running') unawaited(context.resume().toDart);
  final web.AudioBuffer sound;
  try {
    sound = await (_sound ??= _load(context));
  } catch (_) {
    // Etwa ohne Netz: beim nächsten Mal neu versuchen.
    _sound = null;
    rethrow;
  }
  context.createBufferSource()
    ..buffer = sound
    ..connect(context.destination)
    ..start();
}

Future<web.AudioBuffer> _load(web.AudioContext context) async {
  final data = await rootBundle.load('sounds/pling.wav');
  // decodeAudioData übernimmt den Puffer, deshalb eine Kopie.
  final copy = Uint8List.fromList(data.buffer
      .asUint8List(data.offsetInBytes, data.lengthInBytes));
  return context.decodeAudioData(copy.buffer.toJS).toDart;
}
