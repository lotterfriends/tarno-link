import 'models.dart';

/// Wonach sich Einträge sortieren lassen. Der Name steht im Speicher, nicht mehr
/// ändern.
enum SortBy {
  due('Fälligkeitsdatum'),
  text('Alphabetisch'),
  created('Erstellungsdatum');

  const SortBy(this.label);
  final String label;
}

/// Sortierung einer Liste. Ohne [reversed] steht das Früheste, A bzw. das zuletzt
/// Erstellte oben.
class ItemSort {
  const ItemSort(this.by, {this.reversed = false});

  final SortBy by;
  final bool reversed;

  ItemSort get flipped => ItemSort(by, reversed: !reversed);

  /// Steht das Früheste bzw. A oben?
  bool get ascending => (by == SortBy.created) == reversed;

  @override
  bool operator ==(Object other) =>
      other is ItemSort && other.by == by && other.reversed == reversed;

  @override
  int get hashCode => Object.hash(by, reversed);

  Map<String, dynamic> toJson() =>
      {'by': by.name, if (reversed) 'reversed': true};

  /// `null` = unbekannt, etwa von einer neueren App-Version.
  static ItemSort? parse(Object? j) {
    final by = j is Map ? SortBy.values.asNameMap()[j['by']] : null;
    return by == null
        ? null
        : ItemSort(by, reversed: (j as Map)['reversed'] == true);
  }
}

extension SortableList on PlannerList {
  /// In einer Merkliste ruhen Termine.
  List<SortBy> get sortChoices => [
        for (final by in SortBy.values)
          if (by != SortBy.due || !memo) by,
      ];

  /// Die Sortierung aus [sorts], sofern sie hier gilt.
  ItemSort? sortOf(Map<String, ItemSort> sorts) {
    final sort = sorts[id];
    return sortChoices.contains(sort?.by) ? sort : null;
  }

  /// Wie die Einträge hier heißen.
  String get itemsLabel => offers
      ? 'Angebote'
      : memo
          ? 'Punkte'
          : 'Einträge';
}

/// [items] sortiert; bei Gleichstand und ohne [sort] bleibt ihre Reihenfolge.
/// Was keinen Termin hat, steht auch umgekehrt nach dem, was einen hat.
List<ListItem> sortItems(List<ListItem> items, ItemSort? sort) {
  if (sort == null) return items;
  final keys = {
    if (sort.by == SortBy.text)
      for (final i in items) i.id: _alphabetical(i.text),
  };
  int compare(ListItem a, ListItem b) {
    final c = switch (sort.by) {
      SortBy.due => a.due!.compareTo(b.due!),
      SortBy.text => keys[a.id]!.compareTo(keys[b.id]!),
      SortBy.created => b.sort.compareTo(a.sort),
    };
    return sort.reversed ? -c : c;
  }

  final (last, first) = sort.by == SortBy.due
      ? (
          [for (final i in items) if (i.due == null) i],
          [for (final i in items) if (i.due != null) i],
        )
      : (const <ListItem>[], items);
  // List.sort lässt Gleiches nicht unbedingt stehen.
  final sorted = first.indexed.toList()
    ..sort((a, b) {
      final c = compare(a.$2, b.$2);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
  return [for (final (_, i) in sorted) i, ...last];
}

const _letters = {
  'ä': 'a', 'ö': 'o', 'ü': 'u', 'ß': 'ss', //
  'à': 'a', 'á': 'a', 'â': 'a', 'ç': 'c', 'è': 'e', 'é': 'e', 'ê': 'e',
};

/// Schlüssel wie im Wörterbuch: „Äpfel“ steht bei A.
String _alphabetical(String text) => text
    .trim()
    .toLowerCase()
    .replaceAllMapped(RegExp('[${_letters.keys.join()}]'),
        (m) => _letters[m[0]]!);
