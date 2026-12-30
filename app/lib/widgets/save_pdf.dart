import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;

/// Speichert ein PDF unter einem Namen aus [parts]. `false` = abgebrochen.
Future<bool> savePdf(List<String> parts, Uint8List bytes) async {
  final name = parts
      .join(' ')
      // In Dateinamen nicht überall erlaubt.
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '-');
  final saved = await FilePicker.saveFile(
      fileName: '$name.pdf', bytes: bytes, mimeType: 'application/pdf');
  // Der Browser lädt es ohne Rückmeldung herunter.
  return saved != null || kIsWeb;
}
