import 'dart:io';

import 'package:cryptography/dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tarno_link/update/release.dart';
import 'package:tarno_link/update/update_platform.dart';
import 'package:tarno_link/update/update_service.dart';
import 'package:tarno_link/widgets/update_tiles.dart';

const _base =
    'https://github.com/lotterfriends/tarno-link/releases/download/v1.10.0';

/// Antwort von GitHub, gekürzt.
Map<String, Object?> release(
        {String url = '$_base/tarno-link-1.10.0.apk',
        Object? digest,
        int size = 100}) =>
    {
      'tag_name': 'v1.10.0',
      'assets': [
        {
          'browser_download_url': '$_base/tarno-link-server-1.10.0.zip',
          'size': 5,
          'digest': 'sha256:${'cd' * 32}',
        },
        {
          'browser_download_url': url,
          'size': size,
          'digest': digest ?? 'sha256:${'ab' * 32}',
        },
      ],
    };

class FakePlatform extends UpdatePlatform {
  FakePlatform([this.answer]);
  Object? answer;
  int fetched = 0;
  String? installed;

  @override
  bool get supported => true;

  @override
  Future<Object?> fetch(Uri url) async {
    fetched++;
    return answer ?? (throw UpdateException('Keine Verbindung zu GitHub'));
  }

  @override
  Future<String> download(AppRelease release,
          {required void Function(double progress) onProgress}) async =>
      '/x/${release.file}';

  @override
  Future<void> install(String path) async => installed = path;

  @override
  Future<void> cleanup() async {}
}

class LocalPlatform extends UpdatePlatform {
  LocalPlatform(this.dir);
  final Directory dir;

  @override
  Future<String> directory() async => dir.path;
}

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  test('Release: nur ein passendes APK von GitHub mit Prüfsumme', () {
    final found = AppRelease.fromGitHub(release())!;
    expect(found.version, '1.10.0');
    expect(found.file, 'tarno-link-1.10.0.apk');
    expect(found.isNewerThan('1.9.3'), isTrue);
    expect(found.isNewerThan('1.10'), isFalse);
    expect(found.isNewerThan('1.10.1'), isFalse);
    expect(AppRelease.fromJson(found.toJson())!.url, found.url);
    for (final bad in [
      release(url: 'https://example.org/tarno-link-1.10.0.apk'),
      release(url: 'http://github.com/tarno-link-1.10.0.apk'),
      release(url: '$_base/anderes-1.10.0.apk'),
      release(digest: 'sha256:kurz'),
      release(size: 0),
      {'message': 'Not Found'},
      null,
    ]) {
      expect(AppRelease.fromGitHub(bad), isNull, reason: '$bad');
    }
  });

  test('Fund wird gemerkt und nach dem Update vergessen', () async {
    UpdateService service(String version, [Object? answer]) => UpdateService(
        platform: FakePlatform(answer), installedVersion: () async => version);
    final a = service('0.3.0', release());
    await a.start();
    expect(await a.check(), isTrue);
    final b = service('0.3.0');
    await b.start();
    expect(b.available?.version, '1.10.0');
    // Ohne Netz bleibt der Fund bestehen.
    expect(await b.check(), isFalse);
    expect(b.error, 'Keine Verbindung zu GitHub');
    expect(b.available, isNotNull);
    final c = service('1.10.0');
    await c.start();
    expect(c.available, isNull);
    for (final s in [a, b, c]) {
      s.dispose();
    }
  });

  testWidgets('Sucht von selbst, höchstens alle 12 Stunden, und nur an',
      (tester) async {
    var now = DateTime(2027, 1, 1, 9);
    final platform = FakePlatform(release());
    final s = UpdateService(
        platform: platform,
        installedVersion: () async => '1.10.0',
        now: () => now);
    await s.start();
    await tester.pump(const Duration(seconds: 11));
    expect(platform.fetched, 1);
    await tester.pump(const Duration(hours: 1));
    expect(platform.fetched, 1);
    now = now.add(const Duration(hours: 13));
    await tester.pump(const Duration(hours: 1));
    expect(platform.fetched, 2);
    await s.setAuto(false);
    now = now.add(const Duration(hours: 13));
    await tester.pump(const Duration(hours: 1));
    expect(platform.fetched, 2);
    s.dispose();
  });

  testWidgets('Einstellungen: Version, suchen, installieren', (tester) async {
    final platform = FakePlatform(release(size: 60 * 1024 * 1024));
    final s = UpdateService(
        platform: platform, installedVersion: () async => '0.3.0');
    await s.start();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: UpdateTiles(service: s)))));
    expect(find.text('Version 0.3.0'), findsOneWidget);
    await tester.tap(find.text('Suchen'));
    await tester.pumpAndSettle();
    expect(find.text('Version 1.10.0 ist verfügbar'), findsOneWidget);
    expect(find.text('60,0 MB'), findsOneWidget);
    await tester.tap(find.text('Installieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Installieren').last);
    await tester.pumpAndSettle();
    expect(platform.installed, '/x/tarno-link-1.10.0.apk');
    await tester.pumpWidget(const SizedBox());
    s.dispose();
  });

  group('Download', () {
    late HttpServer server;
    late Directory dir;
    final body = List.generate(300000, (i) => i % 251);
    final sha = const DartSha256()
        .hashSync(body)
        .bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    var requests = 0;

    setUp(() async {
      // flutter_test beantwortet sonst alle Anfragen mit 400.
      HttpOverrides.global = null;
      dir = await Directory.systemTemp.createTemp('tarno-update-');
      requests = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) {
        requests++;
        if (r.uri.path == '/fehlt.apk') {
          r.response.statusCode = 404;
        } else {
          r.response.add(body);
        }
        r.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    Future<String> download({String? sha256, int? size, String? file}) =>
        LocalPlatform(dir).download(
            AppRelease(
                version: '1.0.0',
                url: Uri.parse('http://127.0.0.1:${server.port}/${file ?? 'a.apk'}'),
                size: size ?? body.length,
                sha256: sha256 ?? sha),
            onProgress: (_) {});

    test('prüft die Datei und lädt sie nur einmal', () async {
      final path = await download();
      expect(File(path).readAsBytesSync(), body);
      expect(await download(), path);
      expect(requests, 1);
    });

    test('verwirft Beschädigtes, ohne Reste', () async {
      for (final bad in [
        () => download(sha256: 'ab' * 32),
        () => download(size: body.length - 1),
        () => download(size: body.length + 1),
        () => download(file: 'fehlt.apk'),
      ]) {
        await expectLater(bad(), throwsA(isA<UpdateException>()));
      }
      expect(dir.listSync(), isEmpty);
    });
  });
}
