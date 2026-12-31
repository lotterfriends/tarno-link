import 'package:material_ui/material_ui.dart';

import '../item_sort.dart';
import '../models.dart';

IconData _iconOf(SortBy by) => switch (by) {
      SortBy.due => Icons.event_outlined,
      SortBy.text => Icons.sort_by_alpha,
      SortBy.created => Icons.more_time,
    };

/// Fragt, wonach [list] sortiert werden soll.
Future<SortBy?> pickSortBy(
        BuildContext context, PlannerList list, SortBy? current) =>
    showModalBottomSheet<SortBy>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Semantics(
                  header: true,
                  child: Text('Sortieren nach',
                      style: Theme.of(sheet).textTheme.titleMedium),
                ),
              ),
              for (final by in list.sortChoices)
                ListTile(
                  leading: Icon(_iconOf(by)),
                  title: Text(by.label),
                  selected: by == current,
                  trailing: by == current ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(sheet, by),
                ),
            ],
          ),
        ),
      ),
    );

/// „Sortiert nach …“ über den Einträgen: Antippen kehrt um, das Kreuz führt
/// zurück zur eigenen Reihenfolge ([onChanged] mit `null`).
class SortedByLine extends StatelessWidget {
  const SortedByLine(this.sort, {super.key, required this.onChanged});

  final ItemSort sort;
  final ValueChanged<ItemSort?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message: 'Umkehren',
              child: TextButton(
                onPressed: () => onChanged(sort.flipped),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(sort.by == SortBy.text
                          ? 'Alphabetisch sortiert'
                          : 'Sortiert nach ${sort.by.label}'),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                        sort.ascending
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        semanticLabel:
                            sort.ascending ? 'aufsteigend' : 'absteigend'),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Sortierung entfernen',
          icon: Icon(Icons.close, color: color),
          onPressed: () => onChanged(null),
        ),
      ],
    );
  }
}
