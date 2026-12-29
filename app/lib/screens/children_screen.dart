import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar.dart';
import '../format.dart';
import '../models.dart';
import '../permissions.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/entry_tile.dart';
import '../widgets/list_card.dart';
import 'child_editors.dart';
import 'event_editor.dart';
import 'list_editors.dart';

/// So weit schaut die Seite eines Kindes voraus.
const _upcomingDays = 60;

/// Nächstes Vorkommen je Termin, damit ein wöchentlicher nicht alles füllt.
List<CalendarEntry> upcoming(AppData data, String childId) {
  final from = today();
  final seen = <String>{};
  return entriesBetween(data, from, addDays(from, _upcomingDays),
          CalendarFilter.child(childId))
      .where((e) => !e.done && seen.add(e.event?.id ?? e.item!.id))
      .toList();
}

/// Übersicht der Kinder.
class ChildrenScreen extends StatelessWidget {
  const ChildrenScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final children = data.children;
    return Scaffold(
      appBar: AppBar(title: const Text('Kinder')),
      floatingActionButton: !state.can(Permission.manageChildren)
          ? null
          : FloatingActionButton.extended(
        heroTag: null,
        onPressed: () => showEditor(context, const ChildEditor()),
        icon: const Icon(Icons.add),
        label: const Text('Kind'),
      ),
      body: Narrow(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            if (children.isEmpty)
              const EmptyHint(
                icon: Icons.child_care,
                text: 'Leg deine Kinder mit Name und Bild an. Jedes bekommt '
                    'eigene Listen, Termine und Notizen.',
              ),
            for (final c in children)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _card(context, c, data),
              ),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Child c, AppData data) {
    final next = upcoming(data, c.id).firstOrNull;
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.all(12),
        leading: ChildAvatar(c, radius: 28),
        title: Text(c.name, style: Theme.of(context).textTheme.titleLarge),
        subtitle: Text(next == null
            ? 'Keine Termine in nächster Zeit'
            : '${formatDue(next.start, !next.allDay)}: ${next.title}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
                builder: (_) => ChildScreen(childId: c.id))),
      ),
    );
  }
}

/// Ein Kind mit seinen Terminen, Listen und Notizen.
class ChildScreen extends StatelessWidget {
  const ChildScreen({super.key, required this.childId});

  final String childId;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final child = data.child(childId);
    if (child == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
            child: EmptyHint(
                icon: Icons.child_care,
                text: 'Dieses Kind wurde gelöscht.')),
      );
    }
    final entries = upcoming(data, childId);
    final notes = data.notes.where((n) => n.childId == childId).toList();
    Widget add(String tooltip, Widget editor) => IconButton(
          tooltip: tooltip,
          icon: const Icon(Icons.add),
          onPressed: () => showEditor(context, editor),
        );
    Widget none(String text) => Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(text,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        );
    return Scaffold(
      appBar: AppBar(
        actions: [
          if (state.can(Permission.manageChildren))
            IconButton(
            tooltip: '${child.name} bearbeiten',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => showEditor(context, ChildEditor(kid: child)),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Narrow(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            Center(child: ChildAvatar(child, radius: 56)),
            const SizedBox(height: 12),
            Text(child.name,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium),
            SectionTitle('Termine',
                trailing:
                    add('Termin anlegen', EventEditor(childId: childId))),
            if (entries.isEmpty)
              none('Keine Termine in den nächsten $_upcomingDays Tagen.'),
            for (final e in entries)
              EntryTile(
                  entry: e,
                  day: e.firstDay.isBefore(today()) ? today() : e.firstDay,
                  showDay: true),
            SectionTitle('Listen',
                trailing: add('Liste anlegen', ListEditor(childId: childId))),
            ListGrid(data.listsOf(childId), emptyText: 'Noch keine Listen.'),
            SectionTitle('Notizen',
                trailing: add('Notiz anlegen', NoteEditor(childId: childId))),
            if (notes.isEmpty) none('Noch keine Notizen.'),
            for (final n in notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  child: ListTile(
                    title: n.title.isEmpty ? null : Text(n.title),
                    subtitle: n.text.isEmpty
                        ? null
                        : Text(n.text,
                            maxLines: 4, overflow: TextOverflow.ellipsis),
                    onTap: () => showEditor(
                        context, NoteEditor(note: n, childId: childId)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
