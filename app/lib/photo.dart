import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Kantenlänge der gespeicherten Bilder.
const photoSize = 256;

/// Obergrenze der JPEG-Datei. Verschlüsselt und base64-kodiert bleibt das
/// Kind damit unter der Datensatzgröße des Servers (48 KB).
const _maxBytes = 30 * 1024;

/// Schneidet ein Bild quadratisch zu und verkleinert es. Liefert ein JPEG als
/// base64 (ohne Metadaten wie den Aufnahmeort) oder `null`, wenn die Datei
/// kein lesbares Bild ist.
///
/// Lesen und verkleinern übernimmt das System: Das geht auch im Browser
/// schnell, dreht Handyfotos richtig und kennt dessen Bildformate.
Future<String?> preparePhoto(Uint8List file) async {
  final ui.Image source;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(file);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) => w < h
          ? ui.TargetImageSize(width: photoSize)
          : ui.TargetImageSize(height: photoSize),
    );
    source = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    return null;
  }

  // Mitte ausschneiden, Durchsichtiges auf Weiß.
  const size = photoSize + 0.0;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
    ..drawImage(
        source,
        ui.Offset((size - source.width) / 2, (size - source.height) / 2),
        ui.Paint());
  final picture = recorder.endRecording();
  final square = await picture.toImage(photoSize, photoSize);
  final pixels = await square.toByteData();
  source.dispose();
  picture.dispose();
  square.dispose();
  if (pixels == null) return null;

  final image = img.Image.fromBytes(
      width: photoSize,
      height: photoSize,
      bytes: pixels.buffer,
      numChannels: 4);
  var jpg = img.encodeJpg(image, quality: 85);
  for (var quality = 70; jpg.length > _maxBytes && quality > 0; quality -= 15) {
    jpg = img.encodeJpg(image, quality: quality);
  }
  return base64Encode(jpg);
}
