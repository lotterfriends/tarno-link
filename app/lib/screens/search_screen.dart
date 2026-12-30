import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../note_format.dart';
import '../search.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/chore_tile.dart';
import '../widgets/common.dart';
import '../widgets/diary_tile.dart';
import '../widgets/entry_tile.dart';
import '../widgets/item_text.dart';
import '../widgets/list_card.dart';
import '../widgets/note_tile.dart';
import '../widgets/search_field.dart';
import 'cooking_editors.dart';
import 'diary_editors.dart';
import 'family_screen.dart';
import 'list_editors.dart';
import 'list_screen.dart';
import 'recipe_screen.dart';

/// Lupe, die die Suche öffnet.
class SearchButton extends StatelessWidget {
  const SearchButton(
      {super.key,
      this.scope = const SearchScope.all(),
      this.tooltip = 'Alles durchsuchen'});

  final SearchScope scope;
  final String tooltip;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        icon: const Icon(Icons.search),
        onPressed: () => _open(context, SearchScreen(scope: scope)),
      );
}

void _open(BuildContext context, Widget screen) => Navigator.push(
    context, MaterialPageRoute<void>(builder: (_) => screen));

/// Suche über alles oder nur bei einer Person bzw. in den Familiennotizen.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.scope = const SearchScope.all()});

  final SearchScope scope;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _text = TextEditingController();

  /// Je Abschnitt zuerst nur so viele, damit die übrigen sichtbar bleiben.
  static const _few = 5;

  /// Abschnitte, die alles zeigen.
  final _all = <String>{};

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final scope = widget.scope;
    final person = data.person(scope.personId);
    final query = SearchQuery(_text.text);
    final found = search(data, _text.text, scope: scope);
    return Scaffold(
      appBar: AppBar(
        title: SearchField(
          controller: _text,
          hint: scope.familyNotes
              ? 'Familiennotizen durchsuchen'
              : person != null
                  ? 'Bei ${person.name} suchen'
                  : 'Alles durchsuchen',
          autofocus: true,
          onChanged: () => setState(_all.clear),
        ),
      ),
      body: Narrow(
        child: ListView(
          // Bei neuer Eingabe wieder oben anfangen.
          key: ValueKey(_text.text),
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 32),
          children: [
            if (query.isEmpty)
              EmptyHint(
                icon: Icons.search,
                text: scope.familyNotes
                    ? 'Findet Notizen nach Titel und Text.'
                    : 'Findet ${[
                        'Listen',
                        'Einträge',
                        'Termine',
                        if (data.isOn(AppModule.chores)) 'Haushaltsaufgaben',
                        'Notizen',
                        if (person == null && data.isOn(AppModule.cooking)) ...[
                          'Rezepte',
                          'Geplantes',
                        ],
                      ].join(', ')} und Tagebücher'
                        '${person == null ? '' : ' von ${person.name}'}.',
              )
            else if (found.isEmpty)
              const EmptyHint(
                  icon: Icons.search_off, text: 'Nichts gefunden.'),
            ..._section('Personen', found.people, _person),
            ..._section('Listen', found.lists, (l) => ListGrid([l])),
            ..._section('Einträge', found.items, (i) => _item(i, query, data)),
            ..._section(
                'Termine',
                found.events,
                (e) => EntryTile(
                    entry: e,
                    day: e.isOn(today()) ? today() : e.firstDay,
                    showDay: true,
                    excerpt: query.excerpt(e.event!.note))),
            ..._section('Haushalt', found.chores,
                (c) => ChoreTile(c, key: ValueKey(c.chore.id), showDay: true)),
            ..._section('Notizen', found.notes, (n) => _note(n, query, data)),
            ..._section('Rezepte', found.recipes, (r) => _recipe(r, query)),
            ..._section('Kochplan', found.meals, (m) => _meal(m, data)),
            ..._section('Tagebücher', found.diaries, DiaryTile.new),
            ..._section('Tagebucheinträge', found.diaryEntries,
                (e) => _diaryEntry(e.$1, e.$2, query)),
          ],
        ),
      ),
    );
  }

  List<Widget> _section<T>(
      String title, List<T> hits, Widget Function(T hit) tile) {
    if (hits.isEmpty) return const [];
    final all = _all.contains(title);
    return [
      SectionTitle('$title (${hits.length})'),
      for (final h in all ? hits : hits.take(_few)) tile(h),
      if (hits.length > _few)
        TextButton(
          onPressed: () => setState(
              () => all ? _all.remove(title) : _all.add(title)),
          child: Text(
              all ? 'Weniger anzeigen' : 'Alle ${hits.length} anzeigen'),
        ),
    ];
  }

  Widget _card(ListTile tile) => Padding(
        padding: const EdgeInsets.only(bottom: rowGap),
        child: Card(child: tile),
      );

  Widget _person(Person p) => _card(ListTile(
        leading: PersonAvatar(p),
        title: Text(p.name),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(context, PersonScreen(personId: p.id)),
      ));

  /// Bei Wiederholtem tritt der nächste Eintrag an die Stelle des erledigten und
  /// sieht fast gleich aus, deshalb mit Hinweis.
  Future<void> _setDone(ListItem item, bool done) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    await state.setDone(item, done);
    if (!done || item.repeat == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('„${item.text}“ erledigt, der nächste Termin steht an'),
        persist: false,
        action: SnackBarAction(
            label: 'Rückgängig', onPressed: () => state.setDone(item, false)),
      ));
  }

  /// Wie in der Liste, dazu ihr Name und ein Knopf, der sie öffnet.
  Widget _item(ListItem item, SearchQuery query, AppData data) {
    final list = data.list(item.listId)!;
    final shown = list.memo ? item.asPoint : item;
    final details = [
      list.name,
      ?item.store,
      ?data.tagOf(item),
      if (shown.due case final due? when shown.pause?.until != null ||
          !shown.pausedOn(today()))
        formatDue(due, shown.dueHasTime),
      ?query.excerpt(item.note),
    ].join(' · ');
    return _card(ListTile(
      key: ValueKey(item.id),
      contentPadding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
      leading: list.memo
          ? PointMark(done: item.done)
          : shown.pausedOn(today())
              ? ResumeButton(item)
              : DoneCheckbox(
                  label: '${item.text} erledigt',
                  value: item.done,
                  onChanged: (v) => _setDone(item, v),
                ),
      title: ItemTitle(shown),
      subtitle: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (list.audience != Audience.family) AudienceIcon(list.audience),
        if (list.memo && !item.done) TaskButton(item),
        IconButton(
          tooltip: 'Liste „${list.name}“ öffnen',
          icon: ListIcon(list.icon),
          onPressed: () => _open(context, ListScreen(listId: list.id)),
        ),
      ]),
      onTap: () => showEditor(context, ItemEditor(item: item, list: list)),
    ));
  }

  Widget _note(Note n, SearchQuery query, AppData data) {
    final person = data.person(n.personId);
    return NoteTile(
      n,
      personId: n.personId,
      text: query.excerpt(plainNote(n.text)),
      trailing: person == null || widget.scope.personId != null
          ? null
          : Tooltip(
              message: person.name, child: PersonAvatar(person, radius: 14)),
    );
  }

  Widget _recipe(Recipe r, SearchQuery query) {
    // Steht der Treffer schon im Namen, muss er nicht erklärt werden.
    final where = query.excerpt(r.name) != null
        ? null
        : [...r.ingredients, r.steps, r.note].map(query.excerpt).nonNulls.firstOrNull;
    return _card(ListTile(
      contentPadding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      leading: RecipePhoto(r, width: 56, height: 44),
      title: Text(r.name),
      subtitle: where == null
          ? null
          : Text(where, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => openRecipe(context, r.id),
    ));
  }

  Widget _meal(Meal m, AppData data) {
    final recipe = data.recipe(m.recipeId);
    return _card(ListTile(
      contentPadding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      leading: RecipePhoto(recipe, width: 56, height: 44),
      title: Text(recipe?.name ?? m.name),
      subtitle: Text([formatMealDay(m.day), ?m.time?.label].join(' · ')),
      onTap: () => recipe == null
          ? showEditor(context, MealEditor(meal: m, day: m.day))
          : openRecipe(context, recipe.id, mealId: m.id),
    ));
  }

  Widget _diaryEntry(Diary diary, DiaryEntry e, SearchQuery query) {
    final details = [
      for (final f in diary.fields)
        if (e.values[f.id] case final v?) '${f.name}: ${formatFieldValue(v)}',
      if (e.note.isNotEmpty) query.excerpt(e.note) ?? e.note,
    ].join(' · ');
    return _card(ListTile(
      leading: ListIcon(diary.icon,
          color: Theme.of(context).colorScheme.primary),
      title: Text('${diary.name}, ${formatDue(e.at, e.hasTime)}'),
      subtitle: details.isEmpty
          ? null
          : Text(details, maxLines: 3, overflow: TextOverflow.ellipsis),
      trailing: diary.audience == Audience.family
          ? null
          : AudienceIcon(diary.audience),
      onTap: () =>
          showEditor(context, DiaryEntryEditor(diary: diary, entry: e)),
    ));
  }
}
