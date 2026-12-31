import 'package:intl/intl.dart';

import 'activity.dart';
import 'calendar.dart';
import 'item_repeat.dart';
import 'models.dart';
import 'wall_time.dart';

const _de = 'de_DE';

String formatTime(DateTime t) => DateFormat('HH:mm', _de).format(t);

/// „Mo., 5. Januar 2027“, im laufenden Jahr ohne Jahreszahl.
String formatDateLong(DateTime t) => DateFormat(
        t.year == today().year ? 'EEEE, d. MMMM' : 'EEEE, d. MMMM y', _de)
    .format(t);

String formatDateShort(DateTime t) =>
    DateFormat(t.year == today().year ? 'E d. MMM' : 'E d. MMM y', _de)
        .format(t);

/// „Di. 05.01.2027“, immer mit Jahr.
String formatDateNumeric(DateTime t) =>
    DateFormat('E dd.MM.y', _de).format(t);

String formatMonth(DateTime t) => DateFormat('MMMM y', _de).format(t);

/// Tag einer Mahlzeit im Kochplan.
String formatMealDay(DateTime? day) =>
    day == null ? 'Ohne Tag' : formatDayName(day);

/// „Heute“, „Morgen“, „Gestern“, sonst das Datum.
String formatDayName(DateTime t) => switch (
        dayOf(t).difference(today()).inDays) {
      0 => 'Heute',
      1 => 'Morgen',
      -1 => 'Gestern',
      _ => formatDateShort(t),
    };

String formatDue(DateTime t, bool hasTime) =>
    hasTime ? '${formatDayName(t)}, ${formatTime(t)}' : formatDayName(t);

/// „5. Mai 2021“
String formatBirthday(DateTime t) => DateFormat('d. MMMM y', _de).format(t);

/// Alter für das Bild einer Person: „5J“, im ersten Lebensjahr „7M“.
String formatAgeShort(int months) =>
    months < 12 ? '${months}M' : '${months ~/ 12}J';

/// Alter ausgeschrieben: „5 Jahre“, im ersten Lebensjahr „7 Monate“.
String formatAge(int months) => switch (months) {
      0 => 'Unter 1 Monat',
      1 => '1 Monat',
      < 12 => '$months Monate',
      < 24 => '1 Jahr',
      _ => '${months ~/ 12} Jahre',
    };

String formatPoints(int n) => n == 1 ? '1 Punkt' : '${formatNumber(n)} Punkte';

String formatPause(ItemPause pause) => pause.until == null
    ? 'Pausiert'
    : 'Pausiert bis ${formatDateShort(pause.until!)}';

/// Wie lange [t] her ist: „vor 5 Min.“, „vor 3 Std.“, „gestern“,
/// „vor 12 Tagen“. Ohne Uhrzeit zählen nur die Tage.
String formatAgo(DateTime t, bool hasTime, {DateTime? now}) {
  final n = now ?? wallNow();
  final passed = n.difference(t);
  // Ein paar Minuten gehen die Uhren zweier Geräte auseinander.
  if (passed.inMinutes < -5) return 'in der Zukunft';
  if (hasTime && passed.inHours < 24) {
    return passed.inMinutes < 1
        ? 'gerade eben'
        : passed.inHours < 1
            ? 'vor ${passed.inMinutes} Min.'
            : 'vor ${passed.inHours} Std.';
  }
  final days = dayOf(n).difference(dayOf(t)).inDays;
  return days < 1
      ? 'heute'
      : days == 1
          ? 'gestern'
          : 'vor $days Tagen';
}

/// Inhalt eines Tagebuchfelds, z. B. „7,5“ oder „Ja“.
String formatFieldValue(Object value) => switch (value) {
      num() => formatNumber(value),
      bool() => value ? 'Ja' : 'Nein',
      _ => '$value',
    };

/// [value] so, wie ihn ein Feld der Art von [f] speichert; `null` = passt nicht
/// dazu. Nötig, wenn die Art des Felds nach dem Eintragen geändert wurde.
Object? fieldValueFor(DiaryField f, Object value) {
  final text = formatFieldValue(value);
  return switch (f.type) {
    FieldType.text => text,
    FieldType.number => value is num ? value : parseNumber(text),
    FieldType.yesNo => switch (text.trim().toLowerCase()) {
        'ja' => true,
        'nein' => false,
        _ => null,
      },
    FieldType.choice => f.options.contains(text) ? text : null,
  };
}

String formatNumber(num n) =>
    (NumberFormat.decimalPattern(_de)..maximumFractionDigits = 6).format(n);

/// Liest „7“, „-1,5“, „38.2“ und „1.200,5“; `null` = keine Zahl. Punkte vor
/// Dreiergruppen trennen Tausender wie in der Anzeige: „1.200“ ist 1200.
num? parseNumber(String s) {
  var t = s.trim();
  if (RegExp(r'^-?[1-9]\d{0,2}(\.\d{3})+(,\d+)?$').hasMatch(t)) {
    t = t.replaceAll('.', '');
  }
  t = t.replaceAll(',', '.');
  if (!RegExp(r'^-?\d{1,9}(\.\d{1,6})?$').hasMatch(t)) return null;
  return num.parse(t);
}

/// Wer wann abgehakt hat: „Anna, Heute, 14:05“ oder „Oma (per Link), Heute,
/// 14:05“, ohne Konto nur der Zeitpunkt.
String formatChecked(ListItem item, AppData data) => [
      if (item.guest case final guest?)
        '$guest (per Link)'
      else if (item.doneBy != null)
        memberName(data, item.doneBy),
      formatDue(
          toWall(DateTime.fromMillisecondsSinceEpoch(item.doneAt!)), true),
    ].join(', ');

/// Uhrzeit eines Kalendereintrags, wie sie am Tag [day] gilt.
String formatEntryTime(CalendarEntry e, DateTime day) {
  if (e.allDay) {
    return e.firstDay == e.lastDay
        ? 'Ganztägig'
        : '${formatDateShort(e.firstDay)} – ${formatDateShort(e.lastDay)}';
  }
  if (e.firstDay == e.lastDay) {
    return e.end == e.start
        ? formatTime(e.start)
        : '${formatTime(e.start)} – ${formatTime(e.end)}';
  }
  if (day == e.firstDay) return 'ab ${formatTime(e.start)}';
  if (day == e.lastDay) return 'bis ${formatTime(e.end)}';
  return 'Ganztägig';
}

/// Termin in einer Zeile: „Turnen: Di. 5. Jan., 15:00 – 16:00, wöchentlich
/// (Mia)“. Immer mit Datum: Eine Benachrichtigung mit „Morgen“ stimmt am
/// nächsten Tag nicht mehr.
String formatEvent(CalendarEvent e, AppData data) {
  final sameDay = dayOf(e.start) == dayOf(e.end);
  String point(DateTime t) =>
      '${formatDateShort(t)}${e.allDay ? '' : ', ${formatTime(t)}'}';
  final when = sameDay
      ? '${point(e.start)}'
          '${e.allDay || e.end == e.start ? '' : ' – ${formatTime(e.end)}'}'
      : '${point(e.start)} – ${point(e.end)}';
  final people = {
    for (final id in [...e.parentIds, ...e.childIds]) ?data.person(id)?.name,
  };
  return '${e.title}: $when'
      '${e.repeat == null ? '' : ', ${e.repeat!.inlineLabel}'}'
      '${people.isEmpty ? '' : ' (${people.join(', ')})'}';
}

/// „28. Dez. – 3. Jan.“
String formatWeek(DateTime monday) {
  final f = DateFormat('d. MMM', _de);
  return '${f.format(monday)} – ${f.format(addDays(monday, 6))}';
}

/// Dauer und Kategorien in einer Zeile.
String recipeDetails(Recipe r) =>
    [if (r.minutes case final m?) formatMinutes(m), ...r.categories]
        .join(' · ');

/// „45 min“, „1 h 30 min“
String formatMinutes(int minutes) => [
      if (minutes >= 60) '${minutes ~/ 60} h',
      if (minutes % 60 != 0 || minutes == 0) '${minutes % 60} min',
    ].join(' ');

String formatPrice(int cents) =>
    NumberFormat.currency(locale: _de, symbol: '€').format(cents / 100);

/// Liest „1,99“, „1.99 €“ oder „2“ als Cent; `null` = kein Preis.
int? parsePrice(String s) {
  final m = RegExp(r'^\s*(\d{1,6})(?:[.,](\d{1,2}))?\s*€?\s*$').firstMatch(s);
  if (m == null) return null;
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}

final _priceAtEnd = RegExp(
    r'^(.*?\S)\s+(?:(€)\s*)?(\d{1,6}(?:([.,])\d{1,2})?)\s*(€|euro?)?$',
    caseSensitive: false);

final _beforeDate = RegExp(
    r'(^|\s)(ab|am|bis|vom|zum|seit|dem|den|'
    r'(mo|di|mi|do|fr|sa|so)[.,]?|'
    r'(mon|diens|donners|frei|sams|sonn)tag,?|mittwoch,?)$'
    r'|\d\.?\s*[-–]$',
    caseSensitive: false);

/// „31.12“ kann ein Tag sein, „1.99“ nicht.
bool _isDate(String s) {
  final [day, month] = s.split('.').map(int.parse).toList();
  return day >= 1 && day <= 31 && month >= 1 && month <= 12;
}

/// Trennt einen Preis am Ende ab: „Butter 1,99“, „Butter 1.99 €“. Ganze Zahlen
/// zählen nur mit Währung, sonst wären „Eier 10“ zehn Euro.
({String text, int? price}) splitPrice(String s) {
  final text = s.trim();
  final none = (text: text, price: null);
  final m = _priceAtEnd.firstMatch(text);
  if (m == null) return none;
  final before = m[1]!;
  // „1 299,00 €“ hat ein Tausendertrennzeichen, „statt 2,99“ nennt den alten Preis.
  if (RegExp(r'^\d{3}(\D|$)').hasMatch(m[3]!) &&
          RegExp(r'(^|\s)\d{1,3}$').hasMatch(before) ||
      RegExp(r'(^|\s)statt$', caseSensitive: false).hasMatch(before)) {
    return none;
  }
  if (m[2] == null && m[5] == null) {
    if (m[4] == null) return none;
    // „6 x 1,5“ ist eine Packungsgröße, „bis 31.12“ ein Datum.
    if (RegExp(r'(^|[\s\d])[x×]$', caseSensitive: false).hasMatch(before) ||
        m[4] == '.' && _isDate(m[3]!) && _beforeDate.hasMatch(before)) {
      return none;
    }
  }
  // „Butter: 1,99“, „Butter für 1,99“
  final name = before
      .replaceFirst(RegExp(r'(\s+(ab|für|nur)|\s*[-–:,=])$', caseSensitive: false), '')
      .trim();
  return name.isEmpty ? none : (text: name, price: parsePrice(m[3]!));
}
