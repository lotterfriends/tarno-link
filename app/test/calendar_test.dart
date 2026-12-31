import 'package:flutter_test/flutter_test.dart';
import 'package:tarno_link/calendar.dart';
import 'package:tarno_link/format.dart';
import 'package:tarno_link/item_repeat.dart';
import 'package:tarno_link/models.dart';
import 'package:tarno_link/wall_time.dart';
import 'package:tarno_link/widgets/month_grid.dart';

CalendarEvent event(String start, String end,
        {ItemRepeat? repeat,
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
        repeat: ItemRepeat(RepeatUnit.week));
    expect(days(e, '2026-03-20', '2026-04-10'),
        ['2026-03-23T15:00', '2026-03-30T15:00', '2026-04-06T15:00']);
  });

  test('Lange zurückliegender Beginn liefert jede Wiederholung', () {
    for (final (repeat, count) in [
      (ItemRepeat(RepeatUnit.day), 31),
      (ItemRepeat(RepeatUnit.week), 5),
      (ItemRepeat(RepeatUnit.week, every: 2), 2),
      (ItemRepeat(RepeatUnit.month), 1),
      (ItemRepeat(RepeatUnit.year), 1),
      (ItemRepeat(RepeatUnit.day, every: 3), 10),
      (ItemRepeat(RepeatUnit.week, every: 3, weekdays: [1, 7]), 3),
      (ItemRepeat(RepeatUnit.month, every: 5), 1),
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

  test('Alter in Monaten, auch am Monatsende und am 29. Februar', () {
    for (final (born, day, months) in [
      ('2021-05-05', '2026-05-04', 59),
      ('2021-05-05', '2026-05-05', 60),
      ('2026-05-31', '2026-06-29', 0),
      ('2026-05-31', '2026-06-30', 1),
      ('2024-02-29', '2026-02-27', 23),
      ('2024-02-29', '2026-02-28', 24),
      ('2026-12-05', '2027-01-04', 0),
      ('2026-12-05', '2027-01-05', 1),
      ('2026-05-05', '2026-05-04', -1),
    ]) {
      expect(ageInMonths(parseWall(born), parseWall(day)), months,
          reason: '$born, $day');
    }
    expect([0, 11, 12, 23, 60].map(formatAgeShort),
        ['0M', '11M', '1J', '1J', '5J']);
    expect([0, 1, 11, 23, 24].map(formatAge),
        ['Unter 1 Monat', '1 Monat', '11 Monate', '1 Jahr', '2 Jahre']);
  });

  test('Geburtstage stehen jedes Jahr ab der Geburt im Kalender', () {
    final d = AppData()
      ..put(Child(
          id: 'mia', sort: 1, name: 'Mia', birthday: parseWall('2024-02-29')))
      ..put(Member(
          id: 'a', sort: 1, name: 'Anna', birthday: parseWall('1990-07-01')))
      // Steht für Mia, die ihren eigenen Geburtstag hat.
      ..put(Member(
          id: 'm',
          sort: 2,
          name: 'Konto',
          childId: 'mia',
          birthday: parseWall('2000-01-01')))
      ..put(Member(
          id: 'weg',
          sort: 3,
          name: 'Weg',
          removed: true,
          birthday: parseWall('2000-01-01')))
      ..put(const Note(id: 'n', sort: 1, personId: 'weg', text: 'x'));
    List<(String, String)> show(Iterable<CalendarEntry> l) =>
        [for (final e in l) (formatDay(e.firstDay), e.title)];
    final from = parseWall('2023-08-01'), to = parseWall('2026-02-28');
    expect(show(entriesBetween(d, from, to)), [
      ('2024-02-29', 'Mia ist geboren'),
      ('2024-07-01', 'Anna wird 34'),
      ('2025-02-28', 'Mia wird 1'),
      ('2025-07-01', 'Anna wird 35'),
      ('2026-02-28', 'Mia wird 2'),
    ]);
    expect(
        show(entriesBetween(d, from, to, const CalendarFilter.person('a')))
            .length,
        2);
    expect(entriesBetween(d, from, to, const CalendarFilter.family()), isEmpty);
    final all = allEntries(d, parseWall('2027-03-01'));
    expect(show(all.upcoming),
        [('2027-07-01', 'Anna wird 37'), ('2028-02-29', 'Mia wird 4')]);
    expect(all.past, isEmpty);
    // Am Tag selbst steht er noch an.
    expect(show(nextBirthdays(d, parseWall('2027-07-01'))).toSet(),
        {('2027-07-01', 'Anna wird 37'), ('2028-02-29', 'Mia wird 4')});

    // Gespeichert und wieder gelesen.
    for (final p in d.people.where((p) => p.birthday != null)) {
      final read = p.kind.fromJson(p.toJson()) as Person;
      expect(read.birthday, p.birthday);
    }
    expect(
        d.member('a')!.copyWith(birthday: () => null).toJson(), isNot(contains('birthday')));
  });

  test('Beim Verknüpfen übernimmt das Kind den Geburtstag des Kontos', () {
    final born = parseWall('2021-05-05'), other = parseWall('2020-01-01');
    for (final (own, expected) in [(null, born), (other, other)]) {
      final d = AppData()
        ..put(Child(id: 'k', sort: 1, name: 'Mia', color: 3, birthday: own))
        ..put(Member(
            id: 'm', sort: 1, name: 'Mia', childRole: true, birthday: born))
        ..relink('k', to: 'm');
      final kid = d.child('k')!;
      expect((kid.birthday, kid.color), (expected, 3));
      expect(d.member('m')!.childId, 'k');
    }
  });

  test('Alle Termine: jeder einmal, kommende und vergangene getrennt', () {
    ListItem item(String id, String due, {bool done = false}) => ListItem(
        id: id, sort: 0, listId: 'l', text: id, due: parseWall(due), done: done);
    final d = AppData()
      ..put(const Child(id: 'mia', sort: 1, name: 'Mia'))
      ..put(const PlannerList(id: 'l', sort: 1, name: 'Schule', personId: 'mia'))
      ..put(event('2020-01-06', '2020-01-06',
          id: 'wöchentlich', repeat: ItemRepeat(RepeatUnit.week), children: ['mia']))
      ..put(event('2020-01-06', '2020-01-06',
          id: 'beendet',
          repeat: ItemRepeat(RepeatUnit.week),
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
    final e = event('2027-01-31', '2027-01-31', repeat: ItemRepeat(RepeatUnit.month));
    expect(days(e, '2027-02-01', '2027-04-30'),
        ['2027-02-28T00:00', '2027-03-31T00:00', '2027-04-30T00:00']);
  });

  test('Eigene Abstände zählen ab dem Beginn', () {
    List<String> all(ItemRepeat repeat, String start, String to) => [
          for (final d in days(event(start, start, repeat: repeat), start, to))
            d.substring(0, 10),
        ];
    expect(all(ItemRepeat(RepeatUnit.day, every: 2), '2027-01-01', '2027-01-06'),
        ['2027-01-01', '2027-01-03', '2027-01-05']);
    expect(
        all(ItemRepeat(RepeatUnit.week, every: 5), '2027-01-04', '2027-03-20'),
        ['2027-01-04', '2027-02-08', '2027-03-15']);
    expect(
        all(ItemRepeat(RepeatUnit.month, every: 3), '2026-11-30', '2027-06-01'),
        ['2026-11-30', '2027-02-28', '2027-05-30']);
    expect(all(ItemRepeat(RepeatUnit.year, every: 4), '2024-02-29', '2028-12-31'),
        ['2024-02-29', '2028-02-29']);
    // Beginn am Mittwoch: Der Montag derselben Woche liegt davor.
    expect(
        all(ItemRepeat(RepeatUnit.week, every: 2, weekdays: [1, 3]),
            '2027-01-06', '2027-02-01'),
        ['2027-01-06', '2027-01-18', '2027-01-20', '2027-02-01']);
    // Der gewählte Beginn gilt auch an einem anderen Wochentag.
    expect(
        all(ItemRepeat(RepeatUnit.week, weekdays: [1, 3]), '2027-01-05',
            '2027-01-11'),
        ['2027-01-05', '2027-01-06', '2027-01-11']);
  });

  test('Lange Abstände: nächstes und letztes Vorkommen', () {
    final e = event('2020-01-01', '2020-01-01',
        repeat: ItemRepeat(RepeatUnit.year, every: 20));
    expect(formatDay(nearestOccurrence(e, parseWall('2027-01-01')).start),
        '2040-01-01');
    final ended = event('2020-01-01', '2020-01-01',
        repeat: ItemRepeat(RepeatUnit.year, every: 3), until: '2025-12-31');
    expect(formatDay(nearestOccurrence(ended, parseWall('2027-01-01')).start),
        '2023-01-01');
  });

  test('In den Daten: üblicher Name, sonst der Abstand', () {
    Map<String, dynamic> json(ItemRepeat r) {
      final e = event('2027-01-04', '2027-01-04', repeat: r.forEvent).toJson();
      expect(CalendarEvent.fromJson(e).toJson(), e);
      return {
        for (final k in ['repeat', 'interval'])
          if (e[k] != null) k: e[k],
      };
    }

    expect(json(ItemRepeat(RepeatUnit.week, every: 2, weekdays: [1])),
        {'repeat': 'biweekly'});
    expect(json(ItemRepeat(RepeatUnit.month, every: 3, monthDay: 4)), {
      'interval': {'unit': 'month', 'every': 3},
    });
    expect(json(ItemRepeat(RepeatUnit.week, weekdays: [1, 3])), {
      'interval': {
        'unit': 'week',
        'every': 1,
        'days': [1, 3],
      },
    });
  });

  test('Ende der Wiederholung und einzeln gelöschte Tage', () {
    final e = event('2027-01-04T10:00', '2027-01-04T11:00',
        repeat: ItemRepeat(RepeatUnit.day), until: '2027-01-07', skip: ['2027-01-05']);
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
