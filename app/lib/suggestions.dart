import 'models.dart';

/// Was früher schon in der Liste [listId] stand und gerade nicht offen ist,
/// das Wahrscheinlichste zuerst: oft und vor Kurzem eingetragen. Mit [query]
/// nur Passendes, Wortanfänge zuerst.
List<String> suggestions(
  AppData data,
  String listId, {
  String query = '',
  DateTime? now,
  int limit = 20,
}) {
  final open = <String>{};
  // Je Eintrag die jüngste Schreibweise, wann und wie oft.
  final found = <String, (String, int, int)>{};
  void add(String text, int last, int count) {
    final key = PastItem.keyOf(text);
    if (key.length > PastItem.maxLength) return;
    final old = found[key];
    found[key] = old == null
        ? (text, last, count)
        : last >= old.$2
            ? (text, last, old.$3 + count)
            : (old.$1, old.$2, old.$3 + count);
  }

  for (final i in data.table(Kind.item).values.cast<ListItem>()) {
    if (i.listId != listId) continue;
    if (!i.done) {
      open.add(PastItem.keyOf(i.text));
    } else if (i.sort > (data.past(listId, i.text)?.hidden ?? 0)) {
      add(i.text, i.sort, 1);
    }
  }
  for (final p in data.table(Kind.past).values.cast<PastItem>()) {
    if (p.listId == listId && p.count > 0) add(p.text, p.sort, p.count);
  }

  final q = PastItem.keyOf(query);
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
  int rank(String key) => key.startsWith(q)
      ? 0
      : key.contains(' $q')
          ? 1
          : 2;
  double score(int last, int count) {
    final days = (ms - last) / Duration.millisecondsPerDay;
    return count / (1 + (days < 0 ? 0 : days) / 30);
  }

  final hits = [
    for (final MapEntry(:key, value: (text, last, count)) in found.entries)
      if (!open.contains(key) && key.contains(q))
        (key: key, text: text, rank: rank(key), score: score(last, count)),
  ]..sort((a, b) {
      if (a.rank != b.rank) return a.rank - b.rank;
      final c = b.score.compareTo(a.score);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  return [for (final h in hits.take(limit)) h.text];
}
