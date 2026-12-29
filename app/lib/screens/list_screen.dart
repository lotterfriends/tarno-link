import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import 'list_editors.dart';

/// Märkte, die eine Angebotsliste zur Auswahl anbietet, bevor eigene
/// eingetragen sind.
const _defaultStores = [
  'ALDI',
  'EDEKA',
  'Kaufland',
  'Lidl',
  'Netto',
  'PENNY',
  'REWE',
];

/// Eine Liste mit ihren Einträgen.
class ListScreen extends StatefulWidget {
  const ListScreen({super.key, required this.listId});

  final String listId;

  @override
  State<ListScreen> createState() => _ListScreenState();
}

class _ListScreenState extends State<ListScreen> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  String? _store;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add(PlannerList list) async {
    final text = _text.text.trim();
    if (!_focus.hasFocus) _focus.requestFocus();
    if (text.isEmpty) return;
    _text.clear();
    await context.read<AppState>().put(ListItem(
          id: newId(),
          sort: newSort(),
          listId: list.id,
          text: text,
          store: list.offers ? _store : null,
        ));
  }

  /// Löscht [items] mit der Möglichkeit, es zurückzunehmen.
  Future<void> _remove(List<ListItem> items) async {
    if (items.isEmpty) return;
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    await state.update((d) => items.forEach(d.delete));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(items.length == 1
            ? '„${items.first.text}“ gelöscht'
            : '${items.length} Einträge gelöscht'),
        action: SnackBarAction(
          label: 'Rückgängig',
          onPressed: () => state.update((d) => items.forEach(d.put)),
        ),
      ));
  }

  Future<void> _newStore() async {
    final text = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Anderer Supermarkt'),
        content: TextField(
          controller: text,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Abbrechen')),
          FilledButton(
              onPressed: () => Navigator.pop(c, text.text),
              child: const Text('Übernehmen')),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty && mounted) {
      setState(() => _store = name.trim());
    }
  }

  Widget _tile(BuildContext context, ListItem item, PlannerList list) {
    final state = context.read<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final expired = item.expiredOn(today());
    final overdue =
        !item.done && item.due != null && dayOf(item.due!).isBefore(today());
    final details = <InlineSpan>[
      if (item.doneAt != null) TextSpan(text: formatChecked(item, state.data)),
      if (item.due != null)
        TextSpan(
            text: formatDue(item.due!, item.dueHasTime),
            style: overdue ? TextStyle(color: scheme.error) : null),
      if (item.validUntil != null)
        TextSpan(
            text: expired
                ? 'abgelaufen'
                : 'gültig bis ${formatDateShort(item.validUntil!)}',
            style: expired ? TextStyle(color: scheme.error) : null),
      if (item.note.isNotEmpty) TextSpan(text: item.note),
    ];
    return Dismissible(
      key: ValueKey(item.id),
      background: Container(
        color: scheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
      ),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => _remove([item]),
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 4, right: 16),
        leading: Checkbox(
          semanticLabel: '${item.text} erledigt',
          value: item.done,
          onChanged: (v) => state.setDone(item, v!),
        ),
        title: Text(
          item.text,
          style: item.done
              ? TextStyle(
                  decoration: TextDecoration.lineThrough,
                  color: scheme.onSurfaceVariant)
              : null,
        ),
        subtitle: details.isEmpty
            ? null
            : Text.rich(
                TextSpan(children: [
                  for (final (i, d) in details.indexed) ...[
                    if (i > 0) const TextSpan(text: ' · '),
                    d,
                  ],
                ]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
        trailing: item.price == null
            ? null
            : Text(formatPrice(item.price!),
                style: Theme.of(context).textTheme.titleMedium),
        onTap: () => showEditor(context, ItemEditor(item: item, list: list)),
      ),
    );
  }

  /// Offene Einträge einer Angebotsliste, je Markt ein Abschnitt.
  List<Widget> _byStore(
      BuildContext context, List<ListItem> open, PlannerList list) {
    final groups = <String, List<ListItem>>{};
    for (final i in open) {
      (groups[i.store ?? ''] ??= []).add(i);
    }
    final names = groups.keys.toList()
      // Ohne Markt ans Ende.
      ..sort((a, b) => a.isEmpty
          ? 1
          : b.isEmpty
              ? -1
              : a.toLowerCase().compareTo(b.toLowerCase()));
    return [
      for (final n in names) ...[
        Padding(
          padding: const EdgeInsets.only(left: 12),
          child: SectionTitle(n.isEmpty ? 'Ohne Supermarkt' : n,
              leading: const Icon(Icons.storefront_outlined, size: 20)),
        ),
        for (final i in groups[n]!) _tile(context, i, list),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final list = data.list(widget.listId);
    if (list == null) {
      // Hier oder auf einem anderen Gerät gelöscht.
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
            child: EmptyHint(
                icon: Icons.delete_outline,
                text: 'Diese Liste gibt es nicht mehr.')),
      );
    }
    final items = data.itemsOf(list.id);
    final open = items.where((i) => !i.done).toList();
    final done = items.where((i) => i.done).toList();
    final expired = items.where((i) => i.expiredOn(today())).toList();
    final child = data.child(list.childId);
    final stores = {
      ..._defaultStores,
      for (final i in data.items) ?i.store,
      ?_store,
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            child == null
                ? Icon(listIcon(list.icon))
                : ChildAvatar(child, radius: 16),
            const SizedBox(width: 12),
            Flexible(child: Text(list.name, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Liste bearbeiten',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => showEditor(context, ListEditor(list: list)),
          ),
          if (expired.isNotEmpty)
            PopupMenuButton<void>(
              itemBuilder: (_) => [
                PopupMenuItem(
                  onTap: () => _remove(expired),
                  child: const Text('Abgelaufene löschen'),
                ),
              ],
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Narrow(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (list.offers)
                SizedBox(
                  height: 48,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      for (final s in stores)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(s),
                            selected: _store == s,
                            onSelected: (on) =>
                                setState(() => _store = on ? s : null),
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Icons.add),
                        label: const Text('Anderer'),
                        onPressed: _newStore,
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  // Tastatur für den nächsten Eintrag offen lassen.
                  onEditingComplete: () {},
                  onSubmitted: (_) => _add(list),
                  decoration: InputDecoration(
                    hintText: list.offers
                        ? _store == null
                            ? 'Angebot hinzufügen'
                            : 'Angebot bei $_store hinzufügen'
                        : 'Eintrag hinzufügen',
                    suffixIcon: IconButton(
                      tooltip: 'Hinzufügen',
                      icon: const Icon(Icons.add),
                      onPressed: () => _add(list),
                    ),
                  ),
                ),
              ),
              Expanded(
                // Eigener Bereich für Bildschirmleser: Sonst verliert das
                // Eingabefeld im Browser den Fokus, wenn sich die Liste ändert.
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      if (items.isEmpty)
                        EmptyHint(
                            icon: listIcon(list.icon),
                            text: 'Diese Liste ist noch leer.'),
                      if (list.offers)
                        ..._byStore(context, open, list)
                      else
                        for (final i in open) _tile(context, i, list),
                      if (done.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(left: 12, right: 8),
                          child: SectionTitle(
                            'Erledigt',
                            trailing: TextButton(
                                onPressed: () => _remove(done),
                                child: const Text('Alle löschen')),
                          ),
                        ),
                        for (final i in done) _tile(context, i, list),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
