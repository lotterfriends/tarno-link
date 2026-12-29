// Test gegen einen laufenden Server:
//
//   (cd ../server && STORE=memory PORT=18080 npm run dev) &
//   SYNC_TEST_URL=http://127.0.0.1:18080 flutter test test/sync_integration_test.dart
//
// Ohne SYNC_TEST_URL wird er übersprungen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/sync/sync_crypto.dart';
import 'package:tarno_link/sync/sync_records.dart';
import 'package:tarno_link/sync/sync_service.dart';

/// Speicher eines Geräts.
class FakeStorage implements SyncStore {
  Map<String, String> records = {};
  String? state;
  Future<void> _lock = Future.value();

  @override
  Future<T> exclusive<T>(Future<T> Function() action) {
    final r = _lock.then((_) => action());
    _lock = r.then((_) {}, onError: (_) {});
    return r;
  }

  @override
  Future<AppData> load() async {
    final d = AppData();
    records.forEach((name, json) => applyRecord(d, name, jsonDecode(json)));
    return d;
  }

  @override
  Future<void> saveAll(AppData data) async => records = recordsOf(data);

  @override
  Future<String?> loadSyncState() async => state;

  @override
  Future<void> saveSyncState(String? json) async => state = json;
}

class FakeDevice {
  final storage = FakeStorage();
  late final sync =
      SyncService(storage, networkChanges: () => const Stream.empty());

  Future<void> edit(void Function(AppData d) change) async {
    await storage.exclusive(() async {
      final d = await storage.load();
      change(d);
      await storage.saveAll(d);
    });
    sync.localChanged();
  }
}

Future<void> waitFor(bool Function() cond, String reason) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    if (sw.elapsed > const Duration(seconds: 5)) fail('Zeit um: $reason');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

ListItem item(String id, {bool done = false}) =>
    ListItem(id: id, sort: 1, listId: 'l', text: id, done: done);

void main() {
  final url = Platform.environment['SYNC_TEST_URL'];

  test('Zwei Geräte: Abgleich, gleichzeitig offline, Löschen, Beenden',
      () async {
    final a = FakeDevice();
    final b = FakeDevice();
    addTearDown(a.sync.dispose);
    final code = SyncCrypto.generateCode();
    await a.edit((d) => d
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'))
      ..put(Child(id: 'k', sort: 1, name: 'Mia', photo: 'A' * 40960))
      ..put(item('milch')));
    await b.edit((d) => d.put(item('nurB')));
    await a.sync.enable(url: url!, code: code, join: false);
    await waitFor(() => a.sync.status == SyncStatus.online, 'A online');
    await b.sync.enable(url: url, code: code, join: true);
    bool same() =>
        a.storage.records.length == b.storage.records.length &&
        a.storage.records.entries
            .every((e) => b.storage.records[e.key] == e.value);
    await waitFor(() => a.storage.records.length == 4 && same(),
        'beide Stände zusammengeführt, auch das Bild');

    // Im Laden ohne Netz abhaken, während zu Hause etwas dazukommt.
    b.sync.dispose();
    await a.edit((d) => d.put(item('brot')));
    final b2 = SyncService(b.storage, networkChanges: () => const Stream.empty());
    addTearDown(b2.dispose);
    final offline = await b.storage.load()
      ..put(item('milch', done: true));
    await b.storage.saveAll(offline);
    await b2.start();
    await waitFor(
        () =>
            same() &&
            a.storage.records.length == 5 &&
            a.storage.records['i:milch']!.contains('"done":true'),
        'beide Änderungen bleiben erhalten');

    await a.edit((d) => d.delete(d.list('l')!));
    await waitFor(() => b.storage.records.keys.join() == 'k:k', 'gelöscht');

    expect(await a.sync.disable(deleteRemote: true), isTrue);
    await waitFor(() => !b2.enabled, 'B erfährt vom Ende');
    expect(b2.notice, isNotNull);
    expect(b.storage.records, isNotEmpty);
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);
}
