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

/// Familienkalender: Monat mit den Terminen des gewählten Tages.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _day = today();
  late DateTime _month = DateTime.utc(_day.year, _day.month);
  CalendarFilter _filter = const CalendarFilter.all();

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
      context, EventEditor(
          day: _day, childId: _filter.childId, parentId: _filter.parentId));

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppState>().data;
    final parents = data.parents;
    // Wer gefiltert ist, kann inzwischen gelöscht sein.
    if (_filter.childId != null && data.child(_filter.childId) == null ||
        _filter.parentId != null &&
            !parents.any((m) => m.id == _filter.parentId)) {
      _filter = const CalendarFilter.all();
    }
    final days = monthDays(_month);
    final entries = entriesBetween(data, days.first, days.last, _filter);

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
      ],
    );

    void filter(CalendarFilter f) => setState(() => _filter = f);
    final filters = data.children.isEmpty && parents.isEmpty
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
                  for (final m in parents)
                    (m.name, CalendarFilter.parent(m.id),
                      MemberAvatar(
                          name: m.name,
                          color: memberColor(context, data, m.id),
                          radius: 12)),
                  for (final c in data.children)
                    (c.name, CalendarFilter.child(c.id),
                      ChildAvatar(c, radius: 12)),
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
    final agenda = [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
        child: Text(formatDateLong(_day),
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(color: Theme.of(context).colorScheme.primary)),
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
