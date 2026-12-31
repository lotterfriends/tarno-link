// Test gegen einen laufenden Server:
//
//   (cd ../server && STORE=memory PORT=18080 CONNECTS_PER_IP_PER_MINUTE=0 npm run dev) &
//   SYNC_TEST_URL=http://127.0.0.1:18080 flutter test test/sync_integration_test.dart
//
// Ohne SYNC_TEST_URL wird er übersprungen.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:tarno_link/accounts.dart';
import 'package:tarno_link/activity.dart';
import 'package:tarno_link/app_state.dart';
import 'package:tarno_link/format.dart';
import 'package:tarno_link/item_images.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/notifier.dart';
import 'package:tarno_link/permissions.dart';
import 'package:tarno_link/repository.dart';
import 'package:tarno_link/shared_list.dart';
import 'package:tarno_link/sync/account_client.dart';
import 'package:tarno_link/sync/sync_crypto.dart';
import 'package:tarno_link/sync/sync_records.dart';
import 'package:tarno_link/sync/sync_service.dart';
import 'package:tarno_link/sync/tab_coordination.dart';
import 'package:tarno_link/wall_time.dart';

import 'memory_images.dart';

/// Speicher eines Geräts.
class FakeStorage implements SyncStore {
  @override
  final images = MemoryImages();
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

/// Tabs eines Browsers: gemeinsame Nachrichten, einer hat die Verbindung.
class FakeTabs {
  final _all = <FakeTab>[];
  Future<void> _lock = Future.value();

  Future<void Function()> lock(String name) {
    final before = _lock;
    final released = Completer<void>();
    _lock = released.future;
    return before.then((_) => () {
          if (!released.isCompleted) released.complete();
        });
  }
}

class FakeTab implements TabChannel {
  FakeTab(this._tabs) {
    _tabs._all.add(this);
  }
  final FakeTabs _tabs;
  final _messages = StreamController<String>();

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void send(String message) {
    for (final t in _tabs._all) {
      if (t != this) t._messages.add(message);
    }
  }

  @override
  void close() => _tabs._all.remove(this);
}

class FakeNotifier extends Notifier {
  FakeNotifier(this.shown);
  final List<String> shown;

  @override
  Future<bool> request() async => true;

  @override
  Future<void> show(NoticeChannel channel, Notice notice) async =>
      shown.add('${notice.title} / ${notice.body}');

  @override
  Future<void> setBackgroundSync(bool active) async {}
}

/// Ein Gerät mit der ganzen App dahinter, nur ohne Oberfläche.
class FakePhone {
  FakePhone._();
  final shown = <String>[];

  /// Jedes Gerät hat seinen eigenen Speicher.
  final prefs = InMemorySharedPreferencesAsync.empty();
  final images = MemoryImages();
  late final repo = _repository(prefs, images);
  late final state = _app(AppData());

  AppState _app(AppData data) => AppState(repo, data,
      notify: true,
      notifyEvents: true,
      notifier: FakeNotifier(shown),
      networkChanges: () => const Stream.empty());

  /// Nach [stop]: die App mit demselben Speicher.
  AppState restart() {
    final state = _app(AppData());
    addTearDown(state.dispose);
    return state;
  }

  static Repository _repository(
      SharedPreferencesAsyncPlatform prefs, MemoryImages images) {
    SharedPreferencesAsyncPlatform.instance = prefs;
    // Merkt sich den Speicher, der beim Anlegen gilt.
    return Repository(images: images);
  }

  /// Alles, was im Speicher des Geräts steht.
  Future<String> stored() async => jsonEncode(await prefs.getPreferences(
      const GetPreferencesParameters(filter: PreferencesFilters()),
      const SharedPreferencesOptions()));

  bool _stopped = false;

  /// Beendet die App, der Speicher bleibt.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    state.dispose();
  }

  static Future<FakePhone> start() async {
    final phone = FakePhone._();
    addTearDown(phone.stop);
    await phone.state.startSync();
    return phone;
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

  setUpAll(() => initializeDateFormatting('de_DE'));

  test('Zwei Geräte: Abgleich, gleichzeitig offline, Löschen',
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
    await a.edit((d) => d
      ..put(item('brot'))
      ..addTag('l', 'Brot'));
    final b2 = SyncService(b.storage, networkChanges: () => const Stream.empty());
    addTearDown(b2.dispose);
    final offline = await b.storage.load()
      ..put(item('milch', done: true))
      ..addTag('l', 'Kühlregal');
    await b.storage.saveAll(offline);
    await b2.start();
    await waitFor(
        () =>
            same() &&
            a.storage.records.length == 7 &&
            a.storage.records['i:milch']!.contains('"done":true'),
        'beide Änderungen bleiben erhalten');

    await a.edit((d) => d.delete(d.list('l')!));
    await waitFor(() => b.storage.records.keys.join() == 'k:k', 'gelöscht');

  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Module gelten für die ganze Familie', () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    bool cooking(FakePhone p) => p.state.data.isOn(AppModule.cooking);
    final off = ModuleSwitch(AppModule.cooking, sort: 1, on: false);
    final a = await FakePhone.start();
    await a.state.accounts.register(
        server: server,
        user: 'modul$suffix',
        password: 'langes passwort',
        name: 'Anna');
    await a.state.put(const Recipe(id: 'r', sort: 1, name: 'Suppe', servings: 2));

    // Wer dazukommt, bringt seine eigene Einstellung nicht mit.
    final link = parseInvite(await a.state.accounts.invite(Role.child))!;
    final b = await FakePhone.start();
    await b.state.put(off);
    await b.state.accounts.register(
        server: server,
        user: 'modulkind$suffix',
        password: 'langes passwort',
        name: 'Mia',
        invite: link.code);
    await waitFor(() => b.state.data.recipes.isNotEmpty, 'Rezept bei B');
    expect(cooking(b), isTrue);
    expect(b.state.can(Permission.manageModules), isFalse);

    await a.state.put(off);
    await waitFor(() => !cooking(b), 'bei B aus');
    expect(b.state.data.recipes, hasLength(1));
    await a.state.put(ModuleSwitch(AppModule.cooking, sort: 1, on: true));
    await waitFor(() => cooking(b), 'bei B wieder an');

    // Dieselbe Familie unter anderer Adresse: Noch nicht Übertragenes bleibt.
    a.state.pauseSync();
    await a.state.put(off);
    await a.state.accounts.login(
        server: (url: '$url/', key: null),
        user: 'modul$suffix',
        password: 'langes passwort');
    expect(cooking(a), isFalse);
    await waitFor(() => !cooking(b), 'bei B wieder aus');
    a.stop();
    b.stop();
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Bilder an Einträgen: abgleichen, umziehen, nachholen, aufräumen',
      () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final a = await FakePhone.start();
    await a.state.accounts.register(
        server: server,
        user: 'bild$suffix',
        password: 'langes passwort',
        name: 'Anna');
    await a.state.put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'));
    final jpeg = base64Encode(List.generate(120000, (i) => i * i & 255));
    final image = NewItemImage(jpeg);
    await a.state.update(images: image.contents, (d) {
      d.put(item('milch'));
      image.addTo(d, item('milch'));
    });
    // Im Speicher mit der engen Grenze des Browsers steht kein Inhalt.
    expect((await a.stored()).length, lessThan(20000));

    final link = parseInvite(await a.state.accounts.invite(Role.child))!;
    final b = await FakePhone.start();
    await b.state.accounts.register(
        server: server,
        user: 'kind$suffix',
        password: 'langes passwort',
        name: 'Mia',
        invite: link.code);
    List<ItemImage> onB() => [
          for (final i in b.state.data.items) ...b.state.data.imagesOf(i),
        ];
    await waitFor(() => onB().isNotEmpty, 'Bild bei B');
    expect(await b.state.loadImage(onB().single), base64Decode(jpeg));

    // Verloren gegangene Inhalte kommen beim nächsten Start wieder.
    b.stop();
    b.images.contents.clear();
    final b2 = b.restart();
    await b2.startSync();
    await waitFor(() => b.images.contents.length == image.contents.length,
        'Inhalte nachgeholt');

    // Nur für Eltern: Das Kind bekommt weder Eintrag noch Bild.
    await waitFor(() => a.state.parents.sync.status == SyncStatus.online,
        'Bereich der Eltern');
    await a.state.update((d) => d.setAudience(d.list('l')!, Audience.parents));
    await waitFor(() => b2.data.imageParts.isEmpty, 'Bild bei B weg');
    final kept = a.state.data.imagesOf(a.state.data.items.single).single;
    expect(await a.state.loadImage(kept), base64Decode(jpeg));
    await waitFor(() => b2.data.items.isEmpty, 'Eintrag bei B weg');
    // Erst nach einem Tag weg: Das Löschen lässt sich noch zurücknehmen.
    final later = DateTime.now().add(const Duration(days: 2));
    await b.repo.tidyImages();
    expect(b.images.contents, isNotEmpty);
    await b.repo.tidyImages(now: later);
    expect(b.images.contents, isEmpty);
    await a.repo.tidyImages();
    await a.repo.tidyImages(now: later);
    expect(a.images.contents, hasLength(image.contents.length));
    // Auch im neuen Bereich ist alles beim Server angekommen.
    for (var i = 0; await a.state.hasPending(); i++) {
      if (i > 100) fail('Bilder nicht hochgeladen');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    await a.state.clear();
    expect(a.images.contents, isEmpty);
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Viele Bilder auf einmal passen nicht in eine Nachricht', () async {
    final a = FakeDevice();
    addTearDown(a.sync.dispose);
    // Zusammen über den 4 MB, bei denen der Server trennt.
    await a.edit((d) {
      for (var i = 0; i < 110; i++) {
        d.put(Recipe(id: 'r$i', sort: i, name: '$i', photo: 'A' * 40960));
      }
    });
    await a.sync.enable(
        url: url!, code: SyncCrypto.generateCode(), join: false);
    await waitFor(
        () =>
            a.storage.state != null &&
            SyncState.fromJson(
                    jsonDecode(a.storage.state!) as Map<String, dynamic>)
                .pending
                .isEmpty,
        'alles hochgeladen');
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Familie: gründen, Kind einladen, abhaken, Zugang verlieren', () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final a = await FakePhone.start();
    await a.state.put(const Child(id: 'k', sort: 1, name: 'Mia'));
    await a.state.accounts.register(
        server: server,
        user: 'anna$suffix',
        password: 'langes passwort',
        name: 'Anna');
    await a.state.put(const PlannerList(id: 'l', sort: 1, name: 'Supermarkt'));
    await a.state.put(item('Milch'));
    await a.state.put(item('Brot'));

    final link =
        parseInvite(await a.state.accounts.invite(Role.child, childId: 'k'))!;
    expect(SyncService.wsUri(link.url!), SyncService.wsUri(url));
    final b = await FakePhone.start();
    await b.state.accounts.register(
        server: server,
        user: 'mia$suffix',
        password: 'noch ein passwort',
        name: 'Mia',
        invite: link.code);
    final mia = b.state.sync.account!;
    await waitFor(() => b.state.data.items.length == 2, 'Mia sieht die Liste');
    await waitFor(() => a.state.data.member(mia.id) != null, 'Anna sieht Mia');
    expect(a.state.data.member(mia.id)!.childId, 'k');
    expect(a.state.data.parents.map((m) => m.name), ['Anna']);
    expect(b.state.can(Permission.manageFamily), isFalse);

    // Wer die App offen hat, sehen nur alle, die sie auch offen haben.
    final kid = a.state.data.child('k')!;
    final anna = a.state.data.parents.single;
    a.state.opened();
    await waitFor(() => a.state.isOpenFor(anna), 'Anna sieht sich selbst');
    expect(a.state.isOpenFor(kid), isFalse);
    expect(b.state.sync.present, isEmpty);
    b.state.opened();
    await waitFor(() => a.state.isOpenFor(kid), 'Anna sieht Mia');
    await waitFor(() => b.state.isOpenFor(anna), 'Mia sieht Anna');
    b.state.pauseSync();
    await waitFor(() => !a.state.isOpenFor(kid), 'Mia ist weg');
    expect(b.state.sync.present, isEmpty);
    b.state.resumeSync();
    await waitFor(() => a.state.isOpenFor(kid), 'Mia ist zurück');

    // Fehlt das eigene Konto in den Daten, trägt es sich selbst ein.
    await b.state.accounts.logout();
    await waitFor(() => !a.state.isOpenFor(kid), 'Mia ist abgemeldet');
    await a.state.delete(a.state.data.member(mia.id)!);
    await b.state.accounts.login(
        server: server, user: 'mia$suffix', password: 'noch ein passwort');
    await waitFor(() => b.state.data.member(mia.id)?.name == 'mia$suffix',
        'Mia trägt sich ein');
    expect(b.state.data.member(mia.id)!.childRole, isTrue);
    await waitFor(() => a.state.data.member(mia.id) != null, 'Anna sieht das');
    await a.state.put(
        Member(id: mia.id, sort: 1, name: 'Mia', childId: 'k', childRole: true));
    await waitFor(
        () => b.state.data.member(mia.id)?.name == 'Mia', 'wieder verknüpft');
    expect(() => b.state.accounts.invite(Role.parent),
        throwsA(isA<AccountException>()));

    // Wer hat was wann abgehakt, mit Benachrichtigung nur für die anderen.
    final milk = b.state.data.items.firstWhere((i) => i.text == 'Milch');
    await b.state.setDone(milk, true);
    await waitFor(() => a.shown.isNotEmpty, 'Benachrichtigung');
    expect(a.shown, ['Mia hat abgehakt: Supermarkt / Milch']);
    expect(b.shown, isEmpty);
    final done = a.state.data.items.firstWhere((i) => i.done);
    expect(done.doneBy, mia.id);
    expect(DateTime.now().millisecondsSinceEpoch - done.doneAt!,
        inInclusiveRange(0, 60000));

    // Ein neuer Termin meldet sich einmal, eine Änderung daran nicht.
    a.shown.clear();
    final event = CalendarEvent(
        id: 'turnen',
        sort: newSort(),
        title: 'Turnen',
        start: parseWall('2031-01-07'),
        end: parseWall('2031-01-07'),
        allDay: true,
        by: mia.id);
    await b.state.put(event);
    await waitFor(() => a.shown.isNotEmpty, 'Benachrichtigung zum Termin');
    await b.state.put(event.copyWith(skip: ['2031-01-07']));
    await waitFor(() => a.state.data.event('turnen')!.skip.isNotEmpty,
        'geänderter Termin');
    expect(a.shown, [
      'Mia hat einen Termin eingetragen / Turnen: Di. 7. Jan. 2031',
    ]);
    expect(b.shown, isEmpty);

    // Wie von einer älteren App-Version: Die Rolle fehlt in den Daten. Das
    // nächste Gerät eines Elternteils trägt sie beim Verbinden nach.
    await a.state.put(Member(id: mia.id, sort: 1, name: 'Mia'));
    expect(a.state.data.parents, hasLength(2));

    // Neues Gerät: Was vorher war, meldet sich nicht.
    final a2 = await FakePhone.start();
    await expectLater(
        a2.state.accounts
            .login(server: server, user: 'anna$suffix', password: 'falsch'),
        throwsA(isA<AccountException>()));
    await a2.state.accounts.login(
        server: server, user: 'anna$suffix', password: 'langes passwort');
    await waitFor(() => a2.state.data.items.length == 2, 'Annas zweites Gerät');
    expect(a2.shown, isEmpty);

    // Die Akzentfarbe gilt auf allen Geräten des Kontos, nicht für andere.
    await a.state.setAccent(0xE5575F);
    await waitFor(() => a2.state.accent == 0xE5575F, 'Annas Akzentfarbe');
    await waitFor(
        () => b.state.data
            .member(a.state.sync.account!.id)
            ?.accent == 0xE5575F,
        'Mia hat denselben Stand');
    expect(b.state.accent, isNull);

    // Fehlt das eigene Mitglied noch, geht die Wahl nicht verloren. Danach
    // steht sie nur beim Konto, nicht mehr auf dem Gerät.
    final member = a2.state.data.member(a2.state.sync.account!.id)!;
    a2.state.data.delete(member);
    await a2.state.setAccent(0x4CAF6A);
    expect(a2.state.accent, 0x4CAF6A);
    await a2.state.update((_) {});
    await waitFor(() => a.state.accent == 0x4CAF6A, 'nachgetragene Farbe');
    await waitFor(() => a2.state.localAccent == null, 'umgezogene Farbe');
    expect(a2.state.accent, 0x4CAF6A);
    await waitFor(
        () => a.state.data.parents.length == 1, 'Rolle nachgetragen');

    // Rolle geändert: gilt ab der nächsten Verbindung.
    await a.state.accounts.setRole(mia.id, Role.parent);
    await b.state.sync.syncNow(const Duration(seconds: 5));
    await waitFor(() => b.state.can(Permission.manageFamily), 'neue Rolle');
    await a.state.accounts.members();
    await waitFor(
        () => b.state.data.parents.length == 2, 'Mia gilt als Elternteil');
    await a.state.accounts.setRole(mia.id, Role.child);
    await a.state.accounts.members();
    await waitFor(
        () => b.state.data.parents.length == 1, 'Mia gilt wieder als Kind');

    // Passwort ändern meldet das andere Gerät ab; ungesendete Änderungen
    // kommen nach der neuen Anmeldung trotzdem an.
    await a.state.accounts.changePassword('langes passwort', 'neues passwort');
    await waitFor(() => a2.state.sync.problem == SyncProblem.signedOut,
        'zweites Gerät abgemeldet');
    await a2.state.put(item('Eier'));
    await a2.state.accounts.login(
        server: server, user: 'anna$suffix', password: 'neues passwort');
    await waitFor(() => a.state.data.items.length == 3, 'Eier');

    await a.state.accounts.remove(mia.id);
    await waitFor(() => b.state.sync.problem == SyncProblem.signedOut,
        'Mia hat keinen Zugang mehr');
    expect(formatChecked(done, a.state.data), startsWith('Mia, Heute'));
    await a.state.accounts.members();
    expect(a.state.data.member(mia.id)!.removed, isTrue);

    await a2.state.accounts.logout();
    expect(a2.state.data.lists, isEmpty);
    expect(a2.state.unlocked, isFalse);
    await a.state.accounts.remove(a.state.sync.account!.id);
    expect(a.state.data.lists, isEmpty);
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Mehrere Tabs: offen ist die App, solange jemand einen davon sieht',
      () async {
    final phone = await FakePhone.start();
    await phone.state.accounts.register(
        server: (url: url!, key: null),
        user: 'tabs${DateTime.now().microsecondsSinceEpoch}',
        password: 'langes passwort',
        name: 'Anna');
    phone.state.opened();
    final account = phone.state.sync.account!;
    final me = {account.id};
    // Dasselbe Konto im Browser; das Telefon geht zu.
    final storage = FakeStorage();
    final tabs = FakeTabs();
    SyncService tab() => SyncService(storage,
        networkChanges: () => const Stream.empty(),
        leaderLock: tabs.lock,
        tabs: FakeTab(tabs));
    final first = tab();
    final second = tab();
    addTearDown(second.dispose);
    await first.enable(
        url: url, code: phone.state.sync.code!, join: true, account: account);
    await waitFor(() => first.status == SyncStatus.online, 'erster Tab online');
    await second.start();
    expect(second.status, SyncStatus.otherTab);
    expect(first.present, isEmpty);

    second.setOpen(true);
    await waitFor(() => setEquals(second.present, me), 'über den ersten Tab');
    second.setOpen(false);
    await waitFor(() => first.present.isEmpty && second.present.isEmpty, 'zu');

    // Schließt der Tab mit der Verbindung, übernimmt der andere.
    second.setOpen(true);
    await waitFor(() => setEquals(second.present, me), 'wieder offen');
    first.dispose();
    await waitFor(() => second.status == SyncStatus.online, 'übernommen');
    await waitFor(() => setEquals(second.present, me), 'weiter offen');
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Persönliche Listen: auf allen eigenen Geräten, bei niemandem sonst',
      () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final a = await FakePhone.start();
    await a.state.accounts.register(
        server: server,
        user: 'andrea$suffix',
        password: 'langes passwort',
        name: 'Andrea');
    await a.state.put(const PlannerList(id: 'l', sort: 1, name: 'Ideen'));
    await a.state.put(item('Fahrrad'));
    final link = parseInvite(await a.state.accounts.invite(Role.parent))!;
    final b = await FakePhone.start();
    await b.state.accounts.register(
        server: server,
        user: 'ben$suffix',
        password: 'noch ein passwort',
        name: 'Ben',
        invite: link.code);
    await waitFor(() => b.state.data.items.length == 1, 'Ben sieht die Liste');

    // Persönlich machen: Bei Ben verschwindet sie samt Eintrag.
    late String id;
    await a.state.update((d) => id = d.setAudience(d.list('l')!, Audience.personal));
    expect(a.state.data.lists.single.audience, Audience.personal);
    expect(a.state.data.items.single.text, 'Fahrrad');
    await waitFor(() => b.state.data.lists.isEmpty && b.state.data.items.isEmpty,
        'bei Ben verschwunden');

    // Danach Eingetragenes, Gelöschtes und Abgehaktes geht nur an die eigenen Geräte.
    final due = DateTime.utc(2027, 5, 1);
    final gift = ListItem(
        id: newId(), sort: 2, listId: id, text: 'Halskette', due: due);
    await a.state.put(gift);
    await a.state.setDone(gift, true);
    final past = ListItem(id: newId(), sort: 3, listId: id, text: 'Ohrringe');
    await a.state.put(past);
    await a.state.delete(past);
    final note = Note(
        id: newListId(Audience.personal), sort: 1, title: 'Überraschung');
    await a.state.put(note);
    final a2 = await FakePhone.start();
    await a2.state.accounts.login(
        server: server, user: 'andrea$suffix', password: 'langes passwort');
    await waitFor(
        () =>
            a2.state.data.items.length == 2 &&
            a2.state.data.past(id, 'Ohrringe') != null &&
            a2.state.data.note(note.id) != null,
        'zweites Gerät');
    expect(a2.shown, isEmpty);

    // Was danach gemeinsam eingetragen wird, ist bei Ben: Alles davor wäre
    // auch schon da.
    await a.state.put(const PlannerList(id: 'm', sort: 1, name: 'Einkauf'));
    await waitFor(() => b.state.data.list('m') != null, 'Einkauf');
    expect(b.state.data.lists, hasLength(1));
    expect(b.shown, isEmpty);
    final stored = await b.stored();
    expect(stored, contains('Einkauf'));
    for (final secret in ['Halskette', 'Ohrringe', 'Überraschung', id]) {
      expect(stored, isNot(contains(secret)));
    }

    // Übersteht ein neues Passwort, auf beiden Geräten.
    await a.state.accounts.changePassword('langes passwort', 'neues passwort');
    await waitFor(() => a2.state.sync.problem == SyncProblem.signedOut,
        'zweites Gerät abgemeldet');
    await a2.state.accounts.login(
        server: server, user: 'andrea$suffix', password: 'neues passwort');
    await a.state.put(
        ListItem(id: newId(), sort: 4, listId: id, text: 'Buch'));
    await waitFor(() => a2.state.data.items.length == 3, 'Buch');

    // Dieselbe Anmeldung unter anderer Adresse nimmt den Bereich mit.
    final other = url.replaceFirst('127.0.0.1', 'localhost');
    await a2.state.accounts.login(
        server: (url: other, key: null),
        user: 'andrea$suffix',
        password: 'neues passwort');
    await waitFor(
        () =>
            a2.state.personal.sync.url == other &&
            a2.state.personal.sync.status == SyncStatus.online,
        'andere Adresse');
    expect(a2.state.data.items, hasLength(3));

    // Meldet sich Ben auf Andreas Gerät an, sieht er ihre Listen nicht.
    Future<void> asBen(bool discard) => a2.state.accounts.login(
        server: server,
        user: 'ben$suffix',
        password: 'noch ein passwort',
        confirmDiscard: () async => discard);
    await expectLater(asBen(false), throwsA(isA<AccountException>()));
    expect(a2.state.data.items, hasLength(3));
    await asBen(true);
    expect(a2.state.data.lists.map((l) => l.name), ['Einkauf']);
    expect(await a2.stored(), isNot(contains('Halskette')));
    await waitFor(() => a2.state.personal.sync.status == SyncStatus.online,
        'Bens eigener Bereich');
    expect(a2.state.data.items, isEmpty);

    // Wieder für alle sichtbar.
    await a.state
        .update((d) => id = d.setAudience(d.list(id)!, Audience.family));
    await waitFor(() => b.state.data.items.length == 3, 'Ben sieht alles');
    expect(b.state.data.list(id)!.audience, Audience.family);
    // Längst Abgehaktes meldet sich dabei nicht.
    expect(b.shown, isEmpty);

    // Wechsel zu einer anderen Familie: Danach gehört das Gerät dem neuen
    // Konto, das nächste sieht dessen persönliche Listen nicht.
    await a2.state.accounts.register(
        server: server,
        user: 'cora$suffix',
        password: 'langes passwort',
        name: 'Cora',
        invite: parseInvite(await a.state.accounts.invite(Role.parent))!.code);
    await a2.state
        .put(PlannerList(id: newListId(Audience.personal), sort: 1, name: 'Cora'));
    final c = await FakePhone.start();
    await c.state.accounts.register(
        server: server,
        user: 'dora$suffix',
        password: 'langes passwort',
        name: 'Dora');
    await a2.state.accounts.login(
        server: server, user: 'dora$suffix', password: 'langes passwort');
    expect(a2.state.data.lists, isEmpty);
    await a2.state
        .put(PlannerList(id: newListId(Audience.personal), sort: 1, name: 'Dora'));
    expect(await a2.repo.loadPersonalOwner(), a2.state.sync.account!.id);

    await a.state.accounts.logout();
    expect(a.state.personal.sync.enabled, isFalse);
    expect(a.state.data.lists, isEmpty);
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Listen nur für Eltern: für alle Elternteile, nie auf Geräten von Kindern',
      () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final a = await FakePhone.start();
    await a.state.accounts.register(
        server: server,
        user: 'anna$suffix',
        password: 'langes passwort',
        name: 'Anna');
    Future<FakePhone> join(String name, Role role) async {
      final phone = await FakePhone.start();
      await phone.state.accounts.register(
          server: server,
          user: '${name.toLowerCase()}$suffix',
          password: 'langes passwort',
          name: name,
          invite: parseInvite(await a.state.accounts.invite(role))!.code);
      return phone;
    }

    final b = await join('Bernd', Role.parent);
    final c = await join('Carla', Role.parent);
    final kid = await join('Kim', Role.child);
    expect(kid.state.canUse(Audience.parents), isFalse);
    expect(kid.state.canUse(Audience.personal), isTrue);

    // Eine gemeinsame Liste wird zur Elternliste: beim Kind verschwindet sie.
    await a.state.put(const PlannerList(id: 'l', sort: 1, name: 'Ideen'));
    await a.state.put(item('Fahrrad'));
    await waitFor(() => kid.state.data.items.length == 1, 'Kind sieht sie');
    late String id;
    await a.state.update(
        (d) => id = d.setAudience(d.list('l')!, Audience.parents));
    await waitFor(() => b.state.data.list(id) != null, 'Bernd sieht sie');
    await waitFor(() => kid.state.data.lists.isEmpty, 'beim Kind weg');

    // Für Tagebücher gilt dasselbe.
    await a.state.update((d) => d
      ..put(const Diary(id: 'd', sort: 1, personId: 'x', name: 'Bauch'))
      ..put(DiaryEntry(
          id: 't', sort: 1, diaryId: 'd', at: DateTime.utc(2027), note: 'Tee')));
    await waitFor(() => kid.state.data.diaryEntriesOf('d').length == 1,
        'Kind sieht das Tagebuch');
    late String diaryId;
    await a.state.update((d) =>
        diaryId = d.setDiaryAudience(d.diary('d')!, Audience.parents));
    await waitFor(() => b.state.data.diaryEntriesOf(diaryId).length == 1,
        'Bernd sieht das Tagebuch');
    await waitFor(() => kid.state.data.diaries.isEmpty, 'beim Kind weg');
    // Was das Kind ohne Netz noch hineinschrieb, geht nicht verloren.
    await kid.state.put(DiaryEntry(
        id: 't2', sort: 2, diaryId: 'd', at: DateTime.utc(2027), note: 'Zwieback'));
    await waitFor(() => b.state.data.diaryEntriesOf(diaryId).length == 2,
        'später Eintrag');
    await waitFor(() => kid.state.data.table(Kind.diaryEntry).isEmpty,
        'beim Kind weg');

    // Und für Notizen.
    await a.state.put(const Note(id: 'n', sort: 1, title: 'Arztbrief'));
    await waitFor(() => kid.state.data.notes.length == 1, 'Kind sieht die Notiz');
    late String noteId;
    await a.state.update((d) =>
        noteId = d.setNoteAudience(d.note('n')!, Audience.parents));
    await waitFor(() => b.state.data.note(noteId) != null, 'Bernd sieht sie');
    await waitFor(() => kid.state.data.notes.isEmpty, 'beim Kind weg');
    final secret = Note(
        id: newListId(Audience.personal), sort: 2, title: 'Überraschung');
    await a.state.put(secret);

    // Eltern bekommen Benachrichtigungen, das Kind nichts.
    final gift = ListItem(id: newId(), sort: 2, listId: id, text: 'Halskette');
    await a.state.put(gift);
    await waitFor(() => b.state.data.items.length == 2, 'Halskette');
    await b.state.setDone(gift, true);
    await waitFor(() => a.shown.isNotEmpty, 'Benachrichtigung');
    expect(a.shown.single, contains('Halskette'));
    await a.state.put(const PlannerList(id: 'm', sort: 1, name: 'Einkauf'));
    await waitFor(() => kid.state.data.list('m') != null, 'Einkauf');
    expect(kid.shown, isEmpty);
    expect(kid.state.parents.sync.enabled, isFalse);
    expect(await kid.stored(), isNot(contains('Halskette')));
    expect(await kid.stored(), isNot(contains(id)));
    expect(await kid.stored(), isNot(contains(diaryId)));
    expect(await kid.stored(), isNot(contains(noteId)));
    expect(b.state.data.note(secret.id), isNull);
    expect(await b.stored(), isNot(contains('Überraschung')));

    // Wird Bernd zum Kinderkonto, verschwinden sie sofort von seinem Gerät.
    final berndId = b.state.sync.account!.id;
    await a.state.accounts.setRole(berndId, Role.child);
    await waitFor(() => b.state.data.list(id) == null, 'bei Bernd weg');
    expect(b.state.data.diaries, isEmpty);
    expect(b.state.data.notes, isEmpty);
    await waitFor(() => !b.state.parents.sync.enabled, 'Abgleich aus');
    expect(b.state.sync.account!.role, Role.child);
    expect(b.state.data.list('m'), isNotNull);
    expect(await b.stored(), isNot(contains('Halskette')));

    // Und wieder zurück, nach dem nächsten Verbinden.
    await a.state.accounts.setRole(berndId, Role.parent);
    await b.state.sync.syncNow(const Duration(seconds: 10));
    await waitFor(() => b.state.data.itemsOf(id).length == 2, 'wieder da');

    // Meldet sich das Kind auf Annas Gerät an, bleibt dort nichts davon.
    await a.state.accounts.login(
        server: server, user: 'kim$suffix', password: 'langes passwort');
    await waitFor(() => a.state.data.list(id) == null, 'Annas Gerät');
    expect(a.state.data.list('m'), isNotNull);
    await waitFor(() => !a.state.parents.sync.enabled, 'Abgleich aus');
    expect(await a.stored(), isNot(contains('Halskette')));
    expect(b.state.data.itemsOf(id), hasLength(2));

    // Bernd stellt ohne Netz „Einkauf“ um und wird derweil zum Kinderkonto:
    // Die Liste ist dann seine persönliche, nicht verloren.
    b.stop();
    await b.repo.exclusive(() async {
      final d = await b.repo.load();
      d.put(const ListItem(id: 'x', sort: 1, listId: 'm', text: 'Milch'));
      d.setAudience(d.list('m')!, Audience.parents);
      d.put(Diary(
          id: newListId(Audience.parents), sort: 1, personId: 'x', name: 'Neu'));
      d.put(Note(id: newListId(Audience.parents), sort: 1, title: 'Ohne Netz'));
      await b.repo.saveAll(d);
    });
    await c.state.accounts.setRole(berndId, Role.child);
    final again = AppState(b.repo, await b.repo.load(),
        notifier: FakeNotifier([]), networkChanges: () => const Stream.empty());
    await again.startSync();
    await waitFor(
        () =>
            again.sync.account!.role == Role.child &&
            !again.parents.sync.enabled &&
            again.data.lists.length == 1,
        'Bernd ist Kind');
    expect(again.data.lists.single.audience, Audience.personal);
    expect(again.data.items.single.text, 'Milch');
    expect(again.data.diaries.single.name, 'Neu');
    expect(again.data.diaries.single.audience, Audience.personal);
    expect(again.data.notes.single.title, 'Ohne Netz');
    expect(again.data.notes.single.audience, Audience.personal);
    expect(again.sync.notice, contains('Kinderkonto'));
    expect(await b.stored(), isNot(contains('Halskette')));

    // Nach dem Löschen der Familie bleiben die Listen auf dem Gerät. In eine
    // andere Familie kommen die der Eltern nicht mit, und davor wird gefragt.
    final e = await FakePhone.start();
    Future<void> asEmil(FakePhone p) => p.state.accounts.login(
        server: server, user: 'emil$suffix', password: 'langes passwort');
    await e.state.accounts.register(
        server: server,
        user: 'emil$suffix',
        password: 'langes passwort',
        name: 'Emil');
    final e2 = await FakePhone.start();
    await asEmil(e2);
    await e2.state.put(PlannerList(
        id: newListId(Audience.parents), sort: 1, name: 'Überraschung'));
    await waitFor(() => e.state.data.lists.length == 1, 'zweites Gerät');
    await e.state.accounts.remove(e.state.sync.account!.id);
    await waitFor(() => !e2.state.sync.enabled && !e2.state.parents.sync.enabled,
        'Familie gelöscht');
    expect(e2.state.data.lists, hasLength(1));
    var asked = 0;
    await e2.state.accounts.register(
        server: server,
        user: 'fritz$suffix',
        password: 'langes passwort',
        name: 'Fritz',
        invite:
            parseInvite(await c.state.accounts.invite(Role.parent))!.code,
        confirmDiscard: () async => ++asked == 1);
    expect(asked, 1);
    await waitFor(() => e2.state.parents.sync.status == SyncStatus.online,
        'Bereich der neuen Familie');
    await waitFor(() => e2.state.data.list(id) != null, 'Listen der neuen');
    expect(e2.state.data.lists.map((l) => l.name),
        isNot(contains('Überraschung')));
    again.dispose();
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Zugang für Home Assistant: einrichten, zurückziehen, nicht für Kinder',
      () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final a = await FakePhone.start();
    final accounts = a.state.accounts;
    await accounts.register(
        server: server,
        user: 'haus$suffix',
        password: 'langes passwort',
        name: 'Anna');
    final link = await accounts.addAccess(parents: true);
    expect(link, matches(r'/#zugang=(\w{5}-){4}\w{5}$'));
    await accounts.addAccess(parents: false);
    final accesses = await accounts.accesses();
    expect(accesses.map((e) => e.parents), [true, false]);
    expect(accesses.map((e) => e.creator).toSet(), {a.state.sync.account!.id});
    await accounts.removeAccess(accesses.first.id);
    expect((await accounts.accesses()).single.id, accesses.last.id);

    final invite = parseInvite(await accounts.invite(Role.child))!;
    final b = await FakePhone.start();
    await b.state.accounts.register(
        server: server,
        user: 'hauskind$suffix',
        password: 'langes passwort',
        name: 'Mia',
        invite: invite.code);
    await expectLater(b.state.accounts.addAccess(parents: false),
        throwsA(isA<AccountException>()));
    await expectLater(
        b.state.accounts.accesses(), throwsA(isA<AccountException>()));
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false);

  test('Liste per Link freigeben: aktuell halten, zurückziehen, aufräumen',
      () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final a = await FakePhone.start();
    await a.state.accounts.register(
        server: server,
        user: 'frei$suffix',
        password: 'langes passwort',
        name: 'Anna');
    const list = PlannerList(id: 'l', sort: 1, name: 'Grillfest');
    await a.state.put(list);
    await a.state.put(item('Milch'));
    final invite =
        parseInvite(await a.state.accounts.invite(Role.child))!.code;
    final kid = await FakePhone.start();
    await kid.state.accounts.register(
        server: server,
        user: 'kind$suffix',
        password: 'noch ein passwort',
        name: 'Mia',
        invite: invite);
    await waitFor(() => kid.state.data.items.length == 1, 'Kind verbunden');
    expect(kid.state.shares.allowed, isFalse);

    Future<List<String>?> view(String link) async {
      final c = SharedListClient(
          link.substring(0, link.indexOf('#')), shareCode(link)!);
      try {
        return [for (final i in (await c.fetch())!.items) i.text];
      } on ShareGone {
        return null;
      } finally {
        c.close();
      }
    }

    Future<void> shows(String link, List<String>? texts, String reason) async {
      final sw = Stopwatch()..start();
      while ((await view(link)).toString() != texts.toString()) {
        if (sw.elapsed > const Duration(seconds: 8)) fail('Zeit um: $reason');
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }

    await a.state.shares.create(list);
    final link = a.state.shares.linkOf(a.state.data.share('l')!);
    expect(link, isNot(contains(SyncCrypto.formatCode(a.state.sync.code!))));
    expect(await view(link), ['Milch']);

    // Ist nur das Kind da, hält dessen Gerät die Freigabe aktuell.
    await waitFor(() => kid.state.data.share('l') != null, 'Kind weiß davon');
    a.stop();
    await kid.state.put(item('Senf'));
    await shows(link, ['Milch', 'Senf'], 'vom Kind aktualisiert');

    // Ohne Netz zurückgezogen: Das nächste verbundene Gerät räumt auf.
    await kid.state.delete(kid.state.data.share('l')!);
    await shows(link, null, 'aufgeräumt');

    final a2 = await FakePhone.start();
    await a2.state.accounts.login(
        server: server, user: 'frei$suffix', password: 'langes passwort');
    await waitFor(() => a2.state.data.items.length == 2, 'Annas neues Gerät');
    await a2.state.shares.create(list);
    final link2 = a2.state.shares.linkOf(a2.state.data.share('l')!);
    expect(link2, isNot(link));
    expect(await view(link2), ['Milch', 'Senf']);
    expect(await a2.state.shares.revoke(list), isTrue);
    expect(await view(link2), isNull);
    // Auch nach dem nächsten Abgleich der anderen Geräte.
    await kid.state.put(item('Brot'));
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(await view(link2), isNull);

    // Persönliche Listen liegen in einem eigenen Bereich.
    const own = PlannerList(id: 'p-x', sort: 1, name: 'Wünsche');
    await a2.state.put(own);
    await waitFor(() => a2.state.personal.sync.status == SyncStatus.online,
        'persönlicher Bereich');
    await a2.state.shares.create(own);
    final link3 = a2.state.shares.linkOf(a2.state.data.share('p-x')!);
    expect(await view(link3), isEmpty);
    // Mit der Liste endet auch die Freigabe.
    await a2.state.delete(own);
    await shows(link3, null, 'Liste gelöscht');
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false,
      timeout: const Timeout(Duration(minutes: 1)));

  test('Abhaken über den Link: mit Namen auf allen Geräten', () async {
    final server = (url: url!, key: null);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final a = await FakePhone.start();
    await a.state.accounts.register(
        server: server,
        user: 'gast$suffix',
        password: 'langes passwort',
        name: 'Anna');
    const list = PlannerList(id: 'l', sort: 1, name: 'Grillfest');
    await a.state.put(list);
    await a.state.put(item('Milch'));
    await a.state.put(item('Senf'));
    final b = await FakePhone.start();
    await b.state.accounts.login(
        server: server, user: 'gast$suffix', password: 'langes passwort');
    await waitFor(() => b.state.data.items.length == 2, 'zweites Gerät');

    await a.state.shares.create(list);
    final link = a.state.shares.linkOf(a.state.data.share('l')!);
    final guest = SharedListClient(
        link.substring(0, link.indexOf('#')), shareCode(link)!);
    addTearDown(guest.close);
    var seen = (await guest.fetch())!;
    ListItem of(AppData d, String text) =>
        d.items.firstWhere((i) => i.text == text);
    GuestCheck check(String text, bool done) =>
        GuestCheck(of(a.state.data, text).id, done, 'Oma');
    Future<void> until(bool Function(SharedList l) cond, String reason) async {
      final sw = Stopwatch()..start();
      while (!cond(seen)) {
        if (sw.elapsed > const Duration(seconds: 8)) fail('Zeit um: $reason');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        seen = await guest.fetch() ?? seen;
      }
    }

    await expectLater(
        guest.check(check('Milch', true)), throwsA(isA<CheckForbidden>()));
    await a.state.shares.setCheck(list, true);
    await until((l) => l.check, 'erlaubt');

    await guest.check(check('Milch', true));
    // Andere Besucher sehen es sofort, noch vor den Geräten der Familie.
    seen = (await guest.fetch())!;
    expect(seen.items.first.guest, 'Oma');
    for (final phone in [a, b]) {
      await waitFor(
          () => of(phone.state.data, 'Milch').guest == 'Oma', 'übertragen');
      await waitFor(() => phone.shown.isNotEmpty, 'Benachrichtigung');
      expect(phone.shown.toSet(),
          {'Oma hat per Link abgehakt: Grillfest / Milch'});
    }
    // Hakt die Familie wieder auf, wirkt der alte Vermerk nicht noch einmal.
    await Future<void>.delayed(const Duration(seconds: 2));
    await a.state.setDone(of(a.state.data, 'Milch'), false);
    await until((l) => !l.items.first.done, 'wieder offen');
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(of(b.state.data, 'Milch').done, isFalse);
    expect((await guest.fetch() ?? seen).items.first.done, isFalse);

    // Auch nicht auf einem Gerät, das den Vermerk selbst nie übertragen hat.
    expect(b.state.data.share('l')!.seen, greaterThan(0));

    // Niemand da: Der Vermerk wartet, bis sich ein Gerät wieder meldet.
    a.stop();
    b.stop();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await guest.check(check('Senf', true));
    seen = (await guest.fetch())!;
    expect(seen.items.last.guest, 'Oma');
    final c = await FakePhone.start();
    await c.state.accounts.login(
        server: server, user: 'gast$suffix', password: 'langes passwort');
    await waitFor(() => c.state.data.share('l') != null, 'drittes Gerät');
    await c.state.shares.settle(const Duration(seconds: 5));
    expect(of(c.state.data, 'Senf').guest, 'Oma');
    seen = await guest.fetch() ?? seen;
    expect(seen.items.map((i) => (i.text, i.guest)),
        [('Milch', null), ('Senf', 'Oma')]);

    await c.state.shares.setCheck(list, false);
    await until((l) => !l.check, 'nicht mehr erlaubt');
    await expectLater(
        guest.check(check('Milch', true)), throwsA(isA<CheckForbidden>()));
  }, skip: url == null ? 'SYNC_TEST_URL nicht gesetzt' : false,
      timeout: const Timeout(Duration(minutes: 1)));
}
