import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../calendar.dart';
import '../format.dart';
import '../models.dart';
import '../permissions.dart';
import '../search.dart';
import '../theme.dart';
import '../wall_time.dart';
import '../widgets/common.dart';
import '../widgets/diary_tile.dart';
import '../widgets/entry_tile.dart';
import '../widgets/item_tile.dart';
import '../widgets/list_card.dart';
import '../widgets/move_lists.dart';
import '../widgets/note_scroll_view.dart';
import '../widgets/note_tile.dart';
import 'diary_editors.dart';
import 'event_editor.dart';
import 'list_editors.dart';
import 'members_screen.dart';
import 'note_screen.dart';
import 'person_editors.dart';
import 'person_events_screen.dart';
import 'search_screen.dart';

/// So weit schaut die Seite einer Person voraus.
const _upcomingDays = 60;

/// So viele Termine stehen dort, bevor jemand alle ausklappt.
const _shortCount = 3;

/// Nächstes Vorkommen je Termin, damit ein wöchentlicher nicht alles füllt.
List<CalendarEntry> upcoming(AppState state, String personId) {
  final from = today();
  final seen = <String>{};
  return entriesBetween(state.data, from, addDays(from, _upcomingDays),
          CalendarFilter.person(personId))
      .where((e) => state.shows(e) && !e.done && seen.add(e.sourceId))
      .toList();
}

/// Übersicht der Familie: Eltern, Kinder und gemeinsame Notizen.
class FamilyScreen extends StatelessWidget {
  const FamilyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = state.data;
    final people = data.people;
    final notes = data.notesOf(null);
    final manage = state.can(Permission.managePeople);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Familie'),
        actions: [
          const SearchButton(),
          if (state.sync.account != null && state.can(Permission.manageFamily))
            IconButton(
              tooltip: 'Familienmitglieder einladen und verwalten',
              icon: const Icon(Icons.manage_accounts_outlined),
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                      builder: (_) => const MembersScreen())),
            ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: !manage
          ? null
          : AddButton(
              tooltip: 'Neues Kind',
              onPressed: () => showEditor(context, const PersonEditor()),
            ),
      body: Narrow(
        child: NoteScrollView(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 96),
          notes: notes,
          before: [
            for (final (title, group) in [
              ('Eltern', people.where((p) => p is Member && p.isParent)),
              ('Kinder', people
                  .where((p) => p is Child || p is Member && p.childRole && !p.removed)),
              ('Weitere', people.where((p) =>
                  p is Member && !p.isParent && (!p.childRole || p.removed))),
            ])
              if (group.isNotEmpty) ...[
                SectionTitle(title),
                for (final p in group)
                  Padding(
                    padding: const EdgeInsets.only(bottom: rowGap),
                    child: _card(context, p, state),
                  ),
              ],
            if (data.children.isEmpty && manage)
              const EmptyHint(
                icon: Icons.child_care,
                text: 'Leg deine Kinder mit Name und Bild an. Jedes bekommt '
                    'eigene Termine, Listen, Notizen und Tagebücher.',
              ),
            SectionTitle('Familiennotizen',
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (notes.isNotEmpty)
                    const SearchButton(
                        scope: SearchScope.familyNotes(),
                        tooltip: 'Familiennotizen durchsuchen'),
                  _add(context, 'Familiennotiz anlegen', const NoteEditor()),
                ])),
            if (notes.isEmpty)
              _none(context, 'Noch keine Notizen für die ganze Familie.'),
          ],
          after: [
            if (data.orphanNotes case final orphans when orphans.isNotEmpty) ...[
              const SectionTitle('Notizen gelöschter Personen'),
              for (final n in orphans) NoteTile(n, personId: n.personId),
            ],
            if (data.orphanDiaries case final diaries when diaries.isNotEmpty) ...[
              const SectionTitle('Tagebücher gelöschter Personen'),
              for (final d in diaries) DiaryTile(d),
            ],
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Person p, AppState state) {
    final next = upcoming(state, p.id).firstOrNull;
    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.all(12),
        leading: PersonAvatar(p, radius: 28, showOpen: true),
        title: Text(p.name, style: Theme.of(context).textTheme.titleLarge),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p is Member && p.removed
                ? 'Konto entfernt'
                : next == null
                    ? 'Keine Termine in nächster Zeit'
                    : '${formatDue(next.start, !next.allDay)}: ${next.title}'),
            for (final d in state.data.diariesOf(p.id)) DiaryLine(d),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
                builder: (_) => PersonScreen(personId: p.id))),
      ),
    );
  }
}

Widget _add(BuildContext context, String tooltip, Widget editor) => IconButton(
      tooltip: tooltip,
      icon: const Icon(Icons.add),
      onPressed: () => showEditor(context, editor),
    );

Widget _none(BuildContext context, String text) => Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(text,
          style:
              TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
    );

/// Eine Person mit ihren Terminen, Listen, Tagebüchern und Notizen.
class PersonScreen extends StatefulWidget {
  const PersonScreen({super.key, required this.personId});

  final String personId;

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  bool _allUpcoming = false;

  /// Welches Konto zu [person] gehört; `null` = ohne Anmeldung unbekannt.
  static String? _account(AppState state, Person person) {
    final me = state.sync.account?.id;
    if (me == null) return null;
    final accounts = switch (person) {
      Member() => [person],
      Child() => state.data.accountsOf(person.id),
    };
    if (accounts.isEmpty) return 'Kein Konto';
    if (accounts.any((m) => m.id == me)) return 'Dein Konto';
    if (person is Member) {
      return person.removed ? 'Konto entfernt' : 'Mit eigenem Konto';
    }
    return 'Verknüpft mit Konto ${accounts.map((m) => m.name).join(', ')}';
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
    // Wird ein Konto mit einem Kind verknüpft, zeigt die Seite das Kind.
    final personId = person.id;
    final account = _account(state, person);
    final entries = upcoming(state, personId);
    final notes = data.notesOf(personId);
    final diaries = data.diariesOf(personId);
    final undated = data.undatedItemsOf(personId);
    return Scaffold(
      appBar: AppBar(
        actions: [
          SearchButton(
              scope: SearchScope.person(personId),
              tooltip: 'Bei ${person.name} suchen'),
          if (state.can(Permission.managePeople))
            IconButton(
              tooltip: '${person.name} bearbeiten',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () =>
                  showEditor(context, PersonEditor(person: person)),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Narrow(
        child: ListDragArea(
          builder: (_, _) => NoteScrollView(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 32),
            notes: notes,
            personId: personId,
            before: [
              Center(child: PersonAvatar(person, radius: 56, showOpen: true)),
              const SizedBox(height: 12),
              Text(person.name,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium),
              if (person.birthday case final born?)
                Text(
                    [
                      formatBirthday(born),
                      if (ageInMonths(born, today()) case final age
                          when age >= 0)
                        formatAge(age),
                    ].join(' · '),
                    textAlign: TextAlign.center),
              if (account != null)
                Text(account,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              SectionTitle('Termine',
                  trailing:
                      _add(context, 'Termin anlegen', EventEditor(personId: personId))),
              if (entries.isEmpty)
                _none(context, 'Keine Termine in den nächsten $_upcomingDays Tagen.'),
              for (final e in _allUpcoming ? entries : entries.take(_shortCount))
                EntryTile(
                    entry: e,
                    day: e.firstDay.isBefore(today()) ? today() : e.firstDay,
                    showDay: true),
              if (entries.length > _shortCount)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: Icon(
                        _allUpcoming ? Icons.expand_less : Icons.expand_more),
                    label: Text(_allUpcoming
                        ? 'Weniger anzeigen'
                        : 'Alle in den nächsten $_upcomingDays Tagen '
                            '(${entries.length})'),
                    onPressed: () =>
                        setState(() => _allUpcoming = !_allUpcoming),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.event_note_outlined),
                  label: const Text('Alle Termine anzeigen'),
                  onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              PersonEventsScreen(personId: personId))),
                ),
              ),
              if (undated.isNotEmpty) ...[
                const SectionTitle('Einträge ohne Termin'),
                for (final i in undated) ItemTile(i, key: ValueKey(i.id)),
              ],
              SectionTitle('Listen',
                  trailing: _add(context, 'Liste anlegen', ListEditor(personId: personId))),
              ListGrid(data.listsOf(personId),
                  emptyText: 'Noch keine Listen.', movable: true),
              SectionTitle('Tagebücher',
                  trailing:
                      _add(context, 'Tagebuch anlegen', DiaryEditor(personId: personId))),
              if (diaries.isEmpty) _none(context, 'Noch keine Tagebücher.'),
              for (final d in diaries) DiaryTile(d),
              SectionTitle('Notizen',
                  trailing: _add(context, 'Notiz anlegen', NoteEditor(personId: personId))),
              if (notes.isEmpty) _none(context, 'Noch keine Notizen.'),
            ],
          ),
        ),
      ),
    );
  }
}
