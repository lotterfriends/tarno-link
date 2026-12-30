import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/calendar.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/wall_time.dart';
import 'package:tarno_link/widgets/month_grid.dart';

CalendarEvent event(String start, String end,
        {Repeat repeat = Repeat.none,
        String? until,
        List<String> skip = const [],
        List<String> children = const [],
        List<String> parents = const [],
        String id = 'e'}) =>
    CalendarEvent(
        id: id,
        sort: 0,
        title: id,
        start: parseWall(start),
        end: parseWall(end),
        allDay: !start.contains('T'),
        repeat: repeat,
        repeatUntil: until == null ? null : parseWall(until),
        skip: skip,
        childIds: children,
        parentIds: parents);

List<String> days(CalendarEvent e, String from, String to) => [
      for (final o in occurrences(e, parseWall(from), parseWall(to)))
        formatWall(o.start),
    ];

void main() {
  test('Wöchentlich bleibt über die Zeitumstellung bei der Uhrzeit', () {
    final e = event('2026-03-02T15:00', '2026-03-02T16:00',
        repeat: Repeat.weekly);
    expect(days(e, '2026-03-20', '2026-04-10'),
        ['2026-03-23T15:00', '2026-03-30T15:00', '2026-04-06T15:00']);
  });

  test('Lange zurückliegender Beginn liefert jede Wiederholung', () {
    for (final (repeat, count) in [
      (Repeat.daily, 31),
      (Repeat.weekly, 5),
      (Repeat.biweekly, 2),
      (Repeat.monthly, 1),
      (Repeat.yearly, 1),
    ]) {
      final e =
          event('2001-01-02T08:00', '2001-01-02T09:00', repeat: repeat);
      final all = days(e, '2001-01-01', '2027-01-31')
          .where((d) => d.startsWith('2027-01'))
          .toList();
      expect(days(e, '2027-01-01', '2027-01-31'), all, reason: '$repeat');
      expect(all.length, closeTo(count, 1), reason: '$repeat');
    }
  });

  test('Alle Termine: jeder einmal, kommende und vergangene getrennt', () {
    ListItem item(String id, String due, {bool done = false}) => ListItem(
        id: id, sort: 0, listId: 'l', text: id, due: parseWall(due), done: done);
    final d = AppData()
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Schule', personId: 'mia'))
      ..put(event('2020-01-06', '2020-01-06',
          id: 'wöchentlich', repeat: Repeat.weekly, children: ['mia']))
      ..put(event('2020-01-06', '2020-01-06',
          id: 'beendet',
          repeat: Repeat.weekly,
          until: '2020-02-05',
          children: ['mia']))
      ..put(event('2027-01-10', '2027-01-20', id: 'läuft', children: ['mia']))
      ..put(event('2035-05-01', '2035-05-01', id: 'fern', children: ['mia']))
      ..put(event('2019-05-01', '2019-05-01', id: 'alt', children: ['mia']))
      ..put(event('2027-02-01', '2027-02-01', id: 'andere'))
      ..put(item('überfällig', '2026-12-01'))
      ..put(item('erledigt', '2026-12-02', done: true));
    final all = allEntries(
        d, parseWall('2027-01-15'), const CalendarFilter.person('mia'));
    expect(all.upcoming.map((e) => e.title),
        ['überfällig', 'läuft', 'wöchentlich', 'fern']);
    expect(formatDay(all.upcoming[2].start), '2027-01-18');
    expect(all.past.map((e) => e.title), ['erledigt', 'beendet', 'alt']);
    expect(formatDay(all.past[1].start), '2020-02-03');
  });

  test('Alle Termine: Abgehaktes ist vergangen, Wiederholtes steht einmal da',
      () {
    ListItem item(String id, String due, {int? doneAt}) => ListItem(
        id: id,
        sort: 0,
        listId: 'l',
        text: id,
        due: parseWall(due),
        done: doneAt != null,
        doneAt: doneAt);
    final d = AppData()
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Schule'))
      ..put(item('täglich', '2027-01-13', doneAt: 1))
      ..put(item('täglich~1', '2027-01-14', doneAt: 2))
      ..put(item('täglich~2', '2027-01-15'))
      ..put(item('beendet', '2027-01-01', doneAt: 1))
      ..put(item('beendet~1', '2027-01-02', doneAt: 2))
      ..put(item('vorab', '2027-01-22', doneAt: 3));
    final all = allEntries(d, parseWall('2027-01-15'));
    expect(all.upcoming.map((e) => e.title), ['täglich~2']);
    expect(all.past.map((e) => e.title), ['vorab', 'beendet~1']);
  });

  test('Alle Termine: Wechselt eine Wiederholung die Person, behält jede ihre',
      () {
    ListItem turn(String id, String person, {bool done = false}) => ListItem(
        id: id,
        sort: 1,
        listId: 'l',
        text: id,
        done: done,
        due: parseWall('2027-01-05'),
        personIds: [person]);
    final d = AppData()
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(const Child(id: 'tom', sort: 2, name: 'Tom'))
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Aufgaben'))
      ..put(turn('i', 'mia', done: true))
      ..put(turn('i~1', 'tom'));
    final day = parseWall('2027-01-05');
    final mia = allEntries(d, day, const CalendarFilter.person('mia'));
    expect(mia.past.single.item!.id, 'i');
    expect(mia.upcoming, isEmpty);
    expect(allEntries(d, day).past, isEmpty);
  });

  test('Monatlich am 31. gilt in kurzen Monaten der letzte Tag', () {
    final e = event('2027-01-31', '2027-01-31', repeat: Repeat.monthly);
    expect(days(e, '2027-02-01', '2027-04-30'),
        ['2027-02-28T00:00', '2027-03-31T00:00', '2027-04-30T00:00']);
  });

  test('Ende der Wiederholung und einzeln gelöschte Tage', () {
    final e = event('2027-01-04T10:00', '2027-01-04T11:00',
        repeat: Repeat.daily, until: '2027-01-07', skip: ['2027-01-05']);
    expect(days(e, '2027-01-01', '2027-01-31'),
        ['2027-01-04T10:00', '2027-01-06T10:00', '2027-01-07T10:00']);
  });

  test('Mehrtägige Termine erscheinen an jedem Tag, Mitternacht zählt nicht',
      () {
    final trip = occurrences(event('2027-01-30', '2027-02-02'),
            parseWall('2027-02-01'), parseWall('2027-02-28'))
        .single;
    expect(trip.isOn(parseWall('2027-02-02')), isTrue);
    expect(trip.isOn(parseWall('2027-02-03')), isFalse);
    final party = occurrences(event('2027-01-30T20:00', '2027-01-31T00:00'),
            parseWall('2027-01-30'), parseWall('2027-01-31'))
        .single;
    expect(party.lastDay, parseWall('2027-01-30'));
  });

  test('Kalender zeigt Termine und Listeneinträge, gefiltert nach Person', () {
    final d = AppData()
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Schule', personId: 'mia'))
      ..put(ListItem(
          id: 'i',
          sort: 1,
          listId: 'l',
          text: 'Heft kaufen',
          due: parseWall('2027-01-05')))
      ..put(event('2027-01-05T09:00', '2027-01-05T10:00', id: 'familie'))
      ..put(event('2027-01-05T08:00', '2027-01-05T09:00',
          id: 'arzt', children: ['mia'], parents: ['anna']))
      ..put(const Member(id: 'anna', sort: 1, name: 'Anna'))
      ..put(const Member(id: 'jo', sort: 2, name: 'Jo', removed: true))
      ..put(event('2027-01-06T09:00', '2027-01-06T10:00',
          id: 'yoga', parents: ['anna']))
      ..put(event('2027-01-07T09:00', '2027-01-07T10:00',
          id: 'früher', parents: ['jo']));
    List<String> titles(CalendarFilter f) => [
          for (final e in entriesBetween(
              d, parseWall('2027-01-01'), parseWall('2027-01-31'), f))
            e.title,
        ];
    expect(titles(const CalendarFilter.all()),
        ['Heft kaufen', 'arzt', 'familie', 'yoga', 'früher']);
    expect(titles(const CalendarFilter.family()), ['familie']);
    expect(titles(const CalendarFilter.person('mia')), ['Heft kaufen', 'arzt']);
    expect(titles(const CalendarFilter.person('anna')), ['arzt', 'yoga']);
    // Zugeordnet zählt, wer am Eintrag steht, nicht mehr die Liste.
    d.put(ListItem(
        id: 'i',
        sort: 1,
        listId: 'l',
        text: 'Heft kaufen',
        due: parseWall('2027-01-05'),
        personIds: const ['anna']));
    expect(titles(const CalendarFilter.person('mia')), ['arzt']);
    expect(titles(const CalendarFilter.person('anna')),
        ['Heft kaufen', 'arzt', 'yoga']);
  });

  test('Überfällig ist nur Offenes von früheren Tagen, Ältestes zuerst', () {
    ListItem item(String id, String? due,
            {bool done = false, String list = 'l'}) =>
        ListItem(
            id: id,
            sort: 1,
            listId: list,
            text: id,
            done: done,
            due: due == null ? null : parseWall(due),
            dueHasTime: due != null && due.contains('T'));
    final d = AppData()
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Haushalt'))
      ..put(const PlannerList(id: 'm', sort: 2, name: 'Schule', personId: 'mia'))
      ..put(item('gestern', '2027-01-04T18:00'))
      ..put(item('voriges Jahr', '2026-11-02', list: 'm'))
      ..put(item('erledigt', '2027-01-03', done: true))
      ..put(item('heute früh', '2027-01-05T00:01'))
      ..put(item('morgen', '2027-01-06'))
      ..put(item('ohne Termin', null))
      ..put(ListItem(
          id: 'pausiert',
          sort: 1,
          listId: 'l',
          text: 'pausiert',
          due: parseWall('2027-01-01'),
          repeat: ItemRepeat(RepeatUnit.day),
          pause: ItemPause(from: parseWall('2027-01-01'))))
      ..put(event('2027-01-02', '2027-01-02'));
    List<String> titles([CalendarFilter f = const CalendarFilter.all()]) => [
          for (final e in overdueEntries(d, parseWall('2027-01-05'), f)) e.title,
        ];
    expect(titles(), ['voriges Jahr', 'gestern']);
    expect(titles(const CalendarFilter.family()), ['gestern']);
    expect(titles(const CalendarFilter.person('mia')), ['voriges Jahr']);
  });

  test('In einer Merkliste ruhen Termine, und nichts lässt sich abhaken', () {
    final d = AppData()
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Ideen', memo: true))
      ..put(ListItem(
          id: 'i',
          sort: 1,
          listId: 'l',
          text: 'Zoo',
          due: parseWall('2027-01-04'),
          repeat: ItemRepeat(RepeatUnit.week)));
    final day = parseWall('2027-01-05');
    expect(overdueEntries(d, day), isEmpty);
    expect(entriesBetween(d, parseWall('2027-01-01'), day), isEmpty);
    d.setDone('i', true, at: day);
    expect(d.items.single.done, isFalse);
    expect(d.items.single.asPoint.toJson(),
        {'id': 'i', 'sort': 1, 'list': 'l', 'text': 'Zoo'});
    // Umgestellt gilt der Termin wieder, auch nach einem Umzug.
    final moved = d.list(d.setAudience(d.list('l')!, Audience.personal))!;
    expect(moved.memo, isTrue);
    d.put(PlannerList(id: moved.id, sort: 1, name: 'Ideen'));
    expect(overdueEntries(d, day), hasLength(1));
  });

  test('Monatsraster: ganze Wochen von Montag bis Sonntag', () {
    for (var m = 1; m <= 24; m++) {
      final days = monthDays(DateTime.utc(2026, m));
      expect(days.length % 7, 0);
      expect(days.first.weekday, DateTime.monday);
      expect(days.last.weekday, DateTime.sunday);
    }
  });
}
