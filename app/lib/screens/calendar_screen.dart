import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar.dart';
import '../format.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/month_grid.dart';
import 'event_editor.dart';
import 'search_screen.dart';

/// Familienkalender: Monat mit den Terminen des gewählten Tages, dazu alles
/// Überfällige.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _day = today();
  late DateTime _month = DateTime.utc(_day.year, _day.month);
  CalendarFilter _filter = const CalendarFilter.all();
  bool _showOverdue = true;

  /// Zuerst nur die ältesten, damit der gewählte Tag sichtbar bleibt.
  static const _fewOverdue = 3;
  bool _allOverdue = false;

  void _moveMonth(int by) => setState(() {
        _month = DateTime.utc(_month.year, _month.month + by);
        final now = today();
        _day = now.year == _month.year && now.month == _month.month
            ? now
            : _month;
      });

  void _select(DateTime day) => setState(() {
        _day = day;
        _month = DateTime.utc(day.year, day.month);
      });

  void _add() => showEditor(
      context, EventEditor(day: _day, personId: _filter.personId));

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final people = data.people;
    // Wer gefiltert ist, kann inzwischen gelöscht sein.
    if (_filter.personId != null &&
        !people.any((p) => p.id == _filter.personId)) {
      _filter = const CalendarFilter.all();
    }
    final days = monthDays(_month);
    final entries = entriesBetween(data, days.first, days.last, _filter)
        .where(state.shows)
        .toList();

    final header = Row(
      children: [
        Expanded(
          // Bei großer Schrift kleiner statt mitten im Wort umbrochen.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(formatMonth(_month),
                style: Theme.of(context).appBarTheme.titleTextStyle),
          ),
        ),
        TextButton(
            onPressed: () => _select(today()), child: const Text('Heute')),
        IconButton(
            tooltip: 'Voriger Monat',
            icon: const Icon(Icons.chevron_left),
            onPressed: () => _moveMonth(-1)),
        IconButton(
            tooltip: 'Nächster Monat',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => _moveMonth(1)),
        const SearchButton(),
      ],
    );

    void filter(CalendarFilter f) => setState(() => _filter = f);
    final filters = people.isEmpty
        ? null
        : SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final (label, f, avatar) in [
                  ('Alle', const CalendarFilter.all(), null),
                  ('Familie', const CalendarFilter.family(),
                    const Icon(Icons.family_restroom)),
                  for (final p in people)
                    (p.name, CalendarFilter.person(p.id),
                      PersonAvatar(p, radius: 12)),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: avatar,
                      showCheckmark: false,
                      label: Text(label),
                      selected: _filter == f,
                      onSelected: (_) => filter(f),
                    ),
                  ),
              ],
            ),
          );

    final onDay = entries.where((e) => e.isOn(_day)).toList();
    final overdue = overdueEntries(data, today(), _filter);
    final scheme = Theme.of(context).colorScheme;
    final agenda = [
      if (overdue.isNotEmpty) ...[
        Semantics(
          header: true,
          // Sonst lässt sich die Überschrift im Browser per Screenreader nicht
          // betätigen.
          button: true,
          expanded: _showOverdue,
          child: InkWell(
            borderRadius: cardRadius,
            onTap: () => setState(() => _showOverdue = !_showOverdue),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Überfällig (${overdue.length})',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(color: scheme.error)),
                  ),
                  Icon(_showOverdue ? Icons.expand_less : Icons.expand_more,
                      color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
        if (_showOverdue) ...[
          for (final e
              in _allOverdue ? overdue : overdue.take(_fewOverdue))
            EntryTile.overdue(e, key: ValueKey(e.sourceId)),
          if (overdue.length > _fewOverdue)
            TextButton(
              onPressed: () => setState(() => _allOverdue = !_allOverdue),
              child: Text(_allOverdue
                  ? 'Weniger anzeigen'
                  : 'Alle ${overdue.length} anzeigen'),
            ),
        ],
      ],
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
        child: Text(formatDateLong(_day),
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(color: scheme.primary)),
      ),
      if (onDay.isEmpty)
        const EmptyHint(
          icon: Icons.event_outlined,
          text: 'An diesem Tag ist nichts eingetragen.',
        ),
      for (final e in onDay) EntryTile(entry: e, day: _day),
      const SizedBox(height: 88),
    ];

    return Scaffold(
      floatingActionButton: AddButton(
        tooltip: 'Neuer Termin',
        onPressed: _add,
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= wideLayout;
          Widget grid({required bool titles}) => GestureDetector(
                onHorizontalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  if (v.abs() > 200) _moveMonth(v < 0 ? 1 : -1);
                },
                child: MonthGrid(
                  month: _month,
                  selected: _day,
                  entries: entries,
                  data: data,
                  titles: titles,
                  onSelect: _select,
                ),
              );
          if (wide) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header,
                        ?filters,
                        const SizedBox(height: 8),
                        Expanded(child: grid(titles: true)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 24),
                  SizedBox(width: 320, child: ListView(children: agenda)),
                ],
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(8),
            children: [
              Padding(padding: const EdgeInsets.only(left: 8), child: header),
              ?filters,
              const SizedBox(height: 4),
              SizedBox(
                  height: 28 + 52.0 * (days.length ~/ 7),
                  child: grid(titles: false)),
              ...agenda,
            ],
          );
        }),
      ),
    );
  }
}
