import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar.dart';
import '../format.dart';
import '../models.dart';
import '../permissions.dart';
import '../screens/event_editor.dart';
import '../screens/list_editors.dart';
import '../screens/person_editors.dart';
import '../theme.dart';
import '../wall_time.dart';
import 'chore_tile.dart';
import 'common.dart';
import 'reappear.dart';

/// Ein Kalendereintrag in der Tagesliste. Listeneinträge und Haushaltsaufgaben
/// lassen sich hier auch abhaken. Ein Geburtstag führt zur Person, dort lässt er
/// sich ändern.
class EntryTile extends StatelessWidget {
  const EntryTile(
      {super.key,
      required this.entry,
      required this.day,
      this.showDay = false,
      this.excerpt})
      : overdue = false;

  /// Etwas Überfälliges, mit dem Termin in Rot.
  EntryTile.overdue(this.entry, {super.key})
      : day = entry.firstDay,
        showDay = false,
        excerpt = null,
        overdue = true;

  final CalendarEntry entry;
  final DateTime day;

  /// Den Tag mit anzeigen (Übersicht über mehrere Tage).
  final bool showDay;

  /// Stelle aus der Notiz, an der die Suche etwas gefunden hat.
  final String? excerpt;
  final bool overdue;

  @override
  Widget build(BuildContext context) {
    if (entry.chore case final chore?) {
      return ChoreTile(chore, showDay: showDay || overdue, inCalendar: true);
    }
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    final e = entry;
    final event = e.event;
    final data = state.data;
    final details = [
      if (showDay && !(e.allDay && e.firstDay != e.lastDay)) formatDayName(day),
      if (e.birthdayOf != null)
        'Geburtstag'
      else if (!overdue && (e.item == null || !e.allDay)) formatEntryTime(e, day),
      if (e.list != null) e.list!.name,
      if (event != null && event.location.isNotEmpty) event.location,
      ?event?.repeat?.label,
      ?e.item?.repeat?.label,
      if (e.item case final i? when i.pausedOn(today())) formatPause(i.pause!),
    ].join(' · ');
    final editor = event != null
        ? EventEditor(event: event, occurrence: e)
        : e.item != null
            ? ItemEditor(item: e.item!, list: e.list!)
            : state.can(Permission.managePeople)
                ? PersonEditor(person: e.birthdayOf)
                : null;
    return Reappear(
      id: e.sourceId,
      child: Padding(
        padding: const EdgeInsets.only(bottom: rowGap),
        child: Card(
          child: InkWell(
            onTap:
                editor == null ? null : () => showEditor(context, editor),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: 5, color: entryColor(context, e, data)),
                  if (e.item case final item? when item.pausedOn(today()))
                    ResumeButton(item)
                  else if (e.item case final item?)
                    DoneCheckbox(
                      label: '${item.text} erledigt',
                      value: item.done,
                      onChanged: (v) => state.setDone(item, v),
                    )
                  else if (e.birthdayOf != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Icon(Icons.cake_outlined,
                          color: entryColor(context, e, data)),
                    )
                  else
                    const SizedBox(width: 12),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.title,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                  decoration: e.done
                                      ? TextDecoration.lineThrough
                                      : null)),
                          Text.rich(
                              TextSpan(children: [
                                if (overdue)
                                  TextSpan(
                                      text: formatDue(e.start, !e.allDay),
                                      style: TextStyle(
                                          color: theme.colorScheme.error)),
                                TextSpan(text: overdue ? ' · $details' : details),
                              ]),
                              style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant)),
                          if (excerpt case final text?)
                            Text(text,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
                  if (e.list?.audience case final audience?
                      when audience != Audience.family)
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: AudienceIcon(audience),
                    ),
                  for (final p in e.people(data))
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Center(
                          child: Tooltip(
                              message: p.name,
                              child: PersonAvatar(p, radius: 14))),
                    ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
