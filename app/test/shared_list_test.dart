import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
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
          : http.Response(box, 200, headers: {'etag': rev});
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
    final before = requests;
    await tester.pump(const Duration(seconds: 30));
    expect(requests, before);
  });

  testWidgets('Unvollständiger Link', (tester) async {
    await tester.pumpWidget(const AppFrame(home: SharedListScreen(null)));
    expect(find.textContaining('unvollständig'), findsOneWidget);
  });
}
