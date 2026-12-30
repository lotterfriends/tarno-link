import 'package:web/web.dart' as web;

/// Liefert ein Tarno-Link-Server die Web-App aus, markiert er die `index.html`
/// mit `<meta name="tarno-sync-url" content="same-origin">`. Dann ist
/// derselbe Server (inkl. Unterpfad aus `<base href>`) der passende
/// Sync-Server. Ohne Markierung (z. B. GitHub Pages) `null`.
String? hostingServerUrl() {
  final meta = web.document.querySelector('meta[name="tarno-sync-url"]');
  if (meta == null) return null;
  final content = meta.getAttribute('content') ?? '';
  if (content.isNotEmpty && content != 'same-origin') return content;
  final base = Uri.parse(web.document.baseURI);
  return '${base.origin}${base.path}';
}

/// Der Server, der diese Web-App ausgeliefert hat, nimmt keine neuen Familien
/// auf (`NEW_FAMILIES=off`).
bool get newFamiliesClosed =>
    web.document.querySelector('meta[name="tarno-new-families"][content="off"]') !=
    null;

/// Einladungslink, mit dem die Webapp geöffnet wurde. Der Code verschwindet
/// gleich aus der Adresszeile und dem Verlauf.
String? takeInviteLink() {
  final link = web.window.location.href;
  if (!link.contains('#einladung=')) return null;
  web.window.history
      .replaceState(null, '', link.substring(0, link.indexOf('#')));
  return link;
}
