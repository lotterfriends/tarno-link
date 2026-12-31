/// Termine sind Ortszeiten ohne Zeitzone: „Montag, 15 Uhr“ bleibt 15 Uhr,
/// auch nach der Zeitumstellung. In der App stehen sie als [DateTime] mit
/// `isUtc`, damit Rechnen mit Tagen keine Sommerzeit-Lücken kennt – es ist
/// aber keine UTC-Zeit. Gespeichert wird `yyyy-MM-dd` bzw. `yyyy-MM-ddTHH:mm`.
library;

/// Übernimmt die angezeigten Werte von [t] (z. B. aus der Datumsauswahl).
DateTime toWall(DateTime t) =>
    DateTime.utc(t.year, t.month, t.day, t.hour, t.minute);

DateTime wallNow() => toWall(DateTime.now());

DateTime dayOf(DateTime t) => DateTime.utc(t.year, t.month, t.day);

DateTime today() => dayOf(DateTime.now());

DateTime addDays(DateTime t, int days) =>
    DateTime.utc(t.year, t.month, t.day + days, t.hour, t.minute);

/// Der [day]. des Monats [month] im Jahr und zur Uhrzeit von [t]; [month] darf
/// über 12 hinausgehen. Gibt es den Tag nicht (31., 29. Februar), gilt der
/// letzte des Monats.
DateTime inMonth(DateTime t, int month, int day) {
  final last = DateTime.utc(t.year, month + 1, 0).day;
  return DateTime.utc(
      t.year, month, day < last ? day : last, t.hour, t.minute);
}

/// Volle Monate von [birthday] bis [day], vor der Geburt negativ. Wer am
/// 29. Februar geboren ist, wird in anderen Jahren am 28. älter.
int ageInMonths(DateTime birthday, DateTime day) {
  final months =
      (day.year - birthday.year) * 12 + day.month - birthday.month;
  return day.isBefore(inMonth(birthday, birthday.month + months, birthday.day))
      ? months - 1
      : months;
}

/// Montag der Woche von [day].
DateTime mondayOf(DateTime day) => addDays(dayOf(day), 1 - day.weekday);

String _two(int n) => n.toString().padLeft(2, '0');

String formatDay(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${_two(t.month)}-${_two(t.day)}';

String formatWall(DateTime t) =>
    '${formatDay(t)}T${_two(t.hour)}:${_two(t.minute)}';

final _format = RegExp(r'^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?$');

DateTime parseWall(String s) {
  if (!_format.hasMatch(s)) throw FormatException('Ungültige Zeit', s);
  return DateTime.parse(s.contains('T') ? '$s:00Z' : '${s}T00:00:00Z');
}
