import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/item_sort.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/shared_list.dart';
import 'package:tarno_link/wall_time.dart';

const _list = PlannerList(id: 'l', sort: 1, name: 'Gucken');

AppData _data(List<int> sorts) {
  final d = AppData()
    ..put(_list)
    ..put(const PlannerList(id: 'z', sort: 2, name: 'Andere'))
    ..put(const ListItem(id: 'fremd', sort: 3, listId: 'z', text: 'x'));
  for (final (i, s) in sorts.indexed) {
    d.put(ListItem(id: '$i', sort: s, listId: 'l', text: 'T$i'));
  }
  return d;
}

String _order(AppData d, [String list = 'l']) =>
    d.itemsOf(list).map((i) => i.text.substring(1)).join();

String _places(AppData d) => [
      for (var i = 0; i < 4; i++) d.table(Kind.itemPlace)['$i']?.sort ?? '-',
    ].join(' ');

void main() {
  test('Eintrag verschieben ändert nur, was nötig ist', () {
    const wide = [10000, 20000, 30000, 40000];
    var d = _data(wide)..moveItem('3', after: '0');
    expect((_order(d), _places(d)), ('0312', '- - - 15000'));
    // Der Eintrag selbst bleibt unberührt, auch wann er angelegt wurde.
    expect(d.itemsOf('l')[1].sort, 40000);

    d = _data(wide)..moveItem('2');
    expect((_order(d), _places(d)), ('2013', '- - 9000 -'));

    // Ans Ende, aber nicht in die Zukunft: Neues steht danach.
    d = _data(wide)..moveItem('0', after: '3');
    d.put(ListItem(id: 'neu', sort: newSort() + 1, listId: 'l', text: 'T9'));
    expect(_order(d), '12309');

    // Ohne Lücke, etwa nach einem Import, rücken die davor nach vorn.
    d = _data([5, 6, 7, 8])..moveItem('3', after: '1');
    expect((_order(d), _places(d)), ('0132', '-2993 -1993 - -993'));
    d.moveItem('2', after: '0');
    expect(_order(d), '0213');
    d = _data([5, 5, 5, 5])..moveItem('0', after: '1');
    expect(_order(d), '1023');

    // Gibt es das Ziel oder den Eintrag nicht mehr, bleibt alles.
    d = _data(wide)
      ..moveItem('0', after: 'weg')
      ..moveItem('weg')
      ..moveItem('0', after: 'fremd');
    expect((_order(d), _places(d)), ('0123', '- - - -'));
  });

  test('Der Platz bleibt beim Wiederholen, Umziehen und Zurücknehmen', () {
    final d = _data([10000, 20000, 30000]);
    d.put(ListItem(
        id: '2',
        sort: 30000,
        listId: 'l',
        text: 'T2',
        due: parseWall('2027-01-05'),
        repeat: ItemRepeat(RepeatUnit.day)));
    d.moveItem('2');
    d.setDone('2', true, at: parseWall('2027-01-05'));
    String open(String list) => d
        .itemsOf(list)
        .where((i) => !i.done)
        .map((i) => i.text.substring(1))
        .join();
    expect(open('l'), '201');
    // Die Ansicht per Link zeigt dieselbe Reihenfolge.
    final shared = SharedList.decode(SharedList.encode(d, _list));
    expect(shared.items.where((i) => !i.done).map((i) => i.text),
        ['T2', 'T0', 'T1']);

    // Löschen: Der Platz geht erst mit dem letzten der Reihe.
    final [a, b] = d.itemsOf('l').where((i) => i.series == '2').toList();
    d.delete(a);
    expect(d.table(Kind.itemPlace), hasLength(1));
    final belongings = d.belongingsOf(b);
    d.delete(b);
    expect(d.table(Kind.itemPlace), isEmpty);
    d.restore(b, belongings);
    expect(d.itemsOf('l').first.text, 'T2');

    final id = d.setAudience(_list, Audience.personal);
    expect(d.itemsOf(id).first.text, 'T2');
    expect(d.part(Audience.family).table(Kind.itemPlace), isEmpty);
    expect(d.part(Audience.personal).table(Kind.itemPlace), hasLength(1));

    // Hin und zurück in eine andere Liste.
    d.put(d.itemsOf(id).first.withDone(false));
    final moved = d.moveItems([d.itemsOf(id).first.id], 'z');
    expect(d.itemsOf('z').map((i) => i.text), ['x', 'T2']);
    d.moveItems(moved, id);
    expect(d.itemsOf(id).first.text, 'T2');
    expect(d.table(Kind.itemPlace), hasLength(1));

    d.delete(d.list(id)!);
    expect(d.table(Kind.itemPlace), isEmpty);
  });

  test('Zwei offene derselben Reihe lassen sich einzeln verschieben', () {
    AppData data() => _data(const [])
      ..put(const ListItem(id: 'x', sort: 1000, listId: 'l', text: 'T0'))
      ..put(const ListItem(id: 'x~1', sort: 1000, listId: 'l', text: 'T1'))
      ..put(const ListItem(id: 'b', sort: 2000, listId: 'l', text: 'T2'))
      ..put(const ItemPlace(id: 'x', sort: 1500, listId: 'l'));
    var d = data()..moveItem('x', after: 'x~1');
    expect(_order(d), '102');
    d = data()..moveItem('b', after: 'x');
    expect(_order(d), '021');
    d.moveItem('x~1');
    expect(_order(d), '102');

    final id = d.setAudience(_list, Audience.personal);
    expect(_order(d, id), '102');
    final first = d.itemsOf(id).first;
    final belongings = d.belongingsOf(first);
    d.delete(first);
    expect(_order(d, id), '02');
    d.restore(first, belongings);
    expect(_order(d, id), '102');
    [...d.itemsOf(id)].forEach(d.delete);
    expect(d.table(Kind.itemPlace), isEmpty);
  });

  test('Sortieren nach Termin, Text und Erstellung', () {
    ListItem item(String id, int sort, String text, [String? due]) => ListItem(
        id: id,
        sort: sort,
        listId: 'l',
        text: text,
        due: due == null ? null : parseWall(due));
    final items = [
      item('1', 3, 'Zebra', '2027-01-06'),
      item('2', 1, 'äpfel'),
      item('3', 2, 'Birne', '2027-01-05T15:00'),
      item('4', 4, 'Apfel', '2027-01-05'),
      item('5', 5, 'birne'),
    ];
    String by(SortBy by, {bool reversed = false}) =>
        sortItems(items, ItemSort(by, reversed: reversed))
            .map((i) => i.id)
            .join();
    // Ohne Termin immer am Ende.
    expect(by(SortBy.due), '43125');
    expect(by(SortBy.due, reversed: true), '13425');
    // Gleiches behält seine Reihenfolge.
    expect(by(SortBy.text), '24351');
    expect(by(SortBy.text, reversed: true), '13524');
    // Das Neueste zuerst.
    expect(by(SortBy.created), '54132');
    expect(by(SortBy.created, reversed: true), '23145');
    expect(sortItems(items, null), items);

    expect(ItemSort.parse(const ItemSort(SortBy.due, reversed: true).toJson()),
        const ItemSort(SortBy.due, reversed: true));
    expect(ItemSort.parse({'by': 'neu'}), isNull);
    // In einer Merkliste ruhen Termine.
    const memo = PlannerList(id: 'l', sort: 1, name: 'M', memo: true);
    expect(memo.sortOf(const {'l': ItemSort(SortBy.due)}), isNull);
    expect(_list.sortOf(const {'l': ItemSort(SortBy.due)}), isNotNull);
  });
}
