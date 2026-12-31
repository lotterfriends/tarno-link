import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/sync/sync_crypto.dart';
import 'package:tarno_link/sync/sync_records.dart';
import 'package:tarno_link/sync/sync_service.dart';
import 'package:tarno_link/wall_time.dart';

/// Von jeder Art ein Eintrag mit allen Feldern.
AppData fullData() => AppData()
  ..put(ModuleSwitch(AppModule.cooking, sort: 12, on: false))
  ..put(PastItem(sort: 9, listId: 'l', text: 'Frische  Milch', count: 3, hidden: 7))
  ..put(const Child(id: 'k', sort: 1, name: 'Mia', color: 3, photo: 'AAAA'))
  ..put(const ListCategory(id: 'g', sort: 2, name: 'Einkaufen', icon: 'cart'))
  ..put(const PlannerList(
      id: 'l',
      sort: 3,
      name: 'Angebote',
      icon: 'offer',
      categoryId: 'g',
      personId: 'k',
      offers: true))
  ..put(ListItem(
      id: 'i',
      sort: 4,
      listId: 'l',
      text: 'Butter',
      done: true,
      doneBy: 'm',
      doneAt: 1798558340215,
      due: parseWall('2027-01-05T09:30'),
      dueHasTime: true,
      repeat: ItemRepeat(RepeatUnit.week, every: 2, weekdays: [2, 5]),
      pause: ItemPause(
          from: parseWall('2027-01-05'), until: parseWall('2027-02-01')),
      next: 'i~1',
      note: 'zwei',
      store: 'REWE',
      price: 199,
      validUntil: parseWall('2027-01-09')))
  ..put(CalendarEvent(
      id: 'e',
      sort: 5,
      title: 'Turnen',
      start: parseWall('2027-01-05T15:00'),
      end: parseWall('2027-01-05T16:00'),
      childIds: const ['k'],
      parentIds: const ['m2'],
      location: 'Halle',
      note: 'Schuhe',
      repeat: ItemRepeat(RepeatUnit.week),
      repeatUntil: parseWall('2027-06-30'),
      skip: const ['2027-01-12'],
      by: 'm'))
  ..put(const Diary(
      id: 'd',
      sort: 11,
      personId: 'k',
      name: 'Bauchschmerzen',
      icon: 'pain',
      fields: [
        DiaryField(id: 'f1', name: 'Ort', help: 'Wo tut es weh?'),
        DiaryField(
            id: 'f2',
            name: 'Stärke',
            type: FieldType.choice,
            options: ['leicht', 'stark']),
      ],
      former: ['e-d0']))
  ..put(DiaryEntry(
      id: 't',
      sort: 12,
      diaryId: 'd',
      at: parseWall('2027-01-05T09:30'),
      hasTime: true,
      note: 'nach dem Essen',
      values: const {'f1': 'links', 'f2': 'stark', 'f3': 38.5, 'f4': false}))
  ..put(const Note(id: 'n', sort: 6, personId: 'k', title: 'Größe', text: '116'))
  ..put(const Member(id: 'm', sort: 7, name: 'Mia', childId: 'k'))
  ..put(const Member(
      id: 'm2', sort: 8, name: 'Ben', color: 5, accent: 0xE5575F, photo: 'AAAA', childRole: true, removed: true))
  ..put(const Recipe(
      id: 'r',
      sort: 9,
      name: 'Suppe',
      servings: 2,
      minutes: 30,
      ingredients: ['1 l Brühe'],
      steps: 'Kochen.',
      note: 'Weniger Salz.',
      categories: ['Suppen', 'Schnell'],
      source: 'https://rezepte.example/suppe',
      photo: 'AAAA'))
  ..put(const Favorite(id: 'r', sort: 12))
  ..put(const NotePlace(id: 'n', sort: 5))
  ..put(const ItemPlace(id: 'i', sort: 5, listId: 'l'))
  ..put(Meal(
      id: 'p',
      sort: 10,
      day: parseWall('2027-01-05'),
      name: 'Suppe',
      recipeId: 'r',
      time: MealTime.lunch,
      servings: 3,
      shopped: true));

SyncState state() =>
    SyncState(url: 'http://x', code: SyncCrypto.generateCode());

void main() {
  test('Arten einer neueren Version in einem anderen Tab bleiben', () {
    final st = SyncState(url: 'u', code: 'c')
      ..records['?:neu'] = SyncEntry('{"id":"neu"}', 5);
    expect(st.diffLocal(const {}), 0);
    expect(st.records['?:neu']!.content, isNotNull);
  });

  test('Codes: gültig und tolerant lesbar', () {
    final code = SyncCrypto.generateCode();
    expect(
        SyncCrypto.normalizeCode(SyncCrypto.formatCode(code).toLowerCase()),
        code);
    expect(SyncCrypto.normalizeCode('zu kurz'), isNull);
  });

  test('Schlüsselableitung bleibt gleich (siehe docs/SYNC.md)', () async {
    final c = await SyncCrypto.fromCode('0123456789ABCDEFGHJKMNPQR');
    String hex(List<int> b) =>
        b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    expect(hex(c.vaultId), 'eee360db3a90b4b384dc294ac7a6d255');
    expect(hex(await c.recordKey('l:supermarkt')), '1fcd9343accddbae289cd6b0b1087bef');
  });

  test('Passwort, Einladung und Zugang: Ableitung bleibt gleich', () async {
    String hex(List<int> b) =>
        b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    final p = await SecretBoxKey.ofPassword('anna', 'geheimes Passwort');
    expect(hex(p.public), '3d0d8a07d2f73379883e263518088bfb23b3a7a0086bf1fdab0a139c7bdba536');
    final i = await SecretBoxKey.ofInvite('0123456789ABCDEFGHJKMNPQR');
    expect(hex(i.public), 'cd75c9ad88ddd14beb915076673f3d5e');
    final a = await SecretBoxKey.ofAccess('0123456789ABCDEFGHJKMNPQR');
    expect(hex(a.public), '0c1e94e5c5e9660f4f2164cd3fdee8fe');
    final box = await p.seal('Sync-Code');
    expect(await p.open(box), 'Sync-Code');
    await expectLater(i.open(box), throwsA(anything));
  });

  test('Verschlüsseln bindet den Inhalt an seinen Platz', () async {
    final c = await SyncCrypto.fromCode(SyncCrypto.generateCode());
    final key = await c.recordKey('l:1');
    final box = await c.encrypt(utf8.encode('Milch'), key);
    expect(utf8.decode(await c.decrypt(box, key)), 'Milch');
    final other = await c.recordKey('l:2');
    await expectLater(c.decrypt(box, other), throwsA(anything));
  });

  test('Alle Daten werden zu Datensätzen und zurück', () {
    final records = recordsOf(fullData());
    expect(records.keys, {
      'k:k', 'g:g', 'l:l', 'i:i', 'e:e', 'n:n', 'm:m', 'm:m2', 'r:r', 'f:r', 'c:p', //
      'p:l:frische milch', 'd:d', 't:t', 'o:cooking', 'x:n', 'y:i',
    });
    final copy = AppData();
    records.forEach((name, json) => applyRecord(copy, name, jsonDecode(json)));
    expect(recordsOf(copy), records);
    applyRecord(copy, 'i:i', null, deleted: true);
    expect(copy.items, isEmpty);
  });

  test('Ungültiges und Unbekanntes verändert nichts', () {
    final d = fullData();
    final before = recordsOf(d);
    expect(() => applyRecord(d, 'l:l', {'id': 'l'}), throwsA(anything));
    expect(() => applyRecord(d, 'l:l', {'id': 'x', 'name': 'x'}),
        throwsFormatException);
    applyRecord(d, 'j:1', {'id': '1'});
    expect(recordsOf(d), before);
  });

  test('Löschungen gehen vor Neuem und für sich hinaus', () {
    final d = AppData()
      ..put(const ListItem(id: 'i', sort: 1, listId: 'l', text: 'Brot'));
    final st = state()..diffLocal(recordsOf(d));
    st.acked([for (final e in st.records.entries) (e.key, e.value.modified)]);
    d.delete(d.items.single);
    st.diffLocal(recordsOf(d));
    expect(st.toPush, ['i:i']);
    st.acked([('i:i', st.records['i:i']!.modified)]);
    expect(st.toPush, ['p:l:brot']);
  });

  test('Neuester Stand gewinnt, älterer wird erneut gesendet', () {
    final d = fullData();
    final st = state()..diffLocal(recordsOf(d), DateTime(2027));
    final m = st.records['n:n']!.modified;
    st.acked([for (final e in st.records.entries) (e.key, e.value.modified)]);
    expect(st.pending, isEmpty);
    final note = {'id': 'n', 'sort': 6, 'child': 'k', 'title': 'Neu', 'text': ''};
    expect(st.applyRemote(d, 'n:n', m - 1, note, deleted: false), isFalse);
    expect(st.pending, ['n:n']);
    expect(st.applyRemote(d, 'n:n', m + 1, note, deleted: false), isTrue);
    expect(d.note('n')!.title, 'Neu');
    expect(st.pending, isEmpty);
  });

  test('Beitreten: Server-Stand gewinnt, nur Lokales wird hochgeladen', () {
    final d = fullData();
    final st = state()..seedForJoin(recordsOf(d));
    expect(st.applyRemote(d, 'l:l', 5, null, deleted: true), isTrue);
    expect(d.lists, isEmpty);
    expect(st.pending, contains('n:n'));
    expect(st.pending, isNot(contains('l:l')));
  });

  test('Zustand übersteht Speichern und Laden', () {
    final st = state()
      ..seq = 7
      ..epoch = 9
      ..account = const SyncAccount(
          id: 'a', user: 'mia', token: 'dA==', since: 5, role: Role.child)
      ..diffLocal(recordsOf(fullData()));
    final copy =
        SyncState.fromJson(jsonDecode(jsonEncode(st.toJson())) as Map<String, dynamic>);
    expect(copy.toJson(), st.toJson());
  });

  test('Server-Adresse wird zur WebSocket-URL', () {
    String uri(String s) => SyncService.wsUri(s).toString();
    expect(uri('sync.example.org'), 'wss://sync.example.org/sync');
    expect(uri('http://10.0.2.2:8080/'), 'ws://10.0.2.2:8080/sync');
  });
}
