import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../icons.dart';
import '../models.dart';
import '../screens/list_editors.dart';
import 'common.dart';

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
            for (final l in data.lists)
              if (l.id != from)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: ListIcon(l.icon),
                  title: Text(l.name),
                  subtitle: switch ([
                    ?data.category(l.categoryId)?.name,
                    ?data.person(l.personId)?.name,
                    if (l.memo) 'Merkliste',
                  ].join(' · ')) {
                    '' => null,
                    final text => Text(text),
                  },
                  trailing: l.audience == Audience.family
                      ? null
                      : AudienceIcon(l.audience),
                  selected: l.id == selected,
                  onTap: () => Navigator.pop(dialog, l.id),
                ),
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
  if (await state.hasImages([
    for (final i in items)
      for (final p in state.data.imagePartsOf(i))
        if (!removed.contains(p.imageId)) p,
  ])) {
    return true;
  }
  messenger.showSnackBar(const SnackBar(
      content: Text('Einige Bilder fehlen noch auf diesem Gerät und gingen '
          'beim Verschieben verloren. Bitte starte die App neu, wenn sie '
          'online ist, oder entferne die Bilder.')));
  return false;
}

/// Meldet, dass die Einträge [ids] jetzt in [to] stehen, und bietet an, sie
/// nach [from] zurückzuholen.
void showMoved(ScaffoldMessengerState messenger, AppState state,
    {required List<String> ids,
    required String text,
    required PlannerList to,
    required String from}) {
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
              onPressed: () => state.update((d) => d.moveItems(ids, from)),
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
  await state.update(
      (d) => ids = d.moveItems([for (final i in items) i.id], to.id));
  showMoved(messenger, state,
      ids: ids, text: items.first.text, to: to, from: from);
}
