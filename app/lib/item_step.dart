/// Unteraufgabe eines Listeneintrags. Sie gehört ganz zu ihm: Verschieben,
/// Wiederholen und Löschen betreffen sie mit.
class ItemStep {
  const ItemStep({required this.id, required this.text, this.done = false});

  /// Damit ein Eintrag in einen Datensatz passt.
  static const maxCount = 100;
  static const maxText = 500;

  /// Bleibt beim Umbenennen und Verschieben gleich, siehe [merge].
  final String id;
  final String text;
  final bool done;

  ItemStep withDone(bool done) => ItemStep(id: id, text: text, done: done);

  Map<String, dynamic> toJson() =>
      {'id': id, 'text': text, if (done) 'done': true};

  static List<ItemStep> listFromJson(Object? json) => [
        for (final j in json is List ? json : const [])
          if (j case {'id': final String id, 'text': final String text})
            ItemStep(id: id, text: text, done: j['done'] == true),
      ];

  /// Übernimmt ein Formular: [mine] ist sein Inhalt, [old] der beim Öffnen und
  /// [now] der jetzt gespeicherte. Was inzwischen jemand abgehakt, ergänzt oder
  /// entfernt hat, bleibt so, außer es wurde auch hier geändert.
  static List<ItemStep> merge(
      List<ItemStep> old, List<ItemStep> mine, List<ItemStep> now) {
    final before = {for (final s in old) s.id: s};
    final current = {for (final s in now) s.id: s};
    final kept = {for (final s in mine) s.id};
    return [
      for (final s in mine)
        if (before[s.id] case final was?)
          if (current[s.id] case final is_?)
            ItemStep(
                id: s.id,
                text: s.text == was.text ? is_.text : s.text,
                done: s.done == was.done ? is_.done : s.done)
          else if (s.text != was.text || s.done != was.done)
            s
          else ...[]
        else
          s,
      for (final s in now)
        if (!kept.contains(s.id) && !before.containsKey(s.id)) s,
    ];
  }
}
