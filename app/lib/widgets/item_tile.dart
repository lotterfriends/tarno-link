import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../screens/list_editors.dart';
import '../screens/list_screen.dart';
import '../theme.dart';
import '../wall_time.dart';
import 'common.dart';
import 'item_text.dart';
import 'item_steps.dart';
import 'reappear.dart';

/// Ein Eintrag außerhalb seiner Liste: wie dort, dazu ihr Name und ein Knopf,
/// der sie öffnet.
class ItemTile extends StatelessWidget {
  const ItemTile(this.item, {super.key, this.excerpt});

  final ListItem item;

  /// Stelle aus der Notiz, an der die Suche etwas gefunden hat.
  final String? excerpt;

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final list = data.list(item.listId)!;
    final shown = list.memo ? item.asPoint : item;
    final people = data.assignedTo(item);
    final details = [
      list.name,
      ?item.store,
      ?data.tagOf(item),
      if (shown.due case final due? when shown.pause?.until != null ||
          !shown.pausedOn(today()))
        formatDue(due, shown.dueHasTime),
      ?excerpt,
    ].join(' · ');
    return Reappear(
      id: item.id,
      child: Padding(
        padding: const EdgeInsets.only(bottom: rowGap),
        child: Card(
          child: ListTile(
            titleAlignment: stepsAlignment(item),
            contentPadding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
            leading: list.memo
                ? PointMark(done: item.done)
                : shown.pausedOn(today())
                    ? ResumeButton(item)
                    : DoneCheckbox(
                        label: '${item.text} erledigt',
                        value: item.done,
                        onChanged: (v) => setItemDone(context, item, v),
                      ),
            title: ItemTitle(shown),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (item.steps.isNotEmpty)
                  StepsView(item, onChanged: stepChanger(context, item)),
                // Neben den Knöpfen bliebe sonst kaum Platz für den Text.
                if (people.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: PeopleAvatars(people),
                  ),
              ],
            ),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (people.length == 1) PeopleAvatars(people),
              if (list.audience != Audience.family) AudienceIcon(list.audience),
              if (list.memo && !item.done) TaskButton(item),
              IconButton(
                tooltip: 'Liste „${list.name}“ öffnen',
                icon: ListIcon(list.icon),
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                        builder: (_) =>
                            ListScreen(listId: list.id, showDone: item.done))),
              ),
            ]),
            onTap: () => showEditor(context, ItemEditor(item: item, list: list)),
          ),
        ),
      ),
    );
  }
}
