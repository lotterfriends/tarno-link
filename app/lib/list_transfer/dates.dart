import '../item_repeat.dart';
import '../wall_time.dart';

/// Liest Datum und Uhrzeit, wie andere Apps sie schreiben: ISO 8601, iCalendar,
/// `5.1.2027 15:00` und amerikanisch `1/5/2027 3:00 PM`. Zeiten mit Zeitzone
/// gelten danach in der des Geräts. `null` = nichts davon; das zweite Feld sagt,
/// ob eine Uhrzeit dabei war. Mit [dayFirst] ist `5/1/2027` der 5. Januar.
(DateTime, bool)? looseDate(String? text, {bool dayFirst = false}) {
  final s = text?.trim() ?? '';
  if (_iso.firstMatch(s) case final m?) {
    final hasTime = m[4] != null;
    final t = _make(m[1]!, m[2]!, m[3]!, m[4], m[5]);
    if (t == null || !hasTime || m[7] == null) {
      return t == null ? null : (t, hasTime);
    }
    var zone = m[7]!.toUpperCase();
    if (zone.length == 5) zone = '${zone.substring(0, 3)}:${zone.substring(3)}';
    final at = DateTime.tryParse('${formatWall(t)}:00$zone');
    return at == null ? null : (toWall(at.toLocal()), true);
  }
  if (_german.firstMatch(s) case final m?) {
    final t = _make(_year(m[3]!), m[2]!, m[1]!, m[4], m[5]);
    return t == null ? null : (t, m[4] != null);
  }
  if (_american.firstMatch(s) case final m?) {
    var (month, day) = (m[1]!, m[2]!);
    if (dayFirst || int.parse(month) > 12) (month, day) = (day, month);
    var hour = m[4];
    if (m[6] case final half? when hour != null) {
      hour = '${int.parse(hour) % 12 + (half.toLowerCase() == 'pm' ? 12 : 0)}';
    }
    final t = _make(_year(m[3]!), month, day, hour, m[5]);
    return t == null ? null : (t, hour != null);
  }
  return null;
}

/// Nur der Tag, wie er dasteht: Steht um Mitternacht UTC eigentlich ein ganzer
/// Tag, darf ihn die Zeitzone nicht verschieben.
(DateTime, bool)? looseDay(String? text) {
  final s = text?.trim() ?? '';
  return looseDate(s.length > 10 ? s.substring(0, 10) : s);
}

/// Zeitpunkt in ms seit 1970, etwa des Abhakens.
int? looseInstant(String? text, {bool dayFirst = false}) {
  final at = looseDate(text, dayFirst: dayFirst);
  if (at == null) return null;
  final t = at.$1;
  final ms = DateTime(t.year, t.month, t.day, t.hour, t.minute)
      .millisecondsSinceEpoch;
  return ms > 0 ? ms : null;
}

final _iso = RegExp(r'^(\d{4})-?(\d\d)-?(\d\d)'
    r'(?:[T ](\d\d):?(\d\d)(?::?(\d\d)(?:\.\d+)?)?\s*(Z|[+-]\d\d:?\d\d)?)?$',
    caseSensitive: false);
final _german = RegExp(
    r'^(\d{1,2})\.\s?(\d{1,2})\.\s?(\d{4}|\d\d)(?:,?\s+(\d{1,2}):(\d\d)(?::\d\d)?)?$');
final _american = RegExp(
    r'^(\d{1,2})/(\d{1,2})/(\d{4}|\d\d)'
    r'(?:,?\s+(\d{1,2}):(\d\d)(?::\d\d)?\s*(am|pm)?)?$',
    caseSensitive: false);

String _year(String s) => s.length == 2 ? '20$s' : s;

DateTime? _make(String year, String month, String day,
    [String? hour, String? minute]) {
  final [y, mo, d, h, mi] = [year, month, day, hour ?? '0', minute ?? '0']
      .map(int.parse)
      .toList();
  if (y < 1970 || y > 2200 || h > 23 || mi > 59) return null;
  final t = DateTime.utc(y, mo, d, h, mi);
  return t.month == mo && t.day == d ? t : null;
}

/// Wiederholung aus einer RRULE (iCalendar) für einen Termin am [due]; `null`,
/// wenn die App sie nicht kennt, etwa „jeden zweiten Dienstag im Monat“.
ItemRepeat? repeatFromRule(String rule, DateTime due) {
  final parts = <String, String>{
    for (final p in rule
        .trim()
        .toUpperCase()
        .replaceFirst(RegExp('^RRULE:'), '')
        .split(';'))
      if (p.split('=') case [final k, final v]) k: v,
  };
  final unit = switch (parts.remove('FREQ')) {
    'DAILY' => RepeatUnit.day,
    'WEEKLY' => RepeatUnit.week,
    'MONTHLY' => RepeatUnit.month,
    'YEARLY' => RepeatUnit.year,
    _ => null,
  };
  final every = int.tryParse(parts.remove('INTERVAL') ?? '1');
  if (unit == null || every == null || every < 1) return null;
  if (every > ItemRepeat.maxEvery) return null;
  parts.remove('WKST');
  final weekdays = <int>[];
  if (unit == RepeatUnit.week) {
    for (final d in parts.remove('BYDAY')?.split(',') ?? const <String>[]) {
      final at = _weekdays.indexOf(d);
      if (at < 0) return null;
      weekdays.add(at + 1);
    }
  }
  if (unit == RepeatUnit.year &&
      parts['BYMONTH'] == '${due.month}') {
    parts.remove('BYMONTH');
  }
  if ((unit == RepeatUnit.month || unit == RepeatUnit.year) &&
      parts['BYMONTHDAY'] == '${due.day}') {
    parts.remove('BYMONTHDAY');
  }
  // Mit Ende, Anzahl oder anderen Regeln wäre es etwas anderes.
  if (parts.isNotEmpty) return null;
  return ItemRepeat(unit, every: every, weekdays: weekdays).startingAt(due);
}

const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
