import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'release.dart';

/// Lädt das APK in den Cache der App, prüft Größe und SHA-256 und übergibt es
/// dem Paketinstaller des Systems (AppUpdate.kt); der fragt nach.
class UpdatePlatform {
  static const _native = MethodChannel('tarnolink/update');
  static const _timeout = Duration(seconds: 20);

  /// Ohne neue Daten gilt ein Download nach dieser Zeit als hängengeblieben.
  static const _stallTimeout = Duration(seconds: 60);

  /// Entwicklungs-Builds sind anders signiert und aktualisieren sich nicht.
  bool get supported => Platform.isAndroid && kReleaseMode;

  @visibleForOverriding
  Future<String> directory() async =>
      (await _native.invokeMethod<String>('dir'))!;

  /// Liest JSON von der GitHub-API.
  Future<Object?> fetch(Uri url) => _guard(() => _get(url, (response) async {
        switch (response.statusCode) {
          case HttpStatus.ok:
          case HttpStatus.notFound:
            // Noch kein Release veröffentlicht.
            break;
          // Ohne Anmeldung sind es 60 Abfragen pro Stunde und Anschluss.
          case HttpStatus.forbidden || HttpStatus.tooManyRequests:
            throw UpdateException('Zu viele Abfragen von diesem Anschluss. '
                'Bitte später noch einmal suchen.');
          default:
            throw UpdateException(
                'GitHub antwortet mit Fehler ${response.statusCode}');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(_timeout)) {
          bytes.add(chunk);
          if (bytes.length > 4 * 1024 * 1024) {
            throw const FormatException('zu groß');
          }
        }
        return jsonDecode(utf8.decode(bytes.takeBytes()));
      }));

  /// Liefert den Pfad der fertigen Datei; eine schon vollständig geladene wird
  /// wiederverwendet.
  Future<String> download(AppRelease release,
          {required void Function(double progress) onProgress}) =>
      _guard(() async {
        final target = File('${await directory()}/${release.file}');
        if (await target.exists() &&
            await _sha256Of(target.openRead()) == release.sha256) {
          return target.path;
        }
        final part = File('${target.path}.part');
        try {
          await _get(release.url, (response) async {
            if (response.statusCode != HttpStatus.ok) {
              throw UpdateException(
                  'Download fehlgeschlagen (Fehler ${response.statusCode})');
            }
            final out = await part.open(mode: FileMode.write);
            try {
              var received = 0;
              var shown = -1;
              await for (final chunk in response.timeout(_stallTimeout)) {
                received += chunk.length;
                if (received > release.size) break;
                await out.writeFrom(chunk);
                final percent = received * 100 ~/ release.size;
                if (percent != shown) {
                  shown = percent;
                  onProgress(received / release.size);
                }
              }
            } finally {
              await out.close();
            }
          });
          if (await part.length() != release.size ||
              await _sha256Of(part.openRead()) != release.sha256) {
            throw UpdateException('Die heruntergeladene Datei ist beschädigt. '
                'Bitte noch einmal versuchen.');
          }
          await part.rename(target.path);
          return target.path;
        } finally {
          if (await part.exists()) await part.delete();
        }
      });

  Future<void> install(String path) =>
      _guard(() => _native.invokeMethod<void>('install', path));

  /// Räumt das APK der inzwischen installierten Version weg.
  Future<void> cleanup() async {
    try {
      await for (final file in Directory(await directory()).list()) {
        await file.delete();
      }
    } on Exception catch (e) {
      debugPrint('Update: Aufräumen fehlgeschlagen: $e');
    }
  }

  static Future<T> _get<T>(
      Uri url, Future<T> Function(HttpClientResponse response) read) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final request = await client.getUrl(url).timeout(_timeout);
      return await read(await request.close().timeout(_timeout));
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _sha256Of(Stream<List<int>> data) async {
    final sink = Sha256().newHashSink();
    await data.forEach(sink.add);
    sink.close();
    return [
      for (final b in (await sink.hash()).bytes)
        b.toRadixString(16).padLeft(2, '0')
    ].join();
  }

  /// Übersetzt Netz- und Dateifehler in Meldungen für die Anzeige.
  static Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on TimeoutException {
      throw UpdateException('GitHub antwortet nicht');
    } on SocketException {
      throw UpdateException('Keine Verbindung zu GitHub');
    } on TlsException {
      throw UpdateException('Keine sichere Verbindung zu GitHub');
    } on HttpException {
      throw UpdateException('Die Verbindung wurde unterbrochen');
    } on FormatException {
      throw UpdateException('Unerwartete Antwort von GitHub');
    } on FileSystemException {
      throw UpdateException('Die Datei konnte nicht gespeichert werden');
    } on PlatformException catch (e) {
      throw UpdateException(e.message ?? 'Installation fehlgeschlagen');
    }
  }
}
