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

/// Benachrichtigung über abgehakte Einträge.
typedef CheckedNotice = ({int id, String title, String body});

/// Fasst zusammen, was dieselbe Person in derselben Liste kurz nacheinander
/// abgehakt hat: Beim Einkaufen soll nicht jeder Eintrag einzeln stören. Die
/// Benachrichtigung ersetzt deshalb die vorige mit derselben [CheckedNotice.id].
List<CheckedNotice> checkedNotices(AppData data, List<ListItem> checked) {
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

/// Alles mit bekanntem Zeitpunkt Abgehakte, das Neueste zuerst.
List<ListItem> recentlyChecked(AppData data) =>
    data.items.where((i) => i.done && i.doneAt != null).toList()
      ..sort((a, b) => b.doneAt!.compareTo(a.doneAt!));

/// `doneBy` von Einträgen, die Home Assistant abgehakt hat.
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
