import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'page_fetch.dart';
import 'recipe_import.dart';
import 'recipe_page.dart';

const canFetchPages = true;

const _maxBytes = 8 * 1024 * 1024;

Future<Fetched> fetchDirect(Uri url, {required bool image}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..userAgent = 'Mozilla/5.0 (compatible; TarnoLink)';
  try {
    return await _fetch(client, url, image)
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

Future<Fetched> _fetch(HttpClient client, Uri url, bool image) async {
  final request = await client.getUrl(url);
  request.headers.set(HttpHeaders.acceptLanguageHeader, 'de,en;q=0.5');
  final response = await request.close();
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
  if (image) return (blocks: const <String>[], bytes: bytes);
  final charset = response.headers.contentType?.charset?.toLowerCase();
  final html = charset == 'iso-8859-1' || charset == 'windows-1252'
      ? latin1.decode(bytes)
      : utf8.decode(bytes, allowMalformed: true);
  return (blocks: jsonLdBlocks(html), bytes: null);
}
