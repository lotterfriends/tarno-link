import 'dart:math';

import 'wall_time.dart';

enum RepeatUnit {
  day('Tage'),
  week('Wochen'),
  month('Monate'),
  year('Jahre');

  const RepeatUnit(this.label);
  final String label;
}

/// Wiederholung eines Listeneintrags: alle [every] Tage, Wochen, Monate oder
/// Jahre. Beim Abhaken entsteht daraus der nächste Eintrag, siehe
/// `AppData.setDone`.
class ItemRepeat {
  const ItemRepeat._(this.unit, this.every,
      {this.weekdays = const [], this.monthDay});

  /// [weekdays] zählt nur bei Wochen, [monthDay] nur bei Monaten und Jahren.
  /// Was fehlt, kommt mit [startingAt] vom Termin.
  factory ItemRepeat(RepeatUnit unit,
          {int every = 1,
          Iterable<int> weekdays = const [],
          int? monthDay}) =>
      ItemRepeat._(unit, every.clamp(1, maxEvery),
          weekdays: unit == RepeatUnit.week
              ? (weekdays.toSet().toList()..sort())
              : const [],
          monthDay: unit == RepeatUnit.month || unit == RepeatUnit.year
              ? monthDay
              : null);

  static const maxEvery = 99;
  static const workdays = [1, 2, 3, 4, 5];

  final RepeatUnit unit;
  final int every;

  /// 1 = Montag bis 7 = Sonntag, aufsteigend.
  final List<int> weekdays;

  /// Tag des Monats. Steht für sich, damit aus dem 31. nach einem kürzeren
  /// Monat wieder der 31. wird.
  final int? monthDay;

  /// Angepasst an einen von Hand gewählten Termin: „Wöchentlich“ und
  /// „Monatlich“ richten sich nach ihm, mehrere Wochentage bleiben.
  ///
  /// [before] ist die bisherige Wiederholung, wenn [due] gleich geblieben ist:
  /// War er nur der verkürzte Monatsletzte, gilt weiter ihr [monthDay].
  ItemRepeat startingAt(DateTime due, {ItemRepeat? before}) {
    final day = before?.monthDay;
    return ItemRepeat(unit,
        every: every,
        weekdays: weekdays.length > 1 ? weekdays : [due.weekday],
        monthDay: day != null && inMonth(due, due.month, day) == due
            ? day
            : due.day);
  }

  /// Erster passender Termin ab [from].
  DateTime firstFrom(DateTime from) {
    if (weekdays.isEmpty) return from;
    var d = from;
    while (!weekdays.contains(d.weekday)) {
      d = addDays(d, 1);
    }
    return d;
  }

  DateTime _after(DateTime due) {
    switch (unit) {
      case RepeatUnit.day:
        return addDays(due, every);
      case RepeatUnit.week:
        final days = weekdays.isEmpty ? [due.weekday] : weekdays;
        final later = days.where((d) => d > due.weekday).firstOrNull;
        return addDays(
            due, (later ?? days.first + 7 * every) - due.weekday);
      case RepeatUnit.month:
        return inMonth(due, due.month + every, monthDay ?? due.day);
      case RepeatUnit.year:
        return inMonth(due, due.month + 12 * every, monthDay ?? due.day);
    }
  }

  /// Der Termin nach [due], aber keiner vor dem Tag [today]: Liegen
  /// gebliebenes soll nicht jede verpasste Wiederholung nachholen.
  DateTime next(DateTime due, DateTime today) {
    var d = _after(due);
    while (dayOf(d).isBefore(today)) {
      d = _after(d);
    }
    return d;
  }

  static const dayNames = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  /// „Täglich“, „Wochentage“, „Alle 2 Wochen: Mo, Mi“. Ein einzelner
  /// Wochentag steht schon am Termin.
  String get label {
    if (every == 1 && unit == RepeatUnit.week && _isWorkdays) {
      return 'Wochentage';
    }
    final base = every > 1
        ? 'Alle $every ${unit.label}'
        : switch (unit) {
            RepeatUnit.day => 'Täglich',
            RepeatUnit.week => 'Wöchentlich',
            RepeatUnit.month => 'Monatlich',
            RepeatUnit.year => 'Jährlich',
          };
    return weekdays.length < 2
        ? base
        : '$base: ${weekdays.map((d) => dayNames[d - 1]).join(', ')}';
  }

  bool get _isWorkdays =>
      weekdays.length == workdays.length && weekdays.every(workdays.contains);

  Map<String, dynamic> toJson() => {
        'unit': unit.name,
        'every': every,
        if (weekdays.isNotEmpty) 'days': weekdays,
        if (monthDay != null) 'day': monthDay,
      };

  /// `null` = keine oder eine Einheit, die diese Version nicht kennt.
  static ItemRepeat? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final unit = RepeatUnit.values.asNameMap()[json['unit']];
    if (unit == null) return null;
    final day = (json['day'] as num?)?.toInt();
    return ItemRepeat(unit,
        every: (json['every'] as num?)?.toInt() ?? 1,
        weekdays: [
          for (final d in json['days'] as List? ?? const [])
            if (d is num && d >= 1 && d <= 7) d.toInt(),
        ],
        monthDay: day == null ? null : min(31, max(1, day)));
  }
}
