import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/suggestions.dart';

void main() {
  final now = DateTime(2027, 3);
  int ago(int days) =>
      now.subtract(Duration(days: days)).millisecondsSinceEpoch;
  var id = 0;
  ListItem item(String text, int days, {bool done = true, String list = 'l'}) =>
      ListItem(
          id: '${id++}', sort: ago(days), listId: list, text: text, done: done);

  test('Häufiges und Neueres zuerst, Offenes und andere Listen nicht', () {
    final d = AppData();
    [
      item('Einmal', 1),
      item('Brot', 9),
      item('brot ', 2),
      item('Brot', 5),
      item('Früher oft', 700),
      item('Früher oft', 710),
      item('Milch', 3),
      item('milch', 0, done: false),
      item('Schrauben', 1, list: 'x'),
      item('x' * 101, 1),
    ].forEach(d.put);
    expect(suggestions(d, 'l', now: now), ['brot ', 'Einmal', 'Früher oft']);
    expect(suggestions(d, 'l', now: now, limit: 1), ['brot ']);
  });

  test('Eingabe filtert, Wortanfänge zuerst', () {
    final d = AppData();
    [
      item('Buttermilch', 0),
      item('Frische Milch', 1),
      item('Milch', 90),
      item('Brot', 0),
    ].forEach(d.put);
    expect(suggestions(d, 'l', now: now, query: ' MIL'),
        ['Milch', 'Frische Milch', 'Buttermilch']);
  });

  test('Ausgeblendetes kommt erst wieder, wenn es neu eingetragen wird', () {
    final old = item('Mlich', 5);
    final d = AppData()
      ..put(old)
      ..put(PastItem(
          sort: ago(1), listId: 'l', text: 'Mlich', count: 0, hidden: ago(1)));
    expect(suggestions(d, 'l', now: now), isEmpty);
    d
      ..delete(old)
      ..restore(old)
      ..delete(old);
    expect(suggestions(d, 'l', now: now), isEmpty);
    final again = item('Mlich', 0);
    d
      ..put(again)
      ..delete(again);
    expect(suggestions(d, 'l', now: now), ['Mlich']);
    d.restore(again);
    expect(d.past('l', 'Mlich')!.hidden, ago(1));
  });

  test('Gelöschtes bleibt Vorschlag, Rückgängig zählt nicht doppelt', () {
    final a = item('Brot', 5), b = item('Brot', 2);
    final d = AppData()
      ..put(const PlannerList(id: 'l', sort: 1, name: 'L'))
      ..put(a)
      ..put(b)
      ..delete(a)
      ..delete(b)
      ..delete(b);
    PastItem? past() => d.table(Kind.past).values.firstOrNull as PastItem?;
    expect((past()!.count, past()!.sort), (2, ago(2)));
    expect(suggestions(d, 'l', now: now), ['Brot']);
    d
      ..restore(b)
      ..restore(b);
    expect(past()!.count, 1);
    d.restore(a);
    expect(past(), isNull);
    d
      ..delete(a)
      ..delete(d.list('l')!);
    expect(past(), isNull);
  });
}
