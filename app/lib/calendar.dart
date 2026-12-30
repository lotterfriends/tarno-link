import 'dart:math';

import 'chores.dart';
import 'models.dart';
import 'wall_time.dart';

/// Ein Vorkommen im Kalender: ein Termin (bzw. eine seiner Wiederholungen),
/// ein Listeneintrag mit Termin oder eine Haushaltsaufgabe.
class CalendarEntry {
  const CalendarEntry.event(CalendarEvent this.event, this.start, this.end)
      : item = null,
        list = null,
        chore = null;

  CalendarEntry.item(ListItem this.item, PlannerList this.list)
      : event = null,
        chore = null,
        start = item.due!,
        end = item.due!;

  CalendarEntry.chore(ChoreEntry this.chore)
      : event = null,
        item = null,
        list = null,
        start = chore.due,
        end = chore.due;

  final CalendarEvent? event;
  final ListItem? item;
  final PlannerList? list;
  final ChoreEntry? chore;
  final DateTime start;
  final DateTime end;

  /// Gleich für alle Vorkommen eines Termins oder einer Aufgabe.
  String get sourceId => event?.id ?? item?.id ?? chore!.chore.id;

  String get title => event?.title ?? item?.text ?? chore!.title;
  bool get allDay =>
      event?.allDay ?? (item == null || !item!.dueHasTime);
  bool get done => item?.done ?? chore?.done ?? false;

  /// Offene Aufgabe, deren Tag vorbei ist. Termine sind nie überfällig.
  bool overdueOn(DateTime today) =>
      item?.overdueOn(today) ?? chore?.overdueOn(today) ?? false;

  /// Alle Beteiligten, auch wenn ihr Konto inzwischen entfernt ist; niemand =
  /// Familie. Ein Listeneintrag, der niemandem zugeordnet ist, gehört zu der
  /// Person seiner Liste.
  Set<Person> people(AppData data) {
    if (chore case final chore?) return {...chore.people(data)};
    if (item case final item?) {
      final assigned = data.assignedTo(item);
      return assigned.isNotEmpty ? assigned : {?data.person(list!.personId)};
    }
    return {
      for (final id in [...event!.parentIds, ...event!.childIds])
        ?data.person(id),
    };
  }

  DateTime get firstDay => dayOf(start);

  /// Letzter Tag. Endet ein Termin genau um Mitternacht, zählt der neue Tag
  /// nicht mehr dazu.
  DateTime get lastDay {
    if (allDay || !end.isAfter(start)) return dayOf(end);
    return dayOf(end.subtract(const Duration(minutes: 1)));
  }

  bool isOn(DateTime day) => !firstDay.isAfter(day) && !lastDay.isBefore(day);
}

/// Die [n]-te Wiederholung des Beginns. Gibt es den Tag im Monat nicht
/// (31., 29. Februar), gilt der letzte Tag des Monats.
DateTime _nth(DateTime start, Repeat repeat, int n) {
  switch (repeat) {
    case Repeat.none:
      return start;
    case Repeat.daily:
      return addDays(start, n);
    case Repeat.weekly:
      return addDays(start, 7 * n);
    case Repeat.biweekly:
      return addDays(start, 14 * n);
    case Repeat.monthly:
    case Repeat.yearly:
      return inMonth(start,
          start.month + (repeat == Repeat.yearly ? 12 * n : n), start.day);
  }
}

/// Vorkommen von [e], die einen der Tage [from] bis [to] (einschließlich)
/// berühren.
Iterable<CalendarEntry> occurrences(
    CalendarEvent e, DateTime from, DateTime to) sync* {
  final length = e.end.difference(e.start);
  if (e.repeat == Repeat.none) {
    final o = CalendarEntry.event(e, e.start, e.end);
    if (!o.firstDay.isAfter(to) && !o.lastDay.isBefore(from)) yield o;
    return;
  }
  // Weit zurückliegende Wiederholungen überspringen (mit etwas Reserve).
  final gap = from.difference(e.start).inDays - length.inDays;
  final step = switch (e.repeat) {
    Repeat.daily => 1,
    Repeat.weekly => 7,
    Repeat.biweekly => 14,
    Repeat.monthly => 31,
    Repeat.yearly || Repeat.none => 366,
  };
  for (var n = max(0, gap ~/ step - 1);; n++) {
    final start = _nth(e.start, e.repeat, n);
    final day = dayOf(start);
    if (day.isAfter(to)) return;
    if (e.repeatUntil != null && day.isAfter(e.repeatUntil!)) return;
    if (e.skip.contains(formatDay(day))) continue;
    final o = CalendarEntry.event(e, start, start.add(length));
    if (!o.lastDay.isBefore(from)) yield o;
  }
}

/// Das Vorkommen von [e], das am Tag [day] läuft oder als nächstes kommt, sonst
/// das letzte.
CalendarEntry nearestOccurrence(CalendarEvent e, DateTime day) {
  final first = dayOf(e.start);
  final from = first.isAfter(day) ? first : day;
  final last = e.repeatUntil ?? first;
  // Der 29. Februar kann acht Jahre auf sich warten lassen, Gelöschtes
  // dazwischen kommt noch dazu.
  return occurrences(e, day, addDays(from, 366 * 10)).firstOrNull ??
      occurrences(e, addDays(last, -366 * 2), last).lastOrNull ??
      CalendarEntry.event(e, e.start, e.end);
}

/// Auswahl im Kalender.
class CalendarFilter {
  const CalendarFilter.all()
      : family = false,
        personId = null;
  const CalendarFilter.family()
      : family = true,
        personId = null;
  const CalendarFilter.person(String this.personId) : family = false;

  /// Nur Termine, die niemandem zugeordnet sind.
  final bool family;
  final String? personId;

  bool matches(CalendarEntry e, AppData data) {
    if (family) return e.people(data).isEmpty;
    return personId == null || e.people(data).any((p) => p.id == personId);
  }

  @override
  bool operator ==(Object other) =>
      other is CalendarFilter &&
      other.family == family &&
      other.personId == personId;

  @override
  int get hashCode => Object.hash(family, personId);
}

/// Alles zwischen [from] und [to] (Tage, einschließlich), nach Beginn
/// sortiert; Ganztägiges steht am Tag zuerst.
List<CalendarEntry> entriesBetween(AppData data, DateTime from, DateTime to,
    [CalendarFilter filter = const CalendarFilter.all()]) {
  final out = <CalendarEntry>[
    for (final e in data.events) ...occurrences(e, from, to),
    for (final i in data.items)
      // Ohne Enddatum pausiert: Es steht kein nächster Termin fest.
      if (i.due != null &&
          (i.pause == null || i.pause!.until != null) &&
          !dayOf(i.due!).isBefore(from) &&
          !dayOf(i.due!).isAfter(to))
        if (data.list(i.listId) case final list? when !list.memo)
          CalendarEntry.item(i, list),
    for (final c in [...data.openChores, ...data.doneChores])
      if (!c.due.isBefore(from) && !c.due.isAfter(to)) CalendarEntry.chore(c),
  ].where((e) => filter.matches(e, data)).toList();
  return out..sort(compareEntries);
}

/// Offene Listeneinträge und Haushaltsaufgaben, deren Termin vor dem Tag [today] liegt, die ältesten
/// zuerst. Termine lassen sich nicht abhaken und sind daher nie überfällig.
List<CalendarEntry> overdueEntries(AppData data, DateTime today,
        [CalendarFilter filter = const CalendarFilter.all()]) =>
    [
      for (final i in data.items)
        if (i.overdueOn(today))
          if (data.list(i.listId) case final list? when !list.memo)
            CalendarEntry.item(i, list),
      for (final c in data.openChores)
        if (c.overdueOn(today)) CalendarEntry.chore(c),
    ].where((e) => filter.matches(e, data)).toList()
      ..sort(compareEntries);

/// Alles ohne zeitliche Grenze, jeden Termin einmal: Wiederholte stehen mit dem
/// nächsten Vorkommen da, abgelaufene mit dem letzten. Überfälliges ist noch zu
/// tun und zählt deshalb zu den kommenden, Abgehaktes immer zu den vergangenen.
/// Vergangenes beginnt mit dem Neuesten.
({List<CalendarEntry> upcoming, List<CalendarEntry> past}) allEntries(
    AppData data, DateTime today,
    [CalendarFilter filter = const CalendarFilter.all()]) {
  final upcoming = <CalendarEntry>[];
  final past = <CalendarEntry>[];
  // Ohne Enddatum pausiert: Es steht kein nächster Termin fest.
  final items = data.items.where(
      (i) => i.due != null && (i.pause == null || i.pause!.until != null));
  // Von einer Wiederholung nur den offenen oder zuletzt erledigten Eintrag.
  final series = <(String, String)>{};
  final chores = <String>{};
  for (final e in [
    for (final e in data.events) nearestOccurrence(e, today),
    for (final i in [
      ...items.where((i) => !i.done),
      ...items.where((i) => i.done).toList()
        ..sort((a, b) => (b.doneAt ?? b.sort).compareTo(a.doneAt ?? a.sort)),
    ])
      if (data.list(i.listId) case final list? when !list.memo)
        if (CalendarEntry.item(i, list) case final e
            // Zuerst der Filter: Eine Wiederholung kann die Person wechseln.
            when filter.matches(e, data) && series.add((i.listId, i.series)))
          e,
    for (final c in [
      ...data.openChores,
      ...data.doneChores
        ..sort((a, b) => b.turn!.doneAt.compareTo(a.turn!.doneAt)),
    ])
      if (CalendarEntry.chore(c) case final e
          when filter.matches(e, data) && chores.add(c.chore.id))
        e,
  ]) {
    if (!filter.matches(e, data)) continue;
    final over =
        e.event == null ? e.done : e.lastDay.isBefore(today);
    (over ? past : upcoming).add(e);
  }
  return (
    upcoming: upcoming..sort(compareEntries),
    past: past..sort((a, b) => compareEntries(b, a)),
  );
}

int compareEntries(CalendarEntry a, CalendarEntry b) {
  var c = a.firstDay.compareTo(b.firstDay);
  if (c == 0 && a.allDay != b.allDay) c = a.allDay ? -1 : 1;
  if (c == 0) c = a.start.compareTo(b.start);
  return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
}
