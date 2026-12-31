import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'csv_lists.dart';
import 'ics_lists.dart';
import 'json_lists.dart';
import 'text_lists.dart';
import 'transfer.dart';

const _unknown = ImportException('In dieser Datei ließen sich keine Listen '
    'finden.');

/// So viel Entpacktes, damit eine ZIP-Datei nicht den Speicher füllt.
const _maxUnpacked = 200 * 1024 * 1024;

/// Liest die Listen aus einer Datei. Das Format zeigt sich am Inhalt, der Name
/// hilft nur bei CSV und als Name der Liste.
ImportSource readListsFile(String fileName, Uint8List bytes) =>
    bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4b && bytes[2] == 3
        ? _readZip(bytes)
        : readListsText(_decode(bytes), fileName: fileName);

/// Liest die Listen aus [text], etwa eingefügt aus einer anderen App.
ImportSource readListsText(String text, {String fileName = ''}) {
  text = text.replaceFirst('\uFEFF', '');
  final dot = fileName.lastIndexOf('.');
  final name = dot > 0 ? fileName.substring(0, dot) : fileName;
  final ending = dot > 0 ? fileName.substring(dot).toLowerCase() : '';
  final source = _read(text, name, ending);
  final lists = tidy(source.lists, own: source.own);
  if (lists.isEmpty) throw _unknown;
  for (final l in lists) {
    if (l.name.isEmpty) l.name = name;
  }
  return ImportSource(source.format, lists,
      skipped: source.skipped, own: source.own);
}

ImportSource _read(String text, String name, String ending) {
  final start = text.trimLeft();
  if (start.startsWith('{') ||
      start.startsWith('[') && !start.startsWith(RegExp(r'\[[ xX]?\]'))) {
    try {
      final source = readJson(jsonDecode(text));
      if (source != null) return source;
      throw const ImportException('Dieses JSON-Format kennt die App nicht.');
    } on FormatException {
      if (ending == '.json') {
        throw const ImportException('Die JSON-Datei ist beschädigt.');
      }
      // Dann eben Text, der mit einer Klammer beginnt.
    }
  }
  if (start.startsWith(RegExp('BEGIN:VCALENDAR', caseSensitive: false))) {
    return readIcs(text, name);
  }
  return readCsv(text, name, certain: ending == '.csv') ?? readText(text);
}

/// Sicherungen kommen oft als ZIP, bei Google Takeout und Todoist mit einer
/// Datei je Liste. Was darin keine Liste ist, zählt nicht.
ImportSource _readZip(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const ImportException('Die ZIP-Datei ist beschädigt.');
  }
  final formats = <String>{};
  final lists = <TransferList>[];
  var skipped = 0;
  var unpacked = 0;
  for (final f in zip.files) {
    final name = f.name.split('/').last;
    if (!f.isFile ||
        name.startsWith('.') ||
        !RegExp(r'\.(json|csv|txt|md|markdown|ics)$', caseSensitive: false)
            .hasMatch(name)) {
      continue;
    }
    unpacked += f.size;
    if (unpacked > _maxUnpacked) {
      throw const ImportException('Die ZIP-Datei ist zu groß.');
    }
    try {
      final source = readListsText(_decode(f.content), fileName: name);
      // Liesmich-Dateien und fremde Tabellen, nicht als Liste zu erkennen.
      if (source.format == plainText ||
          name.toLowerCase().endsWith('.csv') && source.format == markdown) {
        continue;
      }
      formats.add(source.format);
      lists.addAll(source.lists);
      skipped += source.skipped;
    } on ImportException {
      continue;
    }
  }
  if (lists.isEmpty) throw _unknown;
  return ImportSource(formats.join(', '), lists, skipped: skipped);
}

/// UTF-8, UTF-16 mit Kennung (Outlook) oder sonst Windows-1252.
String _decode(Uint8List b) {
  if (b.length >= 2 &&
      (b[0] == 0xff && b[1] == 0xfe || b[0] == 0xfe && b[1] == 0xff)) {
    final little = b[0] == 0xff;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2)
        little ? b[i] | b[i + 1] << 8 : b[i] << 8 | b[i + 1],
    ]);
  }
  try {
    return utf8.decode(b);
  } on FormatException {
    if (b.contains(0)) throw _unknown;
    return String.fromCharCodes([
      for (final c in b)
        c >= 0x80 && c < 0xa0 ? _windows1252.codeUnitAt(c - 0x80) : c,
    ]);
  }
}

const _windows1252 = '€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f'
    '\u0090‘’“”•–—˜™š›œ\u009džŸ';
