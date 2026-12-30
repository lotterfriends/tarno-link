import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/screens/shared_list_screen.dart';
import 'package:tarno_link/shared_list.dart';
import 'package:tarno_link/sync/sync_crypto.dart';
import 'package:tarno_link/widgets/app_frame.dart';

const _list = PlannerList(
    id: 'l', sort: 1, name: 'Grillfest', icon: 'cart', personId: 'mia');

AppData _data() => AppData()
  ..put(_list)
  ..put(const PlannerList(id: 'x', sort: 2, name: 'Geheim'))
  ..put(const ListItem(id: 'g', sort: 1, listId: 'x', text: 'Geschenk'))
  ..put(const ListItem(
      id: 'a', sort: 1, listId: 'l', text: 'Würstchen', note: 'vegan'))
  ..put(const ListItem(
      id: 'b',
      sort: 2,
      listId: 'l',
      text: 'Kohle',
      done: true,
      doneBy: 'anna',
      doneAt: 1));

void main() {
  setUpAll(() => initializeDateFormatting('de_DE'));
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  test('Link: hin und zurück, auch hinter einem Unterpfad', () {
    const code = '0123456789ABCDEFGHJKMNPQR';
    final link = shareLink('https://example.org/planer', code);
    expect(link,
        'https://example.org/planer/#liste=01234-56789-ABCDE-FGHJK-MNPQR');
    expect(isShareLink(link), isTrue);
    expect(shareCode(link), code);
    expect(shareCode(link.substring(0, link.length - 1)), isNull);
    expect(isShareLink('https://example.org/#einladung=$code'), isFalse);
  });

  test('Die Kopie verrät nur, was die Ansicht zeigt', () {
    final text = SharedList.encode(_data(), _list);
    for (final hidden in ['Gesch', 'Geheim', 'anna', 'doneAt', 'mia']) {
      expect(text, isNot(contains(hidden)));
    }
    final shared = SharedList.decode(text);
    expect(shared.list.name, 'Grillfest');
    expect(shared.items.map((i) => (i.text, i.done, i.note)),
        [('Würstchen', false, 'vegan'), ('Kohle', true, '')]);
  });

  test('Namen von Besuchern stehen nur in der Kopie, wenn Abhaken erlaubt ist',
      () {
    final d = _data();
    expect(
        d.applyGuestCheck('l', GuestCheck('a', true, 'Oma'), DateTime.now()),
        isTrue);
    expect(SharedList.encode(d, _list), isNot(contains('Oma')));
    final shared = SharedList.decode(SharedList.encode(d, _list, check: true));
    expect(shared.check, isTrue);
    expect(shared.items.map((i) => i.guest), ['Oma', null]);
  });

  test('Besucher haken ab und nehmen nur zurück, was über den Link kam', () {
    final d = _data();
    final at = DateTime(2026, 12, 30, 9);
    ListItem item(String id) => d.table(Kind.item)[id] as ListItem;
    bool apply(String list, String id, bool done) =>
        d.applyGuestCheck(list, GuestCheck(id, done, 'Oma'), at);

    expect(apply('l', 'a', true), isTrue);
    expect((item('a').guest, item('a').doneBy, item('a').doneAt),
        ('Oma', null, at.millisecondsSinceEpoch));
    expect(apply('l', 'a', true), isFalse);
    expect(apply('l', 'a', false), isTrue);
    expect((item('a').done, item('a').guest), (false, null));
    // Von der Familie abgehakt, aus einer anderen Liste, gelöscht.
    expect(apply('l', 'b', false), isFalse);
    expect(apply('l', 'g', true), isFalse);
    expect(apply('l', 'weg', true), isFalse);
    expect((item('b').doneBy, item('g').done), ('anna', false));
    // Inzwischen pausiert: Die Pause bleibt.
    d.put(ListItem(
        id: 'w',
        sort: 3,
        listId: 'l',
        text: 'Blumen',
        due: at,
        repeat: ItemRepeat(RepeatUnit.day),
        pause: ItemPause(from: at)));
    expect(apply('l', 'w', true), isFalse);
    expect(item('w').pause, isNotNull);
    // Hakt die Familie danach selbst ab, ist der Besucher vergessen.
    apply('l', 'a', true);
    d.setDone('a', false, by: 'anna', at: at);
    d.setDone('a', true, by: 'anna', at: at);
    expect((item('a').doneBy, item('a').guest), ('anna', null));
  });

  test('Wem ein Eintrag zugeordnet ist, steht nicht in der Kopie', () {
    final d = _data()
      ..put(const ListItem(
          id: 'c', sort: 3, listId: 'l', text: 'Zelt', personIds: ['anna']));
    final shared = SharedList.decode(SharedList.encode(d, _list));
    expect(shared.items.last.text, 'Zelt');
    expect(shared.items.last.personIds, isEmpty);
  });

  test('Merkliste: ohne Termine, und niemand hakt ab', () {
    const list = PlannerList(id: 'l', sort: 1, name: 'Ideen', memo: true);
    final d = _data()
      ..put(list)
      ..put(ListItem(
          id: 'c', sort: 3, listId: 'l', text: 'Zelt', due: DateTime.utc(2027)));
    final shared = SharedList.decode(SharedList.encode(d, list, check: true));
    expect(shared.list.memo, isTrue);
    expect(shared.check, isFalse);
    expect(shared.items.last.due, isNull);
    // Was der Server vor der Umstellung annahm, geht nicht verloren.
    expect(
        d.applyGuestCheck('l', GuestCheck('a', true, 'Oma'), DateTime.now()),
        isTrue);
  });

  test('Tags: nur verwendete und keine aus anderen Listen', () {
    const list = PlannerList(
        id: 'l',
        sort: 1,
        name: 'Markt',
        tagged: true);
    final d = AppData()
      ..put(list)
      ..addTag('l', 'Obst')
      ..addTag('l', 'Ungenutzt')
      ..setTagIcon('l', 'Obst', '🍎')
      ..setTagIcon('l', 'Ungenutzt', '🧀')
      ..put(const ListItem(
          id: 'a', sort: 1, listId: 'l', text: 'Äpfel', tag: 'obst'))
      ..put(const ListItem(
          id: 'b', sort: 2, listId: 'l', text: 'Buch', tag: 'Fremd'));
    final text = SharedList.encode(d, list);
    expect(text, isNot(contains('Ungenutzt')));
    expect(text, isNot(contains('Fremd')));
    final shared = SharedList.decode(text);
    expect(shared.items.map((i) => i.tag), ['Obst', null]);
    expect(shared.tagIcons, {'Obst': '🍎'});
    expect(shared.withCheck(GuestCheck('a', true, 'Eva')).tagIcons,
        shared.tagIcons);
    const plain = PlannerList(id: 'l', sort: 1, name: 'M');
    d.put(plain);
    expect(SharedList.encode(d, plain).toLowerCase(),
        isNot(contains('obst')));
  });

  test('Name eines Besuchers: einzeilig, begrenzt, nicht leer', () {
    expect(GuestCheck.cleanName('  Oma\n\tInge\u202e '), 'Oma Inge');
    expect(GuestCheck.cleanName('x' * 100), hasLength(GuestCheck.maxName));
    expect(() => GuestCheck('a', true, ' \n'), throwsFormatException);
  });

  test('Löschen und Umstellen der Liste beenden die Freigabe', () {
    const share = ListShare(listId: 'l', sort: 1, code: 'c');
    final d = _data()..put(share);
    d.setAudience(_list, Audience.personal);
    expect(d.table(Kind.share), isEmpty);
    final e = _data()..put(share);
    e.delete(_list);
    expect(e.table(Kind.share), isEmpty);
  });

  testWidgets('Ansicht: zeigen, aktualisieren, ohne Netz, zurückgezogen',
      (tester) async {
    final code = SyncCrypto.generateCode();
    final data = _data();
    var status = 200;
    var requests = 0;
    late String box;
    late String rev;
    Future<void> publish() async {
      final key = await ShareKey.fromCode(code);
      final text = SharedList.encode(data, _list);
      box = await key.seal(text);
      rev = await key.rev(text);
    }

    await tester.runAsync(publish);
    final client = SharedListClient('https://example.org/', code,
        client: MockClient((r) async {
      requests++;
      expect(r.url.toString(), isNot(contains(code)));
      if (status != 200) return http.Response('', status);
      return r.headers['if-none-match'] == rev
          ? http.Response('', 304)
          : http.Response(jsonEncode({'box': box, 'checks': []}), 200,
              headers: {'etag': rev});
    }));
    Future<void> settle() async {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }

    await tester.pumpWidget(AppFrame(home: SharedListScreen(client)));
    await settle();
    expect(find.text('Grillfest'), findsOneWidget);
    expect(find.text('Würstchen'), findsOneWidget);
    expect(find.text('Erledigt'), findsOneWidget);
    expect(find.text('Kohle'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byType(TextField), findsNothing);

    data.put(const ListItem(id: 'c', sort: 3, listId: 'l', text: 'Senf'));
    await tester.runAsync(publish);
    await tester.pump(const Duration(seconds: 10));
    await settle();
    expect(find.text('Senf'), findsOneWidget);

    status = 500;
    await tester.pump(const Duration(seconds: 10));
    await settle();
    expect(find.text('Senf'), findsOneWidget);
    expect(find.textContaining('Keine Verbindung'), findsOneWidget);

    status = 404;
    await tester.pump(const Duration(seconds: 10));
    await settle();
    expect(find.text('Senf'), findsNothing);
    expect(find.textContaining('nicht mehr geteilt'), findsOneWidget);
    // Unverändert wieder da, zum Beispiel nach einem Neustart des Servers.
    status = 200;
    await tester.tap(find.text('Erneut versuchen'));
    await settle();
    expect(find.text('Senf'), findsOneWidget);
    status = 404;
    await tester.pump(const Duration(seconds: 10));
    await settle();
    final before = requests;
    await tester.pump(const Duration(seconds: 30));
    expect(requests, before);
  });

  testWidgets('Abhaken: Name einmal erfragen, abhaken, zurücknehmen',
      (tester) async {
    final code = SyncCrypto.generateCode();
    late String box;
    late ShareKey key;
    final checks = <String>[];
    var allowed = true;
    await tester.runAsync(() async {
      key = await ShareKey.fromCode(code);
      box = await key.seal(SharedList.encode(_data(), _list, check: true));
    });
    final client = SharedListClient('https://example.org/', code,
        client: MockClient((r) async {
      if (r.method == 'POST') {
        if (!allowed) return http.Response('', 403);
        checks.add(r.body);
        return http.Response('', 200);
      }
      return http.Response(jsonEncode({'box': box, 'checks': checks}), 200);
    }));
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<List<(String, bool, String)>> sent() async =>
        (await tester.runAsync(() async => [
              for (final c in checks)
                if (await openCheck(key, c) case final c?)
                  (c.itemId, c.done, c.name),
            ]))!;

    await tester.pumpWidget(AppFrame(home: SharedListScreen(client)));
    await settle();
    expect(find.text('Nur Ansicht'), findsNothing);
    await tester.tap(find.text('Erledigt'));
    await settle();
    // „Kohle“ hat die Familie abgehakt.
    expect(find.text('Kohle'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await settle();
    await tester.tap(find.text('Speichern'));
    await settle();
    expect(find.text('Bitte gib einen Namen ein.'), findsOneWidget);
    expect(checks, isEmpty);
    await tester.enterText(find.byType(TextField), ' Oma ');
    await tester.tap(find.text('Speichern'));
    await settle();
    expect(await sent(), [('a', true, 'Oma')]);
    expect(find.textContaining('Oma'), findsNWidgets(2));
    expect(find.byType(Checkbox), findsOneWidget);

    await tester.tap(find.byType(Checkbox));
    await settle();
    expect((await sent()).last, ('a', false, 'Oma'));
    expect(find.byType(TextField), findsNothing);

    allowed = false;
    await tester.tap(find.byType(Checkbox));
    await settle();
    expect(find.textContaining('nicht mehr erlaubt'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Unvollständiger Link', (tester) async {
    await tester.pumpWidget(const AppFrame(home: SharedListScreen(null)));
    expect(find.textContaining('unvollständig'), findsOneWidget);
  });
}
