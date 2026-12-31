import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;

/// Speichert ein PDF unter einem Namen aus [parts]. `false` = abgebrochen.
Future<bool> savePdf(List<String> parts, Uint8List bytes) =>
    saveFile(parts, bytes, ending: 'pdf', mimeType: 'application/pdf');

/// Speichert eine Datei unter einem Namen aus [parts]. `false` = abgebrochen.
Future<bool> saveFile(List<String> parts, Uint8List bytes,
    {required String ending, required String mimeType}) async {
  final name = parts
      .join(' ')
      // In Dateinamen nicht überall erlaubt.
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-');
  final saved = await FilePicker.saveFile(
      fileName: '$name.$ending', bytes: bytes, mimeType: mimeType);
  // Der Browser lädt es ohne Rückmeldung herunter.
  return saved != null || kIsWeb;
}
