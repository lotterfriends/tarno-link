import 'dart:typed_data';

// Seiten anderer Anbieter ohne Umweg über den Server abrufen.
export 'page_fetch_io.dart'
    if (dart.library.js_interop) 'page_fetch_web.dart';

/// Was abgerufen wird: das Rezept einer Seite, ihre Bilder oder ein Bild.
enum FetchKind { recipe, images, image }

/// JSON-LD-Blöcke einer Seite und, für [FetchKind.images], die Tags ihrer
/// Bilder; [bytes] ist der Inhalt, wenn es ein Bild ist. [url] ist die Adresse
/// nach Weiterleitungen.
typedef Fetched = ({
  Uri url,
  List<String> blocks,
  List<String> tags,
  Uint8List? bytes
});

/// [page] ist die Seite, die ein Bild nennt.
typedef PageFetch = Future<Fetched> Function(Uri url, FetchKind kind,
    {Uri? page});
