import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Format eines gespeicherten Bildes. Mit [maxBytes] als Obergrenze der
/// JPEG-Datei bleibt der Eintrag verschlüsselt und base64-kodiert unter der
/// Datensatzgröße des Servers (48 KB).
///
/// Mit [crop] füllt das Bild die Größe ganz aus, sonst bleibt es vollständig
/// und wird höchstens so groß.
typedef PhotoFormat = ({int width, int height, int maxBytes, bool crop});

const personPhoto = (width: 256, height: 256, maxBytes: 30 * 1024, crop: true);

/// Klein, weil es viele Rezepte geben kann: Der Browser speichert höchstens
/// etwa 5 MB, und jedes Bild liegt dort zweimal (Daten und Stand des Syncs).
const recipePhoto =
    (width: 480, height: 320, maxBytes: 12 * 1024, crop: true);

/// Liegt nicht bei den übrigen Daten und wird für den Server geteilt, siehe
/// item_images.dart; die Größe ist hier nur ein Richtwert. Groß genug, um
/// Aufschriften zu lesen.
const itemPhoto =
    (width: 1280, height: 1280, maxBytes: 128 * 1024, crop: false);

/// Bringt ein Bild in das [format]. Liefert ein JPEG als
/// base64 (ohne Metadaten wie den Aufnahmeort) oder `null`, wenn die Datei
/// kein lesbares Bild ist.
///
/// Lesen und verkleinern übernimmt das System: Das geht auch im Browser
/// schnell, dreht Handyfotos richtig und kennt dessen Bildformate.
Future<String?> preparePhoto(Uint8List file,
    [PhotoFormat format = personPhoto]) async {
  var (:width, :height, :maxBytes, :crop) = format;
  final ui.Image source;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(file);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) => !crop && w <= width && h <= height
          ? ui.TargetImageSize(width: w, height: h)
          : (w * height < h * width) == crop
          ? ui.TargetImageSize(width: width)
          : ui.TargetImageSize(height: height),
    );
    source = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    return null;
  }

  if (!crop) (width, height) = (source.width, source.height);

  // Mitte ausschneiden, Durchsichtiges auf Weiß.
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
    ..drawImage(
        source,
        ui.Offset((width - source.width) / 2, (height - source.height) / 2),
        ui.Paint());
  final picture = recorder.endRecording();
  final cut = await picture.toImage(width, height);
  final pixels = await cut.toByteData();
  source.dispose();
  picture.dispose();
  cut.dispose();
  if (pixels == null) return null;

  final image = img.Image.fromBytes(
      width: width,
      height: height,
      bytes: pixels.buffer,
      numChannels: 4);
  var jpg = img.encodeJpg(image, quality: 85);
  for (var quality = 70; jpg.length > maxBytes && quality > 0; quality -= 15) {
    jpg = img.encodeJpg(image, quality: quality);
  }
  return base64Encode(jpg);
}
