import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../icons.dart';
import '../models.dart';
import '../widgets/common.dart';
import '../widgets/list_card.dart';
import 'activity_screen.dart';
import 'list_editors.dart';

/// Alle Listen: die der Familie nach Kategorie, danach die der Kinder.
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
    final family = data.listsOf(null);
    final uncategorized =
        family.where((l) => data.category(l.categoryId) == null).toList();
    final empty = data.lists.isEmpty && data.categories.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Listen'),
        actions: [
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
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: null,
        onPressed: () => showEditor(context, const ListEditor()),
        icon: const Icon(Icons.add),
        label: const Text('Liste'),
      ),
      body: Narrow(
        width: 960,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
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
            for (final c in data.categories) ...[
              SectionTitle(
                c.name,
                leading: Icon(listIcon(c.icon)),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: 'Kategorie bearbeiten',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: () =>
                        showEditor(context, CategoryEditor(category: c)),
                  ),
                  IconButton(
                    tooltip: 'Liste in „${c.name}“ anlegen',
                    icon: const Icon(Icons.add),
                    onPressed: () =>
                        showEditor(context, ListEditor(categoryId: c.id)),
                  ),
                ]),
              ),
              ListGrid(
                  family.where((l) => l.categoryId == c.id).toList(),
                  emptyText: 'Noch keine Liste in dieser Kategorie.'),
            ],
            if (uncategorized.isNotEmpty) ...[
              if (data.categories.isNotEmpty)
                const SectionTitle('Ohne Kategorie')
              else
                const SizedBox(height: 12),
              ListGrid(uncategorized),
            ],
            for (final child in data.children)
              if (data.listsOf(child.id) case final lists
                  when lists.isNotEmpty) ...[
                SectionTitle(child.name,
                    leading: ChildAvatar(child, radius: 14)),
                ListGrid(lists),
              ],
          ],
        ),
      ),
    );
  }
}
