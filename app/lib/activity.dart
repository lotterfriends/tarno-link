import 'format.dart';
import 'models.dart';

/// Einträge, die ein anderes Mitglied als [me] zwischen [before] und [after]
/// abgehakt hat. Was vor [since] (ms) geschah, zählt nicht: Nach dem Anmelden
/// kommt der ganze Verlauf der Familie auf einmal. Ebenso wenig zählt eine
/// Liste, die es hier vorher nicht gab: Macht jemand eine persönliche Liste
/// sichtbar, ist darin womöglich längst Abgehaktes.
List<ListItem> newlyChecked(AppData before, AppData after,
        {required String me, required int since}) =>
    after.items.where((i) {
      if (!i.done || _by(i) == null || i.doneBy == me) return false;
      if ((i.doneAt ?? 0) < since) return false;
      if (before.list(i.listId) == null) return false;
      final old = before.table(Kind.item)[i.id] as ListItem?;
      return old == null || !old.done;
    }).toList();

/// Besucher mit gleichem Namen lassen sich nicht unterscheiden.
String? _by(ListItem i) => i.guest == null ? i.doneBy : 'per Link ${i.guest}';

/// Inhalt einer Benachrichtigung.
typedef Notice = ({int id, String title, String body});

/// Fasst zusammen, was dieselbe Person in derselben Liste kurz nacheinander
/// abgehakt hat: Beim Einkaufen soll nicht jeder Eintrag einzeln stören. Die
/// Benachrichtigung ersetzt deshalb die vorige mit derselben [Notice.id].
List<Notice> checkedNotices(AppData data, List<ListItem> checked) {
  const window = 60 * 60 * 1000;
  final groups = <(String, String), ListItem>{};
  for (final i in checked) {
    final key = (i.listId, _by(i)!);
    if (i.doneAt! > (groups[key]?.doneAt ?? 0)) groups[key] = i;
  }
  return [
    for (final MapEntry(key: (listId, by), value: latest) in groups.entries)
      if (data.list(listId) case final list?)
        (
          id: _noticeId('$listId $by'),
          title: latest.guest == null
              ? '${memberName(data, by)} hat abgehakt: ${list.name}'
              : '${latest.guest} hat per Link abgehakt: ${list.name}',
          body: [
            for (final i in recentlyChecked(data))
              if (i.listId == listId &&
                  _by(i) == by &&
                  i.doneAt! > latest.doneAt! - window)
                i.text,
          ].join(', '),
        ),
  ];
}

/// Termine, die ein anderes Mitglied als [me] zwischen [before] und [after] neu
/// eingetragen hat, ab [since] (ms) wie bei [newlyChecked]. Ohne Angabe, von
/// wem sie sind, könnten es auch eigene sein.
List<CalendarEvent> newEvents(AppData before, AppData after,
        {required String me, required int since}) =>
    after.events
        .where((e) =>
            e.by != null &&
            e.by != me &&
            e.sort >= since &&
            before.event(e.id) == null)
        .toList();

/// Eine Benachrichtigung je Person: Bei geschlossener App kommt sonst alles
/// aus der Zwischenzeit einzeln.
List<Notice> eventNotices(AppData data, List<CalendarEvent> events) {
  final groups = <String, List<CalendarEvent>>{};
  for (final e in events) {
    (groups[e.by!] ??= []).add(e);
  }
  return [
    for (final MapEntry(key: by, value: added) in groups.entries)
      (
        id: _noticeId(added.first.id),
        title: '${memberName(data, by)} hat '
            '${added.length == 1 ? 'einen Termin' : '${added.length} Termine'}'
            ' eingetragen',
        body: [for (final e in added) formatEvent(e, data)].join('\n'),
      ),
  ];
}

/// Alles mit bekanntem Zeitpunkt Abgehakte, das Neueste zuerst.
List<ListItem> recentlyChecked(AppData data) =>
    data.items.where((i) => i.done && i.doneAt != null).toList()
      ..sort((a, b) => b.doneAt!.compareTo(a.doneAt!));

/// Steht statt eines Kontos an allem, was Home Assistant abgehakt oder
/// eingetragen hat.
const homeAssistantId = 'home-assistant';

String memberName(AppData data, String? id) => id == homeAssistantId
    ? 'Home Assistant'
    : data.member(id)?.name ?? 'Jemand';

/// Gleich bleibende positive 31-Bit-Zahl (FNV-1a), auch im Browser.
int _noticeId(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h ^= c;
    // h * 16777619, aufgeteilt, damit JavaScript nicht rundet.
    h = ((h & 0xffff) * 16777619 + (((h >>> 16) * 403) & 0xffff) * 65536) &
        0xffffffff;
  }
  return h & 0x7fffffff;
}
