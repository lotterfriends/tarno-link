import 'package:intl/intl.dart';

import 'activity.dart';
import 'calendar.dart';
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

String formatMonth(DateTime t) => DateFormat('MMMM y', _de).format(t);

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

/// Wer wann abgehakt hat: „Anna, Heute, 14:05“, ohne Konto nur der Zeitpunkt.
String formatChecked(ListItem item, AppData data) => [
      if (item.doneBy != null) memberName(data, item.doneBy),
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

String formatPrice(int cents) =>
    NumberFormat.currency(locale: _de, symbol: '€').format(cents / 100);

/// Liest „1,99“, „1.99 €“ oder „2“ als Cent; `null` = kein Preis.
int? parsePrice(String s) {
  final m = RegExp(r'^\s*(\d{1,6})(?:[.,](\d{1,2}))?\s*€?\s*$').firstMatch(s);
  if (m == null) return null;
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}
