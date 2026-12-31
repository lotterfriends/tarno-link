import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../item_sort.dart';
import '../models.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/item_text.dart';

/// Bringt die offenen Einträge einer Liste in eine eigene Reihenfolge, mit
/// Pfeilen oder durch Ziehen, je Markt oder Tag für sich. Gespeichert wird
/// sofort.
class ItemOrderScreen extends StatefulWidget {
  const ItemOrderScreen(this.listId, {super.key});

  final String listId;

  @override
  State<ItemOrderScreen> createState() => _ItemOrderScreenState();
}

class _ItemOrderScreenState extends State<ItemOrderScreen> {
  /// Reihenfolge eines Abschnitts, bis sie gespeichert ist: Sonst spränge der
  /// Eintrag nach dem Loslassen kurz zurück.
  (String, List<ListItem>)? _moved;

  /// Zuletzt gezeigte Reihenfolge. Weicht die nächste ab, ohne dass es hier
  /// jemand verschoben hat, zählt [_changes] weiter und bricht ein Ziehen ab:
  /// Die Plätze stimmen nicht mehr, es träfe einen anderen Eintrag.
  String? _shown;
  int _changes = 0;

  static String _orderOf(List<(String, List<ListItem>)> groups) => [
        for (final (name, items) in groups)
          [name, for (final i in items) i.id].join(' '),
      ].join('\n');

  List<(String, List<ListItem>)> _groups(AppData data, PlannerList list) {
    final groups = groupItems(
        list,
        [
          for (final i in data.itemsOf(list.id))
            if (!i.done && (list.memo || !i.pausedOn(today()))) i,
        ],
        data.tagOf);
    return [
      for (final g in groups) g.$1 == _moved?.$1 ? _moved! : g,
    ];
  }

  Future<void> _move(
      PlannerList list, String group, List<ListItem> from, int at, int to) async {
    if (at == to) return;
    final items = [...from];
    final item = items.removeAt(at);
    items.insert(to, item);
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    final moved = (group, items);
    setState(() {
      _moved = moved;
      _shown = _orderOf(_groups(state.data, list));
    });
    try {
      await state.update((d) =>
          d.moveItem(item.id, after: to == 0 ? null : items[to - 1].id));
      await state.setItemSort(list.id, null);
    } catch (e) {
      debugPrint('Eintrag nicht verschoben: $e');
      messenger.showSnackBar(const SnackBar(
          content: Text('Das hat nicht geklappt. Ist der Speicher voll?')));
    }
    // Nur die eigene: Inzwischen kann schon der nächste verschoben sein.
    if (mounted && identical(_moved, moved)) setState(() => _moved = null);
  }

  Widget _tile(PlannerList list, String group, List<ListItem> items, int i) {
    final item = items[i];
    Widget arrow(IconData icon, String where, int to) => IconButton(
          tooltip: '„${item.text}“ nach $where',
          icon: Icon(icon),
          onPressed: to < 0 || to >= items.length
              ? null
              : () => _move(list, group, items, i, to),
        );
    return Padding(
      key: ValueKey(item.id),
      padding: const EdgeInsets.only(bottom: rowGap),
      child: Card(
        child: Row(
          children: [
            arrow(Icons.keyboard_arrow_up, 'oben', i - 1),
            arrow(Icons.keyboard_arrow_down, 'unten', i + 1),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(item.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge),
              ),
            ),
            if (items.length > 1)
              ReorderableDragStartListener(
                index: i,
                child: const MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Icon(Icons.drag_handle, semanticLabel: 'Ziehen'),
                  ),
                ),
              )
            else
              const SizedBox(width: 16),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final list = data.list(widget.listId);
    final groups =
        list == null ? <(String, List<ListItem>)>[] : _groups(data, list);
    final order = _orderOf(groups);
    if (order != _shown) _changes++;
    _shown = order;
    final sort = list?.sortOf(state.itemSorts);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Schließen',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('${list?.itemsLabel ?? 'Einträge'} neu anordnen'),
      ),
      body: SafeArea(
        child: Narrow(
          child: list == null || groups.isEmpty
              ? Center(
                  child: EmptyHint(
                      icon: Icons.swap_vert,
                      text: list == null
                          ? 'Diese Liste gibt es nicht mehr.'
                          : 'Hier gibt es nichts mehr anzuordnen.'))
              : CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                      sliver: SliverMainAxisGroup(slivers: [
                        if (sort != null)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                              child: Text(
                                  'Hier steht die eigene Reihenfolge. Sobald '
                                  'du etwas verschiebst, ersetzt sie die '
                                  'Sortierung der Liste.',
                                  style: Theme.of(context).textTheme.bodySmall),
                            ),
                          ),
                        for (final (name, items) in groups) ...[
                          if (groupTitle(list, groups, name,
                                  (t) => data.tagIcon(list.id, t))
                              case final title?)
                            SliverToBoxAdapter(child: title),
                          SliverReorderableList(
                            key: ValueKey((name, _changes)),
                            itemCount: items.length,
                            itemBuilder: (_, i) => _tile(list, name, items, i),
                            onReorderStart: (_) =>
                                Feedback.forLongPress(context),
                            onReorderItem: (from, to) =>
                                _move(list, name, items, from, to),
                            proxyDecorator: (child, _, animation) =>
                                ScaleTransition(
                              scale: Tween(begin: 1.0, end: 1.03)
                                  .animate(animation),
                              child: child,
                            ),
                          ),
                        ],
                      ]),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
