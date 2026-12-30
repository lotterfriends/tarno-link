import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/calendar.dart';
import 'package:tarno_link/ingredients.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/sync/sync_records.dart';
import 'package:tarno_link/wall_time.dart';

void main() {
  /// Die nächsten drei Termine, jeweils pünktlich abgehakt.
  List<String> three(ItemRepeat r, String due) {
    var d = parseWall(due);
    return [
      for (var i = 0; i < 3; i++) formatDay(d = r.next(d, dayOf(d))),
    ];
  }

  test('Nächste Termine', () {
    expect(three(ItemRepeat(RepeatUnit.day, every: 3), '2026-12-30'),
        ['2027-01-02', '2027-01-05', '2027-01-08']);
    // 30.12.2026 ist ein Mittwoch.
    expect(
        three(ItemRepeat(RepeatUnit.week, weekdays: ItemRepeat.workdays),
            '2026-12-30'),
        ['2026-12-31', '2027-01-01', '2027-01-04']);
    expect(three(ItemRepeat(RepeatUnit.week), '2026-12-30'),
        ['2027-01-06', '2027-01-13', '2027-01-20']);
    expect(
        three(ItemRepeat(RepeatUnit.week, every: 2, weekdays: [5, 1]),
            '2026-12-28'),
        ['2027-01-01', '2027-01-11', '2027-01-15']);
    // Der 31. bleibt nach dem Februar der 31.
    expect(three(ItemRepeat(RepeatUnit.month, monthDay: 31), '2026-12-31'),
        ['2027-01-31', '2027-02-28', '2027-03-31']);
    expect(three(ItemRepeat(RepeatUnit.year, monthDay: 29), '2027-02-28'),
        ['2028-02-29', '2029-02-28', '2030-02-28']);
  });

  test('Überfälliges holt nicht jede Wiederholung nach', () {
    final daily = ItemRepeat(RepeatUnit.day);
    final now = parseWall('2027-01-10');
    expect(daily.next(parseWall('2027-01-01T08:30'), now),
        parseWall('2027-01-10T08:30'));
    // Vorzeitig erledigt: trotzdem der danach.
    expect(daily.next(parseWall('2027-01-12'), now), parseWall('2027-01-13'));
  });

  test('Richtet sich nach dem gewählten Termin', () {
    final wed = parseWall('2026-12-30');
    expect(ItemRepeat(RepeatUnit.week).startingAt(wed).weekdays, [3]);
    expect(
        ItemRepeat(RepeatUnit.week, weekdays: [1, 5]).startingAt(wed).weekdays,
        [1, 5]);
    expect(ItemRepeat(RepeatUnit.month).startingAt(wed).monthDay, 30);
    // Verkürzter Monatsletzter: Es bleibt beim 31.
    final last = ItemRepeat(RepeatUnit.month, monthDay: 31);
    final two = ItemRepeat(RepeatUnit.month, every: 2);
    expect(two.startingAt(parseWall('2027-02-28T09:00'), before: last).monthDay,
        31);
    expect(two.startingAt(parseWall('2027-02-27'), before: last).monthDay, 27);
    expect(ItemRepeat(RepeatUnit.week, weekdays: [1]).firstFrom(wed),
        parseWall('2027-01-04'));
  });

  test('Bezeichnung und Unbekanntes', () {
    expect(ItemRepeat(RepeatUnit.week, weekdays: ItemRepeat.workdays).label,
        'Wochentage');
    expect(ItemRepeat(RepeatUnit.week, every: 2, weekdays: [3, 1]).label,
        'Alle 2 Wochen: Mo, Mi');
    expect(ItemRepeat(RepeatUnit.month, every: 3, monthDay: 1).label,
        'Alle 3 Monate');
    expect(ItemRepeat.fromJson({'unit': 'hour', 'every': 1}), isNull);
    expect(ItemRepeat.fromJson({'unit': 'day', 'every': 0})!.every, 1);
  });

  group('Abhaken', () {
    final at = DateTime(2026, 12, 30, 10);
    AppData data() => AppData()
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'))
      ..put(ListItem(
          id: 'a',
          sort: 1,
          listId: 'l',
          text: 'Müll',
          due: parseWall('2026-12-30'),
          repeat: ItemRepeat(RepeatUnit.week),
          price: 5,
          validUntil: parseWall('2026-12-31')));
    ListItem item(AppData d, String id) =>
        d.items.firstWhere((i) => i.id == id);

    test('legt den nächsten an, auch doppelt nur einmal', () {
      final d = data()
        ..setDone('a', true, by: 'anna', at: at)
        ..setDone('a', true, by: 'ben', at: at);
      expect(d.items, hasLength(2));
      expect(item(d, 'a').doneBy, 'anna');
      expect(item(d, 'a').repeat, isNull);
      final next = item(d, 'a~1');
      expect((next.done, next.doneBy, next.price, next.validUntil),
          (false, null, 5, null));
      expect(next.due, parseWall('2027-01-06'));
      expect(next.repeat, isNotNull);
      d.setDone('a~1', true, at: at);
      expect(item(d, 'a~2').due, parseWall('2027-01-13'));
    });

    test('zurücknehmen entfernt den nächsten', () {
      final d = data()
        ..setDone('a', true, at: at)
        ..setDone('a', false, at: at);
      expect(d.items.single.repeat, isNotNull);
      expect(d.items.single.doneAt, isNull);
      expect(d.items.single.due, parseWall('2026-12-30'));
      expect(d.table(Kind.past), isEmpty);
    });

    test('Älteres aufhaken lässt die Reihe in Ruhe', () {
      final d = data()
        ..setDone('a', true, at: at)
        ..setDone('a~1', true, at: at)
        ..setDone('a', false, at: at);
      expect(item(d, 'a').repeat, isNull);
      expect(item(d, 'a~2').done, isFalse);
      expect(d.items, hasLength(3));
    });

    test('zurücknehmen geht auch, wenn eine Nummer schon vergeben war', () {
      final d = data()
        ..setDone('a', true, at: at)
        ..setDone('a~1', true, at: at)
        ..table(Kind.item).remove('a~2')
        ..setDone('a', false, at: at);
      final a = item(d, 'a').toJson();
      d
        ..put(ListItem.fromJson(
            {...a, 'repeat': ItemRepeat(RepeatUnit.week).toJson()}))
        ..setDone('a', true, at: at);
      expect(item(d, 'a').next, 'a~2');
      d.setDone('a', false, at: at);
      expect(item(d, 'a').repeat, isNotNull);
      expect(d.items.map((i) => i.id), ['a', 'a~1']);
    });

    test('zurücknehmen lässt einen geänderten nächsten stehen', () {
      final d = data()..setDone('a', true, at: at);
      d
        ..put(ListItem.fromJson(
            {...item(d, 'a~1').toJson(), 'note': 'Schlüssel'}))
        ..setDone('a', false, at: at);
      expect(item(d, 'a').repeat, isNull);
      expect(item(d, 'a~1').note, 'Schlüssel');
      expect(item(d, 'a~1').repeat, isNotNull);
    });

    test('Zutaten vergrößern keine wiederholte Menge', () {
      final d = data();
      d.put(ListItem.fromJson({...item(d, 'a').toJson(), 'text': '1 l Milch'}));
      final milk = Ingredient.parse('500 ml Milch');
      addToList(d, 'l', [ShoppingLine(milk, '500 ml Milch', {'Brei'})]);
      expect(item(d, 'a').text, '1 l Milch');
      expect(d.items, hasLength(2));
    });

    test('Spätes Abhaken ohne Netz öffnet nichts Erledigtes', () {
      final a = data(), b = data();
      SyncState sync() => SyncState(url: '', code: '');
      final sa = sync()..diffLocal(recordsOf(a), at);
      final sb = sync()..diffLocal(recordsOf(b), at);
      a.setDone('a', true, at: at);
      sa.diffLocal(recordsOf(a), at);
      a.setDone('a~1', true, at: at);
      sa.diffLocal(recordsOf(a), at);
      final later = at.add(const Duration(days: 2));
      b.setDone('a', true, at: later);
      sb.diffLocal(recordsOf(b), later);
      void send(SyncState from, SyncState to, AppData data) {
        for (final e in from.records.entries.toList()) {
          to.applyRemote(data, e.key, e.value.modified,
              jsonDecode(e.value.content!),
              deleted: false);
        }
      }

      send(sb, sa, a);
      send(sa, sb, b);
      expect(recordsOf(b), recordsOf(a));
      expect([for (final i in a.items) if (!i.done) i.id], ['a~2']);
    });

    ListItem paused(String? until) {
      final from = parseWall('2026-12-30');
      final pause = ItemPause(
          from: from, until: until == null ? null : parseWall(until));
      final repeat = ItemRepeat(RepeatUnit.week, every: 2, weekdays: [3]);
      return ListItem(
          id: 'a',
          sort: 1,
          listId: 'l',
          text: 'Müll',
          due: pause.dueIn(repeat, from.add(const Duration(hours: 8))),
          dueHasTime: true,
          repeat: repeat,
          pause: pause);
    }

    test('Pause bis zu einem Datum endet von selbst, im Takt', () {
      final i = paused('2027-02-01');
      expect(i.due, parseWall('2027-02-10T08:00'));
      expect(i.pausedOn(parseWall('2027-01-31')), isTrue);
      expect(i.pausedOn(parseWall('2027-02-01')), isFalse);
      final d = data()..put(i);
      d.setDone('a', true, at: DateTime(2027, 2, 10));
      expect(item(d, 'a').pause, isNull);
      expect(item(d, 'a~1').pause, isNull);
      expect(item(d, 'a~1').due, parseWall('2027-02-24T08:00'));
    });

    test('Pause von Hand fortsetzen, auch vor dem Datum', () {
      for (final until in [null, '2027-06-01']) {
        final d = data()..put(paused(until));
        d.resume('a', parseWall('2027-01-14'));
        expect(item(d, 'a').pause, isNull);
        expect(item(d, 'a').due, parseWall('2027-01-27T08:00'));
      }
      // Noch vor dem Termin: Er bleibt.
      final d = data()..put(paused(null));
      d.resume('a', parseWall('2026-12-29'));
      expect(item(d, 'a').due, parseWall('2026-12-30T08:00'));
    });

    test('Im Kalender steht nur eine Pause mit Datum', () {
      List<CalendarEntry> shown(ListItem i) => entriesBetween(data()..put(i),
          parseWall('2026-12-01'), parseWall('2027-12-31'));
      expect(shown(paused(null)), isEmpty);
      expect(shown(paused('2027-02-01')).single.start,
          parseWall('2027-02-10T08:00'));
    });

    test('Umzug der Liste erhält die Reihe', () {
      final d = data()..setDone('a', true, at: at);
      final id = d.setAudience(d.list('l')!, Audience.personal);
      final done = d.itemsOf(id).firstWhere((i) => i.done);
      d.setDone(done.id, false, at: at);
      expect(d.items.single.repeat, isNotNull);
    });
  });
}
