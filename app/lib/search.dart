import 'calendar.dart';
import 'chores.dart';
import 'format.dart';
import 'models.dart';
import 'wall_time.dart';

/// Suchtext, in Wörter zerlegt. Groß- und Kleinschreibung zählt nicht.
class SearchQuery {
  SearchQuery(String text)
      : _words = text
            .toLowerCase()
            .split(RegExp(r'\s+'))
            .where((w) => w.isNotEmpty)
            .toList();

  final List<String> _words;

  bool get isEmpty => _words.isEmpty;

  /// Kommt jedes Wort in [own] oder [context] vor und mindestens eins in
  /// [own]? So findet „Supermarkt Milch“ die Milch in der Liste „Supermarkt“,
  /// „Supermarkt“ allein aber nicht jeden Eintrag darin. Ein leerer Suchtext
  /// passt immer.
  bool matches(Iterable<String?> own, [Iterable<String?> context = const []]) {
    if (isEmpty) return true;
    final text = own.nonNulls.join('\n').toLowerCase();
    if (!_words.any(text.contains)) return false;
    final all = '$text\n${context.nonNulls.join('\n').toLowerCase()}';
    return _words.every(all.contains);
  }

  /// [text] einzeilig, ab kurz vor dem ersten Treffer; `null` ohne Treffer.
  String? excerpt(String text) {
    final flat = text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final lower = flat.toLowerCase();
    final hits = _words.map(lower.indexOf).where((i) => i >= 0);
    if (hits.isEmpty) return null;
    final at = hits.reduce((a, b) => a < b ? a : b);
    // Bei wenigen Zeichen ist die Kleinschreibung länger, dann passt die
    // Stelle nicht.
    if (at <= _before || lower.length != flat.length) return flat;
    final space = flat.lastIndexOf(' ', at - _before);
    return space < 0 ? flat : '… ${flat.substring(space + 1)}';
  }

  static const _before = 30;
}

/// Wo gesucht wird.
class SearchScope {
  const SearchScope.all()
      : personId = null,
        familyNotes = false;

  /// Nur, was zu einer Person gehört.
  const SearchScope.person(String this.personId) : familyNotes = false;

  /// Nur die Notizen für die ganze Familie.
  const SearchScope.familyNotes()
      : personId = null,
        familyNotes = true;

  final String? personId;
  final bool familyNotes;
}

bool itemMatches(SearchQuery q, ListItem i, AppData data,
        [Iterable<String?> context = const []]) =>
    q.matches([
      i.text,
      i.note,
      for (final s in i.steps) s.text,
      i.store,
      data.tagOf(i),
      ...i.links,
      for (final p in data.assignedTo(i)) p.name,
    ], context);

bool diaryEntryMatches(SearchQuery q, Diary diary, DiaryEntry e,
        [Iterable<String?> context = const []]) =>
    q.matches([
      e.note,
      for (final f in diary.fields)
        // „Ja“ steht für das Feld selbst: „Fieber“ findet Einträge mit Fieber.
        if (e.values[f.id] case final v? when v != false)
          ...switch (v) {
            true => [f.name],
            // Auch ohne Tausenderpunkt und mit Punkt statt Komma, wie es sich
            // eingeben lässt.
            num() => [formatFieldValue(v), '$v', '$v'.replaceAll('.', ',')],
            _ => [formatFieldValue(v)],
          },
    ], [
      for (final f in diary.fields)
        if (e.values[f.id] case final v? when v != false) f.name,
      ...context,
    ]);

/// Rezepte, in denen jedes Wort von [query] im Namen oder in den Zutaten
/// vorkommt.
List<Recipe> searchRecipes(List<Recipe> recipes, String query) {
  final q = SearchQuery(query);
  return recipes.where((r) => q.matches([r.name, ...r.ingredients, ...r.categories])).toList();
}

/// Treffer von [search] nach Art.
class SearchResults {
  List<Person> people = const [];
  List<PlannerList> lists = const [];

  /// Offene zuerst, dann die zuletzt abgehakten.
  List<ListItem> items = const [];

  /// Je Termin das nächste Vorkommen, sonst das letzte. Kommende zuerst.
  List<CalendarEntry> events = const [];

  /// Was gerade ansteht, das Älteste zuerst.
  List<ChoreEntry> chores = const [];
  List<Note> notes = const [];
  List<Recipe> recipes = const [];

  /// Kommende zuerst, ohne Tag wie heute.
  List<Meal> meals = const [];
  List<Diary> diaries = const [];

  /// Neueste zuerst.
  List<(Diary, DiaryEntry)> diaryEntries = const [];

  bool get isEmpty => [
        people,
        lists,
        items,
        events,
        chores,
        notes,
        recipes,
        meals,
        diaries,
        diaryEntries,
      ].every((l) => l.isEmpty);
}

/// Durchsucht [data]. Darin steht nur, was das Konto sehen darf.
SearchResults search(AppData data, String query,
    {SearchScope scope = const SearchScope.all(), DateTime? now}) {
  final q = SearchQuery(query);
  final found = SearchResults();
  if (q.isEmpty) return found;
  final day = now == null ? today() : dayOf(now);
  // Ein mit einem Kind verknüpftes Konto steht für das Kind.
  final personId = data.person(scope.personId)?.id ?? scope.personId;
  bool inScope(String? owner) =>
      personId == null || data.person(owner)?.id == personId;
  String? nameOf(String? id) => data.person(id)?.name;

  found.notes = data.notes
      .where((n) => scope.familyNotes ? n.personId == null : inScope(n.personId))
      .where((n) => q.matches([n.title, n.text], [nameOf(n.personId)]))
      .toList();
  if (scope.familyNotes) return found;

  final lists = {
    for (final l in data.lists)
      if (inScope(l.personId)) l.id: l,
  };
  found.lists = lists.values
      .where((l) => q.matches([l.name, data.category(l.categoryId)?.name],
          [nameOf(l.personId)]))
      .toList();

  final items = data.items.where((i) {
    final list = data.list(i.listId);
    if (list == null) return false;
    return (lists.containsKey(list.id) ||
            data.assignedTo(i).any((p) => p.id == personId)) &&
        itemMatches(q, i, data, [list.name, nameOf(list.personId)]);
  });
  // Von einer Wiederholung nur den offenen oder zuletzt erledigten Eintrag.
  final series = <(String, String)>{};
  found.items = [
    ...items.where((i) => !i.done),
    ...items.where((i) => i.done).toList()
      ..sort((a, b) => (b.doneAt ?? b.sort).compareTo(a.doneAt ?? a.sort)),
  ].where((i) => series.add((i.listId, i.series))).toList();

  final events = [
    for (final e in data.events)
      if (nearestOccurrence(e, day) case final o)
        if (personId == null || o.people(data).any((p) => p.id == personId))
          if (q.matches([e.title, e.location, e.note],
              o.people(data).map((p) => p.name)))
            o,
    for (final o in nextBirthdays(data, day))
      if (personId == null || o.birthdayOf!.id == personId)
        if (q.matches(['Geburtstag'], [o.birthdayOf!.name])) o,
  ]..sort(compareEntries);
  found.events = [
    ...events.where((e) => !e.lastDay.isBefore(day)),
    ...events.reversed.where((e) => e.lastDay.isBefore(day)),
  ];

  found.chores = [
    for (final c in data.openChores)
      if (c.people(data) case final people)
        if (personId == null || people.any((p) => p.id == personId))
          if (q.matches(
              [c.chore.title, c.chore.note], people.map((p) => p.name)))
            c,
  ];

  final diaries = data.diaries.where((d) => inScope(d.personId));
  found.diaries = diaries
      .where((d) => q.matches([d.name], [nameOf(d.personId)]))
      .toList();
  found.diaryEntries = [
    for (final d in diaries)
      for (final e in data.diaryEntriesOf(d.id))
        if (diaryEntryMatches(q, d, e, [d.name, nameOf(d.personId)])) (d, e),
  ]..sort((a, b) => b.$2.at.compareTo(a.$2.at));

  if (personId != null) return found;
  found.people = data.people.where((p) => q.matches([p.name])).toList();
  if (!data.isOn(AppModule.cooking)) return found;
  found.recipes = data.recipes
      .where((r) => q.matches([r.name, ...r.ingredients, r.steps, r.note, ...r.categories]))
      .toList();
  final meals = data
      .table(Kind.meal)
      .values
      .cast<Meal>()
      .where((m) => q.matches([data.recipe(m.recipeId)?.name ?? m.name]))
      .map((m) => (m, m.day ?? day))
      .toList()
    ..sort((a, b) => a.$2.compareTo(b.$2));
  found.meals = [
    for (final (m, on) in meals)
      if (!on.isBefore(day)) m,
    for (final (m, on) in meals.reversed)
      if (on.isBefore(day)) m,
  ];
  return found;
}
