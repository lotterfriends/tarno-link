import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'page_fetch.dart';
import 'page_images.dart';
import 'recipe_import.dart';
import 'recipe_page.dart';

const canFetchPages = true;

const _maxBytes = 8 * 1024 * 1024;
const _maxRedirects = 5;

/// Nennt eine Seite aus dem Internet ([page]) Bilder im Heimnetz, werden sie
/// nicht abgerufen: Sonst könnte sie Geräte dort Befehle ausführen lassen.
Future<Fetched> fetchDirect(Uri url, FetchKind kind, {Uri? page}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'Mozilla/5.0 (compatible; TarnoLink)';
  try {
    return await _fetch(client, url, kind, page)
        .timeout(const Duration(seconds: 20));
  } on ImportException {
    rethrow;
  } catch (e) {
    debugPrint('Seite nicht abrufbar: $e');
    throw const ImportException('Die Seite ist nicht erreichbar.');
  } finally {
    client.close(force: true);
  }
}

Future<Fetched> _fetch(HttpClient client, Uri url, FetchKind kind, Uri? page) async {
  final public = page != null && !await _isLocal(asciiHost(page.host));
  late HttpClientResponse response;
  for (var i = 0;; i++) {
    if (!url.isScheme('http') && !url.isScheme('https') || i > _maxRedirects) {
      throw const ImportException('Die Seite ist nicht erreichbar.');
    }
    // Umlaute im Namen kennt HttpClient nicht.
    url = url.replace(host: asciiHost(url.host));
    if (public && await _isLocal(url.host)) {
      throw const ImportException('Das Bild liegt nicht im Internet.');
    }
    final request = await client.getUrl(url);
    request
      ..followRedirects = false
      ..headers.set(HttpHeaders.acceptLanguageHeader, 'de,en;q=0.5');
    response = await request.close();
    final target = response.headers.value(HttpHeaders.locationHeader);
    if (response.statusCode < 300 ||
        response.statusCode >= 400 ||
        target == null) {
      break;
    }
    await response.drain<void>();
    url = url.resolve(target);
  }
  if (response.statusCode != 200) {
    throw ImportException(
        'Die Seite lässt sich nicht abrufen (Fehler ${response.statusCode}).');
  }
  final body = BytesBuilder(copy: false);
  await for (final chunk in response) {
    body.add(chunk);
    if (body.length > _maxBytes) {
      throw const ImportException('Die Seite ist zu groß.');
    }
  }
  final bytes = body.takeBytes();
  if (kind == FetchKind.image ||
      kind == FetchKind.images &&
          response.headers.contentType?.primaryType == 'image') {
    return (url: url, blocks: const <String>[], tags: const <String>[], bytes: bytes);
  }
  final charset = response.headers.contentType?.charset?.toLowerCase();
  final html = charset == 'iso-8859-1' || charset == 'windows-1252'
      ? latin1.decode(bytes)
      : utf8.decode(bytes, allowMalformed: true);
  return (
    url: url,
    blocks: jsonLdBlocks(html),
    tags: kind == FetchKind.images ? imageTags(html) : const <String>[],
    bytes: null,
  );
}

/// Führt [host] ins eigene Netz oder auf das Gerät selbst?
Future<bool> _isLocal(String host) async =>
    (await InternetAddress.lookup(host)).any(isLocalAddress);

bool isLocalAddress(InternetAddress address) {
  var b = address.rawAddress;
  // IPv4 in IPv6 (::ffff:a.b.c.d)
  if (b.length == 16 && b.take(10).every((x) => x == 0) && b[10] == 255) {
    b = b.sublist(12);
  }
  if (b.length == 4) {
    return switch ((b[0], b[1])) {
      (0 || 10 || 127, _) || (192, 168) || (169, 254) => true,
      (172, final x) => x >= 16 && x < 32,
      (100, final x) => x >= 64 && x < 128,
      (final x, _) => x >= 224,
    };
  }
  // Alles außerhalb der öffentlichen Adressen (2000::/3).
  return b[0] & 0xe0 != 0x20;
}
