// Der Ton beim Abhaken: Android über SoundPool (Pling.kt), im Browser über
// Web Audio. Beide spielen sounds/pling.wav, siehe tool/pling.py.
import 'pling_io.dart' if (dart.library.js_interop) 'pling_web.dart';

/// Eigene Klasse, damit Tests mithören können.
class Pling {
  const Pling();

  /// Spielt den Ton, ohne darauf zu warten. Klappt es nicht, bleibt es still.
  void play() => playPling();
}
