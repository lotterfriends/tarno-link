import 'dart:math';

import 'models.dart';
import 'wall_time.dart';

/// Ein Vorkommen im Kalender: ein Termin (bzw. eine seiner Wiederholungen)
/// oder ein Listeneintrag mit Termin.
class CalendarEntry {
  const CalendarEntry.event(CalendarEvent this.event, this.start, this.end)
      : item = null,
        list = null;

  CalendarEntry.item(ListItem this.item, PlannerList this.list)
      : event = null,
        start = item.due!,
        end = item.due!;

  final CalendarEvent? event;
  final ListItem? item;
  final PlannerList? list;
  final DateTime start;
  final DateTime end;

  String get title => event?.title ?? item!.text;
  bool get allDay => event?.allDay ?? !item!.dueHasTime;
  bool get done => item?.done ?? false;

  /// Beteiligte Kinder, die es noch gibt.
  List<Child> children(AppData data) => [
        for (final id in event?.childIds ?? [?list!.childId])
          ?data.child(id),
      ];

  /// Beteiligte Elternteile, auch wenn ihr Konto inzwischen entfernt ist.
  List<Member> parents(AppData data) => [
        for (final id in event?.parentIds ?? const <String>[])
          ?data.member(id),
      ];

  bool isFamily(AppData data) =>
      children(data).isEmpty && parents(data).isEmpty;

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
      final month = start.month + (repeat == Repeat.yearly ? 12 * n : n);
      final last = DateTime.utc(start.year, month + 1, 0).day;
      return DateTime.utc(start.year, month, min(start.day, last), start.hour,
          start.minute);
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

/// Auswahl im Kalender.
class CalendarFilter {
  const CalendarFilter.all()
      : family = false,
        childId = null,
        parentId = null;
  const CalendarFilter.family()
      : family = true,
        childId = null,
        parentId = null;
  const CalendarFilter.child(String this.childId)
      : family = false,
        parentId = null;
  const CalendarFilter.parent(String this.parentId)
      : family = false,
        childId = null;

  /// Nur Termine, die niemandem zugeordnet sind.
  final bool family;
  final String? childId;
  final String? parentId;

  bool matches(CalendarEntry e, AppData data) {
    if (family) return e.isFamily(data);
    if (childId != null) return e.children(data).any((c) => c.id == childId);
    if (parentId != null) return e.parents(data).any((m) => m.id == parentId);
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is CalendarFilter &&
      other.family == family &&
      other.childId == childId &&
      other.parentId == parentId;

  @override
  int get hashCode => Object.hash(family, childId, parentId);
}

/// Alles zwischen [from] und [to] (Tage, einschließlich), nach Beginn
/// sortiert; Ganztägiges steht am Tag zuerst.
List<CalendarEntry> entriesBetween(AppData data, DateTime from, DateTime to,
    [CalendarFilter filter = const CalendarFilter.all()]) {
  final out = <CalendarEntry>[
    for (final e in data.events) ...occurrences(e, from, to),
    for (final i in data.items)
      if (i.due != null &&
          !dayOf(i.due!).isBefore(from) &&
          !dayOf(i.due!).isAfter(to))
        if (data.list(i.listId) case final list?) CalendarEntry.item(i, list),
  ].where((e) => filter.matches(e, data)).toList();
  return out..sort(compareEntries);
}

int compareEntries(CalendarEntry a, CalendarEntry b) {
  var c = a.firstDay.compareTo(b.firstDay);
  if (c == 0 && a.allDay != b.allDay) c = a.allDay ? -1 : 1;
  if (c == 0) c = a.start.compareTo(b.start);
  return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
}
