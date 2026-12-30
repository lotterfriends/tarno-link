// Speicher für die Inhalte von Bildern, getrennt von den übrigen Daten:
// Android als Dateien, im Browser IndexedDB.
export 'image_store_io.dart'
    if (dart.library.js_interop) 'image_store_web.dart';

/// Inhalte (base64) nach Dateiname, siehe `ItemImagePart.file`.
abstract class ImageStore {
  Future<String?> read(String file);
  Future<void> write(Map<String, String> contents);
  Future<Set<String>> files();
  Future<void> delete(Set<String> files);
}
