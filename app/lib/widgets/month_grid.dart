import 'package:material_ui/material_ui.dart';

import '../calendar.dart';
import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../wall_time.dart';

/// Alle Tage der Wochen (Montag bis Sonntag), die [month] berühren.
List<DateTime> monthDays(DateTime month) {
  final first = DateTime.utc(month.year, month.month);
  final last = DateTime.utc(month.year, month.month + 1, 0);
  final from = addDays(first, 1 - first.weekday);
  final to = addDays(last, 7 - last.weekday);
  return [
    for (var i = 0; i <= to.difference(from).inDays; i++) addDays(from, i),
  ];
}

/// Monatsansicht: mit [titles] stehen die Termine in den Tagen, sonst nur
/// farbige Punkte (schmale Bildschirme).
class MonthGrid extends StatelessWidget {
  const MonthGrid({
    super.key,
    required this.month,
    required this.selected,
    required this.entries,
    required this.data,
    required this.titles,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selected;
  final List<CalendarEntry> entries;
  final AppData data;
  final bool titles;
  final ValueChanged<DateTime> onSelect;

  static const _weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  @override
  Widget build(BuildContext context) {
    final days = monthDays(month);
    final theme = Theme.of(context);
    return Column(
      children: [
        SizedBox(
          height: 28,
          child: Row(
            children: [
              for (final d in _weekdays)
                Expanded(
                  child: Center(
                    child: Text(d,
                        style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                  ),
                ),
            ],
          ),
        ),
        for (var w = 0; w < days.length; w += 7)
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final day in days.sublist(w, w + 7))
                  Expanded(child: _cell(context, day)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _cell(BuildContext context, DateTime day) {
    final scheme = Theme.of(context).colorScheme;
    final on = entries.where((e) => e.isOn(day)).toList();
    final isToday = day == today();
    final isSelected = day == selected;
    final outside = day.month != month.month;
    final number = Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isToday ? scheme.primary : null,
      ),
      child: Text(
        '${day.day}',
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
          color: isToday
              ? scheme.onPrimary
              : outside
                  ? scheme.onSurfaceVariant.withValues(alpha: .6)
                  : scheme.onSurface,
        ),
      ),
    );
    final label = [
      formatDateLong(day),
      if (on.length == 1) '1 Eintrag' else if (on.isNotEmpty) '${on.length} Einträge',
    ].join(', ');
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Material(
          color: isSelected
              ? scheme.secondaryContainer
              : titles && !outside
                  ? scheme.surfaceContainerLow
                  : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            mouseCursor: SystemMouseCursors.click,
            onTap: () => onSelect(day),
            child: titles
                ? _withTitles(context, number, on, outside)
                : Column(
                    children: [
                      const SizedBox(height: 4),
                      number,
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (final e in on.take(4))
                            Container(
                              width: 6,
                              height: 6,
                              margin:
                                  const EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: entryColor(context, e, data)),
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _withTitles(BuildContext context, Widget number,
      List<CalendarEntry> on, bool outside) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, box) {
      final row = MediaQuery.textScalerOf(context).scale(12) * 1.3 + 6;
      final fits = ((box.maxHeight - 40) / row).floor().clamp(0, 99);
      final show = on.length <= fits ? on.length : (fits - 1).clamp(0, 99);
      return ClipRect(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerLeft, child: number),
              const SizedBox(height: 2),
              for (final e in on.take(show))
                Container(
                  height: row - 2,
                  margin: const EdgeInsets.only(bottom: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: entryColor(context, e, data)
                        .withValues(alpha: outside ? .1 : .2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    e.allDay || e.item != null
                        ? e.title
                        : '${formatTime(e.start)} ${e.title}',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: outside
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                      decoration:
                          e.done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
              if (on.length > show && fits > 0)
                Text('+${on.length - show} weitere',
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      );
    });
  }
}
