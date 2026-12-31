import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/item_step.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/search.dart';
import 'package:tarno_link/shared_list.dart';

void main() {
  const a = ItemStep(id: 'a', text: 'A');
  const b = ItemStep(id: 'b', text: 'B');
  const c = ItemStep(id: 'c', text: 'C');
  List<String> show(List<ItemStep> all) =>
      [for (final s in all) '${s.done ? 'x ' : ''}${s.text}'];

  test('Gleichzeitige Änderungen bleiben', () {
    const old = [a, b];
    // Hier umgeordnet und A umbenannt, dort A abgehakt und C ergänzt.
    expect(
        show(ItemStep.merge(old, const [b, ItemStep(id: 'a', text: 'A2')],
            [a.withDone(true), b, c])),
        ['B', 'x A2', 'C']);
    // Dort B entfernt; hier entferntes A bleibt weg.
    expect(show(ItemStep.merge(old, const [b], const [a])), isEmpty);
    // Hier geändert, dort entfernt: Die Änderung gilt.
    expect(show(ItemStep.merge(old, [a, b.withDone(true)], const [a])),
        ['A', 'x B']);
  });

  test('Speichern, suchen, verschieben und freigeben', () {
    const item =
        ListItem(id: 'i', sort: 1, listId: 'l', text: 'Kuchen', steps: [a, b]);
    expect(ListItem.fromJson(item.toJson()).toJson(), item.toJson());
    expect(ItemStep.listFromJson(const ['x', {'id': 1}, {'id': 'a'}]), isEmpty);
    const list = PlannerList(id: 'l', sort: 1, name: 'L');
    final d = AppData()
      ..put(list)
      ..put(const PlannerList(id: 'm', sort: 2, name: 'M'))
      ..put(item);
    expect(itemMatches(SearchQuery('b'), item, d), isTrue);
    d.setStepDone('i', 'b', true);
    final shared = SharedList.decode(SharedList.encode(d, list));
    expect(show(shared.items.single.steps), ['A', 'x B']);
    final id = d.moveItems(['i'], 'm').single;
    expect(show(d.itemsOf('m').single.steps), ['A', 'x B']);
    d
      ..setDone(id, true, at: DateTime(2027))
      ..setStepDone(id, 'a', true);
    expect(show(d.itemsOf('m').single.steps), ['A', 'x B']);
  });
}
