import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../icons.dart';
import '../models.dart';
import '../screens/list_editors.dart';
import 'common.dart';

/// Wo [l] in der Übersicht steht: Kategorie und Person; leer = nirgends.
String placeOf(AppData data, PlannerList l) => [
      ?data.category(l.categoryId)?.name,
      ?data.person(l.personId)?.name,
    ].join(' · ');

/// Die Listen zur Auswahl, unter ihren Kategorien und Personen wie in der
/// Übersicht. Die Liste [from] fehlt, [selected] ist markiert.
List<Widget> targetLists(AppData data,
    {String? from,
    String? selected,
    required ValueChanged<PlannerList> onTap}) {
  const padding = EdgeInsets.symmetric(horizontal: 24);
  final family = data.listsOf(null);
  final groups = [
    (
      name: 'Ohne Kategorie',
      leading: null,
      lists: family.where((l) => data.category(l.categoryId) == null)
    ),
    for (final c in data.categories)
      (
        name: c.name,
        leading: ListIcon(c.icon),
        lists: family.where((l) => l.categoryId == c.id)
      ),
    for (final p in data.people)
      (
        name: p.name,
        leading: PersonAvatar(p, radius: 12),
        lists: data.listsOf(p.id)
      ),
  ];
  // Ohne Gruppen braucht es auch keine Überschrift.
  final titled = groups.skip(1).any((g) => g.lists.any((l) => l.id != from));
  return [
    for (final g in groups)
      if (g.lists.where((l) => l.id != from).toList() case final lists
          when lists.isNotEmpty) ...[
        if (titled)
          Padding(
            padding: padding,
            child: SectionTitle(g.name, leading: g.leading),
          ),
        for (final l in lists)
          ListTile(
            // Eingerückt unter der Überschrift.
            contentPadding:
                titled ? const EdgeInsets.only(left: 48, right: 24) : padding,
            leading: ListIcon(l.icon),
            title: Text(l.name),
            subtitle: switch ([
              // Bei Personen steht die Kategorie nicht in der Überschrift.
              if (data.person(l.personId) != null)
                ?data.category(l.categoryId)?.name,
              if (l.memo) 'Merkliste',
              if (data.share(l.id) != null) 'Per Link freigegeben',
            ].join(' · ')) {
              '' => null,
              final text => Text(text),
            },
            trailing: l.audience == Audience.family
                ? null
                : AudienceIcon(l.audience),
            selected: l.id == selected,
            onTap: () => onTap(l),
          ),
      ],
  ];
}

/// Auswahl einer Liste, auch einer neuen, in die [what] ziehen soll. Liefert
/// ihre ID. Die Liste [from] steht nicht zur Wahl, [selected] ist markiert.
Future<String?> pickTargetList(BuildContext context,
        {required String what, String? from, String? selected}) =>
    showDialog<String>(
      context: context,
      builder: (dialog) {
        final data = dialog.watch<AppState>().data;
        return SimpleDialog(
          title: Text('$what verschieben nach'),
          children: [
            ...targetLists(data,
                from: from,
                selected: selected,
                onTap: (l) => Navigator.pop(dialog, l.id)),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.add),
              title: const Text('Neue Liste'),
              onTap: () async {
                String? created;
                await showEditor(
                    dialog, ListEditor(onSaved: (id) => created = id));
                if (created != null && dialog.mounted) {
                  Navigator.pop(dialog, created);
                }
              },
            ),
          ],
        );
      },
    );

/// Dürfen [items] in die Liste [to] umziehen? Fragt nach, wenn sie dann mehr
/// Leute sehen, und lehnt ab, solange hier Bilder fehlen. [removed] sind
/// Bilder, die ohnehin wegfallen.
Future<bool> confirmMove(
    BuildContext context, List<ListItem> items, PlannerList to,
    {Set<String> removed = const {}}) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  if (!await confirmAudience(context,
      from: items.first.audience,
      to: to.audience,
      what: items.length == 1
          ? '„${items.first.text}“'
          : '${items.length} Einträge')) {
    return false;
  }
  final data = state.data;
  final parts = [
    for (final i in items)
      for (final p in data.imagePartsOf(i))
        if (!removed.contains(p.imageId)) p,
  ];
  // Von einem Bild können auch erst einige Teile angekommen sein.
  final whole = {
    for (final i in items)
      for (final image in data.imagesOf(i)) image.id,
  };
  if (parts.every((p) => whole.contains(p.imageId)) &&
      await state.hasImages(parts)) {
    return true;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(
      content: Text('Einige Bilder fehlen noch auf diesem Gerät und gingen '
          'beim Verschieben verloren. Bitte starte die App neu, wenn sie '
          'online ist, oder entferne die Bilder.')));
  return false;
}

/// `false`, wenn sich [change] nicht speichern ließ.
Future<bool> _move(ScaffoldMessengerState messenger, AppState state,
    void Function(AppData d) change) async {
  try {
    await state.update(change);
    return true;
  } catch (e) {
    debugPrint('Nicht verschoben: $e');
    messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(
        content: Text('Das hat nicht geklappt. Ist der Speicher voll?')));
    return false;
  }
}

/// Meldet, dass die Einträge [ids] jetzt in [to] stehen, und bietet an, sie
/// nach [from] zurückzuholen. [onUndo] bekommt dann ihre neuen IDs dort.
void showMoved(ScaffoldMessengerState messenger, AppState state,
    {required List<String> ids,
    required String text,
    required PlannerList to,
    required String from,
    void Function(AppData d, List<String> back)? onUndo}) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      // Sonst bliebe der Hinweis wegen „Rückgängig“ stehen.
      persist: false,
      content: Text(ids.isEmpty
          ? 'Das ging nicht: Die Liste oder der Eintrag hat sich inzwischen '
              'geändert.'
          : '${ids.length == 1 ? '„$text“' : '${ids.length} Einträge'} nach '
              '„${to.name}“ verschoben'),
      action: ids.isEmpty
          ? null
          : SnackBarAction(
              label: 'Rückgängig',
              onPressed: () => _move(messenger, state, (d) {
                final back = d.moveItems(ids, from);
                onUndo?.call(d, back);
              }),
            ),
    ));
}

/// Fragt nach einer Liste und verschiebt [items], alle aus derselben, dorthin.
Future<void> moveItems(BuildContext context, List<ListItem> items) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final from = items.first.listId;
  final id = await pickTargetList(context,
      what: items.length == 1
          ? '„${items.first.text}“'
          : '${items.length} Einträge',
      from: from);
  final to = state.data.list(id);
  if (to == null || !context.mounted) return;
  if (!await confirmMove(context, items, to)) return;
  var ids = <String>[];
  if (!await _move(messenger, state,
      (d) => ids = d.moveItems([for (final i in items) i.id], to.id))) {
    return;
  }
  showMoved(messenger, state,
      ids: ids, text: items.first.text, to: to, from: from);
}
