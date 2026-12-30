import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../icons.dart';
import '../models.dart';
import '../wall_time.dart';
import '../screens/list_screen.dart';
import '../theme.dart';
import 'common.dart';

/// Karten der Listen, je nach Platz in mehreren Spalten.
class ListGrid extends StatelessWidget {
  const ListGrid(this.lists, {super.key, this.emptyText});

  final List<PlannerList> lists;
  final String? emptyText;

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    if (lists.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(emptyText ?? '',
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      const gap = rowGap;
      final columns = (box.maxWidth / 280).floor().clamp(1, 4);
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final l in lists)
            SizedBox(width: width, child: _card(context, l, data)),
        ],
      );
    });
  }

  Widget _card(BuildContext context, PlannerList list, AppData data) {
    final open = data
        .itemsOf(list.id)
        .where((i) => !i.done && (list.memo || !i.pausedOn(today())))
        .length;
    return Card(
      child: ListTile(
        leading: ListIcon(list.icon,
            color: Theme.of(context).colorScheme.primary),
        title: Text(list.name),
        subtitle: Text(list.memo
            ? switch (open) {
                0 => 'Noch leer',
                1 => '1 Punkt',
                _ => '$open Punkte',
              }
            : open == 0
                ? 'Nichts offen'
                : '$open offen'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (list.audience != Audience.family) AudienceIcon(list.audience),
          const Icon(Icons.chevron_right),
        ]),
        onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
                builder: (_) => ListScreen(listId: list.id))),
      ),
    );
  }
}
