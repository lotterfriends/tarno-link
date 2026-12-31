import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../icons.dart';
import '../models.dart';
import '../widgets/common.dart';
import '../widgets/list_card.dart';
import '../widgets/move_lists.dart';
import 'activity_screen.dart';
import 'list_editors.dart';
import 'search_screen.dart';
import 'transfer_editors.dart';

/// Alle Listen, Kategorien und Personen als Gruppen zum Auf- und Zuklappen. Die
/// ohne Kategorie stehen oben, mit Karten ([AppState.listCards]) hinter den
/// Kategorien.
class ListsScreen extends StatelessWidget {
  const ListsScreen({super.key});

  /// Feste IDs: Legen zwei Geräte die Beispiele an und verbinden sich dann,
  /// gibt es sie trotzdem nur einmal.
  static void addExamples(AppData d) {
    d.put(const ListCategory(
        id: 'einkaufen', sort: 1, name: 'Einkaufen', icon: 'cart'));
    for (final (i, id, name, icon) in const [
      (1, 'supermarkt', 'Supermarkt', 'basket'),
      (2, 'drogeriemarkt', 'Drogeriemarkt', 'soap'),
      (3, 'angebote', 'Angebote', 'offer'),
    ]) {
      d.put(PlannerList(
          id: id,
          sort: i,
          name: name,
          icon: icon,
          categoryId: 'einkaufen',
          offers: id == 'angebote'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final cards = state.listCards;
    final uncategorized = data.listsIn(ungrouped);
    final people = [
      for (final p in data.people)
        (person: p, lists: data.listsIn((personId: p.id, categoryId: null))),
    ];
    final empty = data.lists.isEmpty && data.categories.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Listen'),
        actions: [
          const SearchButton(),
          IconButton(
            tooltip: 'Zuletzt abgehakt',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) => const ActivityScreen())),
          ),
          IconButton(
            tooltip: 'Neue Kategorie',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: () => showEditor(context, const CategoryEditor()),
          ),
          PopupMenuButton<void>(
            tooltip: 'Mehr',
            itemBuilder: (_) => [
              PopupMenuItem(
                onTap: () => showEditor(context, const ImportEditor()),
                child: const Text('Listen importieren'),
              ),
              if (data.lists.isNotEmpty)
                PopupMenuItem(
                  onTap: () => showDialog<void>(
                      context: context, builder: (_) => const ExportDialog()),
                  child: const Text('Listen exportieren'),
                ),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: AddButton(
        tooltip: 'Neue Liste',
        onPressed: () => showEditor(context, const ListEditor()),
      ),
      body: Narrow(
        width: 960,
        child: ListDragArea(
          builder: (_, dragging) => ListView(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
            children: [
              if (empty)
                EmptyHint(
                  icon: Icons.checklist,
                  text: 'Noch keine Listen. Fang mit einer eigenen an oder '
                      'übernimm die Kategorie „Einkaufen“ mit Supermarkt, '
                      'Drogeriemarkt und Angeboten.',
                  action: FilledButton.tonal(
                    onPressed: () => state.update(addExamples),
                    child: const Text('Einkaufslisten anlegen'),
                  ),
                ),
              if (!cards && uncategorized.isNotEmpty)
                ListGroupTarget(
                  group: ungrouped,
                  child:
                      ListGrid(uncategorized, compact: true, movable: true),
                ),
              for (final c in data.categories)
                ListGroup(
                  key: ValueKey(c.id),
                  group: (personId: null, categoryId: c.id),
                  name: c.name,
                  leading: ListIcon(c.icon),
                  lists: data.listsIn((personId: null, categoryId: c.id)),
                  emptyText: 'Noch keine Liste in dieser Kategorie.',
                  actions: [
                    (
                      icon: Icons.edit_outlined,
                      label: 'Kategorie bearbeiten',
                      onTap: () =>
                          showEditor(context, CategoryEditor(category: c)),
                    ),
                    (
                      icon: Icons.add,
                      label: 'Liste anlegen',
                      onTap: () =>
                          showEditor(context, ListEditor(categoryId: c.id)),
                    ),
                  ],
                ),
              if (cards && uncategorized.isNotEmpty)
                ListGroupTarget(
                  group: ungrouped,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (data.categories.isNotEmpty)
                        const SectionTitle(ungroupedName)
                      else
                        const SizedBox(height: 12),
                      ListGrid(uncategorized, movable: true),
                    ],
                  ),
                ),
              for (final (:person, :lists) in people)
                if (lists.isNotEmpty) _person(person, lists),
              // Leere Ziele nur beim Ziehen, und unten, damit nichts verrutscht.
              if (dragging) ...[
                for (final (:person, :lists) in people)
                  if (lists.isEmpty) _person(person, lists),
                if (uncategorized.isEmpty)
                  const ListGroupTarget(
                    group: ungrouped,
                    child: ListTile(
                      contentPadding: EdgeInsets.symmetric(horizontal: 12),
                      leading: Icon(Icons.checklist),
                      title: Text(ungroupedName),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _person(Person person, List<PlannerList> lists) => ListGroup(
        key: ValueKey(person.id),
        group: (personId: person.id, categoryId: null),
        name: person.name,
        leading: PersonAvatar(person, radius: 12),
        lists: lists,
        emptyText: 'Noch keine Listen.',
      );
}
