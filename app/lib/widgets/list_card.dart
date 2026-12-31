import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format.dart';
import '../icons.dart';
import '../models.dart';
import '../wall_time.dart';
import '../screens/list_screen.dart';
import '../theme.dart';
import 'common.dart';
import 'move_lists.dart';

typedef GroupAction = ({IconData icon, String label, VoidCallback onTap});

/// Gruppe der Listenübersicht zum Auf- und Zuklappen, mit schmalen Zeilen oder
/// Karten, siehe [AppState.listCards].
class ListGroup extends StatelessWidget {
  const ListGroup(
      {super.key,
      required this.group,
      required this.name,
      required this.leading,
      required this.lists,
      this.emptyText,
      this.actions = const []});

  /// Eine Kategorie oder Person.
  final ListGroupKey group;

  /// Siehe [AppState.collapsed].
  String get id => (group.personId ?? group.categoryId)!;
  final String name;
  final Widget leading;
  final List<PlannerList> lists;
  final String? emptyText;
  final List<GroupAction> actions;

  @override
  Widget build(BuildContext context) =>
      ListGroupTarget(group: group, child: _build(context));

  Widget _build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final expanded = !state.collapsed.contains(id);
    void toggle() => state.setCollapsed(id, expanded);
    final arrow =
        Icon(expanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right);
    if (state.listCards) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionTitle(
            name,
            leading: leading,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final a in actions)
                IconButton(
                    tooltip: a.label, icon: Icon(a.icon), onPressed: a.onTap),
              IconButton(
                tooltip: '$name ${expanded ? 'zuklappen' : 'aufklappen'}',
                icon: arrow,
                onPressed: toggle,
              ),
            ]),
          ),
          if (expanded)
            ListGrid(lists, emptyText: emptyText, movable: true),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Das Menü liegt in der Zeile, damit der Pfeil wie der Name schaltet.
        Row(
          children: [
            Expanded(
              child: MergeSemantics(
                child: Semantics(
                  header: true,
                  button: true,
                  expanded: expanded,
                  child: InkWell(
                    borderRadius: cardRadius,
                    onTap: toggle,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                          minHeight: kMinInteractiveDimension),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            IconTheme.merge(
                              data: IconThemeData(color: scheme.primary),
                              child: SizedBox(
                                  width: 24, child: Center(child: leading)),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Text(name,
                                  style: theme.textTheme.titleMedium),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (actions.isNotEmpty)
              PopupMenuButton<void>(
                tooltip: 'Mehr zu $name',
                iconColor: scheme.onSurfaceVariant,
                itemBuilder: (_) => [
                  for (final a in actions)
                    PopupMenuItem(onTap: a.onTap, child: Text(a.label)),
                ],
              ),
            ExcludeSemantics(
              child: IconButton(
                icon: arrow,
                color: scheme.onSurfaceVariant,
                onPressed: toggle,
              ),
            ),
          ],
        ),
        if (expanded)
          Container(
            margin: const EdgeInsets.only(left: 12, bottom: 4),
            padding: const EdgeInsets.only(left: 4),
            decoration: BoxDecoration(
              border: Border(
                  left: BorderSide(color: scheme.outlineVariant, width: 2)),
            ),
            child: ListGrid(lists,
                emptyText: emptyText, compact: true, movable: true),
          ),
      ],
    );
  }
}

/// Karten der Listen, je nach Platz in mehreren Spalten.
class ListGrid extends StatelessWidget {
  const ListGrid(this.lists,
      {super.key,
      this.emptyText,
      this.compact = false,
      this.movable = false});

  /// Schmale Zeilen statt Karten.
  final bool compact;

  /// [lists] sind eine ganze Gruppe und lassen sich durch langes Drücken
  /// verschieben, siehe [ListDragArea].
  final bool movable;

  final List<PlannerList> lists;
  final String? emptyText;

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    if (lists.isEmpty) {
      return Padding(
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 12)
            : const EdgeInsets.only(left: 4),
        child: Text(emptyText ?? '',
            style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      // Ohne Karten trennt nur der Abstand die Spalten.
      final gap = compact ? 24.0 : rowGap;
      final columns = (box.maxWidth / 280).floor().clamp(1, 4);
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: compact ? 0 : gap,
        children: [
          for (final (i, l) in lists.indexed)
            SizedBox(
                key: ValueKey(l.id),
                width: width,
                child: switch ((compact ? _row : _card)(
                    context, l, _open(l, data))) {
                  final tile when movable => DraggableList(
                      list: l,
                      next: lists.elementAtOrNull(i + 1)?.id,
                      sideways: columns > 1,
                      child: tile),
                  final tile => tile,
                }),
        ],
      );
    });
  }

  static int _open(PlannerList list, AppData data) => data
      .itemsOf(list.id)
      .where((i) => !i.done && (list.memo || !i.pausedOn(today())))
      .length;

  static String _openText(PlannerList list, int open) => list.memo
      ? switch (open) {
          0 => 'Noch leer',
          1 => '1 Punkt',
          _ => '$open Punkte',
        }
      : open == 0
          ? 'Nichts offen'
          : '$open offen';

  static void _show(BuildContext context, PlannerList list) => Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => ListScreen(listId: list.id)));

  Widget _row(BuildContext context, PlannerList list, int open) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          borderRadius: cardRadius,
          onTap: () => _show(context, list),
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(minHeight: kMinInteractiveDimension),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  ListIcon(list.icon, color: theme.colorScheme.primary),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Row(children: [
                      Flexible(
                        child: Text(list.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge),
                      ),
                      if (list.audience != Audience.family) ...[
                        const SizedBox(width: 10),
                        AudienceIcon(list.audience, size: 18),
                      ],
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Text(open == 0 ? '' : formatNumber(open),
                      semanticsLabel: _openText(list, open),
                      style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, PlannerList list, int open) {
    return Card(
      child: ListTile(
        leading: ListIcon(list.icon,
            color: Theme.of(context).colorScheme.primary),
        title: Text(list.name),
        subtitle: Text(_openText(list, open)),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (list.audience != Audience.family) AudienceIcon(list.audience),
          const Icon(Icons.chevron_right),
        ]),
        onTap: () => _show(context, list),
      ),
    );
  }
}
