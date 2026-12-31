import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/entry_tile.dart';
import 'event_editor.dart';

/// Alle Termine einer Person, kommende und vergangene. Wiederholte stehen nur
/// einmal da, mit dem nächsten bzw. letzten Mal.
class PersonEventsScreen extends StatefulWidget {
  const PersonEventsScreen({super.key, required this.personId});

  final String personId;

  @override
  State<PersonEventsScreen> createState() => _PersonEventsScreenState();
}

class _PersonEventsScreenState extends State<PersonEventsScreen> {
  bool _past = false;

  Widget _tile(CalendarEntry e) {
    final now = today();
    if (e.overdueOn(now)) return EntryTile.overdue(e);
    final running = e.firstDay.isBefore(now) && !e.lastDay.isBefore(now);
    return EntryTile(entry: e, day: running ? now : e.firstDay, showDay: true);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final person = data.person(widget.personId);
    if (person == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
            child: EmptyHint(
                icon: Icons.person_off_outlined,
                text: 'Diese Person wurde gelöscht.')),
      );
    }
    final all = allEntries(data, today(), CalendarFilter.person(person.id));
    final upcoming = all.upcoming.where(state.shows).toList();
    final entries = _past ? all.past : upcoming;
    return Scaffold(
      appBar: AppBar(title: Text('Termine von ${person.name}')),
      floatingActionButton: AddButton(
        tooltip: 'Neuer Termin',
        onPressed: () => showEditor(context, EventEditor(personId: person.id)),
      ),
      body: Narrow(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                      value: false,
                      label: Text('Kommende (${upcoming.length})')),
                  ButtonSegment(
                      value: true,
                      label: Text('Vergangene (${all.past.length})')),
                ],
                selected: {_past},
                onSelectionChanged: (v) => setState(() => _past = v.single),
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? SingleChildScrollView(
                      child: EmptyHint(
                          icon: Icons.event_outlined,
                          text: _past
                              ? 'Keine vergangenen Termine.'
                              : 'Keine kommenden Termine.'),
                    )
                  : ListView.builder(
                      // Beim Wechsel wieder oben anfangen.
                      key: ValueKey(_past),
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
                      itemCount: entries.length,
                      itemBuilder: (_, i) => _tile(entries[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
