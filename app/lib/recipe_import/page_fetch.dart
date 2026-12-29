import 'dart:typed_data';

// Seiten anderer Anbieter ohne Umweg über den Server abrufen.
export 'page_fetch_io.dart'
    if (dart.library.js_interop) 'page_fetch_web.dart';

/// JSON-LD-Blöcke einer Seite bzw. der Inhalt eines Bildes.
typedef Fetched = ({List<String> blocks, Uint8List? bytes});

typedef PageFetch = Future<Fetched> Function(Uri url, {required bool image});
